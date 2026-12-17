#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-debug}"
BUNDLE_SHORT_VERSION="${KNOWTYPE_BUNDLE_SHORT_VERSION:-}"
BUNDLE_BUILD_VERSION="${KNOWTYPE_BUNDLE_BUILD_VERSION:-}"
DIST_DIR="$ROOT_DIR/dist"
BUNDLE_DIR="$DIST_DIR/KnowType.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
RIME_VENDOR_DIR="${KNOWTYPE_RIME_VENDOR_DIR:-$ROOT_DIR/Vendor/Rime}"

copy_swiftpm_resource_bundle() {
  local bundle_name="$1"
  local source_path="$BIN_DIR/$bundle_name"
  local destination_path="$CONTENTS_DIR/Resources/$bundle_name"

  if [[ ! -d "$source_path" ]]; then
    echo "error: required SwiftPM resource bundle is missing: $source_path" >&2
    exit 1
  fi

  rm -rf "$destination_path"
  cp -R "$source_path" "$CONTENTS_DIR/Resources/"
}

usage() {
  cat <<'EOF'
Usage: scripts/build-inputmethod-bundle.sh [--configuration debug|release] [--version X.Y.Z] [--build N]

Builds the KnowType input-method executable and packages it into
dist/KnowType.app without installing it.

Options:
  --configuration  SwiftPM build configuration. Defaults to CONFIGURATION or debug.
  --version        Override CFBundleShortVersionString in the packaged bundle.
                   Defaults to KNOWTYPE_BUNDLE_SHORT_VERSION when set.
  --build          Override CFBundleVersion in the packaged bundle.
                   Defaults to KNOWTYPE_BUNDLE_BUILD_VERSION when set.
  -h, --help       Show this help.
EOF
}

while (($# > 0)); do
  case "$1" in
    --configuration)
      if (($# < 2)); then
        echo "error: --configuration requires a value" >&2
        exit 2
      fi
      CONFIGURATION="$2"
      shift 2
      ;;
    --version)
      if (($# < 2)); then
        echo "error: --version requires a value" >&2
        exit 2
      fi
      BUNDLE_SHORT_VERSION="$2"
      shift 2
      ;;
    --build)
      if (($# < 2)); then
        echo "error: --build requires a value" >&2
        exit 2
      fi
      BUNDLE_BUILD_VERSION="$2"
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

swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" --product KnowTypeInputMethodApp >&2
BIN_DIR="$(swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" --show-bin-path 2>/dev/null)"

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$CONTENTS_DIR/Resources"
cp "$BIN_DIR/KnowTypeInputMethodApp" "$MACOS_DIR/KnowTypeInputMethodApp"
cp "$ROOT_DIR/Resources/InputMethod/Info.plist" "$CONTENTS_DIR/Info.plist"
if [[ -n "$BUNDLE_SHORT_VERSION" || -n "$BUNDLE_BUILD_VERSION" ]]; then
  [[ -x "$PLIST_BUDDY" ]] || {
    echo "error: PlistBuddy is unavailable at $PLIST_BUDDY" >&2
    exit 1
  }
fi
if [[ -n "$BUNDLE_SHORT_VERSION" ]]; then
  "$PLIST_BUDDY" -c "Set :CFBundleShortVersionString $BUNDLE_SHORT_VERSION" "$CONTENTS_DIR/Info.plist"
fi
if [[ -n "$BUNDLE_BUILD_VERSION" ]]; then
  "$PLIST_BUDDY" -c "Set :CFBundleVersion $BUNDLE_BUILD_VERSION" "$CONTENTS_DIR/Info.plist"
fi
for resource_path in "$ROOT_DIR"/Resources/InputMethod/*; do
  [[ -e "$resource_path" ]] || continue
  [[ "$(basename "$resource_path")" == "Info.plist" ]] && continue
  if [[ -d "$resource_path" ]]; then
    cp -R "$resource_path" "$CONTENTS_DIR/Resources/"
  else
    cp "$resource_path" "$CONTENTS_DIR/Resources/"
  fi
done
copy_swiftpm_resource_bundle "KnowType_KnowTypeSettingsUI.bundle"
if [[ -d "$RIME_VENDOR_DIR/dist/lib" ]]; then
  mkdir -p "$FRAMEWORKS_DIR"
  if [[ -f "$RIME_VENDOR_DIR/dist/lib/librime.1.16.1.dylib" ]]; then
    cp -L "$RIME_VENDOR_DIR/dist/lib/librime.1.16.1.dylib" "$FRAMEWORKS_DIR/librime.1.dylib"
  elif [[ -f "$RIME_VENDOR_DIR/dist/lib/librime.1.dylib" ]]; then
    cp -L "$RIME_VENDOR_DIR/dist/lib/librime.1.dylib" "$FRAMEWORKS_DIR/librime.1.dylib"
  fi
  if [[ -d "$RIME_VENDOR_DIR/dist/lib/rime-plugins" ]]; then
    cp -R "$RIME_VENDOR_DIR/dist/lib/rime-plugins" "$FRAMEWORKS_DIR/"
  fi
fi
if [[ -d "$RIME_VENDOR_DIR/share" ]]; then
  rm -rf "$CONTENTS_DIR/Resources/rime-data"
  cp -R "$RIME_VENDOR_DIR/share" "$CONTENTS_DIR/Resources/rime-data"
fi
if [[ ! -f "$FRAMEWORKS_DIR/librime.1.dylib" ]]; then
  echo "error: required librime.1.dylib is missing under $RIME_VENDOR_DIR/dist/lib" >&2
  echo "Run ./scripts/prepare-rime-artifacts.sh first." >&2
  exit 1
fi
if [[ ! -d "$CONTENTS_DIR/Resources/rime-data" ]]; then
  echo "error: required Rime shared data directory is missing under $RIME_VENDOR_DIR/share" >&2
  echo "Run ./scripts/prepare-rime-artifacts.sh first." >&2
  exit 1
fi
chmod +x "$MACOS_DIR/KnowTypeInputMethodApp"
if [[ -d "$FRAMEWORKS_DIR" ]]; then
  required_rpath="@loader_path/../Frameworks"
  if ! otool -l "$MACOS_DIR/KnowTypeInputMethodApp" | awk -v r="$required_rpath" 'index($0, r) { found = 1 } END { exit !found }'; then
    echo "Required Rime rpath is missing from KnowTypeInputMethodApp: $required_rpath" >&2
    echo "Link the executable with the required rpath instead of patching it during packaging." >&2
    exit 1
  fi
fi

SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F '"' '/Apple Development/ { print $2; exit }' || true)"
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
codesign --force --deep --sign "$SIGN_IDENTITY" "$BUNDLE_DIR" >/dev/null

echo "$BUNDLE_DIR"
