#!/usr/bin/env bash
set -euo pipefail

DEFAULT_BUNDLE_PATH="$HOME/Library/Input Methods/KnowType.app"
BUNDLE_PATH="${KNOWTYPE_BUNDLE_PATH:-$DEFAULT_BUNDLE_PATH}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/scripts/lib/inputsource-ids.sh"
source "$ROOT_DIR/scripts/lib/inputsource-tool.sh"
source "$ROOT_DIR/scripts/lib/inputmethod-installation.sh"

usage() {
  cat <<'EOF'
Usage: scripts/repair-inputmethod-selection.sh [--path /path/to/KnowType.app]

Repairs local Text Input Source selection state for development installs.

The script keeps the installed KnowType bundle in ~/Library/Input Methods,
unregisters stale LaunchServices records for older KnowType build paths,
disables legacy TIS modes when they are still visible, repairs stale KnowType
rows in local input-source preferences, refreshes the Text Input menu agents,
requests KnowType selection through the input-source helper, and prints a fresh
diagnostic summary. It does not directly approve or add KnowType to the protected
third-party input-source list; if KnowType is missing from System Settings, add
it there.

The default install path avoids launching the input method host and uses the
dedicated TIS helper. This script is the explicit local development fallback for
  poisoned .Hans/.Mode caches or stale selected input-source rows; it may require
Full Disk Access for the terminal/Codex process that runs it.

Options:
  --path      Installed KnowType.app path. Defaults to ~/Library/Input Methods/KnowType.app.
  -h, --help  Show this help.
EOF
}

while (($# > 0)); do
  case "$1" in
    --path)
      if (($# < 2)); then
        echo "error: --path requires a value" >&2
        exit 2
      fi
      BUNDLE_PATH="$2"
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

if [[ ! -d "$BUNDLE_PATH" ]]; then
  echo "error: bundle is missing: $BUNDLE_PATH" >&2
  echo "Run ./scripts/install-inputmethod.sh first." >&2
  exit 1
fi

BUNDLE_EXECUTABLE="$BUNDLE_PATH/Contents/MacOS/KnowTypeInputMethodApp"
if [[ ! -x "$BUNDLE_EXECUTABLE" ]]; then
  echo "error: installed KnowType executable is missing: $BUNDLE_EXECUTABLE" >&2
  exit 1
fi

canonical_installed_bundle_path="$(knowtype_canonical_bundle_path "$BUNDLE_PATH")"
backup_dir="$(knowtype_app_support_dir)"
timestamp="$(date +%Y%m%d%H%M%S)"
mkdir -p "$backup_dir"

for plist in "$HOME/Library/Preferences/com.apple.HIToolbox.plist" "$HOME/Library/Preferences/com.apple.inputsources.plist"; do
  if [[ -f "$plist" ]]; then
    prefix="$(basename "$plist" .plist)-before-selection-repair"
    cp "$plist" "$backup_dir/${prefix}-$timestamp.plist"
    backup_index=0
    while IFS= read -r old_backup; do
      [[ -n "$old_backup" ]] || continue
      backup_index=$((backup_index + 1))
      if (( backup_index > 5 )); then
        rm -f -- "$old_backup"
      fi
    done < <(find "$backup_dir" -maxdepth 1 -type f -name "${prefix}-*.plist" -print 2>/dev/null | LC_ALL=C sort -r)
  fi
done

knowtype_archive_legacy_unpacked_backups 0
knowtype_cleanup_local_duplicate_bundles_except "$canonical_installed_bundle_path" 0
knowtype_unregister_launchservices_records_except "$canonical_installed_bundle_path" 0
knowtype_register_launchservices_path "$BUNDLE_PATH" 0

INPUTSOURCE_TOOL="$(knowtype_inputsource_tool "$ROOT_DIR" "$ROOT_DIR/scripts" "$BUNDLE_PATH")"
"$INPUTSOURCE_TOOL" purge-legacy \
  --path "$BUNDLE_PATH" \
  --parent-id "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" \
  --mode-id "$KNOWTYPE_ACTIVE_INPUT_MODE_ID"
bootstrap_args=(
  bootstrap
  --path "$BUNDLE_PATH"
  --parent-id "$KNOWTYPE_PARENT_INPUT_SOURCE_ID"
  --mode-id "$KNOWTYPE_ACTIVE_INPUT_MODE_ID"
)
for legacy_mode_id in ${KNOWTYPE_LEGACY_INPUT_MODE_IDS[@]+"${KNOWTYPE_LEGACY_INPUT_MODE_IDS[@]}"}; do
  bootstrap_args+=(--legacy-mode-id "$legacy_mode_id")
done
if ! "$INPUTSOURCE_TOOL" "${bootstrap_args[@]}"; then
  echo "warning: input-source helper bootstrap failed; continuing with preference repair and diagnostics" >&2
fi
"$INPUTSOURCE_TOOL" repair-preferences \
  --bundle-id "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" \
  --mode-id "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" \
  --include-history \
  --add-active

killall cfprefsd 2>/dev/null || true
killall TextInputMenuAgent 2>/dev/null || true
killall TextInputSwitcher 2>/dev/null || true
sleep 1

set +e
selection_output="$("$INPUTSOURCE_TOOL" select \
  --parent-id "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" \
  --mode-id "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" \
  --require-selected 2>&1)"
bootstrap_select_status=$?
set -e
printf '%s\n' "$selection_output"
selected_current_id="$(awk -F= '/^select.current=/ { value=$2 } END { print value }' <<<"$selection_output")"
verified_selected=0
if (( bootstrap_select_status == 0 )) && [[ "$selected_current_id" == "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" ]]; then
  verified_selected=1
fi
if (( bootstrap_select_status != 0 )); then
  echo "warning: input-source helper selection returned $bootstrap_select_status; continuing with enabled/history repair, menu refresh, and diagnostics" >&2
elif (( verified_selected == 0 )); then
  echo "warning: input-source helper selection returned success but current source is ${selected_current_id:-<unknown>}; selected preferences will not be rewritten" >&2
fi

repair_args=(
  repair-preferences
  --bundle-id "$KNOWTYPE_PARENT_INPUT_SOURCE_ID"
  --mode-id "$KNOWTYPE_ACTIVE_INPUT_MODE_ID"
  --include-history
  --add-active
)
if (( verified_selected == 1 )); then
  repair_args+=(--include-selected)
fi
"$INPUTSOURCE_TOOL" "${repair_args[@]}"

killall cfprefsd 2>/dev/null || true
killall TextInputMenuAgent 2>/dev/null || true
killall TextInputSwitcher 2>/dev/null || true
sleep 0.75

echo
echo "Selection repair finished for: $BUNDLE_PATH"
echo "Input source activation used the standalone helper: register, enable, and select through TIS."
echo "macOS may still prelaunch the input method host; KnowType keeps Rime/user data lazy until real input."
echo "Local repair restored the visible KnowType input mode."
if (( verified_selected == 1 )); then
  echo "History and selected preferences are repaired to point at KnowType's visible .Hans input mode."
else
  echo "History preferences were repaired to keep KnowType available; selected preferences were not rewritten because helper selection was not verified."
fi
echo "If KnowType is still missing from the input menu, remove and add it once in System Settings > Keyboard > Text Input > Input Sources."
echo "If the menu still shows an old state, log out/in to clear macOS TIS cache."
echo
"$ROOT_DIR/scripts/diagnose-inputmethod.sh" --strict --path "$BUNDLE_PATH"
