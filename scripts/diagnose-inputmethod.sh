#!/usr/bin/env bash
set -u -o pipefail

SYSTEM_BUNDLE_PATH="${KNOWTYPE_SYSTEM_BUNDLE_PATH:-/Library/Input Methods/KnowType.app}"
USER_BUNDLE_PATH="$HOME/Library/Input Methods/KnowType.app"
EXPLICIT_BUNDLE_PATH=0
if [[ -n "${KNOWTYPE_BUNDLE_PATH:-}" ]]; then
  BUNDLE_PATH="$KNOWTYPE_BUNDLE_PATH"
  EXPLICIT_BUNDLE_PATH=1
elif [[ -d "$SYSTEM_BUNDLE_PATH" ]]; then
  BUNDLE_PATH="$SYSTEM_BUNDLE_PATH"
else
  BUNDLE_PATH="$USER_BUNDLE_PATH"
fi
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SCRIPTS_DIR="$SCRIPT_DIR"
STRICT=0
REQUIRE_SELECTED=0
SHOW_LOGS=0
JSON_OUTPUT=0
LOG_LOOKBACK="${KNOWTYPE_LOG_LOOKBACK:-30m}"

usage() {
  cat <<'EOF'
Usage: scripts/diagnose-inputmethod.sh [--strict] [--require-selected] [--path /path/to/KnowType.app]

Checks the local KnowType input-method installation without changing system state.

Options:
  --strict            Exit non-zero when critical install, signing, registration, or enabled-state checks fail.
  --require-selected  Treat this diagnostic process's current input source as a failure when it is not KnowType.
                      Manual acceptance still requires typing a probe in the target app.
  --logs              Include recent KnowType, Gatekeeper, and input-source sandbox log hints.
  --log-lookback      Time window for --logs, such as 10m, 1h, or 2h. Defaults to 30m.
  --path              Inspect a specific KnowType.app bundle path.
  --json              Print a stable machine-readable install snapshot and exit (exits non-zero with --strict when failures exist).
  -h, --help          Show this help.
EOF
}

