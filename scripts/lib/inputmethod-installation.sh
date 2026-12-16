#!/usr/bin/env bash

KNOWTYPE_INSTALLATION_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$KNOWTYPE_INSTALLATION_LIB_DIR/inputsource-ids.sh"

KNOWTYPE_PREFPANE_BUNDLE_ID="com.knowtype.preferencepane"
KNOWTYPE_DITTO="${KNOWTYPE_DITTO:-/usr/bin/ditto}"
KNOWTYPE_LSREGISTER="${KNOWTYPE_LSREGISTER:-/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister}"
KNOWTYPE_PLIST_BUDDY="${KNOWTYPE_PLIST_BUDDY:-/usr/libexec/PlistBuddy}"
KNOWTYPE_PYTHON3="${KNOWTYPE_PYTHON3:-/usr/bin/python3}"
if [[ ! -x "$KNOWTYPE_PYTHON3" ]]; then
  KNOWTYPE_PYTHON3="$(command -v python3 2>/dev/null || true)"
fi
KNOWTYPE_DEFAULT_BACKUP_RETENTION=3

knowtype_inputmethod_target_dir() {
  printf '%s' "${KNOWTYPE_INPUTMETHOD_TARGET_DIR:-$HOME/Library/Input Methods}"
}

knowtype_inputmethod_target_path() {
  printf '%s/KnowType.app' "$(knowtype_inputmethod_target_dir)"
}

knowtype_preferencepane_target_dir() {
  printf '%s' "${KNOWTYPE_PREFPANE_TARGET_DIR:-$HOME/Library/PreferencePanes}"
}

knowtype_preferencepane_target_path() {
  printf '%s/KnowType.prefPane' "$(knowtype_preferencepane_target_dir)"
}

knowtype_app_support_dir() {
  printf '%s' "${KNOWTYPE_APP_SUPPORT_DIR:-$HOME/Library/Application Support/KnowType}"
}

knowtype_install_state_path() {
  printf '%s' "${KNOWTYPE_INSTALL_STATE_PATH:-$(knowtype_app_support_dir)/install-state.json}"
}

knowtype_backup_root_dir() {
  printf '%s' "${KNOWTYPE_BACKUP_ROOT_DIR:-$(knowtype_app_support_dir)/Backups}"
}

knowtype_iso_timestamp() {
  date -u '+%Y-%m-%dT%H:%M:%SZ'
}

knowtype_backup_id_timestamp() {
  date -u '+%Y%m%dT%H%M%SZ'
}

knowtype_legacy_provider_storage_is_compatible() {
  local legacy_path="${1:-$(knowtype_app_support_dir)/providers.json}"
  if [[ ! -e "$legacy_path" ]]; then
    return 0
  fi
  "$KNOWTYPE_PYTHON3" - "$legacy_path" <<'PY'
import json
import pathlib
import sys

try:
    payload = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
except Exception:
    raise SystemExit(1)
if not isinstance(payload, dict) or type(payload.get("schemaVersion")) is not int:
    raise SystemExit(1)
if payload["schemaVersion"] != 1 or not isinstance(payload.get("profiles"), list):
    raise SystemExit(1)
required_strings = ("id", "displayName", "kind", "baseURL", "model")
optional_strings = ("secretName", "customBodyTemplate", "customResponsePath")
allowed_kinds = {
    "openai_chat", "openai_responses", "anthropic_messages",
    "gemini_native", "ollama_native", "custom_http",
}
for profile in payload["profiles"]:
    if not isinstance(profile, dict):
        raise SystemExit(1)
    if any(not isinstance(profile.get(field), str) for field in required_strings):
        raise SystemExit(1)
    if profile["kind"] not in allowed_kinds:
        raise SystemExit(1)
    timeout = profile.get("timeoutSeconds")
    if isinstance(timeout, bool) or not isinstance(timeout, (int, float)):
        raise SystemExit(1)
    headers = profile.get("headers")
    if not isinstance(headers, dict) or any(
        not isinstance(key, str) or not isinstance(value, str)
        for key, value in headers.items()
    ):
        raise SystemExit(1)
    if not isinstance(profile.get("isDefault"), bool):
        raise SystemExit(1)
    if any(
        profile.get(field) is not None and not isinstance(profile.get(field), str)
        for field in optional_strings
    ):
        raise SystemExit(1)
raise SystemExit(0)
PY
}

knowtype_provider_storage_is_pre_v2_compatible() {
  local support_dir="${1:-$(knowtype_app_support_dir)}"
  local canonical_path="$support_dir/providers.v2.json"
  local snapshot_path="$support_dir/providers.legacy.json"
  local conflict_path=""

  if [[ -e "$canonical_path" || -L "$canonical_path" ||
        -e "$snapshot_path" || -L "$snapshot_path" ]]; then
    return 1
  fi
  if [[ -d "$support_dir" ]]; then
    conflict_path="$(find "$support_dir" -maxdepth 1 \
      \( -type f -o -type l \) \
      -name 'providers.legacy-conflict.*.json' -print -quit 2>/dev/null || true)"
    [[ -z "$conflict_path" ]] || return 1
  fi
  knowtype_legacy_provider_storage_is_compatible "$support_dir/providers.json"
}

knowtype_migrate_provider_storage_for_bundle() {
  local bundle_path="$1"
  local tool_path="${2:-${KNOWTYPE_PROVIDER_PROFILE_TOOL:-${KNOWTYPE_INPUTSOURCE_TOOL:-}}}"
  local output=""
  local status=""

  if [[ -z "$tool_path" ]] && declare -F knowtype_inputsource_tool >/dev/null; then
    local repo_root="${ROOT_DIR:-$(cd "$KNOWTYPE_INSTALLATION_LIB_DIR/../.." && pwd)}"
    tool_path="$(knowtype_inputsource_tool "$repo_root")"
  fi
  if [[ ! -x "$tool_path" ]]; then
    echo "error: provider profile helper is unavailable for generation-2 migration: $bundle_path" >&2
    return 1
  fi
  if ! output="$("$tool_path" migrate-provider-profiles 2>&1)"; then
    [[ -n "$output" ]] && printf '%s\n' "$output" >&2
    return 1
  fi
  [[ -n "$output" ]] && printf '%s\n' "$output"
  status="$(printf '%s\n' "$output" | awk -F= '/^provider\.migration\.status=/{print $2; exit}')"
  case "$status" in
    migrated|already_current|no_legacy_configuration|unmanaged)
      return 0
      ;;
    *)
      echo "error: provider profile migration returned an unknown status" >&2
      return 1
      ;;
  esac
}

