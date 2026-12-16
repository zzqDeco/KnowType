# ProviderProfilesView

## Responsibility

`ProviderProfilesView` is the top-level `NavigationSplitView` shell for the shared
settings surface, routing between focused per-section SwiftUI views:

- `OverviewSettingsView.swift`: control center for install, AI continuation,
  lexicon, and privacy status plus common actions.
- `AISettingsView.swift`: AI continuation preferences, active default service,
  promoted core provider editor (protocol, Base URL, model, API Key, explicit
  API key clear, delete profile, test connection, save), collapsible advanced
  parameters (timeout, custom HTTP headers editor, Custom HTTP template/response
  path), and `isPersistenceBlocked` recovery banner (reload / backup-and-reset).
- `InputExperienceSettingsView.swift`: punctuation/width defaults, candidate
  panel preferences, and privacy rules.
- `LexiconSettingsView.swift`: async local lexicon status, sample TSV creation,
  and recommended lexicon pack installation.
- `AdvancedDiagnosticsSettingsView.swift`: read-only install/runtime/AI/backup
  diagnostics and user-facing troubleshooting guidance (no repo-relative
  `./scripts/` commands).
- `SettingsSharedComponents.swift`: shared form chrome, directory opener links,
  and monospaced text helpers.

## Boundaries

- `ProviderProfilesView` observes all injected ViewModels (`viewModel`,
  `lexiconViewModel`, `inputModeViewModel`, `runtimePreferencesViewModel`) via
  `@ObservedObject` and owns only its view-local `@StateObject private var
  diagnosticsViewModel = InstallationDiagnosticsViewModel()`.
- `KnowTypeSettingsRootView` owns default ViewModel instances via clean
  `@StateObject` properties in `OwnedSettingsRootView` (no
  `@StateObject(wrappedValue:)` mixing with injected objects).
- Draft validation, credential reuse, save-plan, and connection-test
  configuration rules belong to `ProviderProfileEditingPolicy`.
- Provider adapter behavior belongs to `KnowTypeProviders`.

## Behavior Notes

- Settings copy is Simplified Chinese only through `SettingsLocalization`.
- All `ForEach` loops over key-value rows use stable `Identifiable` IDs rather
  than `id: \.label`.
- Core AI configuration fields (display name, protocol, Base URL, model, API
  Key, Test Connection, Save) are directly visible on the AI page rather than
  buried inside a collapsed drawer; timeout, custom HTTP headers, and Custom
  HTTP body/response-path settings sit inside a collapsible "高级参数" group.
- Destructive actions (delete profile, clear API key, backup-and-reset corrupt
  config) require explicit confirmation dialogs.
- `OverviewSettingsView` and `LexiconSettingsView` kick off asynchronous
  `refreshIfNeeded()` loads via `.task`, matching `InstallationDiagnosticsViewModel`.
- `SettingsOverviewPresentation` checks typed `InstallationBundleStatus`
  instead of positional string comparisons against `installRows`.
- `SettingsDirectoryLink` creates missing logs/support/Rime directories before
  opening them in Finder.
- Diagnostics stays strictly read-only and never displays repo-relative
  developer CLI commands (`./scripts/...`).

## Tests

- `ProviderProfilesViewModelTests`
- `ProviderProfilesPresentationTests`
- `DebugInstallGuidanceTests`
- `InstallationDiagnosticsStatusTests`
- `LexiconSettingsViewModelTests`