while (($# > 0)); do
  case "$1" in
    --strict)
      STRICT=1
      shift
      ;;
    --require-selected)
      REQUIRE_SELECTED=1
      shift
      ;;
    --logs)
      SHOW_LOGS=1
      shift
      ;;
    --json)
      JSON_OUTPUT=1
      shift
      ;;
    --log-lookback)
      if (($# < 2)); then
        echo "error: --log-lookback requires a value" >&2
        exit 2
      fi
      LOG_LOOKBACK="$2"
      shift 2
      ;;
    --path)
      if (($# < 2)); then
        echo "error: --path requires a value" >&2
        exit 2
      fi
      BUNDLE_PATH="$2"
      EXPLICIT_BUNDLE_PATH=1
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

if (( JSON_OUTPUT == 1 && (REQUIRE_SELECTED == 1 || SHOW_LOGS == 1) )); then
  echo "error: --json cannot be combined with --require-selected or --logs" >&2
  exit 2
fi

source "$SCRIPTS_DIR/lib/inputsource-ids.sh"
source "$SCRIPTS_DIR/lib/inputsource-tool.sh"
source "$SCRIPTS_DIR/lib/diagnostics-tool.sh"
source "$SCRIPTS_DIR/lib/inputmethod-installation.sh"

failures=0
warnings=0
gatekeeper_rejected=0
hitoolbox_enabled_knowtype=""
hitoolbox_selected_knowtype=""
thirdparty_legacy_knowtype=""
parent_select_capable=""
parent_name=""
mode_name=""

ok() {
  printf '[ok] %s\n' "$1"
}

warn() {
  warnings=$((warnings + 1))
  printf '[warn] %s\n' "$1"
}

fail() {
  failures=$((failures + 1))
  printf '[fail] %s\n' "$1"
}

info() {
  printf '[info] %s\n' "$1"
}

APP_SUPPORT="$(knowtype_app_support_dir)"
INSTALL_STATE_PATH="$(knowtype_install_state_path)"
BACKUP_ROOT="$(knowtype_backup_root_dir)"
RIME_USER_DATA_DIR="${KNOWTYPE_RIME_USER_DATA_DIR:-$APP_SUPPORT/Rime}"

run_diagnostics_tool() {
  local mode_flag="$1"
  local tool_path
  tool_path="$(knowtype_diagnostics_tool "$ROOT_DIR" "$SCRIPTS_DIR")" || return 1
  local args=(
    snapshot
    "$mode_flag"
    --bundle-path "$BUNDLE_PATH"
    --install-state-path "$INSTALL_STATE_PATH"
    --backup-root "$BACKUP_ROOT"
    --app-support-dir "$APP_SUPPORT"
    --rime-user-data-dir "$RIME_USER_DATA_DIR"
    --home-dir "$HOME"
  )
  if (( STRICT == 1 )) && [[ "$mode_flag" == "--json" ]]; then
    args+=(--strict)
  fi
  "$tool_path" "${args[@]}"
}

if (( JSON_OUTPUT == 1 )); then
  run_diagnostics_tool "--json"
  exit $?
fi

expect_plist_value() {
  local key="$1"
  local expected="$2"
  local plist="$3"
  local actual
  actual="$(knowtype_plist_value "$key" "$plist")"
  if [[ "$actual" == "$expected" ]]; then
    ok "Info.plist $key = $expected"
  else
    fail "Info.plist $key expected '$expected' but found '${actual:-<missing>}'"
  fi
}

expect_plist_buddy_value() {
  local key="$1"
  local expected="$2"
  local plist="$3"
  local actual
  actual="$(knowtype_plistbuddy_value "$key" "$plist")"
  if [[ "$actual" == "$expected" ]]; then
    ok "Info.plist $key = $expected"
  else
    fail "Info.plist $key expected '$expected' but found '${actual:-<missing>}'"
  fi
}

echo "KnowType input-method diagnostics"
echo "Bundle: $BUNDLE_PATH"
echo

if [[ -d "$BUNDLE_PATH" ]]; then
  ok "bundle directory exists"
else
  fail "bundle directory is missing; install KnowType.pkg or run ./scripts/install-inputmethod.sh"
fi

if [[ -d "$SYSTEM_BUNDLE_PATH" && -d "$USER_BUNDLE_PATH" ]]; then
  if (( EXPLICIT_BUNDLE_PATH == 0 )) ||
     [[ "$BUNDLE_PATH" == "$SYSTEM_BUNDLE_PATH" || "$BUNDLE_PATH" == "$USER_BUNDLE_PATH" ]]; then
    warn "both system-level ($SYSTEM_BUNDLE_PATH) and user-level ($USER_BUNDLE_PATH) KnowType.app bundles exist simultaneously; remove the legacy user-level bundle to avoid LaunchServices/TIS split-brain"
  fi
fi

INFO_PLIST="$BUNDLE_PATH/Contents/Info.plist"
EXECUTABLE="$BUNDLE_PATH/Contents/MacOS/KnowTypeInputMethodApp"
SETTINGS_UI_RESOURCE_BUNDLE="$BUNDLE_PATH/Contents/Resources/KnowType_KnowTypeSettingsUI.bundle"
ICON_RESOURCE="$BUNDLE_PATH/Contents/Resources/KnowTypeInputMethodIcon.tiff"
RIME_DYLIB="$BUNDLE_PATH/Contents/Frameworks/librime.1.dylib"
RIME_DATA_DIR="$BUNDLE_PATH/Contents/Resources/rime-data"
PARENT_ID="$KNOWTYPE_PARENT_INPUT_SOURCE_ID"
MODE_ID="$KNOWTYPE_ACTIVE_INPUT_MODE_ID"
SINGLE_INPUT_SOURCE=0
if [[ "$MODE_ID" == "$PARENT_ID" ]]; then
  SINGLE_INPUT_SOURCE=1
fi

if [[ -f "$INFO_PLIST" ]]; then
  ok "Info.plist exists"
  expect_plist_value "CFBundleIdentifier" "$PARENT_ID" "$INFO_PLIST"
  expect_plist_value "CFBundleExecutable" "KnowTypeInputMethodApp" "$INFO_PLIST"
  expect_plist_value "TISInputSourceID" "$PARENT_ID" "$INFO_PLIST"
  expect_plist_value "InputMethodConnectionName" "$KNOWTYPE_INPUT_METHOD_CONNECTION_NAME" "$INFO_PLIST"
  expect_plist_value "InputMethodServerControllerClass" "KnowTypeInputController" "$INFO_PLIST"
  expect_plist_value "InputMethodServerDelegateClass" "KnowTypeInputController" "$INFO_PLIST"
  expect_plist_value "LSBackgroundOnly" "false" "$INFO_PLIST"
  expect_plist_value "LSUIElement" "true" "$INFO_PLIST"
  expect_plist_value "LSHasLocalizedDisplayName" "true" "$INFO_PLIST"
  if [[ -n "$(knowtype_plist_value "TISIconIsTemplate" "$INFO_PLIST")" ]]; then
    warn "Info.plist contains private/undocumented TISIconIsTemplate; rebuild from current sources"
  fi
  if (( SINGLE_INPUT_SOURCE == 1 )); then
    fail "KnowType is configured as a parent-only input source; rebuild with the visible .Hans input mode model"
  elif [[ -n "$(knowtype_plist_value "ComponentInputModeDict" "$INFO_PLIST")" ]]; then
    ok "Info.plist declares the visible component input mode"
    expect_plist_buddy_value ":ComponentInputModeDict:tsInputModeListKey:$MODE_ID:TISInputSourceID" "$MODE_ID" "$INFO_PLIST"
    expect_plist_buddy_value ":ComponentInputModeDict:tsInputModeListKey:$MODE_ID:TISIntendedLanguage" "zh-Hans" "$INFO_PLIST"
    expect_plist_buddy_value ":ComponentInputModeDict:tsInputModeListKey:$MODE_ID:tsInputModeIsVisibleKey" "true" "$INFO_PLIST"
    expect_plist_buddy_value ":ComponentInputModeDict:tsVisibleInputModeOrderedArrayKey:0" "$MODE_ID" "$INFO_PLIST"
  else
    fail "Info.plist is missing ComponentInputModeDict; this macOS System Settings build does not expose parent-only third-party IMK apps as addable input sources"
  fi
else
  fail "Info.plist is missing"
fi

if [[ -d "$BUNDLE_PATH" ]]; then
  if [[ -x "$KNOWTYPE_LSREGISTER" ]]; then
    CANONICAL_BUNDLE_PATH="$(knowtype_canonical_bundle_path "$BUNDLE_PATH")"
    STALE_LS_PATHS="$(
      knowtype_launchservices_paths_for_identity | while IFS= read -r path; do
        [[ -n "$path" ]] || continue
        canonical_path="$(knowtype_canonical_bundle_path "$path")"
        if [[ "$canonical_path" != "$CANONICAL_BUNDLE_PATH" ]]; then
          printf '%s\n' "$path"
        fi
      done
    )"
    if [[ -z "$STALE_LS_PATHS" ]]; then
      ok "LaunchServices has no stale KnowType bundle records"
    else
      fail "LaunchServices has stale KnowType bundle records outside $BUNDLE_PATH; dist/KnowType.app, release extraction, or backup paths can split helper selection from the real input menu. Reinstall to refresh LaunchServices"
      while IFS= read -r path; do
        [[ -n "$path" ]] && info "stale LaunchServices path: $path"
      done <<<"$STALE_LS_PATHS"
    fi
  else
    warn "lsregister command is unavailable; cannot check stale LaunchServices records"
  fi
fi

if [[ -x "$EXECUTABLE" ]]; then
  ok "input-method executable exists and is executable"
else
  fail "input-method executable is missing or not executable"
fi

if [[ -d "$SETTINGS_UI_RESOURCE_BUNDLE" ]]; then
  ok "SwiftPM settings UI resource bundle is packaged"
else
  fail "SwiftPM settings UI resource bundle is missing; input-method settings may not load localized strings"
fi

if [[ -f "$RIME_DYLIB" ]]; then
  ok "bundled librime library is packaged"
else
  fail "bundled librime library is missing: $RIME_DYLIB"
fi

if [[ -d "$RIME_DATA_DIR" ]]; then
  ok "bundled Rime shared data directory is packaged"
else
  fail "bundled Rime shared data directory is missing: $RIME_DATA_DIR"
fi

if [[ -f "$ICON_RESOURCE" ]]; then
  ok "input-source icon resource is packaged"
else
  warn "input-source icon resource is missing"
fi

signing_kind="unknown"
if command -v codesign >/dev/null 2>&1; then
  if codesign --verify --deep --strict "$BUNDLE_PATH" >/dev/null 2>&1; then
    ok "codesign verification passes"
  else
    fail "codesign verification failed"
  fi
  CODESIGN_DETAILS="$(codesign -dvvv "$BUNDLE_PATH" 2>&1 || true)"
  CODESIGN_SUMMARY="$(printf '%s\n' "$CODESIGN_DETAILS" | awk '/^(Identifier|Authority|TeamIdentifier|Signature)=/ {print}' | paste -sd ', ' -)"
  if [[ -n "$CODESIGN_SUMMARY" ]]; then
    info "codesign: $CODESIGN_SUMMARY"
  fi
  if grep -q '^Authority=Developer ID Application:' <<<"$CODESIGN_DETAILS"; then
    signing_kind="developer-id"
  elif grep -q '^Authority=Apple Development:' <<<"$CODESIGN_DETAILS"; then
    signing_kind="apple-development"
  elif grep -q '^Signature=adhoc$' <<<"$CODESIGN_DETAILS"; then
    signing_kind="adhoc"
  else
    signing_kind="other"
  fi
else
  warn "codesign command is unavailable"
fi

if command -v spctl >/dev/null 2>&1; then
  SPCTL_OUTPUT="$(spctl --assess --type execute --verbose=4 "$BUNDLE_PATH" 2>&1)"
  SPCTL_STATUS=$?
  if (( SPCTL_STATUS == 0 )); then
    ok "Gatekeeper assessment accepts the installed bundle"
  else
    gatekeeper_rejected=1
    if [[ "$signing_kind" == "developer-id" ]]; then
      fail "Gatekeeper assessment rejected Developer ID signed bundle: $SPCTL_OUTPUT"
    else
      warn "Gatekeeper assessment rejects this local (${signing_kind}) build: $SPCTL_OUTPUT"
      info "Local Apple Development or ad-hoc builds are not notarized; use a Developer ID signed and notarized .pkg release for Gatekeeper acceptance"
    fi
    info "Run this diagnostic with --logs to check for syspolicy GatekeeperPolicyScanError details"
  fi
else
  warn "spctl command is unavailable"
fi

echo
echo "Install state and rollback"

if [[ -f "$INSTALL_STATE_PATH" ]]; then
  ok "install-state.json exists: $INSTALL_STATE_PATH"
  install_source="$(knowtype_read_install_state_field "source")"
  install_version="$(knowtype_read_install_state_field "version")"
  install_build="$(knowtype_read_install_state_field "build")"
  install_commit="$(knowtype_read_install_state_field "gitCommit")"
  install_tag="$(knowtype_read_install_state_field "gitTag")"
  install_backup="$(knowtype_read_install_state_field "previousBackupID")"
  [[ -n "$install_source" ]] && info "install source: $install_source"
  [[ -n "$install_version" || -n "$install_build" ]] && info "install-state version/build: ${install_version:-<unknown>} (${install_build:-<unknown>})"
  [[ -n "$install_commit" ]] && info "install-state commit: $install_commit"
  [[ -n "$install_tag" ]] && info "install-state tag: $install_tag"
  [[ -n "$install_backup" ]] && info "previous backup id: $install_backup"
else
  warn "install-state.json is missing; reinstall with ./scripts/install-inputmethod.sh to record version/source metadata"
fi

if [[ -d "$BACKUP_ROOT" ]]; then
  backup_count="$(knowtype_list_managed_backup_dirs | wc -l | tr -d ' ')"
  latest_backup="$(knowtype_latest_backup_dir)"
  ok "install backup root exists with $backup_count managed backup(s): $BACKUP_ROOT"
  if [[ -n "$latest_backup" ]]; then
    latest_manifest="$latest_backup/manifest.json"
    latest_version="$(knowtype_backup_manifest_field "$latest_manifest" "version")"
    latest_build="$(knowtype_backup_manifest_field "$latest_manifest" "build")"
    info "latest backup: $(basename "$latest_backup") version=${latest_version:-<unknown>} build=${latest_build:-<unknown>}"
    info "rollback command: ./scripts/rollback-inputmethod.sh --to $(basename "$latest_backup")"
  fi
else
  info "no install backups yet; the next overwrite install will create one by default"
fi

echo
echo "Text Input Source state"

TIS_OUTPUT="$(
  INPUTSOURCE_TOOL="$(knowtype_inputsource_tool "$ROOT_DIR" "$SCRIPTS_DIR")" || exit 1
  "$INPUTSOURCE_TOOL" status --parent-id "$PARENT_ID" --mode-id "$MODE_ID"
)"

if [[ -z "$TIS_OUTPUT" ]]; then
  if (( REQUIRE_SELECTED == 1 )); then
    fail "could not query Text Input Source state"
  else
    warn "could not query Text Input Source state"
  fi
else
  while IFS= read -r line; do
    [[ "$line" == *=* ]] || continue
    key="${line%%=*}"
    value="${line#*=}"
    case "$key" in
      current.id)
        if [[ -n "$value" ]]; then
          info "current input source in this diagnostic context: $value"
        else
          warn "current input source id is unavailable"
        fi
        ;;
      inputSource.found)
        [[ "$value" == "true" ]] && ok "KnowType input source is registered" || fail "KnowType input source is not registered"
        ;;
      inputSource.enabled)
        [[ "$value" == "true" ]] && ok "KnowType input source is enabled" || fail "KnowType input source is not enabled"
        ;;
      inputSource.selectCapable)
        [[ "$value" == "true" ]] && ok "KnowType input source is select-capable" || fail "KnowType input source is not select-capable"
        ;;
      inputSource.selected)
        if [[ "$value" == "true" ]]; then
          ok "KnowType input source is selected in this diagnostic context"
        elif (( REQUIRE_SELECTED == 1 )); then
          fail "KnowType input source is not selected in this diagnostic context; select KnowType from the target app's input menu and type a real probe"
        else
          warn "KnowType input source is not selected in this diagnostic context"
        fi
        ;;
      inputSource.type)
        [[ -n "$value" ]] && info "KnowType input source TIS type: $value"
        ;;
      inputSource.name)
        mode_name="$value"
        if [[ -z "$value" ]]; then
          warn "KnowType input source localized name is unavailable"
        elif [[ "$value" == "$MODE_ID" ]]; then
          warn "KnowType input source localized name is unresolved; reinstall after packaging InfoPlist.strings"
        else
          ok "KnowType input source localized name = $value"
        fi
        ;;
      inputSource.raw.count)
        if [[ "$value" == "1" ]]; then
          ok "TIS raw list reports one KnowType input source record"
        elif [[ "$value" =~ ^[0-9]+$ && "$value" -gt 1 ]]; then
          warn "TIS raw list reports $value KnowType input source records before de-duplication; logout/reboot may still clear stale session cache"
        else
          fail "TIS raw list reports ${value:-0} KnowType input source records"
        fi
        ;;
      inputSource.count)
        if [[ "$value" == "1" ]]; then
          ok "TIS reports exactly one active KnowType input source registration"
        else
          fail "TIS reports $value active KnowType input source registrations; run ./scripts/repair-inputmethod-selection.sh"
        fi
        ;;
      inputSource.singleSource)
        [[ "$value" == "true" ]] && fail "KnowType is using the parent-only input source model; rebuild with the visible .Hans mode model"
        ;;
      parent.found)
        if (( SINGLE_INPUT_SOURCE == 0 )); then
          [[ "$value" == "true" ]] && ok "KnowType non-selectable parent record is registered" || fail "KnowType non-selectable parent record is not registered"
        fi
        ;;
      parent.enabled)
        if (( SINGLE_INPUT_SOURCE == 1 )); then
          :
        elif [[ "$value" == "true" ]]; then
          ok "KnowType component-mode parent is enabled by TIS"
        elif (( STRICT == 1 )); then
          fail "KnowType component-mode parent is not enabled; TIS may reject selecting the visible mode with paramErr/-50"
        else
          warn "KnowType component-mode parent is not enabled; run ./scripts/repair-inputmethod-selection.sh if KnowType is missing from the input menu"
        fi
        ;;
      parent.selectCapable)
        parent_select_capable="$value"
        if (( SINGLE_INPUT_SOURCE == 0 )) && [[ "$value" != "true" ]]; then
          info "KnowType parent record is not directly selectable; macOS should select the visible input mode instead"
        fi
        ;;
      parent.type)
        if (( SINGLE_INPUT_SOURCE == 0 )); then
          [[ -n "$value" ]] && info "KnowType parent TIS type: $value"
        fi
        ;;
      parent.name)
        parent_name="$value"
        if (( SINGLE_INPUT_SOURCE == 0 )); then
          [[ -n "$value" ]] && info "KnowType parent localized name = $value"
        fi
        ;;
      mode.found)
        if (( SINGLE_INPUT_SOURCE == 0 )); then
          [[ "$value" == "true" ]] && ok "KnowType input mode is registered" || fail "KnowType input mode is not registered"
        fi
        ;;
      mode.enabled)
        if (( SINGLE_INPUT_SOURCE == 0 )); then
          [[ "$value" == "true" ]] && ok "KnowType input mode is enabled" || fail "KnowType input mode is not enabled"
        fi
        ;;
      mode.selectCapable)
        if (( SINGLE_INPUT_SOURCE == 0 )); then
          [[ "$value" == "true" ]] && ok "KnowType input mode is select-capable" || fail "KnowType input mode is not select-capable"
        fi
        ;;
      mode.type)
        [[ -n "$value" ]] && info "KnowType mode TIS type: $value"
        ;;
      mode.selected)
        if (( SINGLE_INPUT_SOURCE == 1 )); then
          continue
        fi
        if [[ "$value" == "true" ]]; then
          ok "KnowType input mode is selected in this diagnostic context"
        elif (( REQUIRE_SELECTED == 1 )); then
          fail "KnowType input mode is not selected in this diagnostic context; select KnowType from the target app's input menu and type a real probe"
        else
          warn "KnowType input mode is not selected in this diagnostic context"
        fi
        ;;
      mode.name)
        if (( SINGLE_INPUT_SOURCE == 1 )); then
          continue
        fi
        mode_name="$value"
        if [[ -z "$value" ]]; then
          warn "KnowType input mode localized name is unavailable"
        elif [[ "$value" == "$MODE_ID" ]]; then
          warn "KnowType input mode localized name is unresolved; reinstall after packaging InfoPlist.strings"
        else
          ok "KnowType input mode localized name = $value"
        fi
        ;;
      mode.count)
        if [[ "$value" =~ ^[0-9]+$ && "$value" -gt 1 ]]; then
          warn "TIS reports $value KnowType input mode registrations; log out or reboot if the input menu shows stale duplicates"
        fi
        ;;
      user.visible.mode.count)
        if [[ "$value" == "1" ]]; then
          ok "TIS reports exactly one user-selectable KnowType mode"
        else
          fail "TIS reports $value user-selectable KnowType modes; run ./scripts/repair-inputmethod-selection.sh and clear stale LaunchServices records"
        fi
        ;;
      active.mode.count)
        if [[ "$value" == "1" ]]; then
          ok "TIS reports exactly one active KnowType mode registration"
        else
          fail "TIS reports $value active KnowType mode registrations; run ./scripts/repair-inputmethod-selection.sh"
        fi
        ;;
      active.mode.raw.count)
        if [[ "$value" == "1" ]]; then
          ok "TIS raw list reports one active KnowType mode record"
        elif [[ "$value" =~ ^[0-9]+$ && "$value" -gt 1 ]]; then
          warn "TIS raw list reports $value active KnowType mode records before de-duplication; mature IMK installers de-duplicate TIS records by input-source id, but logout/reboot may still clear stale session cache"
        else
          fail "TIS raw list reports ${value:-0} active KnowType mode records"
        fi
        ;;
      legacy.mode.count)
        if [[ "$value" =~ ^[0-9]+$ && "$value" -gt 0 ]]; then
          warn "TIS still reports $value legacy KnowType mode registration(s); logout or reboot may be needed after purge"
        else
          ok "TIS reports no legacy KnowType mode registrations"
        fi
        ;;
      preference.selected.mode)
        if [[ -n "$value" ]]; then
          info "HIToolbox selected input-mode preference: $value"
        else
          warn "HIToolbox selected input-mode preference is unavailable"
        fi
        ;;
      preference.selected.knowtype)
        hitoolbox_selected_knowtype="$value"
        if [[ "$value" == "true" ]]; then
          ok "HIToolbox selected preference is KnowType"
        else
          warn "HIToolbox selected preference is not KnowType; choose KnowType from the input menu/System Settings before typing"
          info "If macOS shows an authorization prompt to allow 知键/KnowType as an input method, click Allow; until it is allowed, the menu can list KnowType while normal switching still falls back to another source"
        fi
        ;;
      preference.selected.parent.knowtype)
        if (( SINGLE_INPUT_SOURCE == 1 )); then
          continue
        fi
        if [[ "$value" == "true" ]]; then
          if (( STRICT == 1 )); then
            fail "HIToolbox selected preferences still contain the non-selectable KnowType parent row; run ./scripts/repair-inputmethod-selection.sh"
          else
            warn "HIToolbox selected preferences still contain the non-selectable KnowType parent row"
          fi
        fi
        ;;
      preference.enabled.knowtype)
        hitoolbox_enabled_knowtype="$value"
        if [[ "$value" == "true" ]]; then
          ok "HIToolbox enabled preferences include KnowType"
        elif (( STRICT == 1 )); then
          fail "HIToolbox enabled preferences do not include active KnowType input source; run ./scripts/repair-inputmethod-selection.sh"
        else
          warn "HIToolbox enabled preferences do not include KnowType; relying on TIS enabled state and third-party input-source preferences"
        fi
        ;;
      preference.enabled.legacy.knowtype)
        if [[ "$value" == "true" ]]; then
          if (( STRICT == 1 )); then
            fail "HIToolbox enabled preferences still include a legacy KnowType mode; run ./scripts/repair-inputmethod-selection.sh"
          else
            warn "HIToolbox enabled preferences still include a legacy KnowType mode"
          fi
        else
          ok "HIToolbox enabled preferences do not include legacy KnowType modes"
        fi
        ;;
      preference.enabled.parent.knowtype)
        if (( SINGLE_INPUT_SOURCE == 1 )); then
          :
        elif [[ "$value" == "true" ]]; then
          ok "HIToolbox enabled preferences include the component-mode KnowType parent"
        elif (( STRICT == 1 )); then
          fail "HIToolbox enabled preferences are missing the component-mode KnowType parent; run ./scripts/repair-inputmethod-selection.sh"
        else
          warn "HIToolbox enabled preferences are missing the component-mode KnowType parent"
        fi
        ;;
      preference.thirdparty.enabled.knowtype)
        if [[ "$value" == "true" ]]; then
          ok "Third-party input source preferences include KnowType"
        elif (( STRICT == 1 )); then
          fail "Third-party input source preferences do not include active KnowType input source; enable KnowType in System Settings > Keyboard > Input Sources"
        else
          warn "Third-party input source preferences do not include KnowType; enable KnowType in System Settings > Keyboard > Input Sources"
        fi
        ;;
      preference.thirdparty.enabled.legacy.knowtype)
        thirdparty_legacy_knowtype="$value"
        if [[ "$value" == "true" ]]; then
          if (( STRICT == 1 )); then
            fail "Third-party input source preferences still point at a legacy KnowType mode; remove the stale KnowType input source in System Settings and add the current one"
          else
            warn "Third-party input source preferences still point at a legacy KnowType mode"
          fi
        else
          ok "Third-party input source preferences do not include legacy KnowType modes"
        fi
        ;;
      preference.thirdparty.enabled.parent.knowtype)
        if (( SINGLE_INPUT_SOURCE == 1 )); then
          :
        elif [[ "$value" == "true" ]]; then
          ok "Third-party input source preferences include the component-mode KnowType parent"
        elif (( STRICT == 1 )); then
          fail "Third-party input source preferences are missing the component-mode KnowType parent; run ./scripts/repair-inputmethod-selection.sh"
        else
          warn "Third-party input source preferences are missing the component-mode KnowType parent"
        fi
        ;;
      preference.history.knowtype)
        if [[ "$value" == "true" ]]; then
          ok "HIToolbox input-source history includes KnowType"
        else
          warn "HIToolbox input-source history does not include KnowType yet; macOS usually updates history after real app selection or typing"
        fi
        ;;
      preference.history.parent.knowtype)
        if (( SINGLE_INPUT_SOURCE == 1 )); then
          continue
        fi
        if [[ "$value" == "true" ]]; then
          if (( STRICT == 1 )); then
            fail "HIToolbox input-source history still contains the non-selectable KnowType parent row; run ./scripts/repair-inputmethod-selection.sh"
          else
            warn "HIToolbox input-source history still contains the non-selectable KnowType parent row"
          fi
        fi
        ;;
      preference.history.index.knowtype)
        if [[ "$value" == "0" || "$value" == "1" ]]; then
          ok "HIToolbox input-source history has KnowType in Ctrl+Space range"
        elif [[ "$value" =~ ^[0-9]+$ ]]; then
          if (( STRICT == 1 )); then
            fail "HIToolbox input-source history places KnowType at index $value; Ctrl+Space normally toggles only the current and previous sources"
          else
            warn "HIToolbox input-source history places KnowType at index $value; Ctrl+Space may skip it"
          fi
        else
          warn "HIToolbox input-source history position for KnowType is unavailable"
        fi
        ;;
    esac
  done <<<"$TIS_OUTPUT"