knowtype_input_method_host_pids() {
  local pid command
  while read -r pid command; do
    [[ -n "${pid:-}" && -n "${command:-}" ]] || continue
    case "$command" in
      KnowTypeInputMethodApp|KnowTypeInputMethodApp\ *|*/KnowTypeInputMethodApp|*/KnowTypeInputMethodApp\ *)
        printf '%s\n' "$pid"
        ;;
    esac
  done < <(ps -axo pid=,command= 2>/dev/null)
}

knowtype_input_method_host_is_running() {
  local command
  while IFS= read -r command; do
    case "$command" in
      KnowTypeInputMethodApp|KnowTypeInputMethodApp\ *|*/KnowTypeInputMethodApp|*/KnowTypeInputMethodApp\ *)
        return 0
        ;;
    esac
  done < <(ps -axo command= 2>/dev/null)
  return 1
}

knowtype_settings_host_pids() {
  local pid command
  while read -r pid command; do
    [[ -n "${pid:-}" && -n "${command:-}" ]] || continue
    case "$command" in
      KnowTypeSettingsApp|KnowTypeSettingsApp\ *|*/KnowTypeSettingsApp|*/KnowTypeSettingsApp\ *|KnowTypeSettings|KnowTypeSettings\ *|*/KnowTypeSettings|*/KnowTypeSettings\ *)
        printf '%s\n' "$pid"
        ;;
    esac
  done < <(ps -axo pid=,command= 2>/dev/null)
}

knowtype_settings_host_is_running() {
  [[ -n "$(knowtype_settings_host_pids)" ]]
}

KNOWTYPE_HOST_STOP_STATUS="not-run"

knowtype_stop_input_method_host() {
  local force_kill="${1:-0}"
  if ! knowtype_input_method_host_is_running; then
    if [[ "$KNOWTYPE_HOST_STOP_STATUS" == "not-run" ]]; then
      KNOWTYPE_HOST_STOP_STATUS="not-running"
    fi
    return 0
  fi

  local pids=""
  pids="$(knowtype_input_method_host_pids | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
  if [[ -z "$pids" ]]; then
    KNOWTYPE_HOST_STOP_STATUS="unknown-running"
    return 0
  fi

  echo "Requesting KnowTypeInputMethodApp shutdown (SIGTERM): $pids"
  # shellcheck disable=SC2086
  kill -TERM $pids 2>/dev/null || true
  KNOWTYPE_HOST_STOP_STATUS="term-sent"

  local attempt
  for attempt in 1 2 3 4 5 6 7 8 9 10; do
    sleep 0.2
    if ! knowtype_input_method_host_is_running; then
      KNOWTYPE_HOST_STOP_STATUS="stopped"
      return 0
    fi
  done

  if [[ "$force_kill" == "1" ]]; then
    pids="$(knowtype_input_method_host_pids | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
    if [[ -n "$pids" ]]; then
      echo "Force-stopping KnowTypeInputMethodApp after TERM did not exit: $pids"
      # shellcheck disable=SC2086
      kill -KILL $pids 2>/dev/null || true
    fi
    KNOWTYPE_HOST_STOP_STATUS="kill-sent"
    for attempt in 1 2 3 4 5; do
      sleep 0.2
      if ! knowtype_input_method_host_is_running; then
        KNOWTYPE_HOST_STOP_STATUS="force-stopped"
        return 0
      fi
    done
  fi
}

knowtype_strip_lsregister_suffix() {
  local value="$1"
  value="${value% (0x*)}"
  printf '%s' "$value"
}

knowtype_expand_home_path() {
  local path="$1"
  case "$path" in
    "~")
      printf '%s' "$HOME"
      ;;
    "~/"*)
      printf '%s/%s' "$HOME" "${path#~/}"
      ;;
    *)
      printf '%s' "$path"
      ;;
  esac
}

knowtype_canonical_bundle_path() {
  local path="$1"
  path="$(knowtype_expand_home_path "$(knowtype_strip_lsregister_suffix "$path")")"
  if [[ -e "$path" ]]; then
    printf '%s/%s' "$(cd "$(dirname "$path")" && pwd -P)" "$(basename "$path")"
  else
    printf '%s' "$path"
  fi
}

knowtype_plist_value() {
  local key="$1"
  local plist="$2"
  local output
  if output="$(/usr/bin/plutil -extract "$key" raw -o - "$plist" 2>/dev/null)"; then
    printf '%s' "$output"
  fi
}

knowtype_bundle_short_version() {
  local bundle_path="$1"
  knowtype_plist_value "CFBundleShortVersionString" "$bundle_path/Contents/Info.plist"
}

knowtype_bundle_build_version() {
  local bundle_path="$1"
  knowtype_plist_value "CFBundleVersion" "$bundle_path/Contents/Info.plist"
}

knowtype_bundle_identifier() {
  local bundle_path="$1"
  knowtype_plist_value "CFBundleIdentifier" "$bundle_path/Contents/Info.plist"
}

knowtype_bundle_executable() {
  local bundle_path="$1"
  knowtype_plist_value "CFBundleExecutable" "$bundle_path/Contents/Info.plist"
}

KNOWTYPE_REMOVED_STALE_PREFPANE=0

