#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-release}"
VERSION=""
BUILD_VERSION="${GITHUB_RUN_NUMBER:-1}"
DIST_DIR="$ROOT_DIR/dist"
RELEASE_DIR="$DIST_DIR/release"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

usage() {
  cat <<'EOF'
Usage: scripts/package-dmg.sh --version X.Y.Z [--build N] [--configuration release]

Builds a non-Developer-ID-signed, non-notarized Developer Preview DMG for
GitHub Releases. The DMG contains a KnowType.app payload plus command-file
install/uninstall entry points. It is intended for users who can manually allow
the preview build in macOS Gatekeeper.

Options:
  --version        Required release version, without the leading v.
  --build          CFBundleVersion for the packaged bundles. Defaults to
                   GITHUB_RUN_NUMBER or 1.
  --configuration  SwiftPM build configuration. Defaults to CONFIGURATION or release.
  -h, --help       Show this help.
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
[[ "$BUILD_VERSION" =~ ^[0-9]+$ ]] || die "--build must be a positive integer"
[[ "$CONFIGURATION" == "debug" || "$CONFIGURATION" == "release" ]] ||
  die "--configuration must be debug or release"
[[ -x "$PLIST_BUDDY" ]] || die "PlistBuddy is unavailable at $PLIST_BUDDY"
[[ -n "$PYTHON3" && -x "$PYTHON3" ]] && "$PYTHON3" -c '' 2>/dev/null || die "python3 is unavailable"
command -v hdiutil >/dev/null 2>&1 || die "hdiutil is unavailable"
command -v shasum >/dev/null 2>&1 || die "shasum is unavailable"
command -v codesign >/dev/null 2>&1 || die "codesign is unavailable"

mkdir -p "$RELEASE_DIR"

bundle_path="$(
  CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}" "$ROOT_DIR/scripts/build-inputmethod-bundle.sh" \
    --configuration "$CONFIGURATION" \
    --version "$VERSION" \
    --build "$BUILD_VERSION" |
    tail -n 1
)"

swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" --product knowtype-inputsource-tool >&2
swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" --product knowtype-diagnostics-tool >&2
bin_dir="$(swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" --show-bin-path 2>/dev/null)"
inputsource_tool_path="$bin_dir/knowtype-inputsource-tool"
diagnostics_tool_path="$bin_dir/knowtype-diagnostics-tool"
[[ -x "$inputsource_tool_path" ]] || die "missing input-source helper: $inputsource_tool_path"
[[ -x "$diagnostics_tool_path" ]] || die "missing diagnostics helper: $diagnostics_tool_path"
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$inputsource_tool_path" >/dev/null
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$diagnostics_tool_path" >/dev/null

[[ -d "$bundle_path" ]] || die "missing built input method bundle: $bundle_path"
codesign --verify --deep --strict "$bundle_path"
codesign --verify --strict "$inputsource_tool_path"
codesign --verify --strict "$diagnostics_tool_path"

artifact_stem="KnowType-v${VERSION}-macos-dev-preview"
staging_dir="$RELEASE_DIR/${artifact_stem}-dmg-root"
dmg_path="$RELEASE_DIR/${artifact_stem}.dmg"
checksum_path="$RELEASE_DIR/${artifact_stem}.dmg.sha256"
manifest_path="$RELEASE_DIR/release-manifest-dmg.json"

cleanup_dmg_staging() {
  local exit_code=$?
  set +e
  [[ -n "${staging_dir:-}" && -d "$staging_dir" ]] && rm -rf "$staging_dir"
  exit "$exit_code"
}
trap cleanup_dmg_staging EXIT

rm -rf "$staging_dir" "$dmg_path" "$checksum_path" "$manifest_path"
mkdir -p "$staging_dir/Payload" "$staging_dir/Resources" "$staging_dir/Scripts/lib" "$staging_dir/Scripts/bin"
cp -R "$bundle_path" "$staging_dir/Payload/"
cp "$ROOT_DIR/scripts/install-inputmethod.sh" "$staging_dir/Scripts/"
cp "$ROOT_DIR/scripts/uninstall-inputmethod.sh" "$staging_dir/Scripts/"
cp "$ROOT_DIR/scripts/diagnose-inputmethod.sh" "$staging_dir/Scripts/"
cp "$ROOT_DIR/scripts/lib/inputsource-ids.sh" "$staging_dir/Scripts/lib/"
cp "$ROOT_DIR/scripts/lib/inputsource-tool.sh" "$staging_dir/Scripts/lib/"
cp "$ROOT_DIR/scripts/lib/diagnostics-tool.sh" "$staging_dir/Scripts/lib/"
cp "$ROOT_DIR/scripts/lib/inputmethod-installation.sh" "$staging_dir/Scripts/lib/"
cp "$inputsource_tool_path" "$staging_dir/Scripts/bin/"
cp "$diagnostics_tool_path" "$staging_dir/Scripts/bin/"

release_commit="$(git -C "$ROOT_DIR" rev-parse HEAD)"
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
dmg_name="$(basename "$dmg_path")"
checksum_name="$(basename "$checksum_path")"
input_plist="$staging_dir/Payload/KnowType.app/Contents/Info.plist"

