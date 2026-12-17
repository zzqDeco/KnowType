#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
source "$ROOT_DIR/scripts/lib/inputsource-ids.sh"

usage() {
  cat <<'EOF'
Usage: scripts/smoke-inputmethod-install.sh

Runs deterministic install/profile smoke checks without installing KnowType,
selecting an input source, or installing a configuration profile.

Options:
  -h, --help  Show this help.
EOF
}

while (($# > 0)); do
  case "$1" in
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

SMOKE_TEMP_DIRS=()
cleanup_smoke_temp_dirs() {
  local exit_code=$?
  set +e
  local dir
  for dir in ${SMOKE_TEMP_DIRS[@]+"${SMOKE_TEMP_DIRS[@]}"}; do
    [[ -n "$dir" && -d "$dir" ]] && rm -rf "$dir"
  done
  exit "$exit_code"
}
trap cleanup_smoke_temp_dirs EXIT

make_smoke_temp_dir() {
  local prefix="$1"
  local var_name="$2"
  local dir
  dir="$(mktemp -d "${TMPDIR:-/tmp}/${prefix}.XXXXXX")"
  SMOKE_TEMP_DIRS+=("$dir")
  printf -v "$var_name" '%s' "$dir"
}

die() {
  echo "error: $*" >&2
  exit 1
}

assert_equals() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  if [[ "$actual" != "$expected" ]]; then
    die "$label expected '$expected' but found '$actual'"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    die "$label did not contain '$needle'"
  fi
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    die "$label unexpectedly contained '$needle'"
  fi
}

assert_file() {
  local path="$1"
  [[ -f "$path" ]] || die "missing file: $path"
}

assert_dir() {
  local path="$1"
  [[ -d "$path" ]] || die "missing directory: $path"
}

plist_read() {
  local key_path="$1"
  local plist_path="$2"
  "$PLIST_BUDDY" -c "Print $key_path" "$plist_path"
}

codesign_value() {
  local key="$1"
  local details="$2"
  printf '%s\n' "$details" |
    awk -F= -v key="$key" '$1 == key { print substr($0, index($0, "=") + 1); exit }'
}

codesign_requirement() {
  local bundle_path="$1"
  local output
  local requirement
  output="$(codesign -dr - "$bundle_path" 2>&1 || true)"
  requirement="$(
    printf '%s\n' "$output" |
      sed -n 's/^designated => //p' |
      head -n 1
  )"
  if [[ -z "$requirement" ]]; then
    requirement="$(
      printf '%s\n' "$output" |
        sed -n 's/^# designated => //p' |
        head -n 1
    )"
  fi
  if [[ -z "$requirement" ]]; then
    local details
    local cd_hash
    details="$(codesign -dvvv "$bundle_path" 2>&1 || true)"
    cd_hash="$(codesign_value "CDHash" "$details")"
    if [[ -n "$cd_hash" ]]; then
      requirement="cdhash H\"$cd_hash\""
    fi
  fi
  printf '%s' "$requirement"
}

if [[ ! -x "$PLIST_BUDDY" ]]; then
  die "PlistBuddy is unavailable at $PLIST_BUDDY"
fi

while IFS= read -r script_path; do
  bash -n "$script_path"
done < <(find "$ROOT_DIR/scripts" -type f -name '*.sh' | sort)

help_scripts=(
  "$ROOT_DIR/scripts/accept-inputmethod-local.sh"
  "$ROOT_DIR/scripts/build-inputmethod-bundle.sh"
  "$ROOT_DIR/scripts/create-local-system-policy-profile.sh"
  "$ROOT_DIR/scripts/diagnose-inputmethod.sh"
  "$ROOT_DIR/scripts/install-inputmethod.sh"
  "$ROOT_DIR/scripts/package-dmg.sh"
  "$ROOT_DIR/scripts/package-release.sh"
  "$ROOT_DIR/scripts/perf-input-hotpath.sh"
  "$ROOT_DIR/scripts/repair-inputmethod-selection.sh"
  "$ROOT_DIR/scripts/rollback-inputmethod.sh"
  "$ROOT_DIR/scripts/select-inputmethod.sh"
  "$ROOT_DIR/scripts/uninstall-inputmethod.sh"
)

for script_path in "${help_scripts[@]}"; do
  bash "$script_path" --help >/dev/null
done

source "$ROOT_DIR/scripts/lib/inputsource-tool.sh"
declare -F knowtype_inputsource_tool >/dev/null ||
  die "scripts/lib/inputsource-tool.sh did not load knowtype_inputsource_tool"
source "$ROOT_DIR/scripts/lib/diagnostics-tool.sh"
declare -F knowtype_diagnostics_tool >/dev/null ||
  die "scripts/lib/diagnostics-tool.sh did not load knowtype_diagnostics_tool"
source "$ROOT_DIR/scripts/lib/inputmethod-installation.sh"
declare -F knowtype_find_local_inputmethod_bundle_paths >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load duplicate discovery helpers"
declare -F knowtype_remove_local_inputmethod_bundle_if_safe >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load safe removal helpers"
declare -F knowtype_replace_local_inputmethod_bundle_atomically >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load atomic bundle replacement helper"
declare -F knowtype_remove_stale_preferencepane_if_safe >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load stale PreferencePane cleanup helper"
declare -F knowtype_validate_install_backup_for_restore >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load backup validation helper"
declare -F knowtype_legacy_provider_storage_is_compatible >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load legacy provider validation helpers"
declare -F knowtype_provider_storage_is_pre_v2_compatible >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load provider storage compatibility helpers"
declare -F knowtype_migrate_provider_storage_for_bundle >/dev/null ||
  die "scripts/lib/inputmethod-installation.sh did not load provider storage migration helpers"

# Verify lsregister awk parser scopes records and preserves colons in paths.
ls_parsed="$(
  knowtype_parse_launchservices_paths_for_identity "com.knowtype.inputmethod.KnowType" <<'EOF'