knowtype_remove_stale_preferencepane_if_safe() {
  local bundle_path="${1:-$(knowtype_preferencepane_target_path)}"
  local dry_run="${2:-0}"
  KNOWTYPE_REMOVED_STALE_PREFPANE=0

  bundle_path="$(knowtype_expand_home_path "$bundle_path")"
  if [[ ! -e "$bundle_path" && ! -L "$bundle_path" ]]; then
    return 0
  fi

  local bundle_dir
  bundle_dir="$(dirname "$bundle_path")"
  if [[ -L "$bundle_dir" || -L "$bundle_path" || ! -d "$bundle_path" ||
        "$(basename "$bundle_path")" != "KnowType.prefPane" ]]; then
    echo "warning: skipping foreign or symlinked PreferencePane at $bundle_path" >&2
    return 0
  fi

  local bundle_id
  bundle_id="$(knowtype_bundle_identifier "$bundle_path")"
  if [[ "$bundle_id" != "$KNOWTYPE_PREFPANE_BUNDLE_ID" ]]; then
    echo "warning: skipping foreign PreferencePane at $bundle_path (CFBundleIdentifier=${bundle_id:-<missing>}, expected $KNOWTYPE_PREFPANE_BUNDLE_ID)" >&2
    return 0
  fi

  if [[ "$dry_run" == "1" ]]; then
    echo "[dry-run] Would remove stale retired KnowType.prefPane: $bundle_path"
  else
    rm -rf -- "$bundle_path"
    KNOWTYPE_REMOVED_STALE_PREFPANE=1
    echo "Removed stale retired KnowType.prefPane: $bundle_path"
  fi
}

knowtype_sanitize_backup_component() {
  local value="$1"
  value="${value:-unknown}"
  printf '%s' "$value" | LC_ALL=C sed 's/[^A-Za-z0-9._+-]/-/g'
}

knowtype_is_valid_backup_id() {
  local backup_id="$1"
  [[ -n "$backup_id" ]] || return 1
  [[ "$backup_id" != "." && "$backup_id" != ".." ]] || return 1
  [[ "$backup_id" != *"/"* ]] || return 1
  [[ "$backup_id" == "$(knowtype_sanitize_backup_component "$backup_id")" ]]
}

knowtype_discover_release_manifest() {
  local zip_path="$1"
  local extracted_root="$2"
  local candidate=""
  local count=0
  local manifest_path
  while IFS= read -r manifest_path; do
    [[ -n "$manifest_path" ]] || continue
    count=$((count + 1))
    if [[ -z "$candidate" ]]; then
      candidate="$manifest_path"
    fi
  done < <(find "$extracted_root" -maxdepth 4 -type f -name 'release-manifest.json' -print 2>/dev/null)

  if (( count > 1 )); then
    echo "error: release zip must contain exactly one release-manifest.json; found $count" >&2
    return 1
  fi
  if (( count == 1 )); then
    printf '%s' "$candidate"
    return 0
  fi

  local sibling
  sibling="$(dirname "$zip_path")/release-manifest.json"
  if [[ -f "$sibling" ]]; then
    printf '%s' "$sibling"
  fi
  return 0
}

knowtype_verify_bundle_codesign() {
  local bundle_path="$1"
  if ! command -v codesign >/dev/null 2>&1; then
    echo "error: codesign is required to verify bundle integrity: $bundle_path" >&2
    return 1
  fi

  local output
  if ! output="$(codesign --verify --deep --strict "$bundle_path" 2>&1)"; then
    echo "error: codesign --verify --deep --strict failed for: $bundle_path" >&2
    [[ -n "$output" ]] && printf '%s\n' "$output" >&2
    return 1
  fi
}

knowtype_json_escape() {
  local value="$1"
  KNOWTYPE_JSON_VALUE="$value" "$KNOWTYPE_PYTHON3" - <<'PY'
import json
import os
print(json.dumps(os.environ.get("KNOWTYPE_JSON_VALUE", ""))[1:-1])
PY
}

knowtype_write_json_file() {
  local output_path="$1"
  shift
  local directory
  directory="$(dirname "$output_path")"
  mkdir -p "$directory"
  KNOWTYPE_OUTPUT_PATH="$output_path" "$@" "$KNOWTYPE_PYTHON3" - <<'PY'
import json
import os

payload = json.loads(os.environ.get("KNOWTYPE_JSON_PAYLOAD", "{}"))
output_path = os.environ["KNOWTYPE_OUTPUT_PATH"]
tmp_path = f"{output_path}.tmp"
with open(tmp_path, "w", encoding="utf-8") as handle:
    json.dump(payload, handle, ensure_ascii=False, indent=2, sort_keys=True)
    handle.write("\n")
os.replace(tmp_path, output_path)
PY
}

knowtype_write_install_state() {
  local source="$1"
  local bundle_path="$2"
  local backup_id="$3"
  local git_commit="$4"
  local git_tag="$5"
  local release_manifest_digest="$6"
  local state_path
  state_path="$(knowtype_install_state_path)"

  local version
  local build
  local bundle_id
  version="$(knowtype_bundle_short_version "$bundle_path")"
  build="$(knowtype_bundle_build_version "$bundle_path")"
  bundle_id="$(knowtype_bundle_identifier "$bundle_path")"

  KNOWTYPE_JSON_PAYLOAD="$(
    KNOWTYPE_STATE_SOURCE="$source" \
    KNOWTYPE_STATE_INSTALLED_AT="$(knowtype_iso_timestamp)" \
    KNOWTYPE_STATE_VERSION="$version" \
    KNOWTYPE_STATE_BUILD="$build" \
    KNOWTYPE_STATE_GIT_COMMIT="$git_commit" \
    KNOWTYPE_STATE_GIT_TAG="$git_tag" \
    KNOWTYPE_STATE_BUNDLE_PATH="$bundle_path" \
    KNOWTYPE_STATE_PREVIOUS_BACKUP_ID="$backup_id" \
    KNOWTYPE_STATE_BUNDLE_ID="$bundle_id" \
    KNOWTYPE_STATE_MODE_ID="$KNOWTYPE_ACTIVE_INPUT_MODE_ID" \
    KNOWTYPE_STATE_RELEASE_MANIFEST_DIGEST="$release_manifest_digest" \
    "$KNOWTYPE_PYTHON3" - <<'PY'
import json
import os

def optional(name):
    value = os.environ.get(name, "")
    return value if value else None

payload = {
    "schemaVersion": 1,
    "installedAt": os.environ["KNOWTYPE_STATE_INSTALLED_AT"],
    "source": os.environ["KNOWTYPE_STATE_SOURCE"],
    "version": os.environ.get("KNOWTYPE_STATE_VERSION", ""),
    "build": os.environ.get("KNOWTYPE_STATE_BUILD", ""),
    "gitCommit": optional("KNOWTYPE_STATE_GIT_COMMIT"),
    "gitTag": optional("KNOWTYPE_STATE_GIT_TAG"),
    "bundlePath": os.environ["KNOWTYPE_STATE_BUNDLE_PATH"],
    "previousBackupID": optional("KNOWTYPE_STATE_PREVIOUS_BACKUP_ID"),
    "bundleIdentifier": os.environ.get("KNOWTYPE_STATE_BUNDLE_ID", ""),
    "modeID": os.environ.get("KNOWTYPE_STATE_MODE_ID", ""),
    "releaseManifestDigest": optional("KNOWTYPE_STATE_RELEASE_MANIFEST_DIGEST"),
}
print(json.dumps(payload, ensure_ascii=False))
PY
  )" knowtype_write_json_file "$state_path" env
}

