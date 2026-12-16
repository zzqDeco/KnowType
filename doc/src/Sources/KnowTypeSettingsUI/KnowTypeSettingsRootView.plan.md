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
  `ProviderProfilesViewModel`, `RuntimePreferencesViewModel`,
  `LexiconSettingsViewModel`, and `InputModePreferencesViewModel` as plain
  default-initialized `@StateObject` properties.
- `KnowTypeSettingsRootView(viewModel:runtimePreferencesViewModel:lexiconViewModel:inputModeViewModel:)`
  passes caller-owned ViewModels directly to `ProviderProfilesView` as
  `@ObservedObject` without wrapping injected instances in `@StateObject`.
- If default `FileProviderProfileStore` initialization fails, a fallback
  `FailingProviderProfileStore` puts `ProviderProfilesViewModel` into
  `isPersistenceBlocked` with explicit recovery UI.

## Tests

- `ProviderProfilesPresentationTests`
- `ProviderProfilesViewModelTests`