--------------------------------------------------------------------------------
bundle id: Other (0x1)
    path: /Applications/Other.app
    canonical id: com.other.app
--------------------------------------------------------------------------------
plugin id: com.knowtype.inputmethod.KnowType (0x2)
    path: /Applications/Other.app/Contents/PlugIns/Fake.appex
    identifier: com.knowtype.inputmethod.KnowType
--------------------------------------------------------------------------------
claim id: 0x3
    identifier: com.knowtype.inputmethod.KnowType
--------------------------------------------------------------------------------
bundle id: KnowType (0x4)
    canonical id: com.knowtype.inputmethod.knowtype
    identifier: com.knowtype.inputmethod.KnowType (0x123)
    path: /Volumes/path:/KnowType.app (0x456)
claim id: 0x5
    identifier: com.unrelated.claim
EOF
)"
assert_equals "/Volumes/path:/KnowType.app (0x456)" "$ls_parsed" "lsregister awk parser scoping"

provider_tool_path="$(CONFIGURATION=debug knowtype_inputsource_tool "$ROOT_DIR" "$ROOT_DIR/scripts")"
diagnostics_tool_path="$(CONFIGURATION=debug knowtype_diagnostics_tool "$ROOT_DIR" "$ROOT_DIR/scripts")"
export KNOWTYPE_INPUTSOURCE_TOOL="$provider_tool_path"
export KNOWTYPE_DIAGNOSTICS_TOOL="$diagnostics_tool_path"

make_smoke_temp_dir "knowtype-legacy-provider-validation" legacy_validation_root
printf '%s\n' '{"schemaVersion":1,"profiles":[]}' >"$legacy_validation_root/valid.json"
printf '%s\n' '{"schemaVersion":2,"profiles":[]}' >"$legacy_validation_root/future.json"
printf '%s\n' '{"schemaVersion":true,"profiles":[]}' >"$legacy_validation_root/bool.json"
printf '%s\n' '{"schemaVersion":1,"profiles":[{}]}' >"$legacy_validation_root/incomplete.json"
knowtype_legacy_provider_storage_is_compatible "$legacy_validation_root/valid.json" ||
  die "legacy provider validation rejected a valid schema-v1 envelope"
for invalid_legacy_path in \
  "$legacy_validation_root/future.json" \
  "$legacy_validation_root/bool.json" \
  "$legacy_validation_root/incomplete.json"; do
  if knowtype_legacy_provider_storage_is_compatible "$invalid_legacy_path"; then
    die "legacy provider validation accepted incompatible metadata: $invalid_legacy_path"
  fi
done

pre_v2_storage_root="$legacy_validation_root/storage"
mkdir -p "$pre_v2_storage_root"
knowtype_provider_storage_is_pre_v2_compatible "$pre_v2_storage_root" ||
  die "pre-v2 provider compatibility rejected empty storage"
cp "$legacy_validation_root/valid.json" "$pre_v2_storage_root/providers.json"
knowtype_provider_storage_is_pre_v2_compatible "$pre_v2_storage_root" ||
  die "pre-v2 provider compatibility rejected a valid legacy envelope"
printf '{}\n' >"$pre_v2_storage_root/providers.v2.json"
if knowtype_provider_storage_is_pre_v2_compatible "$pre_v2_storage_root"; then
  die "pre-v2 provider compatibility accepted canonical metadata"
fi
rm -f "$pre_v2_storage_root/providers.v2.json"
printf '{}\n' >"$pre_v2_storage_root/providers.legacy.json"
if knowtype_provider_storage_is_pre_v2_compatible "$pre_v2_storage_root"; then
  die "pre-v2 provider compatibility accepted an interrupted migration snapshot"
fi
rm -f "$pre_v2_storage_root/providers.legacy.json"
printf '{}\n' >"$pre_v2_storage_root/providers.legacy-conflict.interrupted.json"
if knowtype_provider_storage_is_pre_v2_compatible "$pre_v2_storage_root"; then
  die "pre-v2 provider compatibility accepted an interrupted migration claim"
fi
rm -rf "$legacy_validation_root"

make_smoke_temp_dir "knowtype-manifest-smoke" manifest_smoke_root
mkdir -p "$manifest_smoke_root/one" "$manifest_smoke_root/two"
printf '{}\n' >"$manifest_smoke_root/one/release-manifest.json"
printf '{}\n' >"$manifest_smoke_root/two/release-manifest.json"
if manifest_error="$(knowtype_discover_release_manifest "$manifest_smoke_root/release.zip" "$manifest_smoke_root" 2>&1 >/dev/null)"; then
  die "release manifest discovery accepted multiple manifests"
fi
assert_contains "$manifest_error" "exactly one release-manifest.json" "release manifest ambiguity output"
rm -rf "$manifest_smoke_root/two"
manifest_path="$(knowtype_discover_release_manifest "$manifest_smoke_root/release.zip" "$manifest_smoke_root")"
assert_equals "$manifest_smoke_root/one/release-manifest.json" "$manifest_path" "single release manifest discovery"
rm -rf "$manifest_smoke_root"

smoke_short_version="9.8.7"
smoke_build_version="987"
bundle_path="$(bash "$ROOT_DIR/scripts/build-inputmethod-bundle.sh" --version "$smoke_short_version" --build "$smoke_build_version")"
assert_equals "$ROOT_DIR/dist/KnowType.app" "$bundle_path" "bundle path"
assert_dir "$bundle_path"
assert_file "$bundle_path/Contents/Info.plist"
assert_file "$bundle_path/Contents/MacOS/KnowTypeInputMethodApp"
[[ -x "$bundle_path/Contents/MacOS/KnowTypeInputMethodApp" ]] ||
  die "input-method executable is not executable"