knowtype_read_install_state_field() {
  local field="$1"
  local state_path
  state_path="$(knowtype_install_state_path)"
  [[ -f "$state_path" ]] || return 0
  KNOWTYPE_INSTALL_STATE_FIELD="$field" KNOWTYPE_INSTALL_STATE_PATH_VALUE="$state_path" "$KNOWTYPE_PYTHON3" - <<'PY'
import json
import os
path = os.environ["KNOWTYPE_INSTALL_STATE_PATH_VALUE"]
field = os.environ["KNOWTYPE_INSTALL_STATE_FIELD"]
try:
    with open(path, encoding="utf-8") as handle:
        value = json.load(handle).get(field)
except Exception:
    value = None
if value is not None:
    print(value)
PY
}

KNOWTYPE_CREATED_BACKUP_ID=""
KNOWTYPE_CREATED_BACKUP_DIR=""

knowtype_backup_has_app_artifact() {
  local backup_dir="$1"
  local archive_path="$backup_dir/KnowType.app.zip"
  local legacy_path="$backup_dir/KnowType.app"
  local has_archive=0
  local has_legacy=0

  if [[ -f "$archive_path" && ! -L "$archive_path" ]]; then
    has_archive=1
  elif [[ -e "$archive_path" || -L "$archive_path" ]]; then
    return 1
  fi
  if [[ -d "$legacy_path" && ! -L "$legacy_path" ]]; then
    has_legacy=1
  elif [[ -e "$legacy_path" || -L "$legacy_path" ]]; then
    return 1
  fi
  (( has_archive + has_legacy == 1 ))
}

knowtype_archive_bundle_to_zip() {
  local bundle_path="$1"
  local output_zip="$2"
  if [[ ! -x "$KNOWTYPE_DITTO" ]]; then
    echo "error: ditto is required to archive backup bundles: $output_zip" >&2
    return 1
  fi
  rm -f -- "$output_zip"
  "$KNOWTYPE_DITTO" -c -k --sequesterRsrc --keepParent "$bundle_path" "$output_zip"
}

knowtype_materialize_backup_artifacts() {
  local backup_dir="$1"
  local dest_dir="$2"
  [[ -d "$dest_dir" ]] || return 1

  if ! knowtype_backup_has_app_artifact "$backup_dir"; then
    echo "error: backup does not contain a valid KnowType.app archive or legacy bundle: $backup_dir" >&2
    return 1
  fi

  if [[ -f "$backup_dir/KnowType.app.zip" ]]; then
    if [[ ! -x "$KNOWTYPE_DITTO" ]] ||
       ! "$KNOWTYPE_DITTO" -x -k "$backup_dir/KnowType.app.zip" "$dest_dir"; then
      echo "error: could not extract KnowType.app.zip from backup: $backup_dir" >&2
      return 1
    fi
    rm -rf -- "$dest_dir/__MACOSX"
  else
    if ! cp -R "$backup_dir/KnowType.app" "$dest_dir/KnowType.app"; then
      echo "error: could not stage legacy KnowType.app from backup: $backup_dir" >&2
      return 1
    fi
  fi

  if [[ ! -d "$dest_dir/KnowType.app" || -L "$dest_dir/KnowType.app" ]]; then
    echo "error: materialized backup KnowType.app is missing or is a symlink: $backup_dir" >&2
    return 1
  fi
}

