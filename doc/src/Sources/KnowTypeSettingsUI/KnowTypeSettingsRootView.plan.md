# KnowTypeSettingsRootView

## Responsibility

`KnowTypeSettingsRootView` composes the shared SwiftUI settings surface used by
the standalone settings app and IMK preferences window.

## Boundaries

- View composition and root ViewModel ownership stay here; business rules belong
  in ViewModels and shared models.
- Host-specific AppKit wrappers should not fork settings behavior.

## Behavior Notes

- `KnowTypeSettingsRootView()` delegates to `OwnedSettingsRootView`, which owns
  `ProviderProfilesViewModel`, `RuntimePreferencesViewModel`, and
  `InputModePreferencesViewModel` as plain default-initialized `@StateObject`
  properties.
- `KnowTypeSettingsRootView(viewModel:runtimePreferencesViewModel:inputModeViewModel:)`
  passes caller-owned ViewModels directly to `ProviderProfilesView` as
  `@ObservedObject` without wrapping injected instances in `@StateObject`.
- `makeProviderProfilesViewModel()` wraps `FileProviderProfileStore.defaultStore()`
  in a lazy, retryable `RetryableDefaultProviderProfileStore` so transient
  initialization failures put `ProviderProfilesViewModel` into
  `isPersistenceBlocked` without permanently trapping it; subsequent
  `reloadProfiles()` and `resetToDefaultProfiles()` calls re-attempt creating
  the default file store (with `KeychainSecretStore` when `Security` is
  available).

## Tests

- `ProviderProfilesPresentationTests`
- `ProviderProfilesViewModelTests`
