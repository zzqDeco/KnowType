#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SCRIPTS_DIR="$SCRIPT_DIR"
source "$SCRIPTS_DIR/lib/inputsource-tool.sh"
source "$SCRIPTS_DIR/lib/inputmethod-installation.sh"
DRY_RUN=0
BACKUP_ENABLED=1
PURGE_BACKUPS=0
INPUTSOURCE_TOOL=""
PKG_ID="com.knowtype.inputmethod.KnowType.pkg"
SYSTEM_INPUTMETHOD_DIR="${KNOWTYPE_SYSTEM_INPUTMETHOD_DIR:-/Library/Input Methods}"
SYSTEM_TARGET_PATH="$SYSTEM_INPUTMETHOD_DIR/KnowType.app"

usage() {
  cat <<'EOF'
Usage: scripts/uninstall-inputmethod.sh [--dry-run] [--no-backup] [--purge-backups]

Removes KnowType input method bundles from both /Library/Input Methods (including
forgetting the installer receipt com.knowtype.inputmethod.KnowType.pkg) and
~/Library/Input Methods, and safely cleans up any leftover retired
KnowType.prefPane if present. User data (Rime userdb, provider profiles,
Keychain secrets, ENV.md, CORRECTION.md, and AI learning history) is preserved.

Before removing bundles, uninstall sends SIGTERM to KnowTypeInputMethodApp and,
if the process does not exit after waiting briefly, escalates to SIGKILL
(unlike install/rollback, which require --force-stop-host).

Options:
  --dry-run        Print removal actions without changing files or preferences.
  --no-backup      Remove install artifacts without creating an app backup.
  --purge-backups  Delete existing KnowType install backups. User data is still preserved.
  -h, --help       Show this help.
EOF
}