fi

INPUTSOURCES_PREF="$HOME/Library/Preferences/com.apple.inputsources.plist"
if [[ -f "$INPUTSOURCES_PREF" ]] && command -v xattr >/dev/null 2>&1; then
  inputsources_xattrs="$(xattr -l "$INPUTSOURCES_PREF" 2>/dev/null || true)"
  if grep -q "com.apple.macl" <<<"$inputsources_xattrs"; then
    if [[ "$thirdparty_legacy_knowtype" == "true" ]]; then
      if (( STRICT == 1 )); then
        fail "com.apple.inputsources.plist has com.apple.macl while it still contains legacy KnowType .Mode; grant Full Disk Access to Terminal/Codex or log out/reboot before cleanup"
      else
        warn "com.apple.inputsources.plist has com.apple.macl while it still contains legacy KnowType .Mode"
      fi
    else
      info "com.apple.inputsources.plist has com.apple.macl"
    fi
  fi
  if grep -q "com.apple.quarantine" <<<"$inputsources_xattrs"; then
    if [[ "$thirdparty_legacy_knowtype" == "true" ]]; then
      if (( STRICT == 1 )); then
        fail "com.apple.inputsources.plist has com.apple.quarantine while it still contains legacy KnowType .Mode; grant Full Disk Access to Terminal/Codex or log out/reboot before cleanup"
      else
        warn "com.apple.inputsources.plist has com.apple.quarantine while it still contains legacy KnowType .Mode"
      fi
    else
      info "com.apple.inputsources.plist has com.apple.quarantine"
    fi
  fi