assert_dir "$bundle_path/Contents/Resources/KnowType_KnowTypeSettingsUI.bundle"
[[ ! -e "$bundle_path/Contents/Resources/KnowType_KnowTypeInputMethodTests.bundle" ]] ||
  die "unexpected SwiftPM test resource bundle packaged in KnowType.app: KnowType_KnowTypeInputMethodTests.bundle"
assert_file "$bundle_path/Contents/Resources/KnowTypeInputMethodIcon.tiff"
assert_file "$bundle_path/Contents/Frameworks/librime.1.dylib"
assert_dir "$bundle_path/Contents/Resources/rime-data"
assert_file "$bundle_path/Contents/Resources/rime-data/pinyin_simp.schema.yaml"
assert_file "$bundle_path/Contents/Resources/rime-data/pinyin_simp.dict.yaml"
assert_equals "com.knowtype.inputmethod.KnowType" \
  "$(plist_read ":CFBundleIdentifier" "$bundle_path/Contents/Info.plist")" \
  "CFBundleIdentifier"
assert_equals "$KNOWTYPE_PARENT_INPUT_SOURCE_ID" \
  "$(plist_read ":TISInputSourceID" "$bundle_path/Contents/Info.plist")" \
  "parent TISInputSourceID"
assert_equals "com.knowtype.inputmethod.KnowType.Hans" "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" "visible active input mode id"
assert_equals "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" \
  "$(plist_read ":ComponentInputModeDict:tsInputModeListKey:$KNOWTYPE_ACTIVE_INPUT_MODE_ID:TISInputSourceID" "$bundle_path/Contents/Info.plist")" \
  "visible mode TISInputSourceID"
assert_equals "zh-Hans" \
  "$(plist_read ":ComponentInputModeDict:tsInputModeListKey:$KNOWTYPE_ACTIVE_INPUT_MODE_ID:TISIntendedLanguage" "$bundle_path/Contents/Info.plist")" \
  "visible mode intended language"
assert_equals "true" \
  "$(plist_read ":ComponentInputModeDict:tsInputModeListKey:$KNOWTYPE_ACTIVE_INPUT_MODE_ID:tsInputModeIsVisibleKey" "$bundle_path/Contents/Info.plist")" \
  "visible mode is visible"
assert_equals "$KNOWTYPE_ACTIVE_INPUT_MODE_ID" \
  "$(plist_read ":ComponentInputModeDict:tsVisibleInputModeOrderedArrayKey:0" "$bundle_path/Contents/Info.plist")" \
  "visible input mode order"
assert_equals "KnowTypeInputMethodApp" \
  "$(plist_read ":CFBundleExecutable" "$bundle_path/Contents/Info.plist")" \
  "CFBundleExecutable"
assert_equals "$smoke_short_version" \
  "$(plist_read ":CFBundleShortVersionString" "$bundle_path/Contents/Info.plist")" \
  "input-method short version override"
assert_equals "$smoke_build_version" \
  "$(plist_read ":CFBundleVersion" "$bundle_path/Contents/Info.plist")" \
  "input-method build version override"
assert_equals "2" \
  "$(plist_read ":KnowTypeProviderProfileStorageGeneration" "$bundle_path/Contents/Info.plist")" \
  "provider profile storage generation"

# Run the Rime runtime check from the repository SwiftPM executable, not the
# packaged app bundle. macOS may SIGKILL a second IMK app process with the same
# bundle id while the installed input-method host is already running.
(
  cd "$ROOT_DIR"
  swift run --package-path "$ROOT_DIR" --quiet KnowTypeInputMethodApp --knowtype-rime-smoke
) >/dev/null ||
  die "Rime runtime smoke failed"

make_smoke_temp_dir "knowtype-install-state-smoke" install_state_tmp
fake_input_dir="$install_state_tmp/Input Methods"
fake_prefpane_dir="$install_state_tmp/PreferencePanes"
fake_support_dir="$install_state_tmp/Application Support/KnowType"
mkdir -p "$fake_input_dir" "$fake_prefpane_dir" "$fake_support_dir"
cp -R "$bundle_path" "$fake_input_dir/KnowType.app"

migration_support_dir="$install_state_tmp/provider-migration"
mkdir -p "$migration_support_dir"
legacy_provider_fixture='{"schemaVersion":1,"profiles":[]}'
printf '%s\n' "$legacy_provider_fixture" >"$migration_support_dir/providers.json"
migration_output="$({
  KNOWTYPE_APP_SUPPORT_DIR="$migration_support_dir" \
    knowtype_migrate_provider_storage_for_bundle "$bundle_path" "$provider_tool_path"
})"
assert_contains "$migration_output" "provider.migration.status=migrated" "provider migration CLI output"
migration_revision="$(printf '%s\n' "$migration_output" | awk -F= '/^provider\.migration\.revision=/{print $2; exit}')"
[[ "$migration_revision" =~ ^[0-9]+$ ]] || die "provider migration CLI did not report a revision"
assert_file "$migration_support_dir/providers.v2.json"
assert_file "$migration_support_dir/providers.legacy.json"
rollback_output="$({
  KNOWTYPE_APP_SUPPORT_DIR="$migration_support_dir" \
    "$provider_tool_path" rollback-provider-profile-migration --expected-revision "$migration_revision"
})"
assert_contains "$rollback_output" "provider.migration.rollback=ok" "provider migration rollback CLI output"
[[ ! -e "$migration_support_dir/providers.v2.json" ]] || die "provider migration rollback left canonical metadata"
assert_equals "$legacy_provider_fixture" "$(cat "$migration_support_dir/providers.json")" "provider migration rollback legacy metadata"
second_migration_output="$({
  KNOWTYPE_APP_SUPPORT_DIR="$migration_support_dir" \
    "$provider_tool_path" migrate-provider-profiles
})"
assert_contains "$second_migration_output" "provider.migration.status=migrated" "second provider migration CLI output"
downgrade_output="$({
  KNOWTYPE_APP_SUPPORT_DIR="$migration_support_dir" \
    "$provider_tool_path" downgrade-provider-profiles
})"
assert_contains "$downgrade_output" "provider.storage.downgrade.status=downgraded" "provider downgrade CLI output"
[[ ! -e "$migration_support_dir/providers.v2.json" ]] || die "provider downgrade left canonical metadata"
python3 - "$migration_support_dir/providers.json" <<'PY'
import json
import pathlib
import sys