sign_identity="${CODESIGN_IDENTITY:--}"
if [[ "$sign_identity" == "-" ]]; then
  distribution="developer-preview-dmg-ad-hoc-signed-not-notarized"
else
  distribution="developer-preview-dmg-signed-not-notarized"
fi

MANIFEST_PATH="$manifest_path" \
RELEASE_TAG="$release_tag" \
RELEASE_COMMIT="$release_commit" \
SWIFT_VERSION="$swift_version" \
DMG_NAME="$dmg_name" \
CHECKSUM_NAME="$checksum_name" \
DISTRIBUTION="$distribution" \
APP_BUNDLE_ID="$(plist_read ":CFBundleIdentifier" "$input_plist")" \
APP_SHORT_VERSION="$(plist_read ":CFBundleShortVersionString" "$input_plist")" \
APP_BUILD_VERSION="$(plist_read ":CFBundleVersion" "$input_plist")" \
  "$PYTHON3" - <<'PY'
import json
import os

payload = {
    "schemaVersion": 1,
    "tag": os.environ["RELEASE_TAG"],
    "releaseCommit": os.environ["RELEASE_COMMIT"],
    "sourceKind": "developer-preview-dmg",
    "swiftVersion": os.environ["SWIFT_VERSION"],
    "artifacts": {
        "dmg": os.environ["DMG_NAME"],
        "checksum": os.environ["CHECKSUM_NAME"],
    },
    "bundles": [
        {
            "path": "KnowType.app",
            "bundleIdentifier": os.environ["APP_BUNDLE_ID"],
            "shortVersion": os.environ["APP_SHORT_VERSION"],
            "buildVersion": os.environ["APP_BUILD_VERSION"],
        }
    ],
    "distribution": os.environ["DISTRIBUTION"],
}
with open(os.environ["MANIFEST_PATH"], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY
cp "$manifest_path" "$staging_dir/Resources/release-manifest.json"

cat >"$staging_dir/README_FIRST.txt" <<EOF
KnowType Developer Preview

This DMG is not Developer ID signed or notarized. macOS may block the command
files or the installed input method until you explicitly allow them in Privacy
& Security or open them with Control-click > Open.

Install:
1. Open this DMG.
2. Double-click "Install KnowType.command".
3. If macOS blocks it, Control-click the command and choose Open, or open
   System Settings > Privacy & Security and choose Open Anyway.
4. The install command registers/enables KnowType but does not launch the input
   method host or run a typing probe. After install, enable or select KnowType in
   System Settings > Keyboard > Input Sources if macOS asks for approval, then
   test in your target app.

Uninstall:
Double-click "Uninstall KnowType.command". User data, provider profiles, Rime
userdb, AI context files, and Keychain secrets are preserved.
EOF

cat >"$staging_dir/Install KnowType.command" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export KNOWTYPE_INPUTSOURCE_TOOL="$HERE/Scripts/bin/knowtype-inputsource-tool"
set +e
"$HERE/Scripts/install-inputmethod.sh" --from-dmg-payload "$HERE" "$@"
rc=$?
set -e
echo
if (( rc == 0 )); then
  echo "KnowType install command finished."
else
  echo "KnowType install command failed (exit $rc)." >&2
fi
if [[ -t 0 ]]; then
  read -r -p "Press Return to close this window. " _
fi
exit "$rc"
EOF

cat >"$staging_dir/Uninstall KnowType.command" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export KNOWTYPE_INPUTSOURCE_TOOL="$HERE/Scripts/bin/knowtype-inputsource-tool"
set +e
"$HERE/Scripts/uninstall-inputmethod.sh" "$@"
rc=$?
set -e
echo
if (( rc == 0 )); then
  echo "KnowType uninstall command finished."
else
  echo "KnowType uninstall command failed (exit $rc)." >&2
fi
if [[ -t 0 ]]; then
  read -r -p "Press Return to close this window. " _
fi
exit "$rc"
EOF

chmod +x \
  "$staging_dir/Install KnowType.command" \
  "$staging_dir/Uninstall KnowType.command" \
  "$staging_dir/Scripts/install-inputmethod.sh" \
  "$staging_dir/Scripts/uninstall-inputmethod.sh" \
  "$staging_dir/Scripts/diagnose-inputmethod.sh" \
  "$staging_dir/Scripts/bin/knowtype-inputsource-tool" \
  "$staging_dir/Scripts/bin/knowtype-diagnostics-tool"

hdiutil create \
  -volname "KnowType v${VERSION} Developer Preview" \
  -srcfolder "$staging_dir" \
  -ov \
  -format UDZO \
  "$dmg_path" >/dev/null
hdiutil verify "$dmg_path" >/dev/null

(cd "$RELEASE_DIR" && shasum -a 256 "$(basename "$dmg_path")" >"$(basename "$checksum_path")")
rm -rf "$staging_dir"
staging_dir=""

echo "$dmg_path"
echo "$checksum_path"
echo "$manifest_path"