fi

if (( gatekeeper_rejected == 1 )) &&
   [[ "$hitoolbox_enabled_knowtype" == "true" ]] &&
   [[ "$hitoolbox_selected_knowtype" != "true" ]]; then
  warn "KnowType is enabled but not selected while Gatekeeper rejects the bundle; local Apple Development builds may need explicit user allowance or a Developer ID build before the input menu can select them reliably"
fi

if knowtype_input_method_host_is_running; then
  ok "KnowTypeInputMethodApp process is running"
else
  warn "KnowTypeInputMethodApp process is not running; it may start after selecting/using the input source"
fi

echo
echo "KnowType user data paths"

AI_PROFILE_JSON="$APP_SUPPORT/AI/lexical-profile.json"
ENV_MD="$APP_SUPPORT/AI/ENV.md"
CORRECTION_MD="$APP_SUPPORT/AI/CORRECTION.md"
LEXICAL_PROFILE_MD="$APP_SUPPORT/AI/LEXICAL_PROFILE.md"

provider_storage_state="missing"
provider_path="$APP_SUPPORT/providers.v2.json"
provider_exists="no"
default_provider_summary=""
rime_user_data_exists="no"
accepted_records="0"
accepted_history_readable="yes"
accepted_history_read_error=""
accepted_history_hash="none"
accepted_summary_exists="no"
accepted_summary_current="yes"
accepted_terms="0"
accepted_commits="0"
accepted_lexical_injected="no"
accepted_mirror_exists="no"
accepted_invalid_lines="0"
accepted_feedback_records="0"
accepted_feedback_history_readable="yes"
accepted_feedback_history_read_error=""
accepted_feedback_hash="none"
accepted_feedback_summary_exists="no"
accepted_feedback_summary_current="yes"
accepted_feedback_strong_count="0"
accepted_feedback_avoid_terms="0"
accepted_feedback_mirror_exists="no"
accepted_feedback_invalid_lines="0"