knowtype_create_install_backup() {
  local app_path="$1"
  local dry_run="${2:-0}"
  local keep_backups="${3:-$KNOWTYPE_DEFAULT_BACKUP_RETENTION}"
  KNOWTYPE_CREATED_BACKUP_ID=""
  KNOWTYPE_CREATED_BACKUP_DIR=""

  if [[ ! -d "$app_path" ]]; then
    return 0
  fi

  local app_bundle_id
  app_bundle_id="$(knowtype_bundle_identifier "$app_path")"
  if [[ "$app_bundle_id" != "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" ]]; then
    echo "warning: skipping backup of bundle with unexpected identity '${app_bundle_id:-<missing>}': $app_path" >&2
    return 0
  fi

  local version
  local build
  version="$(knowtype_bundle_short_version "$app_path")"
  build="$(knowtype_bundle_build_version "$app_path")"
  local backup_timestamp
  local version_component
  local build_component
  backup_timestamp="$(knowtype_backup_id_timestamp)"
  version_component="$(knowtype_sanitize_backup_component "$version")"
  build_component="$(knowtype_sanitize_backup_component "$build")"
  local backup_root
  local backup_dir
  backup_root="$(knowtype_backup_root_dir)"
  local backup_id
  backup_id="${backup_timestamp}-0000-${version_component}-${build_component}"
  backup_dir="$backup_root/$backup_id"

  if [[ "$dry_run" == "1" ]]; then
    echo "[dry-run] Would create install backup: $backup_dir"
    echo "[dry-run] Would back up app: $app_path"
    return 0
  fi

  if command -v codesign >/dev/null 2>&1 &&
     ! codesign --verify --deep --strict "$app_path" >/dev/null 2>&1; then
    echo "warning: existing KnowType.app failed codesign verification; skipping backup so recovery can proceed: $app_path" >&2
    return 0
  fi

  if ! mkdir -p "$backup_root"; then
    echo "warning: could not create backup root; skipping backup: $backup_root" >&2
    return 0
  fi

  backup_id=""
  backup_dir=""
  local counter=0
  local counter_component=""
  while (( counter < 100 )); do
    counter_component="$(printf '%04d' "$counter")"
    backup_id="${backup_timestamp}-${counter_component}-${version_component}-${build_component}"
    backup_dir="$backup_root/$backup_id"
    if mkdir "$backup_dir" 2>/dev/null; then
      break
    fi
    backup_id=""
    backup_dir=""
    counter=$((counter + 1))
  done
  if [[ -z "$backup_id" || -z "$backup_dir" ]]; then
    echo "warning: could not allocate a unique backup directory; skipping backup" >&2
    return 0
  fi

  if ! knowtype_archive_bundle_to_zip "$app_path" "$backup_dir/KnowType.app.zip"; then
    echo "warning: could not archive existing KnowType.app; skipping backup: $app_path" >&2
    rm -rf -- "$backup_dir"
    return 0
  fi

  local manifest_json=""
  if ! manifest_json="$(
    KNOWTYPE_BACKUP_ID="$backup_id" \
    KNOWTYPE_BACKUP_TIMESTAMP="$(knowtype_iso_timestamp)" \
    KNOWTYPE_BACKUP_VERSION="$version" \
    KNOWTYPE_BACKUP_BUILD="$build" \
    KNOWTYPE_BACKUP_SOURCE="$app_path" \
    KNOWTYPE_BACKUP_BUNDLE_ID="$app_bundle_id" \
    "$KNOWTYPE_PYTHON3" - <<'PY'
import json
import os

payload = {
    "backupID": os.environ["KNOWTYPE_BACKUP_ID"],
    "version": os.environ.get("KNOWTYPE_BACKUP_VERSION", ""),
    "build": os.environ.get("KNOWTYPE_BACKUP_BUILD", ""),
    "timestamp": os.environ["KNOWTYPE_BACKUP_TIMESTAMP"],
    "source": os.environ.get("KNOWTYPE_BACKUP_SOURCE", ""),
    "bundleIdentifier": os.environ.get("KNOWTYPE_BACKUP_BUNDLE_ID", ""),
    "appArchive": "KnowType.app.zip",
}
print(json.dumps(payload, ensure_ascii=False))
PY
  )" || ! KNOWTYPE_JSON_PAYLOAD="$manifest_json" knowtype_write_json_file "$backup_dir/manifest.json" env; then
    echo "warning: could not write backup manifest; skipping backup: $backup_dir" >&2
    rm -rf -- "$backup_dir"
    return 0
  fi

  KNOWTYPE_CREATED_BACKUP_ID="$backup_id"
  KNOWTYPE_CREATED_BACKUP_DIR="$backup_dir"
  echo "Created install backup: $backup_dir"
}

knowtype_backup_manifest_field() {
  local manifest_path="$1"
  local field="$2"
  [[ -f "$manifest_path" ]] || return 0
  KNOWTYPE_BACKUP_MANIFEST_PATH="$manifest_path" KNOWTYPE_BACKUP_MANIFEST_FIELD="$field" "$KNOWTYPE_PYTHON3" - <<'PY'
import json
import os

fallbacks = {
    "version": ("version", "sourceVersion"),
    "build": ("build", "sourceBuild"),
    "timestamp": ("timestamp", "createdAt"),
}
field = os.environ["KNOWTYPE_BACKUP_MANIFEST_FIELD"]
keys = fallbacks.get(field, (field,))
value = None
try:
    with open(os.environ["KNOWTYPE_BACKUP_MANIFEST_PATH"], encoding="utf-8") as handle:
        manifest = json.load(handle)
    if isinstance(manifest, dict):
        for key in keys:
            candidate = manifest.get(key)
            if candidate is not None and candidate != "":
                value = candidate
                break
except Exception:
    value = None
if value is not None:
    if isinstance(value, bool):
        print("true" if value else "false")
    else:
        print(value)
PY
}

KNOWTYPE_BACKUP_VALIDATION_STATUS=""

knowtype_validate_install_backup_for_restore() {
  local backup_dir="$1"
  local caller_materialized_dir="${2:-}"
  KNOWTYPE_BACKUP_VALIDATION_STATUS=""

  if ! knowtype_is_managed_backup_dir "$backup_dir"; then
    echo "error: backup directory or manifest identity is invalid: $backup_dir" >&2
    return 1
  fi

  local materialized_dir="$caller_materialized_dir"
  local owns_materialized_dir=0
  if [[ -z "$materialized_dir" ]]; then
    materialized_dir="$(mktemp -d "${TMPDIR:-/tmp}/knowtype-backup-validate.XXXXXX")" || return 1
    owns_materialized_dir=1
  fi

  local rc=0
  if ! knowtype_materialize_backup_artifacts "$backup_dir" "$materialized_dir"; then
    rc=1
  else
    local manifest_path="$backup_dir/manifest.json"
    local app_path="$materialized_dir/KnowType.app"
    local manifest_bundle_id manifest_version manifest_build
    manifest_bundle_id="$(knowtype_backup_manifest_field "$manifest_path" "bundleIdentifier")"
    manifest_version="$(knowtype_backup_manifest_field "$manifest_path" "version")"
    manifest_build="$(knowtype_backup_manifest_field "$manifest_path" "build")"

    if [[ -n "$manifest_bundle_id" && "$manifest_bundle_id" != "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" ]]; then
      echo "error: backup manifest has unexpected bundleIdentifier '$manifest_bundle_id': $manifest_path" >&2
      rc=1
    elif ! knowtype_validate_inputmethod_bundle_for_install "$app_path" 1; then
      rc=1
    else
      local actual_version actual_build
      actual_version="$(knowtype_bundle_short_version "$app_path")"
      actual_build="$(knowtype_bundle_build_version "$app_path")"
      if [[ -n "$manifest_version" && "$actual_version" != "$manifest_version" ]]; then
        echo "error: backup version mismatch: manifest='$manifest_version', bundle='${actual_version:-<missing>}'" >&2
        rc=1
      elif [[ -n "$manifest_build" && "$actual_build" != "$manifest_build" ]]; then
        echo "error: backup build mismatch: manifest='$manifest_build', bundle='${actual_build:-<missing>}'" >&2
        rc=1
      else
        KNOWTYPE_BACKUP_VALIDATION_STATUS="verified"
      fi
    fi
  fi

  if (( owns_materialized_dir == 1 )); then
    rm -rf -- "$materialized_dir"
  fi
  return "$rc"
}

