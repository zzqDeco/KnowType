#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-release}"
VERSION=""
BUILD_VERSION="${GITHUB_RUN_NUMBER:-1}"
FROM_BUNDLE=""
UNIVERSAL="${KNOWTYPE_UNIVERSAL:-0}"
DIST_DIR="$ROOT_DIR/dist"
RELEASE_DIR="$DIST_DIR/release"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

usage() {
  cat <<'EOF'
Usage: scripts/package-release.sh --version X.Y.Z [options]

Packages KnowType.app into a zip archive (KnowType-v<VERSION>-macos-app.zip)
with a SHA-256 checksum and release-manifest-zip.json. Respects an already
signed/stapled bundle via --from-bundle, or builds one via
scripts/build-inputmethod-bundle.sh without forcing ad-hoc signing.

Options:
  --version X.Y.Z                Required release version, without the leading v.
  --build N                      CFBundleVersion for the packaged bundle. Defaults
                                 to GITHUB_RUN_NUMBER or 1.
  --configuration debug|release  SwiftPM build configuration when building from
                                 source. Defaults to CONFIGURATION or release.
  --from-bundle PATH             Package an existing KnowType.app without rebuilding.
  --universal                    Build a Universal 2 bundle when building from source.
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
    --universal)
      UNIVERSAL=1
      shift
      ;;
    --output-dir)
      if (($# < 2)); then
        echo "error: --output-dir requires a path" >&2
        exit 2
      fi
      RELEASE_DIR="$2"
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
command -v ditto >/dev/null 2>&1 || die "ditto is unavailable"
command -v shasum >/dev/null 2>&1 || die "shasum is unavailable"
command -v codesign >/dev/null 2>&1 || die "codesign is unavailable"
command -v lipo >/dev/null 2>&1 || die "lipo is unavailable"

artifact_stem="KnowType-v${VERSION}-macos-app"
staging_dir="$RELEASE_DIR/.${artifact_stem}-staging.$$"
archive_path="$RELEASE_DIR/${artifact_stem}.zip"
checksum_path="$RELEASE_DIR/${artifact_stem}.zip.sha256"
manifest_path="$RELEASE_DIR/release-manifest-zip.json"

cleanup_release_staging() {
  local exit_code=$?
  set +e
  [[ -n "${staging_dir:-}" && -d "$staging_dir" ]] && rm -rf "$staging_dir"
  exit "$exit_code"
}
trap cleanup_release_staging EXIT

mkdir -p "$RELEASE_DIR"
rm -rf "$staging_dir" "$archive_path" "$checksum_path" "$manifest_path"

if [[ -n "$FROM_BUNDLE" ]]; then
  [[ -d "$FROM_BUNDLE" ]] || die "--from-bundle path was not found: $FROM_BUNDLE"
  bundle_path="$FROM_BUNDLE"
else
  build_args=(
    --configuration "$CONFIGURATION"
    --version "$VERSION"
    --build "$BUILD_VERSION"
  )
  if [[ "$UNIVERSAL" == "1" ]]; then
    build_args+=(--universal)
  fi
  bundle_path="$(
    "$ROOT_DIR/scripts/build-inputmethod-bundle.sh" "${build_args[@]}" |
      tail -n 1
  )"
fi

[[ -d "$bundle_path" ]] || die "missing input method bundle: $bundle_path"
codesign --verify --deep --strict "$bundle_path" >&2

codesign_details="$(codesign -dvvv "$bundle_path" 2>&1 || true)"
if grep -q '^Authority=Developer ID Application:' <<<"$codesign_details"; then
  if command -v xcrun >/dev/null 2>&1 && xcrun stapler validate "$bundle_path" >/dev/null 2>&1; then
    distribution="developer-id-signed-notarized-app-zip"
  else
    distribution="developer-id-signed-app-zip"
  fi
elif grep -q '^Signature=adhoc$' <<<"$codesign_details"; then
  distribution="local-ad-hoc-signed-app-zip"
else
  distribution="local-signed-app-zip"
fi

package_root="$staging_dir/$artifact_stem"
mkdir -p "$package_root"
ditto "$bundle_path" "$package_root/KnowType.app"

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
archive_name="$(basename "$archive_path")"
checksum_name="$(basename "$checksum_path")"
input_plist="$package_root/KnowType.app/Contents/Info.plist"
bundle_archs="$(lipo -archs "$package_root/KnowType.app/Contents/MacOS/KnowTypeInputMethodApp")"
app_bundle_id="$(plist_read ":CFBundleIdentifier" "$input_plist")"
app_short_version="$(plist_read ":CFBundleShortVersionString" "$input_plist")"
app_build_version="$(plist_read ":CFBundleVersion" "$input_plist")"

write_zip_manifest() {
  local target_manifest="$1"
  local archive_sha256="${2:-}"
  MANIFEST_PATH="$target_manifest" \
  RELEASE_TAG="$release_tag" \
  RELEASE_COMMIT="$release_commit" \
  SWIFT_VERSION="$swift_version" \
  VERSION="$VERSION" \
  BUILD_VERSION="$BUILD_VERSION" \
  ARCHIVE_NAME="$archive_name" \
  CHECKSUM_NAME="$checksum_name" \
  ARCHIVE_SHA256="$archive_sha256" \
  DISTRIBUTION="$distribution" \
  BUNDLE_ARCHS="$bundle_archs" \
  APP_BUNDLE_ID="$app_bundle_id" \
  APP_SHORT_VERSION="$app_short_version" \
  APP_BUILD_VERSION="$app_build_version" \
    "$PYTHON3" - <<'PY'
import json
import os

archs = [a for a in os.environ["BUNDLE_ARCHS"].split() if a]
payload = {
    "schemaVersion": 1,
    "tag": os.environ["RELEASE_TAG"],
    "releaseCommit": os.environ["RELEASE_COMMIT"],
    "sourceKind": "release-zip",
    "swiftVersion": os.environ["SWIFT_VERSION"],
    "version": os.environ["VERSION"],
    "build": os.environ["BUILD_VERSION"],
    "bundleIdentifier": os.environ["APP_BUNDLE_ID"],
    "architectures": archs,
    "artifacts": {
        "archive": os.environ["ARCHIVE_NAME"],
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
archive_sha256 = os.environ.get("ARCHIVE_SHA256", "")
if archive_sha256:
    payload["sha256"] = archive_sha256
with open(os.environ["MANIFEST_PATH"], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY
}

write_zip_manifest "$package_root/release-manifest.json" ""

ditto -c -k --sequesterRsrc --keepParent "$package_root" "$archive_path"
(cd "$RELEASE_DIR" && shasum -a 256 "$archive_name" >"$checksum_name")
archive_sha256="$(awk '{print $1; exit}' "$checksum_path")"
write_zip_manifest "$manifest_path" "$archive_sha256"

rm -rf "$staging_dir"
staging_dir=""

echo "$archive_path"
echo "$checksum_path"
echo "$manifest_path"