diag_summary_ok=0
if DIAG_SUMMARY="$(run_diagnostics_tool "--shell-summary")"; then
  diag_summary_ok=1
  while IFS= read -r line; do
    key="${line%%=*}"
    value="${line#*=}"
    case "$key" in
      provider.storageState) provider_storage_state="$value" ;;
      provider.path) provider_path="$value" ;;
      provider.exists) provider_exists="$value" ;;
      provider.defaultSummary) default_provider_summary="$value" ;;
      rime.userDataExists) rime_user_data_exists="$value" ;;
      acceptedLearning.records) accepted_records="$value" ;;
      acceptedLearning.historyReadable) accepted_history_readable="$value" ;;
      acceptedLearning.historyReadError) accepted_history_read_error="$value" ;;
      acceptedLearning.historyHash) accepted_history_hash="$value" ;;
      acceptedLearning.summaryExists) accepted_summary_exists="$value" ;;
      acceptedLearning.summaryCurrent) accepted_summary_current="$value" ;;
      acceptedLearning.termCount) accepted_terms="$value" ;;
      acceptedLearning.recentCommitCount) accepted_commits="$value" ;;
      acceptedLearning.lexicalInjected) accepted_lexical_injected="$value" ;;
      acceptedLearning.mirrorExists) accepted_mirror_exists="$value" ;;
      acceptedLearning.invalidLines) accepted_invalid_lines="$value" ;;
      acceptedFeedback.records) accepted_feedback_records="$value" ;;
      acceptedFeedback.historyReadable) accepted_feedback_history_readable="$value" ;;
      acceptedFeedback.historyReadError) accepted_feedback_history_read_error="$value" ;;
      acceptedFeedback.historyHash) accepted_feedback_hash="$value" ;;
      acceptedFeedback.summaryExists) accepted_feedback_summary_exists="$value" ;;
      acceptedFeedback.summaryCurrent) accepted_feedback_summary_current="$value" ;;
      acceptedFeedback.strongCount) accepted_feedback_strong_count="$value" ;;
      acceptedFeedback.avoidTermCount) accepted_feedback_avoid_terms="$value" ;;
      acceptedFeedback.mirrorExists) accepted_feedback_mirror_exists="$value" ;;
      acceptedFeedback.invalidLines) accepted_feedback_invalid_lines="$value" ;;
    esac
  done <<<"$DIAG_SUMMARY"
