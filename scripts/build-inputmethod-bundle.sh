#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-debug}"
BUNDLE_SHORT_VERSION="${KNOWTYPE_BUNDLE_SHORT_VERSION:-}"
BUNDLE_BUILD_VERSION="${KNOWTYPE_BUNDLE_BUILD_VERSION:-}"
UNIVERSAL="${KNOWTYPE_UNIVERSAL:-0}"
DISTRIBUTION=0
EXPLICIT_IDENTITY=""
DIST_DIR="$ROOT_DIR/dist"
BUNDLE_DIR="$DIST_DIR/KnowType.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
HELPERS_DIR="$CONTENTS_DIR/Helpers"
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

list_rpaths() {
  local binary="$1"
  otool -l "$binary" | awk '
    $1 == "cmd" && $2 == "LC_RPATH" { in_rpath = 1; next }
    in_rpath && $1 == "path" {
      line = $0
      sub(/^[[:space:]]*path[[:space:]]+/, "", line)
      sub(/[[:space:]]+\(offset [0-9]+\)[[:space:]]*$/, "", line)
      if (!(line in seen)) {
        seen[line] = 1
        print line
      }
      in_rpath = 0
    }
  '
}

strip_toolchain_rpaths() {
  local binary="$1"
  local rpath output
  while IFS= read -r rpath; do
    [[ -n "$rpath" ]] || continue
    case "$rpath" in
      /Applications/Xcode*|/var/run/*|/Library/Developer/*)
        if ! output="$(install_name_tool -delete_rpath "$rpath" "$binary" 2>&1)"; then
          echo "error: failed to delete toolchain LC_RPATH '$rpath' from $binary: $output" >&2
          exit 1
        fi
        ;;
    esac
  done < <(list_rpaths "$binary")

  while IFS= read -r rpath; do
    [[ -n "$rpath" ]] || continue
    case "$rpath" in
      /Applications/Xcode*|/var/run/*|/Library/Developer/*)
        echo "error: build-machine toolchain LC_RPATH still present in $binary: $rpath" >&2
        exit 1
        ;;
    esac
  done < <(list_rpaths "$binary")
}

verify_required_rpath() {
  local binary="$1"
  local required_rpath="$2"
  if [[ "$UNIVERSAL" == "1" ]]; then
    local arch
    for arch in arm64 x86_64; do
      if ! otool -arch "$arch" -l "$binary" | awk -v r="$required_rpath" '
        $1 == "cmd" && $2 == "LC_RPATH" { in_rpath = 1; next }
        in_rpath && $1 == "path" {
          line = $0
          sub(/^[[:space:]]*path[[:space:]]+/, "", line)
          sub(/[[:space:]]+\(offset [0-9]+\)[[:space:]]*$/, "", line)
          if (line == r) { found = 1 }
          in_rpath = 0
        }
        END { exit !found }
      '; then
        echo "error: required Rime rpath '$required_rpath' is missing from $binary ($arch)" >&2
        exit 1
      fi
    done
  else
    if ! list_rpaths "$binary" | awk -v r="$required_rpath" '$0 == r { found = 1 } END { exit !found }'; then
      echo "error: required Rime rpath '$required_rpath' is missing from $binary" >&2
      exit 1
    fi
  fi
}

usage() {
  cat <<'EOF'
Usage: scripts/build-inputmethod-bundle.sh [options]

Builds the KnowType input-method executable and embedded input-source helper,
packages them into dist/KnowType.app without installing it, strips build-machine
toolchain LC_RPATH entries, and signs inside-out with Hardened Runtime when
using a real signing identity.

Options:
  --configuration debug|release  SwiftPM build configuration. Defaults to CONFIGURATION or debug.
  --version X.Y.Z                Override CFBundleShortVersionString in the packaged bundle.
                                 Defaults to KNOWTYPE_BUNDLE_SHORT_VERSION when set.
  --build N                      Override CFBundleVersion in the packaged bundle.
                                 Defaults to KNOWTYPE_BUNDLE_BUILD_VERSION when set.
  --universal                    Build a Universal 2 (arm64 + x86_64) bundle.
                                 Also enabled when KNOWTYPE_UNIVERSAL=1.
  --distribution                 Prefer a Developer ID Application identity when
                                 CODESIGN_IDENTITY is unset.
  --identity NAME                Explicit codesign identity (overrides CODESIGN_IDENTITY).
  -h, --help                     Show this help.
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
    --universal)
      UNIVERSAL=1
      shift
      ;;
    --distribution)
      DISTRIBUTION=1
      shift
      ;;
    --identity)
      if (($# < 2)); then
        echo "error: --identity requires a value" >&2
        exit 2
      fi
      EXPLICIT_IDENTITY="$2"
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

case "$CONFIGURATION" in
  debug|release) ;;
  *)
    echo "error: --configuration must be debug or release" >&2
    exit 2
    ;;
esac

ARCH_ARGS=()
if [[ "$UNIVERSAL" == "1" ]]; then
  ARCH_ARGS=(--arch arm64 --arch x86_64)
fi

swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"} --product KnowTypeInputMethodApp >&2
swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"} --product knowtype-inputsource-tool >&2
BIN_DIR="$(swift build --package-path "$ROOT_DIR" --configuration "$CONFIGURATION" ${ARCH_ARGS[@]+"${ARCH_ARGS[@]}"} --show-bin-path 2>/dev/null)"

if [[ -z "$BIN_DIR" ]]; then
  echo "error: swift build --show-bin-path returned an empty path" >&2
  exit 1
fi
if [[ ! -x "$BIN_DIR/KnowTypeInputMethodApp" ]]; then
  echo "error: built KnowTypeInputMethodApp is missing: $BIN_DIR/KnowTypeInputMethodApp" >&2
  exit 1
fi
if [[ ! -x "$BIN_DIR/knowtype-inputsource-tool" ]]; then
  echo "error: built knowtype-inputsource-tool is missing: $BIN_DIR/knowtype-inputsource-tool" >&2
  exit 1
fi

rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$HELPERS_DIR" "$CONTENTS_DIR/Resources"
cp "$BIN_DIR/KnowTypeInputMethodApp" "$MACOS_DIR/KnowTypeInputMethodApp"
cp "$BIN_DIR/knowtype-inputsource-tool" "$HELPERS_DIR/knowtype-inputsource-tool"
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

chmod +x "$MACOS_DIR/KnowTypeInputMethodApp" "$HELPERS_DIR/knowtype-inputsource-tool"

if [[ "$UNIVERSAL" == "1" ]]; then
  for universal_bin in "$MACOS_DIR/KnowTypeInputMethodApp" "$HELPERS_DIR/knowtype-inputsource-tool" "$FRAMEWORKS_DIR/librime.1.dylib"; do
    bin_archs="$(lipo -archs "$universal_bin")"
    if ! grep -qw arm64 <<<"$bin_archs" || ! grep -qw x86_64 <<<"$bin_archs"; then
      echo "error: expected Universal 2 (arm64 + x86_64) binary, got '$bin_archs': $universal_bin" >&2
      exit 1
    fi
  done
fi

# Bundle hygiene before signing: remove Finder metadata, strip build-machine
# toolchain LC_RPATH entries, verify required Rime rpath, and clear xattrs.
find "$BUNDLE_DIR" -name '.DS_Store' -delete
strip_toolchain_rpaths "$MACOS_DIR/KnowTypeInputMethodApp"
strip_toolchain_rpaths "$HELPERS_DIR/knowtype-inputsource-tool"
verify_required_rpath "$MACOS_DIR/KnowTypeInputMethodApp" "@loader_path/../Frameworks"
xattr -cr "$BUNDLE_DIR"

SIGN_IDENTITY="${EXPLICIT_IDENTITY:-${CODESIGN_IDENTITY:-}}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  if (( DISTRIBUTION == 1 )); then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F '"' '/Developer ID Application/ { print $2; exit }' || true)"
  else
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F '"' '/Apple Development/ { print $2; exit }' || true)"
  fi
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

sign_binary() {
  local target="$1"
  if [[ "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$target" >/dev/null
  else
    codesign --force --timestamp=none --sign - "$target" >/dev/null
  fi
}

# Strictly sign inside-out without --deep.
if [[ -d "$FRAMEWORKS_DIR/rime-plugins" ]]; then
  while IFS= read -r plugin_dylib; do
    [[ -n "$plugin_dylib" ]] || continue
    sign_binary "$plugin_dylib"
  done < <(find "$FRAMEWORKS_DIR/rime-plugins" -maxdepth 1 -type f -name '*.dylib' | sort)
fi
sign_binary "$FRAMEWORKS_DIR/librime.1.dylib"
sign_binary "$HELPERS_DIR/knowtype-inputsource-tool"
sign_binary "$BUNDLE_DIR"

codesign --verify --deep --strict --verbose=2 "$BUNDLE_DIR" >&2

echo "$BUNDLE_DIR"