payload = json.loads(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
if payload.get("schemaVersion") != 1 or "revision" in payload:
    raise SystemExit("provider downgrade did not produce a pre-v2-compatible payload")
PY

# Verify default build-mode dry run accurately reads generation 2 from repo Info.plist.
build_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/install-inputmethod.sh" --dry-run
)"
assert_contains "$build_dry_run_output" "Source mode: local-build" "build dry run output"
assert_contains "$build_dry_run_output" "migrate provider profiles to providers.v2.json" "build dry run output"
assert_not_contains "$build_dry_run_output" "source app is pre-v2" "build dry run output"

install_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/install-inputmethod.sh" --dry-run --from-bundle "$bundle_path" --keep-backups 2
)"
assert_contains "$install_dry_run_output" "Source mode: bundle" "install dry run output"
assert_contains "$install_dry_run_output" "Install state: $fake_support_dir/install-state.json" "install dry run output"
assert_contains "$install_dry_run_output" "Backup root: $fake_support_dir/Backups" "install dry run output"
assert_contains "$install_dry_run_output" "Would create install backup" "install dry run output"
assert_contains "$install_dry_run_output" "migrate provider profiles to providers.v2.json" "install dry run output"

# Leading-zero --keep-backups must be parsed as base-10, not octal.
KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/install-inputmethod.sh" --dry-run --from-bundle "$bundle_path" --keep-backups 08 >/dev/null

pre_v2_bundle_path="$install_state_tmp/KnowType-pre-v2.app"
cp -R "$bundle_path" "$pre_v2_bundle_path"
/usr/libexec/PlistBuddy -c "Delete :KnowTypeProviderProfileStorageGeneration" \
  "$pre_v2_bundle_path/Contents/Info.plist"
pre_v2_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    "$ROOT_DIR/scripts/install-inputmethod.sh" \
    --dry-run \
    --no-verify \
    --from-bundle "$pre_v2_bundle_path"
)"
assert_contains "$pre_v2_dry_run_output" "source app is pre-v2" "pre-v2 install dry run output"
assert_contains "$pre_v2_dry_run_output" "old migration CLI would not be invoked" "pre-v2 install dry run output"

release_zip_path="$install_state_tmp/KnowType-test-release.zip"
release_zip_checksum_path="$install_state_tmp/KnowType-test-release.zip.sha256"
release_stage_root="$install_state_tmp/release-stage"
release_stage="$release_stage_root/KnowType-test-release"
mkdir -p "$release_stage"
cp -R "$bundle_path" "$release_stage/KnowType.app"
cat >"$release_stage/release-manifest.json" <<EOF
{
  "tag": "v0.2.0",
  "releaseCommit": "fixture-commit",
  "artifacts": {
    "archive": "$(basename "$release_zip_path")",
    "checksum": "$(basename "$release_zip_checksum_path")"
  },
  "bundles": [
    {
      "path": "KnowType.app",
      "bundleIdentifier": "$(plist_read ":CFBundleIdentifier" "$bundle_path/Contents/Info.plist")",
      "shortVersion": "$(plist_read ":CFBundleShortVersionString" "$bundle_path/Contents/Info.plist")",
      "buildVersion": "$(plist_read ":CFBundleVersion" "$bundle_path/Contents/Info.plist")"
    }
  ]
}
EOF
ditto -c -k --keepParent "$release_stage" "$release_zip_path"
(cd "$install_state_tmp" && shasum -a 256 "$(basename "$release_zip_path")" >"$(basename "$release_zip_checksum_path")")
release_zip_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/install-inputmethod.sh" --dry-run --from-release-zip "$release_zip_path" --no-backup
)"
assert_contains "$release_zip_dry_run_output" "Source mode: release-zip" "release zip install dry run output"
assert_contains "$release_zip_dry_run_output" "Source release zip: $release_zip_path" "release zip install dry run output"
assert_contains "$release_zip_dry_run_output" "Release commit: fixture-commit" "release zip install dry run output"

# Tampered sibling .sha256 must fail before extracting the release zip.
bad_zip_dir="$install_state_tmp/bad-release-zip"
mkdir -p "$bad_zip_dir"
printf 'not-even-a-zip\n' >"$bad_zip_dir/fake.zip"
printf '0000000000000000000000000000000000000000000000000000000000000000  fake.zip\n' >"$bad_zip_dir/fake.zip.sha256"
if bad_zip_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    bash "$ROOT_DIR/scripts/install-inputmethod.sh" --dry-run --from-release-zip "$bad_zip_dir/fake.zip" --no-backup 2>&1
)"; then
  die "release zip installer accepted a checksum-mismatched zip"
fi
assert_contains "$bad_zip_output" "checksum does not match" "pre-extraction release zip checksum check"

dmg_payload_root="$install_state_tmp/dmg-payload"
mkdir -p "$dmg_payload_root/Payload" "$dmg_payload_root/Resources"
cp -R "$bundle_path" "$dmg_payload_root/Payload/KnowType.app"
cp "$release_stage/release-manifest.json" "$dmg_payload_root/Resources/release-manifest.json"
dmg_payload_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/install-inputmethod.sh" --dry-run --from-dmg-payload "$dmg_payload_root" --no-backup
)"
assert_contains "$dmg_payload_dry_run_output" "Source mode: dmg-dev-preview" "DMG payload install dry run output"
assert_contains "$dmg_payload_dry_run_output" "Source DMG payload: $dmg_payload_root" "DMG payload install dry run output"
assert_contains "$dmg_payload_dry_run_output" "Release commit: fixture-commit" "DMG payload install dry run output"

