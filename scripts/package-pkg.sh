#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-release}"
VERSION=""
BUILD_VERSION="${GITHUB_RUN_NUMBER:-1}"
FROM_BUNDLE=""
INSTALLER_IDENTITY="${INSTALLER_CODESIGN_IDENTITY:-}"
SKIP_SIGN=0
OUTPUT_DIR="$ROOT_DIR/dist/release"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
PACKAGE_ID="com.knowtype.inputmethod.KnowType.pkg"
BUNDLE_ID="com.knowtype.inputmethod.KnowType"

usage() {
  cat <<'EOF'
Usage: scripts/package-pkg.sh --version X.Y.Z [options]

Builds the standard macOS .pkg installer for KnowType.app, installing to
/Library/Input Methods/KnowType.app (non-relocatable) with lifecycle scripts
that migrate legacy ~/Library/Input Methods/KnowType.app installs and register
the input source through official Carbon TIS APIs.

Options:
  --version X.Y.Z                Required release version, without the leading v.
  --build N                      CFBundleVersion / build number. Defaults to
                                 GITHUB_RUN_NUMBER or 1.
  --configuration debug|release  SwiftPM build configuration when building from
                                 source. Defaults to CONFIGURATION or release.
  --from-bundle PATH             Package an existing signed KnowType.app instead
                                 of rebuilding.
  --installer-identity NAME      Developer ID Installer identity. Defaults to
                                 INSTALLER_CODESIGN_IDENTITY. When unset or with
                                 --skip-sign, produces an unsigned .pkg.
  --skip-sign                    Produce an unsigned .pkg (suitable for CI smoke).
  --output-dir PATH              Output directory. Defaults to dist/release.
  -h, --help                     Show this help.
EOF
}