while (($# > 0)); do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --no-backup)
      BACKUP_ENABLED=0
      shift
      ;;
    --purge-backups)
      PURGE_BACKUPS=1
      shift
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

PREFPANE_TARGET_PATH="$(knowtype_preferencepane_target_path)"
TARGET_PATH="$(knowtype_inputmethod_target_path)"
BACKUP_ROOT="$(knowtype_backup_root_dir)"
INSTALL_STATE_PATH="$(knowtype_install_state_path)"

system_bundle_is_knowtype=0
if [[ -d "$SYSTEM_TARGET_PATH" && ! -L "$SYSTEM_TARGET_PATH" && ! -L "$SYSTEM_INPUTMETHOD_DIR" ]] &&
   knowtype_bundle_matches_inputmethod_identity "$SYSTEM_TARGET_PATH"; then
  system_bundle_is_knowtype=1
fi

has_pkg_receipt=0
if [[ "$SYSTEM_INPUTMETHOD_DIR" == "/Library/Input Methods" ]] &&
   command -v pkgutil >/dev/null 2>&1 &&
   pkgutil --pkg-info "$PKG_ID" >/dev/null 2>&1; then
  has_pkg_receipt=1
fi

if (( BACKUP_ENABLED == 1 && PURGE_BACKUPS == 0 )); then
  if [[ -d "$TARGET_PATH" && ! -L "$TARGET_PATH" ]]; then
    knowtype_create_install_backup "$TARGET_PATH" "$DRY_RUN" "$KNOWTYPE_DEFAULT_BACKUP_RETENTION"
  elif (( system_bundle_is_knowtype == 1 )); then
    knowtype_create_install_backup "$SYSTEM_TARGET_PATH" "$DRY_RUN" "$KNOWTYPE_DEFAULT_BACKUP_RETENTION"
  fi
fi

if (( DRY_RUN == 0 )); then
  if INPUTSOURCE_TOOL="$(knowtype_inputsource_tool "$ROOT_DIR" "$SCRIPTS_DIR" 2>/dev/null)"; then
    "$INPUTSOURCE_TOOL" switch-away \
      --prefix "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" \
      --fallback-id "$KNOWTYPE_FALLBACK_INPUT_SOURCE_ID" >/dev/null 2>&1 || true
    "$INPUTSOURCE_TOOL" disable \
      --bundle-id "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" >/dev/null 2>&1 || true
  else
    INPUTSOURCE_TOOL=""
    echo "warning: input-source helper is unavailable; continuing uninstall without switch-away/disable" >&2
  fi
  knowtype_stop_input_method_host 1
fi

can_use_sudo_for_system() {
  if (( EUID == 0 )); then
    return 0
  fi
  if ! command -v sudo >/dev/null 2>&1; then
    return 1
  fi
  if sudo -n true >/dev/null 2>&1; then
    return 0
  fi
  [[ -t 0 ]]
}

remove_system_bundle_and_receipt() {
  local need_bundle_remove=$system_bundle_is_knowtype
  local need_pkg_forget=$has_pkg_receipt

  if (( need_bundle_remove == 0 && need_pkg_forget == 0 )); then
    return 0
  fi

  if (( need_bundle_remove == 1 )); then
    knowtype_unregister_launchservices_path "$SYSTEM_TARGET_PATH" "$DRY_RUN"
    if (( DRY_RUN == 1 )); then
      echo "[dry-run] Would remove system KnowType bundle: $SYSTEM_TARGET_PATH"
    elif [[ -w "$SYSTEM_INPUTMETHOD_DIR" ]]; then
      rm -rf -- "$SYSTEM_TARGET_PATH"
      echo "Removed system KnowType bundle: $SYSTEM_TARGET_PATH"
    elif can_use_sudo_for_system; then
      if (( EUID == 0 )); then
        rm -rf -- "$SYSTEM_TARGET_PATH"
      else
        sudo rm -rf -- "$SYSTEM_TARGET_PATH"
      fi
      echo "Removed system KnowType bundle: $SYSTEM_TARGET_PATH"
    else
      echo "warning: cannot remove $SYSTEM_TARGET_PATH without administrator privileges in a non-interactive shell." >&2
      echo "warning: run manually: sudo rm -rf \"$SYSTEM_TARGET_PATH\" && sudo pkgutil --forget $PKG_ID" >&2
      return 0
    fi
  fi

  if (( need_pkg_forget == 1 )); then
    if (( DRY_RUN == 1 )); then
      echo "[dry-run] Would forget installer receipt: $PKG_ID"
    elif (( EUID == 0 )); then
      pkgutil --forget "$PKG_ID" >/dev/null 2>&1 || true
      echo "Forgot installer receipt: $PKG_ID"
    elif can_use_sudo_for_system; then
      sudo pkgutil --forget "$PKG_ID" >/dev/null 2>&1 || true
      echo "Forgot installer receipt: $PKG_ID"
    else
      echo "warning: cannot forget installer receipt $PKG_ID without administrator privileges in a non-interactive shell." >&2
      echo "warning: run manually: sudo pkgutil --forget $PKG_ID" >&2
    fi
  fi
}

bundle_count=0
if (( system_bundle_is_knowtype == 1 )); then
  bundle_count=$((bundle_count + 1))
fi
remove_system_bundle_and_receipt

while IFS= read -r bundle_path; do
  [[ -n "$bundle_path" ]] || continue
  bundle_count=$((bundle_count + 1))
  knowtype_unregister_launchservices_path "$bundle_path" "$DRY_RUN"
  knowtype_remove_local_inputmethod_bundle_if_safe "$bundle_path" "$DRY_RUN"
done < <(knowtype_find_local_inputmethod_bundle_paths)

knowtype_unregister_launchservices_records_except "" "$DRY_RUN"

knowtype_remove_stale_preferencepane_if_safe "$PREFPANE_TARGET_PATH" "$DRY_RUN"

if [[ -f "$INSTALL_STATE_PATH" ]]; then
  if (( DRY_RUN == 1 )); then
    echo "[dry-run] Would remove KnowType install state: $INSTALL_STATE_PATH"
  else
    rm -f -- "$INSTALL_STATE_PATH"
    echo "Removed KnowType install state: $INSTALL_STATE_PATH"
  fi
fi

if (( PURGE_BACKUPS == 1 )); then
  if [[ -d "$BACKUP_ROOT" ]]; then
    if (( DRY_RUN == 1 )); then
      echo "[dry-run] Would delete KnowType install backups: $BACKUP_ROOT"
    else
      rm -rf -- "$BACKUP_ROOT"
      echo "Deleted KnowType install backups: $BACKUP_ROOT"
    fi
  fi
elif [[ -d "$BACKUP_ROOT" ]]; then
  if (( BACKUP_ENABLED == 1 )); then
    knowtype_prune_install_backups "$KNOWTYPE_DEFAULT_BACKUP_RETENTION" "$DRY_RUN"
  fi
  echo "Preserved KnowType install backups: $BACKUP_ROOT"
fi

if (( DRY_RUN == 0 )); then
  if [[ -z "$INPUTSOURCE_TOOL" || ! -x "$INPUTSOURCE_TOOL" ]]; then
    if ! INPUTSOURCE_TOOL="$(knowtype_inputsource_tool "$ROOT_DIR" "$SCRIPTS_DIR" 2>/dev/null)"; then
      INPUTSOURCE_TOOL=""
      echo "warning: input-source helper is unavailable; skipping post-uninstall preference cleanup" >&2
    fi
  fi
  if [[ -n "$INPUTSOURCE_TOOL" && -x "$INPUTSOURCE_TOOL" ]]; then
    "$INPUTSOURCE_TOOL" repair-preferences \
      --bundle-id "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" \
      --mode-id "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" \
      --include-history \
      --remove-parent-anchor >/dev/null 2>&1 || true
  fi
  killall cfprefsd 2>/dev/null || true
  killall TextInputMenuAgent 2>/dev/null || true
  killall TextInputSwitcher 2>/dev/null || true
fi

if (( bundle_count == 0 )); then
  echo "No KnowType input method bundles were found."
elif (( DRY_RUN == 1 )); then
  echo "Would remove $bundle_count KnowType input method bundle(s)."
else
  echo "Removed $bundle_count KnowType input method bundle(s)."
fi