else
  warn "could not collect unified Swift user-data diagnostics snapshot"
fi

if (( diag_summary_ok == 1 )); then
  case "$provider_storage_state" in
    canonical)
      ok "canonical provider profile file exists: $provider_path"
      ;;
    legacy-diverged)
      warn "canonical provider profiles are active, but providers.json was rewritten by a legacy Settings process; both payloads were preserved, so close legacy Settings and resolve the conflict before reinstalling"
      ;;
    legacy-unmigrated)
      warn "legacy provider profiles (providers.json) are active and will upgrade automatically to providers.v2.json on the next save in Settings"
      ;;
    *)
      warn "provider profile file is missing; runtime will use seeded local defaults"
      ;;
  esac

  if [[ "$provider_exists" == "yes" ]]; then
    if [[ -n "$default_provider_summary" ]]; then
      ok "default AI provider: $default_provider_summary"
    else
      warn "provider profile file exists but no default provider is configured"
    fi
  fi

  if [[ "$rime_user_data_exists" == "yes" ]]; then
    ok "Rime user data directory exists: $RIME_USER_DATA_DIR"
  else
    info "Rime user data directory has not been created yet: $RIME_USER_DATA_DIR"
  fi
fi

for profile_path in "$AI_PROFILE_JSON" "$ENV_MD" "$CORRECTION_MD" "$LEXICAL_PROFILE_MD"; do
  if [[ -f "$profile_path" ]]; then
    info "user data file exists: $profile_path"
  else
    info "user data file has not been created yet: $profile_path"
  fi