while (($# > 0)); do
  case "$1" in
    --version)
      if (($# < 2)); then
        echo "error: --version requires a value" >&2
        exit 2
      fi
      VERSION="$2"
      shift 2
      ;;
    --build)
      if (($# < 2)); then
        echo "error: --build requires a value" >&2
        exit 2
      fi
      BUILD_VERSION="$2"
      shift 2
      ;;
    --configuration)
      if (($# < 2)); then
        echo "error: --configuration requires a value" >&2
        exit 2
      fi
      CONFIGURATION="$2"
      shift 2
      ;;
    --from-bundle)
      if (($# < 2)); then
        echo "error: --from-bundle requires a path" >&2
        exit 2
      fi
      FROM_BUNDLE="$2"
      shift 2
      ;;
    --installer-identity)
      if (($# < 2)); then
        echo "error: --installer-identity requires a value" >&2
        exit 2
      fi
      INSTALLER_IDENTITY="$2"
      shift 2
      ;;
    --skip-sign)
      SKIP_SIGN=1
      shift
      ;;
    --output-dir)
      if (($# < 2)); then
        echo "error: --output-dir requires a path" >&2
        exit 2
      fi
      OUTPUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

die() {
  echo "error: $*" >&2
  exit 1
}

plist_read() {
  local key_path="$1"
  local plist_path="$2"
  "$PLIST_BUDDY" -c "Print $key_path" "$plist_path"
}

PYTHON3="${KNOWTYPE_PYTHON3:-/usr/bin/python3}"
if [[ ! -x "$PYTHON3" ]]; then
  PYTHON3="$(command -v python3 2>/dev/null || true)"
fi

[[ -n "$VERSION" ]] || die "--version is required"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "--version must match X.Y.Z"
[[ "$BUILD_VERSION" =~ ^[0-9]+$ ]] || die "--build must be a non-negative integer"
[[ "$CONFIGURATION" == "debug" || "$CONFIGURATION" == "release" ]] ||
  die "--configuration must be debug or release"
[[ -x "$PLIST_BUDDY" ]] || die "PlistBuddy is unavailable at $PLIST_BUDDY"
[[ -n "$PYTHON3" && -x "$PYTHON3" ]] && "$PYTHON3" -c '' 2>/dev/null || die "python3 is unavailable"
command -v pkgbuild >/dev/null 2>&1 || die "pkgbuild is unavailable"
command -v productbuild >/dev/null 2>&1 || die "productbuild is unavailable"
command -v ditto >/dev/null 2>&1 || die "ditto is unavailable"
command -v codesign >/dev/null 2>&1 || die "codesign is unavailable"
command -v lipo >/dev/null 2>&1 || die "lipo is unavailable"
command -v shasum >/dev/null 2>&1 || die "shasum is unavailable"

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/knowtype-pkg-build.XXXXXX")"
cleanup_pkg_work() {
  local exit_code=$?
  set +e
  [[ -n "${WORK_DIR:-}" && -d "$WORK_DIR" ]] && rm -rf "$WORK_DIR"
  exit "$exit_code"
}
trap cleanup_pkg_work EXIT

if [[ -n "$FROM_BUNDLE" ]]; then
  [[ -d "$FROM_BUNDLE" ]] || die "--from-bundle path was not found: $FROM_BUNDLE"
  SOURCE_BUNDLE="$FROM_BUNDLE"
else
  SOURCE_BUNDLE="$(
    "$ROOT_DIR/scripts/build-inputmethod-bundle.sh" \
      --universal \
      --configuration "$CONFIGURATION" \
      --version "$VERSION" \
      --build "$BUILD_VERSION" |
      tail -n 1
  )"
fi

[[ -d "$SOURCE_BUNDLE" ]] || die "missing input method bundle: $SOURCE_BUNDLE"
[[ -x "$SOURCE_BUNDLE/Contents/MacOS/KnowTypeInputMethodApp" ]] ||
  die "bundle is missing executable KnowTypeInputMethodApp: $SOURCE_BUNDLE"
[[ -x "$SOURCE_BUNDLE/Contents/Helpers/knowtype-inputsource-tool" ]] ||
  die "bundle is missing embedded Contents/Helpers/knowtype-inputsource-tool: $SOURCE_BUNDLE"
[[ -f "$SOURCE_BUNDLE/Contents/Frameworks/librime.1.dylib" ]] ||
  die "bundle is missing Contents/Frameworks/librime.1.dylib: $SOURCE_BUNDLE"

bundle_id="$(plist_read ":CFBundleIdentifier" "$SOURCE_BUNDLE/Contents/Info.plist")"
[[ "$bundle_id" == "$BUNDLE_ID" ]] ||
  die "unexpected CFBundleIdentifier '$bundle_id' (expected '$BUNDLE_ID'): $SOURCE_BUNDLE"
codesign --verify --deep --strict "$SOURCE_BUNDLE" >&2

PKG_ROOT="$WORK_DIR/root"
SCRIPTS_STAGE="$WORK_DIR/scripts"
COMPONENT_PLIST="$WORK_DIR/component.plist"
COMPONENT_PKG="$WORK_DIR/KnowType-component.pkg"
DIST_XML="$WORK_DIR/Distribution.xml"

mkdir -p "$PKG_ROOT" "$SCRIPTS_STAGE" "$OUTPUT_DIR"
ditto "$SOURCE_BUNDLE" "$PKG_ROOT/KnowType.app"
find "$PKG_ROOT" -name '.DS_Store' -delete
codesign --verify --deep --strict "$PKG_ROOT/KnowType.app" >&2

pkgbuild --analyze --root "$PKG_ROOT" "$COMPONENT_PLIST" >/dev/null
if ! "$PLIST_BUDDY" -c "Set :0:BundleIsRelocatable false" "$COMPONENT_PLIST" 2>/dev/null; then
  "$PLIST_BUDDY" -c "Add :0:BundleIsRelocatable bool false" "$COMPONENT_PLIST"
fi
if [[ "$(plist_read ":0:BundleIsRelocatable" "$COMPONENT_PLIST")" != "false" ]]; then
  die "failed to force BundleIsRelocatable=false in component plist"
fi

cat >"$SCRIPTS_STAGE/preinstall" <<'EOF'
#!/bin/bash
set -euo pipefail

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
PARENT_ID="com.knowtype.inputmethod.KnowType"
MODE_ID="com.knowtype.inputmethod.KnowType.Hans"
LEGACY_MODE_ID="com.knowtype.inputmethod.KnowType.Mode"
FALLBACK_ID="com.apple.keylayout.ABC"
PREFPANE_ID="com.knowtype.preferencepane"
SYSTEM_APP="/Library/Input Methods/KnowType.app"

console_user="$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || true)"
console_uid=""
if [[ -n "$console_user" && "$console_user" != "root" && "$console_user" != "_mbsetupuser" && "$console_user" != "loginwindow" ]]; then
  console_uid="$(/usr/bin/id -u "$console_user" 2>/dev/null || true)"
fi

if [[ -n "$console_user" && -n "$console_uid" ]]; then
  user_home="/Users/$console_user"
  legacy_user_app="$user_home/Library/Input Methods/KnowType.app"
  legacy_prefpane="$user_home/Library/PreferencePanes/KnowType.prefPane"

  helper_path=""
  if [[ -x "$SYSTEM_APP/Contents/Helpers/knowtype-inputsource-tool" ]]; then
    helper_path="$SYSTEM_APP/Contents/Helpers/knowtype-inputsource-tool"
  elif [[ -x "$legacy_user_app/Contents/Helpers/knowtype-inputsource-tool" ]]; then
    helper_path="$legacy_user_app/Contents/Helpers/knowtype-inputsource-tool"
  fi

  if [[ -n "$helper_path" ]]; then
    /bin/launchctl asuser "$console_uid" /usr/bin/sudo -u "$console_user" \
      "$helper_path" switch-away \
      --prefix "$PARENT_ID" \
      --fallback-id "$FALLBACK_ID" \
      --parent-id "$PARENT_ID" \
      --mode-id "$MODE_ID" \
      --legacy-mode-id "$LEGACY_MODE_ID" >/dev/null 2>&1 || true
    /bin/launchctl asuser "$console_uid" /usr/bin/sudo -u "$console_user" \
      "$helper_path" disable \
      --bundle-id "$PARENT_ID" >/dev/null 2>&1 || true
  fi

  if /usr/bin/pgrep -u "$console_user" -x KnowTypeInputMethodApp >/dev/null 2>&1; then
    /usr/bin/pkill -TERM -u "$console_user" -x KnowTypeInputMethodApp >/dev/null 2>&1 || true
    attempt=0
    while (( attempt < 10 )); do
      if ! /usr/bin/pgrep -u "$console_user" -x KnowTypeInputMethodApp >/dev/null 2>&1; then
        break
      fi
      /bin/sleep 0.2
      attempt=$((attempt + 1))
    done
  fi

  if [[ -d "$legacy_user_app" && ! -L "$legacy_user_app" && ! -L "$(dirname "$legacy_user_app")" ]]; then
    legacy_bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$legacy_user_app/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$legacy_bundle_id" == "$PARENT_ID" ]]; then
      if [[ -x "$LSREGISTER" ]]; then
        /bin/launchctl asuser "$console_uid" /usr/bin/sudo -u "$console_user" \
          "$LSREGISTER" -u "$legacy_user_app" >/dev/null 2>&1 || true
        "$LSREGISTER" -u "$legacy_user_app" >/dev/null 2>&1 || true
      fi
      /bin/rm -rf -- "$legacy_user_app"
    fi
  fi

  if [[ -d "$legacy_prefpane" && ! -L "$legacy_prefpane" && ! -L "$(dirname "$legacy_prefpane")" ]]; then
    legacy_prefpane_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$legacy_prefpane/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$legacy_prefpane_id" == "$PREFPANE_ID" ]]; then
      /bin/rm -rf -- "$legacy_prefpane"
    fi
  fi
fi

exit 0
EOF

cat >"$SCRIPTS_STAGE/postinstall" <<'EOF'
#!/bin/bash
set -euo pipefail

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
PARENT_ID="com.knowtype.inputmethod.KnowType"
MODE_ID="com.knowtype.inputmethod.KnowType.Hans"
SYSTEM_APP="/Library/Input Methods/KnowType.app"
HELPER_PATH="$SYSTEM_APP/Contents/Helpers/knowtype-inputsource-tool"

if [[ -x "$LSREGISTER" && -d "$SYSTEM_APP" ]]; then
  "$LSREGISTER" -f "$SYSTEM_APP" >/dev/null 2>&1 || true
fi

console_user="$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || true)"
console_uid=""
if [[ -n "$console_user" && "$console_user" != "root" && "$console_user" != "_mbsetupuser" && "$console_user" != "loginwindow" ]]; then
  console_uid="$(/usr/bin/id -u "$console_user" 2>/dev/null || true)"
fi

if [[ -n "$console_user" && -n "$console_uid" ]]; then
  if [[ -x "$LSREGISTER" && -d "$SYSTEM_APP" ]]; then
    /bin/launchctl asuser "$console_uid" /usr/bin/sudo -u "$console_user" \
      "$LSREGISTER" -f "$SYSTEM_APP" >/dev/null 2>&1 || true
  fi

  if [[ -x "$HELPER_PATH" ]]; then
    /bin/launchctl asuser "$console_uid" /usr/bin/sudo -u "$console_user" \
      "$HELPER_PATH" purge-legacy \
      --path "$SYSTEM_APP" \
      --parent-id "$PARENT_ID" \
      --mode-id "$MODE_ID" >/dev/null 2>&1 || true
    /bin/launchctl asuser "$console_uid" /usr/bin/sudo -u "$console_user" \
      "$HELPER_PATH" bootstrap \
      --path "$SYSTEM_APP" \
      --parent-id "$PARENT_ID" \
      --mode-id "$MODE_ID" >/dev/null 2>&1 || true
  fi
fi

exit 0
EOF

chmod +x "$SCRIPTS_STAGE/preinstall" "$SCRIPTS_STAGE/postinstall"
bash -n "$SCRIPTS_STAGE/preinstall"
bash -n "$SCRIPTS_STAGE/postinstall"

pkgbuild \
  --root "$PKG_ROOT" \
  --component-plist "$COMPONENT_PLIST" \
  --scripts "$SCRIPTS_STAGE" \
  --identifier "$PACKAGE_ID" \
  --version "$VERSION" \
  --install-location "/Library/Input Methods" \
  --ownership recommended \
  "$COMPONENT_PKG" >/dev/null

cat >"$DIST_XML" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>KnowType</title>
  <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <volume-check>
    <allowed-os-versions>
      <os-version min="13.0"/>
    </allowed-os-versions>
  </volume-check>
  <choices-outline>
    <line choice="default">
      <line choice="${PACKAGE_ID}"/>
    </line>
  </choices-outline>
  <choice id="default"/>
  <choice id="${PACKAGE_ID}" visible="false">
    <pkg-ref id="${PACKAGE_ID}"/>
  </choice>
  <pkg-ref id="${PACKAGE_ID}" version="${VERSION}" onConclusion="none">KnowType-component.pkg</pkg-ref>
</installer-gui-script>
EOF

pkg_name="KnowType-v${VERSION}-macos.pkg"
checksum_name="${pkg_name}.sha256"
pkg_path="$OUTPUT_DIR/$pkg_name"
checksum_path="$OUTPUT_DIR/$checksum_name"
manifest_path="$OUTPUT_DIR/release-manifest-pkg.json"

rm -f "$pkg_path" "$checksum_path" "$manifest_path"

productbuild_args=(
  --distribution "$DIST_XML"
  --package-path "$WORK_DIR"
)
if (( SKIP_SIGN == 0 )) && [[ -n "$INSTALLER_IDENTITY" ]]; then
  productbuild_args+=(--sign "$INSTALLER_IDENTITY" --timestamp)
  distribution="developer-id-signed-notarized-pkg"
else
  distribution="unsigned-pkg-smoke"
fi
productbuild_args+=("$pkg_path")

productbuild "${productbuild_args[@]}" >/dev/null

(cd "$OUTPUT_DIR" && shasum -a 256 "$pkg_name" >"$checksum_name")
pkg_sha256="$(awk '{print $1; exit}' "$checksum_path")"

release_commit="$(git -C "$ROOT_DIR" rev-parse HEAD 2>/dev/null || true)"
release_tag="${KNOWTYPE_RELEASE_TAG:-}"
if [[ -z "$release_tag" && -n "${GITHUB_REF_NAME:-}" ]]; then
  case "$GITHUB_REF_NAME" in
    release/v*) release_tag="${GITHUB_REF_NAME#release/}" ;;
    v*) release_tag="$GITHUB_REF_NAME" ;;
  esac
fi
if [[ -z "$release_tag" ]]; then
  release_tag="$(git -C "$ROOT_DIR" describe --tags --exact-match HEAD 2>/dev/null || true)"
fi
release_tag="${release_tag:-v$VERSION}"
swift_version="$(swift --version 2>&1 | head -n 1)"
bundle_archs="$(lipo -archs "$PKG_ROOT/KnowType.app/Contents/MacOS/KnowTypeInputMethodApp")"
input_plist="$PKG_ROOT/KnowType.app/Contents/Info.plist"

MANIFEST_PATH="$manifest_path" \
RELEASE_TAG="$release_tag" \
RELEASE_COMMIT="$release_commit" \
SWIFT_VERSION="$swift_version" \
VERSION="$VERSION" \
BUILD_VERSION="$BUILD_VERSION" \
PACKAGE_ID="$PACKAGE_ID" \
PKG_NAME="$pkg_name" \
CHECKSUM_NAME="$checksum_name" \
PKG_SHA256="$pkg_sha256" \
DISTRIBUTION="$distribution" \
BUNDLE_ARCHS="$bundle_archs" \
APP_BUNDLE_ID="$(plist_read ":CFBundleIdentifier" "$input_plist")" \
APP_SHORT_VERSION="$(plist_read ":CFBundleShortVersionString" "$input_plist")" \
APP_BUILD_VERSION="$(plist_read ":CFBundleVersion" "$input_plist")" \
  "$PYTHON3" - <<'PY'
import json
import os

archs = [a for a in os.environ["BUNDLE_ARCHS"].split() if a]
payload = {
    "schemaVersion": 1,
    "tag": os.environ["RELEASE_TAG"],
    "releaseCommit": os.environ["RELEASE_COMMIT"],
    "sourceKind": "pkg",
    "swiftVersion": os.environ["SWIFT_VERSION"],
    "version": os.environ["VERSION"],
    "build": os.environ["BUILD_VERSION"],
    "bundleIdentifier": os.environ["APP_BUNDLE_ID"],
    "packageIdentifier": os.environ["PACKAGE_ID"],
    "installLocation": "/Library/Input Methods/KnowType.app",
    "architectures": archs,
    "sha256": os.environ["PKG_SHA256"],
    "artifacts": {
        "pkg": os.environ["PKG_NAME"],
        "checksum": os.environ["CHECKSUM_NAME"],
    },
    "bundles": [
        {
            "path": "KnowType.app",
            "bundleIdentifier": os.environ["APP_BUNDLE_ID"],
            "shortVersion": os.environ["APP_SHORT_VERSION"],
            "buildVersion": os.environ["APP_BUILD_VERSION"],
            "architectures": archs,
        }
    ],
    "distribution": os.environ["DISTRIBUTION"],
}
with open(os.environ["MANIFEST_PATH"], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

echo "$pkg_path"
echo "$checksum_path"
echo "$manifest_path"
