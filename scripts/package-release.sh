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
Usage: scripts/package-release.sh --version X.Y.Z [--build N] [--configuration release]

Builds the local MVP release zip for GitHub Releases. The package contains
KnowType.app. It is ad-hoc signed and not notarized.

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
command -v ditto >/dev/null 2>&1 || die "ditto is unavailable"
command -v shasum >/dev/null 2>&1 || die "shasum is unavailable"
command -v codesign >/dev/null 2>&1 || die "codesign is unavailable"

artifact_stem="KnowType-v${VERSION}-macos-local-mvp"
staging_dir="$RELEASE_DIR/$artifact_stem"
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

bundle_path="$(
  CODESIGN_IDENTITY=- "$ROOT_DIR/scripts/build-inputmethod-bundle.sh" \
    --configuration "$CONFIGURATION" \
    --version "$VERSION" \
    --build "$BUILD_VERSION" |
    tail -n 1
)"

[[ -d "$bundle_path" ]] || die "missing built input method bundle: $bundle_path"
codesign --verify --deep --strict "$bundle_path"

mkdir -p "$staging_dir"
cp -R "$bundle_path" "$staging_dir/"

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
archive_name="$(basename "$archive_path")"
checksum_name="$(basename "$checksum_path")"
input_plist="$staging_dir/KnowType.app/Contents/Info.plist"

MANIFEST_PATH="$manifest_path" \
RELEASE_TAG="$release_tag" \
RELEASE_COMMIT="$release_commit" \
SWIFT_VERSION="$swift_version" \
ARCHIVE_NAME="$archive_name" \
CHECKSUM_NAME="$checksum_name" \
APP_BUNDLE_ID="$(plist_read ":CFBundleIdentifier" "$input_plist")" \
APP_SHORT_VERSION="$(plist_read ":CFBundleShortVersionString" "$input_plist")" \
APP_BUILD_VERSION="$(plist_read ":CFBundleVersion" "$input_plist")" \
  "$PYTHON3" - <<'PY'
import json
import os

payload = {
    "tag": os.environ["RELEASE_TAG"],
    "releaseCommit": os.environ["RELEASE_COMMIT"],
    "swiftVersion": os.environ["SWIFT_VERSION"],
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
        }
    ],
    "distribution": "local-mvp-ad-hoc-signed-not-notarized",
}
with open(os.environ["MANIFEST_PATH"], "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2)
    handle.write("\n")
PY

cp "$manifest_path" "$staging_dir/release-manifest.json"

ditto -c -k --sequesterRsrc --keepParent "$staging_dir" "$archive_path"
(cd "$RELEASE_DIR" && shasum -a 256 "$(basename "$archive_path")" >"$checksum_path")
rm -rf "$staging_dir"
staging_dir=""

echo "$archive_path"
echo "$checksum_path"
echo "$manifest_path"