packaged_dmg_root="$install_state_tmp/packaged-dmg-root"
mkdir -p "$packaged_dmg_root/Payload" "$packaged_dmg_root/Resources" "$packaged_dmg_root/Scripts/lib"
cp -R "$bundle_path" "$packaged_dmg_root/Payload/KnowType.app"
cp "$release_stage/release-manifest.json" "$packaged_dmg_root/Resources/release-manifest.json"
cp "$ROOT_DIR/scripts/install-inputmethod.sh" "$packaged_dmg_root/Scripts/"
cp "$ROOT_DIR/scripts/lib/inputsource-ids.sh" "$packaged_dmg_root/Scripts/lib/"
cp "$ROOT_DIR/scripts/lib/inputsource-tool.sh" "$packaged_dmg_root/Scripts/lib/"
cp "$ROOT_DIR/scripts/lib/inputmethod-installation.sh" "$packaged_dmg_root/Scripts/lib/"
packaged_dmg_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$packaged_dmg_root/Scripts/install-inputmethod.sh" \
    --dry-run \
    --from-dmg-payload "$packaged_dmg_root" \
    --no-backup
)"
assert_contains "$packaged_dmg_dry_run_output" "Source mode: dmg-dev-preview" "packaged DMG install dry run output"
assert_not_contains "$packaged_dmg_dry_run_output" "local build short version is missing" "packaged DMG install dry run output"

# Atomic KnowType.app replacement preserves existing app if incoming validation fails.
atomic_target_dir="$install_state_tmp/atomic-target"
mkdir -p "$atomic_target_dir"
cp -R "$bundle_path" "$atomic_target_dir/KnowType.app"
bad_incoming="$install_state_tmp/BadIncoming.app"
cp -R "$bundle_path" "$bad_incoming"
rm -f "$bad_incoming/Contents/MacOS/KnowTypeInputMethodApp"
if knowtype_replace_local_inputmethod_bundle_atomically "$bad_incoming" "$atomic_target_dir/KnowType.app" 0 >/dev/null 2>&1; then
  die "atomic replacement accepted an invalid incoming bundle"
fi
assert_file "$atomic_target_dir/KnowType.app/Contents/MacOS/KnowTypeInputMethodApp"
knowtype_replace_local_inputmethod_bundle_atomically "$bundle_path" "$atomic_target_dir/KnowType.app" 1
assert_file "$atomic_target_dir/KnowType.app/Contents/MacOS/KnowTypeInputMethodApp"
rm -rf "$atomic_target_dir" "$bad_incoming"

assert_equals "0.2.0+build-bad-value" \
  "$(knowtype_sanitize_backup_component "0.2.0+build bad/value")" \
  "backup component sanitization"
knowtype_is_valid_backup_id "20260524T100000Z-0.2.0-123.ABCdef" ||
  die "expected safe backup ID to validate"
if knowtype_is_valid_backup_id "../../outside"; then
  die "traversal backup ID unexpectedly validated"
fi
if knowtype_is_valid_backup_id $'20260524T100000Z-0.2.0-1\n'; then
  die "newline backup ID unexpectedly validated"
fi
if knowtype_is_valid_backup_id "20260524T100000Z 0.2.0"; then
  die "space backup ID unexpectedly validated"
fi

# Best-effort backup: broken-signature existing bundle warns and skips backup instead of blocking recovery.
broken_backup_app="$install_state_tmp/BrokenSignature.app"
cp -R "$fake_input_dir/KnowType.app" "$broken_backup_app"
printf '\n# break signature before backup\n' >>"$broken_backup_app/Contents/Resources/rime-data/pinyin_simp.schema.yaml"
KNOWTYPE_CREATED_BACKUP_ID="stale-backup-id"
KNOWTYPE_CREATED_BACKUP_DIR="/tmp/stale-backup-dir"
broken_backup_warn="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    knowtype_create_install_backup "$broken_backup_app" 0 5 2>&1
)"
assert_contains "$broken_backup_warn" "failed codesign verification; skipping backup" "broken bundle best-effort backup warning"
KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  knowtype_create_install_backup "$broken_backup_app" 0 5 >/dev/null 2>&1
assert_equals "" "$KNOWTYPE_CREATED_BACKUP_ID" "skipped backup cleared KNOWTYPE_CREATED_BACKUP_ID"
assert_equals "" "$KNOWTYPE_CREATED_BACKUP_DIR" "skipped backup cleared KNOWTYPE_CREATED_BACKUP_DIR"
rm -rf "$broken_backup_app"

# Lightweight single-ditto backup with compact manifest.json.
KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  knowtype_create_install_backup "$fake_input_dir/KnowType.app" 0 5 >/dev/null
backup_id="$KNOWTYPE_CREATED_BACKUP_ID"
[[ -n "$backup_id" ]] || die "install backup helper did not record a backup id"
assert_file "$fake_support_dir/Backups/$backup_id/manifest.json"
assert_file "$fake_support_dir/Backups/$backup_id/KnowType.app.zip"
[[ ! -e "$fake_support_dir/Backups/$backup_id/KnowType.app" ]] ||
  die "install backup left unpacked KnowType.app directory inside Backups: $backup_id"

KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  knowtype_create_install_backup "$fake_input_dir/KnowType.app" 0 5 >/dev/null
second_backup_id="$KNOWTYPE_CREATED_BACKUP_ID"
[[ -n "$second_backup_id" ]] || die "second install backup helper did not record a backup id"
if [[ "$second_backup_id" == "$backup_id" ]]; then
  die "rapid repeated backups reused ID: $backup_id"