done

if (( diag_summary_ok == 1 )); then
  accepted_records_display="$accepted_records"
  if [[ "$accepted_history_readable" != "yes" ]]; then
    accepted_records_display="unreadable"
  fi
  accepted_feedback_records_display="$accepted_feedback_records"
  if [[ "$accepted_feedback_history_readable" != "yes" ]]; then
    accepted_feedback_records_display="unreadable"
  fi

  info "accepted AI learning: records=$accepted_records_display hash=$accepted_history_hash summary=$accepted_summary_exists terms=$accepted_terms commits=$accepted_commits lexicalInjected=$accepted_lexical_injected mirror=$accepted_mirror_exists"
  info "accepted AI feedback: records=$accepted_feedback_records_display hash=$accepted_feedback_hash summary=$accepted_feedback_summary_exists strong=$accepted_feedback_strong_count avoidTerms=$accepted_feedback_avoid_terms mirror=$accepted_feedback_mirror_exists"
  if [[ "$accepted_history_readable" != "yes" ]]; then
    warn "could not read accepted AI learning history (${accepted_history_read_error:-unreadable})"
  elif [[ "$accepted_summary_current" != "yes" ]]; then
    warn "accepted AI learning summary is stale or missing; run ./scripts/accepted-learning.sh rebuild"
  fi
  if [[ "$accepted_feedback_history_readable" != "yes" ]]; then
    warn "could not read accepted AI feedback history (${accepted_feedback_history_read_error:-unreadable})"
  elif [[ "$accepted_feedback_summary_current" != "yes" ]]; then
    warn "accepted AI feedback summary is stale or missing; run ./scripts/accepted-learning.sh rebuild"
  fi
  if [[ "${accepted_invalid_lines:-0}" != "0" ]]; then
    warn "accepted AI learning history has $accepted_invalid_lines invalid line(s)"
  fi
  if [[ "${accepted_feedback_invalid_lines:-0}" != "0" ]]; then
    warn "accepted AI feedback history has $accepted_feedback_invalid_lines invalid line(s)"
  fi