knowtype_is_managed_backup_dir() {
  local backup_dir="$1"
  local backup_id
  backup_id="$(basename "$backup_dir")"
  knowtype_is_valid_backup_id "$backup_id" || return 1
  [[ "$backup_id" =~ ^[0-9]{8}T[0-9]{6}Z-[0-9]{4}- ]] || return 1
  knowtype_backup_has_app_artifact "$backup_dir" || return 1
  [[ -f "$backup_dir/manifest.json" ]] || return 1
  local manifest_id
  manifest_id="$(knowtype_backup_manifest_field "$backup_dir/manifest.json" "backupID")"
  [[ "$manifest_id" == "$backup_id" ]]
}

knowtype_archive_legacy_unpacked_backups() {
  local dry_run="${1:-0}"
  local backup_dir
  while IFS= read -r backup_dir; do
    [[ -n "$backup_dir" ]] || continue
    if [[ ! -d "$backup_dir/KnowType.app" || -L "$backup_dir/KnowType.app" || -e "$backup_dir/KnowType.app.zip" ]]; then
      continue
    fi
    if [[ "$dry_run" == "1" ]]; then
      echo "[dry-run] Would archive legacy unpacked install backup: $backup_dir"
      continue
    fi

    if ! knowtype_archive_bundle_to_zip "$backup_dir/KnowType.app" "$backup_dir/KnowType.app.zip.tmp"; then
      rm -f -- "$backup_dir/KnowType.app.zip.tmp"
      echo "warning: could not archive legacy unpacked backup; leaving in place: $backup_dir" >&2
      continue
    fi
    knowtype_unregister_launchservices_path "$backup_dir/KnowType.app" 0 >/dev/null || true
    mv "$backup_dir/KnowType.app.zip.tmp" "$backup_dir/KnowType.app.zip"
    rm -rf -- "$backup_dir/KnowType.app"
    echo "Archived legacy unpacked install backup: $backup_dir"
  done < <(knowtype_list_managed_backup_dirs)
}

knowtype_list_managed_backup_dirs() {
  local backup_root
  backup_root="$(knowtype_backup_root_dir)"
  [[ -d "$backup_root" ]] || return 0
  local backup_dir
  while IFS= read -r backup_dir; do
    [[ -n "$backup_dir" ]] || continue
    if knowtype_is_managed_backup_dir "$backup_dir"; then
      printf '%s\n' "$backup_dir"
    fi
  done < <(find "$backup_root" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null) | LC_ALL=C sort -r
}

knowtype_prune_install_backups() {
  local keep_backups="${1:-$KNOWTYPE_DEFAULT_BACKUP_RETENTION}"
  local dry_run="${2:-0}"
  [[ "$keep_backups" =~ ^[0-9]+$ ]] || keep_backups="$KNOWTYPE_DEFAULT_BACKUP_RETENTION"

  local index=0
  while IFS= read -r backup_dir; do
    [[ -n "$backup_dir" ]] || continue
    index=$((index + 1))
    if (( index <= keep_backups )); then
      continue
    fi
    if [[ "$dry_run" == "1" ]]; then
      echo "[dry-run] Would prune old install backup: $backup_dir"
    else
      rm -rf -- "$backup_dir"
      echo "Pruned old install backup: $backup_dir"
    fi
  done < <(knowtype_list_managed_backup_dirs)
}

knowtype_latest_backup_dir() {
  knowtype_list_managed_backup_dirs | head -n 1
}

knowtype_backup_dir_for_id() {
  local backup_id="$1"
  if ! knowtype_is_valid_backup_id "$backup_id"; then
    return 1
  fi
  local backup_dir
  backup_dir="$(knowtype_backup_root_dir)/$backup_id"
  if [[ -d "$backup_dir" ]] && knowtype_is_managed_backup_dir "$backup_dir"; then
    printf '%s\n' "$backup_dir"
    return 0
  fi
  return 1
}

knowtype_validate_inputmethod_bundle_for_install() {
  local bundle_path="$1"
  local verify_codesign="${2:-1}"
  if [[ ! -d "$bundle_path" ]]; then
    echo "error: KnowType.app bundle is missing: $bundle_path" >&2
    return 1
  fi
  if ! knowtype_bundle_matches_inputmethod_identity "$bundle_path"; then
    echo "error: bundle does not match KnowType input-method identity: $bundle_path" >&2
    return 1
  fi
  local visible_mode_ids
  if ! visible_mode_ids="$(knowtype_bundle_visible_input_mode_ids "$bundle_path")"; then
    visible_mode_ids=""
  fi
  local visible_mode_count
  visible_mode_count="$(printf '%s\n' "$visible_mode_ids" | awk 'NF { count++ } END { print count + 0 }')"
  local visible_mode_id
  visible_mode_id="$(printf '%s\n' "$visible_mode_ids" | sed -n '1p')"
  if [[ -z "$visible_mode_id" || "$visible_mode_id" == "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" ]]; then
    echo "error: input-method bundle does not declare a menu-visible input mode: $bundle_path" >&2
    return 1
  fi
  if [[ "$visible_mode_count" != "1" ]]; then
    echo "error: input-method bundle declares $visible_mode_count menu-visible input modes (expected exactly one '$KNOWTYPE_ACTIVE_INPUT_MODE_ID'): $bundle_path" >&2
    return 1
  fi
  if [[ "$visible_mode_id" != "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" ]]; then
    echo "error: input-method bundle declares unsupported menu-visible input mode '$visible_mode_id' (expected '$KNOWTYPE_ACTIVE_INPUT_MODE_ID'): $bundle_path" >&2
    return 1
  fi
  if [[ ! -x "$bundle_path/Contents/MacOS/KnowTypeInputMethodApp" ]]; then
    echo "error: input-method executable is missing or not executable in: $bundle_path" >&2
    return 1
  fi
  if [[ ! -f "$bundle_path/Contents/Frameworks/librime.1.dylib" ]]; then
    echo "error: bundled Rime dylib is missing in: $bundle_path" >&2
    return 1
  fi
  if [[ ! -d "$bundle_path/Contents/Resources/rime-data" ]]; then
    echo "error: bundled Rime data directory is missing in: $bundle_path" >&2
    return 1
  fi
  if [[ "$verify_codesign" == "1" ]]; then
    knowtype_verify_bundle_codesign "$bundle_path"
  fi
}