fi
assert_file "$fake_support_dir/Backups/$second_backup_id/manifest.json"
assert_file "$fake_support_dir/Backups/$second_backup_id/KnowType.app.zip"
mkdir -p "$fake_support_dir/Backups/zzzz-unmanaged"
latest_backup_dir="$(
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    knowtype_latest_backup_dir
)"
assert_equals "$second_backup_id" "$(basename "$latest_backup_dir")" "latest backup id"

backup_manifest_path="$fake_support_dir/Backups/$backup_id/manifest.json"
assert_equals "$backup_id" "$(knowtype_backup_manifest_field "$backup_manifest_path" "backupID")" "backup manifest id"
assert_equals "com.knowtype.inputmethod.KnowType" \
  "$(knowtype_backup_manifest_field "$backup_manifest_path" "bundleIdentifier")" \
  "backup app bundle identifier"
assert_equals "$smoke_short_version" \
  "$(knowtype_backup_manifest_field "$backup_manifest_path" "version")" \
  "backup app version"
assert_equals "$smoke_build_version" \
  "$(knowtype_backup_manifest_field "$backup_manifest_path" "build")" \
  "backup app build"
assert_equals "KnowType.app.zip" \
  "$(knowtype_backup_manifest_field "$backup_manifest_path" "appArchive")" \
  "backup app archive"
[[ -n "$(knowtype_backup_manifest_field "$backup_manifest_path" "timestamp")" ]] ||
  die "backup manifest timestamp is missing"
assert_equals "$fake_input_dir/KnowType.app" \
  "$(knowtype_backup_manifest_field "$backup_manifest_path" "source")" \
  "backup source path"

rollback_list_output="$(
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --list
)"
assert_contains "$rollback_list_output" "$backup_id" "rollback list output"
assert_not_contains "$rollback_list_output" "zzzz-unmanaged" "rollback list output"

rollback_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --to "$backup_id" --dry-run
)"
assert_contains "$rollback_dry_run_output" "KnowType rollback dry run" "rollback dry run output"
assert_contains "$rollback_dry_run_output" "$backup_id" "rollback dry run output"
assert_contains "$rollback_dry_run_output" "Backup integrity: verified" "rollback dry run output"
assert_contains "$rollback_dry_run_output" "supports provider storage generation 2" "rollback dry run output"
rollback_latest_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --latest --dry-run
)"
assert_contains "$rollback_latest_dry_run_output" "$second_backup_id" "rollback latest dry run output"

# Tampered backup archive fails codesign verification during rollback preflight.
tampered_extract_dir="$install_state_tmp/tampered-backup-extract"
mkdir -p "$tampered_extract_dir"
"$KNOWTYPE_DITTO" -x -k "$fake_support_dir/Backups/$backup_id/KnowType.app.zip" "$tampered_extract_dir"
tampered_backup_file="$tampered_extract_dir/KnowType.app/Contents/Resources/rime-data/pinyin_simp.schema.yaml"
printf '\n# tampered backup smoke\n' >>"$tampered_backup_file"
knowtype_archive_bundle_to_zip "$tampered_extract_dir/KnowType.app" "$fake_support_dir/Backups/$backup_id/KnowType.app.zip"
rm -rf "$tampered_extract_dir"
if tampered_rollback_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --to "$backup_id" --dry-run 2>&1
)"; then
  die "rollback accepted a signature-tampered backup"
fi
assert_contains "$tampered_rollback_output" "codesign --verify --deep --strict failed" "tampered backup rollback output"

# Legacy unpacked backup directory is archived cleanly and stays restorable.
unpacked_backup_id="20260524T025000Z-0000-unpacked-1"
unpacked_backup_dir="$fake_support_dir/Backups/$unpacked_backup_id"
mkdir -p "$unpacked_backup_dir"
"$KNOWTYPE_DITTO" -x -k "$fake_support_dir/Backups/$second_backup_id/KnowType.app.zip" "$unpacked_backup_dir"
rm -rf "$unpacked_backup_dir/__MACOSX"
cat >"$unpacked_backup_dir/manifest.json" <<EOF
{
  "schemaVersion": 2,
  "backupID": "$unpacked_backup_id",
  "createdAt": "2026-05-24T02:50:00Z",
  "sourceVersion": "$smoke_short_version",
  "sourceBuild": "$smoke_build_version",
  "bundleIdentifier": "com.knowtype.inputmethod.KnowType"
}
EOF
KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  knowtype_archive_legacy_unpacked_backups 0 >/dev/null
assert_file "$unpacked_backup_dir/KnowType.app.zip"
[[ ! -e "$unpacked_backup_dir/KnowType.app" ]] ||
  die "legacy unpacked backup migration left KnowType.app directory behind"
migrated_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --to "$unpacked_backup_id" --dry-run
)"
assert_contains "$migrated_dry_run_output" "Backup integrity: verified" "migrated unpacked backup dry run output"

if KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --to "../../outside" --dry-run >/dev/null 2>&1; then
  die "rollback accepted traversal backup ID"
fi
missing_backup_output="$(
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --to "missing-backup" --dry-run 2>&1 || true
)"
assert_contains "$missing_backup_output" "requested KnowType backup was not found" "rollback missing backup output"

corrupt_backup_id="20260524T010000Z-0000-corrupt-1"
corrupt_backup_dir="$fake_support_dir/Backups/$corrupt_backup_id"
mkdir -p "$corrupt_backup_dir/KnowType.app/Contents"
cp "$fake_input_dir/KnowType.app/Contents/Info.plist" "$corrupt_backup_dir/KnowType.app/Contents/Info.plist"
printf '{"backupID":"%s"}\n' "$corrupt_backup_id" >"$corrupt_backup_dir/manifest.json"
corrupt_rollback_output="$(
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
    bash "$ROOT_DIR/scripts/rollback-inputmethod.sh" --to "$corrupt_backup_id" --dry-run 2>&1 || true
)"
assert_contains "$corrupt_rollback_output" "input-method executable is missing" "rollback corrupt backup output"