else
  info "provider, Rime user-data, and accepted-learning diagnostics are unknown because the snapshot helper failed"
fi

if (( SHOW_LOGS == 1 )); then
  echo
  echo "Recent system log hints"
  if command -v /usr/bin/log >/dev/null 2>&1; then
    LOG_PREDICATE='subsystem == "com.knowtype.inputmethod.KnowType" OR process == "KnowTypeInputMethodApp" OR process == "TextInputMenuAgent" OR process == "TextInputSwitcher" OR eventMessage CONTAINS[c] "GatekeeperPolicyScanError" OR eventMessage CONTAINS[c] "user-preference-write com.apple.inputsources" OR eventMessage CONTAINS[c] "InputMethodKit"'
    if LOG_OUTPUT="$(/usr/bin/log show --style compact --last "$LOG_LOOKBACK" --predicate "$LOG_PREDICATE" 2>/dev/null | tail -80)"; then
      if [[ -n "$LOG_OUTPUT" ]]; then
        printf '%s\n' "$LOG_OUTPUT"
      else
        info "No recent KnowType, Gatekeeper, or input-source sandbox log hints found in the last $LOG_LOOKBACK"
      fi
    else
      warn "could not read unified logs for the last $LOG_LOOKBACK"
    fi
  else
    warn "log command is unavailable"
  fi
fi

echo
echo "Summary: $failures failure(s), $warnings warning(s)"

if (( failures > 0 && (STRICT == 1 || REQUIRE_SELECTED == 1) )); then
  exit 1
fi