knowtype_replace_local_inputmethod_bundle_atomically() {
  local source_path="$1"
  local target_path="$2"
  local verify_codesign="${3:-1}"
  local target_dir
  local staged_root=""
  local previous_root=""

  knowtype_validate_inputmethod_bundle_for_install "$source_path" "$verify_codesign" || return 1

  target_dir="$(dirname "$target_path")"
  mkdir -p "$target_dir" || return 1

  if [[ -e "$target_path" || -L "$target_path" ]]; then
    if [[ -L "$target_path" ]]; then
      echo "error: refusing to replace symlinked input-method target: $target_path" >&2
      return 1
    fi
    local existing_bundle_id
    existing_bundle_id="$(knowtype_bundle_identifier "$target_path")"
    if [[ -n "$existing_bundle_id" && "$existing_bundle_id" != "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" ]]; then
      echo "error: refusing to replace foreign input-method bundle ($existing_bundle_id): $target_path" >&2
      return 1
    fi
  fi

  staged_root="$(mktemp -d "$target_dir/.KnowType.app.install.XXXXXX")" || return 1
  if ! cp -R "$source_path" "$staged_root/KnowType.app"; then
    rm -rf -- "$staged_root"
    echo "error: could not stage KnowType.app before replacement" >&2
    return 1
  fi

  if [[ -e "$target_path" || -L "$target_path" ]]; then
    previous_root="$(mktemp -d "$target_dir/.KnowType.app.previous.XXXXXX")" || {
      rm -rf -- "$staged_root"
      return 1
    }
    if ! mv "$target_path" "$previous_root/KnowType.app"; then
      rm -rf -- "$staged_root" "$previous_root"
      echo "error: could not move previous KnowType.app aside for atomic replacement" >&2
      return 1
    fi
  fi

  if ! mv "$staged_root/KnowType.app" "$target_path"; then
    if [[ -n "$previous_root" && -d "$previous_root/KnowType.app" && ! -e "$target_path" ]]; then
      mv "$previous_root/KnowType.app" "$target_path" 2>/dev/null || true
    fi
    rm -rf -- "$staged_root" "$previous_root"
    echo "error: could not publish staged KnowType.app; restored previous bundle when available" >&2
    return 1
  fi

  rm -rf -- "$staged_root" "$previous_root"
}

knowtype_plistbuddy_value() {
  local key_path="$1"
  local plist="$2"
  local output
  if [[ -x "$KNOWTYPE_PLIST_BUDDY" ]] &&
     output="$("$KNOWTYPE_PLIST_BUDDY" -c "Print $key_path" "$plist" 2>/dev/null)"; then
    printf '%s' "$output"
  fi
}

knowtype_bundle_visible_input_mode_ids() {
  local bundle_path="$1"
  local info_plist="$bundle_path/Contents/Info.plist"
  [[ -f "$info_plist" ]] || return 1

  local index=0
  local found=0
  local mode_id
  while :; do
    mode_id="$(knowtype_plistbuddy_value ":ComponentInputModeDict:tsVisibleInputModeOrderedArrayKey:$index" "$info_plist")"
    if [[ -z "$mode_id" ]]; then
      break
    fi
    if [[ "$(knowtype_plistbuddy_value ":ComponentInputModeDict:tsInputModeListKey:$mode_id:TISInputSourceID" "$info_plist")" != "$mode_id" ]]; then
      return 1
    fi
    printf '%s\n' "$mode_id"
    found=1
    index=$((index + 1))
  done
  [[ "$found" == "1" ]]
}

knowtype_bundle_visible_input_mode_id() {
  local bundle_path="$1"
  knowtype_bundle_visible_input_mode_ids "$bundle_path" | sed -n '1p'
}

knowtype_bundle_matches_inputmethod_identity() {
  local bundle_path="$1"
  local info_plist="$bundle_path/Contents/Info.plist"
  [[ -f "$info_plist" ]] || return 1

  local bundle_id
  local parent_source_id
  bundle_id="$(knowtype_plist_value "CFBundleIdentifier" "$info_plist")"
  parent_source_id="$(knowtype_plist_value "TISInputSourceID" "$info_plist")"

  if [[ "$bundle_id" == "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" ||
        "$parent_source_id" == "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" ||
        "$parent_source_id" == "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" ]]; then
    return 0
  fi

  local mode_id
  for mode_id in "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" "${KNOWTYPE_LEGACY_INPUT_MODE_IDS[@]}"; do
    if [[ "$(knowtype_plistbuddy_value ":ComponentInputModeDict:tsInputModeListKey:$mode_id:TISInputSourceID" "$info_plist")" == "$mode_id" ]]; then
      return 0
    fi
  done
  return 1
}

knowtype_find_local_inputmethod_bundle_paths() {
  local target_dir
  target_dir="$(knowtype_inputmethod_target_dir)"
  [[ -d "$target_dir" ]] || return 0

  while IFS= read -r bundle_path; do
    [[ -n "$bundle_path" ]] || continue
    if knowtype_bundle_matches_inputmethod_identity "$bundle_path"; then
      knowtype_canonical_bundle_path "$bundle_path"
      printf '\n'
    fi
  done < <(find "$target_dir" -maxdepth 1 \( -type d -o -type l \) -name '*.app' -print 2>/dev/null | sort)
}