printf '{"schemaVersion":1,"source":"bundle"}\n' >"$fake_support_dir/install-state.json"
uninstall_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/uninstall-inputmethod.sh" --dry-run
)"
assert_contains "$uninstall_dry_run_output" "Would create install backup" "uninstall dry run output"
assert_contains "$uninstall_dry_run_output" "Would remove KnowType install state" "uninstall dry run output"
assert_contains "$uninstall_dry_run_output" "Preserved KnowType install backups" "uninstall dry run output"
assert_contains "$uninstall_dry_run_output" "Would prune old install backup" "uninstall dry run output"
uninstall_purge_dry_run_output="$(
  KNOWTYPE_INPUTMETHOD_TARGET_DIR="$fake_input_dir" \
  KNOWTYPE_PREFPANE_TARGET_DIR="$fake_prefpane_dir" \
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/uninstall-inputmethod.sh" --dry-run --purge-backups
)"
assert_not_contains "$uninstall_purge_dry_run_output" "Would create install backup" "uninstall purge dry run output"
assert_contains "$uninstall_purge_dry_run_output" "Would delete KnowType install backups" "uninstall purge dry run output"

# Safe leftover retired KnowType.prefPane cleanup: removes genuine stale KnowType.prefPane,
# skips foreign or symlinked PreferencePanes without touching them.
stale_prefpane="$fake_prefpane_dir/KnowType.prefPane"
mkdir -p "$stale_prefpane/Contents"
cat >"$stale_prefpane/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.knowtype.preferencepane</string>
</dict>
</plist>
EOF
stale_dry_run="$(knowtype_remove_stale_preferencepane_if_safe "$stale_prefpane" 1)"
assert_contains "$stale_dry_run" "Would remove stale retired KnowType.prefPane" "stale prefPane dry run"
assert_dir "$stale_prefpane"
knowtype_remove_stale_preferencepane_if_safe "$stale_prefpane" 0 >/dev/null
[[ ! -e "$stale_prefpane" ]] || die "stale retired KnowType.prefPane was not removed"

foreign_prefpane="$fake_prefpane_dir/KnowType.prefPane"
mkdir -p "$foreign_prefpane/Contents"
cat >"$foreign_prefpane/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key>
  <string>com.example.foreign.preferencepane</string>
</dict>
</plist>
EOF
foreign_warn="$(knowtype_remove_stale_preferencepane_if_safe "$foreign_prefpane" 0 2>&1)"
assert_contains "$foreign_warn" "skipping foreign PreferencePane" "foreign prefPane warning"
assert_equals "com.example.foreign.preferencepane" \
  "$(plist_read ":CFBundleIdentifier" "$foreign_prefpane/Contents/Info.plist")" \
  "foreign PreferencePane remained unchanged"
rm -rf "$foreign_prefpane"

symlink_target="$install_state_tmp/symlink-target-pane"
mkdir -p "$symlink_target/Contents"
cp "$bundle_path/Contents/Info.plist" "$symlink_target/Contents/Info.plist"
ln -s "$symlink_target" "$fake_prefpane_dir/KnowType.prefPane"
symlink_warn="$(knowtype_remove_stale_preferencepane_if_safe "$fake_prefpane_dir/KnowType.prefPane" 0 2>&1)"
assert_contains "$symlink_warn" "skipping foreign or symlinked PreferencePane" "symlink prefPane warning"
[[ -L "$fake_prefpane_dir/KnowType.prefPane" ]] || die "symlinked PreferencePane was unexpectedly removed"

diagnose_json_output="$(
  KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/diagnose-inputmethod.sh" --strict --json --path "$fake_input_dir/KnowType.app"
)"
python3 - "$diagnose_json_output" <<'PY'
import json
import sys

payload = json.loads(sys.argv[1])
if payload.get("schemaVersion") != 1:
    raise SystemExit(f"expected schemaVersion 1, got {payload.get('schemaVersion')!r}")
if "backups" not in payload:
    raise SystemExit("diagnostics json output missing 'backups'")
if "preferencePane" in payload:
    raise SystemExit("diagnostics json output unexpectedly contained 'preferencePane'")
if payload.get("failures"):
    raise SystemExit(f"diagnostics json output reported unexpected failures: {payload['failures']!r}")
PY

if KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/diagnose-inputmethod.sh" --strict --json --path "$install_state_tmp/Missing.app" >/dev/null 2>&1; then
  die "diagnose-inputmethod.sh --strict --json exited 0 when bundle was missing"
fi

# --json must reject --require-selected and --logs with exit code 2.
set +e
bash "$ROOT_DIR/scripts/diagnose-inputmethod.sh" --json --require-selected >/dev/null 2>&1
json_req_sel_rc=$?
bash "$ROOT_DIR/scripts/diagnose-inputmethod.sh" --json --logs >/dev/null 2>&1
json_logs_rc=$?
set -e
assert_equals "2" "$json_req_sel_rc" "diagnose --json --require-selected exit code"
assert_equals "2" "$json_logs_rc" "diagnose --json --logs exit code"

# --strict --json must fail when KnowType_KnowTypeSettingsUI.bundle is missing or executable lacks +x.
broken_diag_bundle="$install_state_tmp/BrokenDiag.app"
cp -R "$fake_input_dir/KnowType.app" "$broken_diag_bundle"
rm -rf "$broken_diag_bundle/Contents/Resources/KnowType_KnowTypeSettingsUI.bundle"
if KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/diagnose-inputmethod.sh" --strict --json --path "$broken_diag_bundle" >/dev/null 2>&1; then
  die "diagnose-inputmethod.sh --strict --json exited 0 when SettingsUI bundle was missing"
