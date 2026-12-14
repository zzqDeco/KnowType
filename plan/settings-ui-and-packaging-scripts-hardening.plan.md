# Settings UI Performance/Keychain Safety, PreferencePane Compatibility, and Packaging Script Hardening

Part of Issue #239 (tracks Issue #244).

## Delivered Behavior

- **Settings UI & PreferencePane**:
  - Replaced eager default ViewModel arguments in `KnowTypeSettingsRootView` and
    `ProviderProfilesView` with `= nil` defaults evaluated lazily inside
    `@StateObject(wrappedValue:)` autoclosures, and changed
    `ProviderProfilesView.runtimePreferencesViewModel` to `@ObservedObject`.
  - Added `@MainActor final class InstallationDiagnosticsViewModel` loading
    `InstallationDiagnosticsStatus` off the main thread via `Task.detached` with
    a generation guard, and updated `SettingsOverviewView`,
    `DiagnosticsSettingsView`, and `SettingsOverviewPresentation` to handle
    async `InstallationDiagnosticsStatus?`.
  - Scoped `InputSettingsView`'s Restore Defaults button to
    `inputModeViewModel.resetToDefaults()` only so it never resets AI
    continuation or candidate preferences.
  - Hardened provider draft editing: `createProfile` leaves `secretName` `nil`,
    `changeDraftKind` always clears transient `draft.apiKey`, restores saved
    transport fields and `secretName` when toggling back to
    `existingProfile.kind` (clearing `secretName` for other kinds),
    `ProviderProfileEditingPolicy.canReuseExistingSecret` requires a non-nil
    saved `existingProfile.secretName`, `testSavedProfileConnection` no longer
    mutates draft `validationErrors`, and the `Edit Profile` picker renders a
    localized unsaved-draft tag while creating a new profile.
  - Removed `minWidth: 840` from `KnowTypePreferencePane` (now `668×560` initial
    frame with `.frame(minHeight: 480)`) and dropped redundant `.frame(minWidth: 220)`
    from `SettingsSidebarView`.
  - Added a reentrancy guard (`guard !isInstallingRecommendedPack else { return false }`)
    to `LexiconSettingsViewModel.installRecommendedLexiconPack`.
- **Packaging, Install, Rollback, Uninstall, Rime, and Diagnostic Scripts**:
  - `scripts/build-preference-pane.sh`: passes `-mmacosx-version-min=13.0` to
    `xcrun clang -bundle` (`minos 13.0`) and guards `security find-identity`
    with `|| true`.
  - `scripts/build-inputmethod-bundle.sh`: replaced `"$BIN_DIR"/KnowType_*.bundle`
    wildcard copying with explicit `copy_swiftpm_resource_bundle` calls for
    `KnowType_KnowTypeCore.bundle` and `KnowType_KnowTypeSettingsUI.bundle` and
    guarded `security find-identity` with `|| true`.
  - `scripts/install-inputmethod.sh` & `scripts/rollback-inputmethod.sh`: added
    `TARGET_REPLACED` guard on no-backup failure recovery, staged `--from-bundle`
    into `SOURCE_TEMP_DIR` before removing local bundles, and replaced
    subshell-cached helper lookups with parent-shell `ensure_inputsource_tool` /
    `ensure_provider_profile_tool`.
  - `scripts/lib/inputsource-tool.sh`: scoped `codesign --force` inside the
    freshly built branch so prebuilt `KNOWTYPE_INPUTSOURCE_TOOL` binaries on
    read-only volumes are never re-signed.
  - `scripts/prepare-rime-artifacts.sh`: separated `recipe_ref_for` checks from
    `install_pinned_recipe` so `set -e` stays active, staged the full vendor
    tree before swapping `$VENDOR_DIR`, and switched recipe/ref splitting to
    Bash-3.2-safe non-globbing `read -r -d '' -a`.
  - `scripts/uninstall-inputmethod.sh`: calls `disable` before killing/removing
    bundles, reuses `$INPUTSOURCE_TOOL`, and restarts `cfprefsd`,
    `TextInputMenuAgent`, and `TextInputSwitcher` after `repair-preferences`.
  - `scripts/diagnose-inputmethod.sh`: honors `KNOWTYPE_APP_SUPPORT_DIR` in text
    mode, normalizes `"replacementText": null -> ""` and guards malformed/null
    JSON in both JSON and text modes, and rejects dangling `.zip`/`.app`
    symlinks in `backup_summary`.
  - `scripts/summarize-ai-debug-log.py`: handles `--sample-limit 0` cleanly.
  - `scripts/lib/inputmethod-installation.sh`: assigns
    `KNOWTYPE_CREATED_BACKUP_ID` / `KNOWTYPE_CREATED_BACKUP_DIR` only after
    backup creation and `manifest.json` persistence succeed.

## Verification

- `bash -n scripts/*.sh scripts/lib/*.sh`
- `python3 -B -m py_compile scripts/*.py scripts/lib/*.py`
- `swift test --skip CandidatePanelSnapshotTests`
- `./scripts/smoke-inputmethod-install.sh --with-prefpane`
- `git diff --check`

## Docs Absorbed By

- [architecture.plan.md](../doc/architecture.plan.md)
- [interfaces.plan.md](../doc/interfaces.plan.md)
- [README.md](../README.md) & [README_CN.md](../README_CN.md)
- [KnowTypeSettingsRootView.plan.md](../doc/src/Sources/KnowTypeSettingsUI/KnowTypeSettingsRootView.plan.md)
- [ProviderProfilesView.plan.md](../doc/src/Sources/KnowTypeSettingsUI/ProviderProfilesView.plan.md)
- [ProviderProfilesViewModel.plan.md](../doc/src/Sources/KnowTypeSettingsUI/ProviderProfilesViewModel.plan.md)
- [ProviderProfileEditingPolicy.plan.md](../doc/src/Sources/KnowTypeSettingsUI/ProviderProfileEditingPolicy.plan.md)
- [LexiconSettingsViewModel.plan.md](../doc/src/Sources/KnowTypeSettingsUI/LexiconSettingsViewModel.plan.md)
- [KnowTypePreferencePane.plan.md](../doc/src/Sources/KnowTypePreferencePane/KnowTypePreferencePane.plan.md)
- [build-inputmethod-bundle.plan.md](../doc/src/scripts/build-inputmethod-bundle.plan.md)
- [build-preference-pane.plan.md](../doc/src/scripts/build-preference-pane.plan.md)
- [install-inputmethod.plan.md](../doc/src/scripts/install-inputmethod.plan.md)
- [rollback-inputmethod.plan.md](../doc/src/scripts/rollback-inputmethod.plan.md)
- [uninstall-inputmethod.plan.md](../doc/src/scripts/uninstall-inputmethod.plan.md)
- [prepare-rime-artifacts.plan.md](../doc/src/scripts/prepare-rime-artifacts.plan.md)
- [inputsource-tool.plan.md](../doc/src/scripts/lib/inputsource-tool.plan.md)
- [inputmethod-installation.plan.md](../doc/src/scripts/lib/inputmethod-installation.plan.md)
- [inputmethod-diagnostics.plan.md](../doc/src/scripts/inputmethod-diagnostics.plan.md)
- [summarize-ai-debug-log.plan.md](../doc/src/scripts/summarize-ai-debug-log.plan.md)
- [smoke-inputmethod-install.plan.md](../doc/src/scripts/smoke-inputmethod-install.plan.md)

## Retirement Criteria

- Retire once Issue #239 / #244 has shipped in a release and the corresponding
  source notes remain current across subsequent releases.
