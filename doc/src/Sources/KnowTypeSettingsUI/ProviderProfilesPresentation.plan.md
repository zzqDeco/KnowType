# ProviderProfilesPresentation

`ProviderProfilesPresentation.swift` contains testable presentation structs for the Settings sidebar, Overview control center, and AI Provider settings page.

## Responsibilities

- Build sidebar sections and search matches (`SettingsSection`, `SettingsSidebarPresentation`).
- Build Overview status rows (`SettingsOverviewPresentation`) using typed `InstallationBundleStatus` from `InstallationDiagnosticsStatus` rather than positional string comparisons.
- Provide `SettingsKeyValuePresentation` conforming to `Identifiable` with stable semantic IDs so SwiftUI `ForEach` never relies on `id: \.label`.
- Map saved `ProviderProfile` rows and unsaved drafts into list item titles/subtitles (`ProviderProfileListItemPresentation`).
- Map `ProviderProfileDraft` into localized editor labels, timeout text, custom HTTP visibility, and safe secret reference display without exposing typed API key values.
- Map `ProviderConnectionStatus`, validation errors, and last error state for SwiftUI rendering.

The presenters do not mutate settings state, perform validation, call providers, or touch `SecretStore`. UI state belongs to `ProviderProfilesViewModel`; validation and credential editing policy belong to `ProviderProfileEditingPolicy`.