fi
cp -R "$fake_input_dir/KnowType.app/Contents/Resources/KnowType_KnowTypeSettingsUI.bundle" \
  "$broken_diag_bundle/Contents/Resources/KnowType_KnowTypeSettingsUI.bundle"
chmod 0644 "$broken_diag_bundle/Contents/MacOS/KnowTypeInputMethodApp"
if KNOWTYPE_APP_SUPPORT_DIR="$fake_support_dir" \
  bash "$ROOT_DIR/scripts/diagnose-inputmethod.sh" --strict --json --path "$broken_diag_bundle" >/dev/null 2>&1; then
  die "diagnose-inputmethod.sh --strict --json exited 0 when executable was not executable"
fi

# Verify knowtype_inputsource_tool auto-discovers Scripts/bin/knowtype-inputsource-tool when unset.
auto_dmg_root="$install_state_tmp/auto-dmg"
mkdir -p "$auto_dmg_root/Scripts/bin"
cp "$provider_tool_path" "$auto_dmg_root/Scripts/bin/knowtype-inputsource-tool"
discovered_tool="$(unset KNOWTYPE_INPUTSOURCE_TOOL; knowtype_inputsource_tool "$auto_dmg_root")"
assert_equals "$auto_dmg_root/Scripts/bin/knowtype-inputsource-tool" "$discovered_tool" "auto-discovered DMG inputsource tool"

# Verify install-state write/read works without python3 in PATH.
no_py_state="$install_state_tmp/no-py-install-state.json"
KNOWTYPE_INSTALL_STATE_PATH="$no_py_state" PATH="/usr/bin:/bin" \
  knowtype_write_install_state "dmg-dev-preview" "$fake_input_dir/KnowType.app" "" "abc123" "v1.0.0" ""
assert_equals "dmg-dev-preview" "$(KNOWTYPE_INSTALL_STATE_PATH="$no_py_state" PATH="/usr/bin:/bin" knowtype_read_install_state_field "source")" "install-state source without python3"
assert_equals "abc123" "$(KNOWTYPE_INSTALL_STATE_PATH="$no_py_state" PATH="/usr/bin:/bin" knowtype_read_install_state_field "gitCommit")" "install-state gitCommit without python3"
assert_equals "" "$(KNOWTYPE_INSTALL_STATE_PATH="$no_py_state" PATH="/usr/bin:/bin" knowtype_read_install_state_field "previousBackupID")" "install-state null previousBackupID without python3"

rm -rf "$install_state_tmp"

make_smoke_temp_dir "knowtype-profile-smoke" tmp_dir
profile_path="$tmp_dir/KnowTypeLocalSystemPolicy.mobileconfig"
profile_output="$(bash "$ROOT_DIR/scripts/create-local-system-policy-profile.sh" --path "$bundle_path" --output "$profile_path")"

assert_file "$profile_path"
plutil -lint "$profile_path" >/dev/null

expected_requirement="$(codesign_requirement "$bundle_path")"
[[ -n "$expected_requirement" ]] || die "codesign did not return or allow deriving a requirement"
actual_requirement="$(plist_read ":PayloadContent:0:Requirement" "$profile_path")"
assert_equals "$expected_requirement" "$actual_requirement" "SystemPolicyRule requirement"
codesign -R "=$actual_requirement" -v "$bundle_path"

assert_equals "com.knowtype.local.systempolicy" \
  "$(plist_read ":PayloadIdentifier" "$profile_path")" \
  "profile PayloadIdentifier"
assert_equals "Configuration" \
  "$(plist_read ":PayloadType" "$profile_path")" \
  "profile PayloadType"
assert_equals "System" \
  "$(plist_read ":PayloadScope" "$profile_path")" \
  "profile PayloadScope"
assert_equals "com.knowtype.local.systempolicy.rule" \
  "$(plist_read ":PayloadContent:0:PayloadIdentifier" "$profile_path")" \
  "rule PayloadIdentifier"
assert_equals "com.apple.systempolicy.rule" \
  "$(plist_read ":PayloadContent:0:PayloadType" "$profile_path")" \
  "rule PayloadType"
assert_equals "operation:execute" \
  "$(plist_read ":PayloadContent:0:OperationType" "$profile_path")" \
  "rule OperationType"

rule_comment="$(plist_read ":PayloadContent:0:Comment" "$profile_path")"
assert_contains "$rule_comment" "$bundle_path" "rule Comment"
assert_contains "$profile_output" "Bundle: $bundle_path" "profile script output"
assert_contains "$profile_output" "PayloadIdentifier: com.knowtype.local.systempolicy" "profile script output"
assert_contains "$profile_output" "Rule PayloadType: com.apple.systempolicy.rule" "profile script output"
assert_contains "$profile_output" "Requirement: $expected_requirement" "profile script output"
assert_contains "$profile_output" "Requirement Source:" "profile script output"

codesign_details="$(codesign -dvvv "$bundle_path" 2>&1)"
signing_identifier="$(codesign_value "Identifier" "$codesign_details")"
team_identifier="$(codesign_value "TeamIdentifier" "$codesign_details")"
signature_kind="$(codesign_value "Signature" "$codesign_details")"

if [[ -n "$signing_identifier" ]]; then
  assert_contains "$rule_comment" "identifier=$signing_identifier" "rule Comment"
  assert_contains "$profile_output" "Signing Identifier: $signing_identifier" "profile script output"
fi

if [[ -n "$team_identifier" ]]; then
  assert_contains "$rule_comment" "team=$team_identifier" "rule Comment"
  assert_contains "$profile_output" "Team Identifier: $team_identifier" "profile script output"
fi

if [[ -n "$signature_kind" ]]; then
  assert_contains "$rule_comment" "signature=$signature_kind" "rule Comment"
  assert_contains "$profile_output" "Signature: $signature_kind" "profile script output"
fi

echo "Input method install/profile smoke passed"