knowtype_is_safe_local_inputmethod_bundle_path() {
  local bundle_path="$1"
  local target_dir
  local canonical_dir
  local canonical_path
  target_dir="$(knowtype_inputmethod_target_dir)"
  canonical_dir="$(knowtype_canonical_bundle_path "$target_dir")"
  canonical_path="$(knowtype_canonical_bundle_path "$bundle_path")"

  [[ -d "$bundle_path" ]] || return 1
  [[ "$(dirname "$canonical_path")" == "$canonical_dir" ]] || return 1
  [[ "$canonical_path" == *.app ]] || return 1
  knowtype_bundle_matches_inputmethod_identity "$bundle_path"
}

knowtype_remove_local_inputmethod_bundle_if_safe() {
  local bundle_path="$1"
  local dry_run="${2:-0}"
  if ! knowtype_is_safe_local_inputmethod_bundle_path "$bundle_path"; then
    echo "error: unsafe non-local KnowType bundle path; refusing to remove or replace: $bundle_path" >&2
    return 1
  fi

  if [[ "$dry_run" == "1" ]]; then
    echo "[dry-run] Would remove local KnowType bundle: $bundle_path"
  else
    rm -rf -- "$bundle_path"
    echo "Removed local KnowType bundle: $bundle_path"
  fi
}

knowtype_parse_launchservices_paths_for_identity() {
  local target_id="${1:-$KNOWTYPE_PARENT_INPUT_SOURCE_ID}"
  awk -v id="$target_id" '
    function flush_record() {
      if (in_bundle && current_id == id && current_path != "") {
        if (!(current_path in seen)) {
          seen[current_path] = 1
          print current_path
        }
      }
      current_path = ""
      current_id = ""
    }
    {
      line = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      lower = tolower(line)
      if (line ~ /^--------/) {
        flush_record()
        in_bundle = 0
        next
      }
      if (line ~ /^bundle id:/) {
        flush_record()
        in_bundle = 1
        next
      }
      if (line !~ /^canonical id:/ && lower ~ /^[a-z][a-z ]* id:/) {
        flush_record()
        in_bundle = 0
        next
      }
      if (!in_bundle) {
        next
      }
      if (line ~ /^path:/) {
        value = line
        sub(/^path:[[:space:]]*/, "", value)
        current_path = value
      } else if (line ~ /^identifier:/) {
        value = line
        sub(/^identifier:[[:space:]]*/, "", value)
        sub(/[[:space:]]*\(0x[[:xdigit:]]+\)$/, "", value)
        current_id = value
      }
    }
    END {
      flush_record()
    }
  '
}

knowtype_launchservices_paths_for_identity() {
  [[ -x "$KNOWTYPE_LSREGISTER" ]] || return 0

  "$KNOWTYPE_LSREGISTER" -dump 2>/dev/null | knowtype_parse_launchservices_paths_for_identity "$KNOWTYPE_PARENT_INPUT_SOURCE_ID"
}

knowtype_unregister_launchservices_path() {
  local bundle_path="$1"
  local dry_run="${2:-0}"
  local unregister_path
  [[ -x "$KNOWTYPE_LSREGISTER" ]] || return 0
  unregister_path="$(knowtype_expand_home_path "$(knowtype_strip_lsregister_suffix "$bundle_path")")"
  [[ -n "$unregister_path" ]] || return 0

  if [[ "$dry_run" == "1" ]]; then
    echo "[dry-run] Would unregister LaunchServices record: $unregister_path"
  else
    "$KNOWTYPE_LSREGISTER" -u "$unregister_path" 2>/dev/null || true
    echo "Unregistered LaunchServices record: $unregister_path"
  fi
}

knowtype_register_launchservices_path() {
  local bundle_path="$1"
  local dry_run="${2:-0}"
  [[ -x "$KNOWTYPE_LSREGISTER" && -d "$bundle_path" ]] || return 0

  if [[ "$dry_run" == "1" ]]; then
    echo "[dry-run] Would register LaunchServices record: $bundle_path"
  else
    "$KNOWTYPE_LSREGISTER" -f "$bundle_path" 2>/dev/null || true
  fi
}

knowtype_unregister_launchservices_records_except() {
  local keep_path="$1"
  local dry_run="${2:-0}"
  local canonical_keep=""
  if [[ -n "$keep_path" ]]; then
    canonical_keep="$(knowtype_canonical_bundle_path "$keep_path")"
  fi

  while IFS= read -r bundle_path; do
    [[ -n "$bundle_path" ]] || continue
    local canonical_path
    canonical_path="$(knowtype_canonical_bundle_path "$bundle_path")"
    if [[ -n "$canonical_keep" && "$canonical_path" == "$canonical_keep" ]]; then
      continue
    fi
    knowtype_unregister_launchservices_path "$bundle_path" "$dry_run"
  done < <(knowtype_launchservices_paths_for_identity)
}

knowtype_cleanup_local_duplicate_bundles_except() {
  local keep_path="$1"
  local dry_run="${2:-0}"
  local canonical_keep=""
  if [[ -n "$keep_path" ]]; then
    canonical_keep="$(knowtype_canonical_bundle_path "$keep_path")"
  fi

  while IFS= read -r bundle_path; do
    [[ -n "$bundle_path" ]] || continue
    local canonical_path
    canonical_path="$(knowtype_canonical_bundle_path "$bundle_path")"
    if [[ -n "$canonical_keep" && "$canonical_path" == "$canonical_keep" ]]; then
      continue
    fi
    knowtype_unregister_launchservices_path "$bundle_path" "$dry_run"
    knowtype_remove_local_inputmethod_bundle_if_safe "$bundle_path" "$dry_run"
  done < <(knowtype_find_local_inputmethod_bundle_paths)
}

knowtype_count_nonempty_lines() {
  awk 'NF { count += 1 } END { print count + 0 }'
}
