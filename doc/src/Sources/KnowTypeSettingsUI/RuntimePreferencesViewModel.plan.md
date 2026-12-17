# RuntimePreferencesViewModel

## Responsibility

`RuntimePreferencesViewModel` edits candidate layout, page size, and cloud continuation enablement. Legacy persisted `"inputScheme"` / `runtime.input.scheme` values and the retired unwired continuation keys (`localContinuationEnabledWhenNoProvider`, `continuationLengthLevel`, `maxContinuationCandidates`) are ignored by `InputMethodRuntimePreferences`.

## Boundaries

- Preference definitions live in `KnowTypeCore`.
- Runtime application belongs to the input method at startup and new composition
  boundaries.

## Behavior Notes

- Defaults preserve production behavior: Rime full-pinyin schema, adaptive
  candidate layout (6 candidates per page), and cloud continuation enabled.
- Adaptive layout can cap effective page size even when older settings store a
  larger value.
- `reload()` refreshes `preferences` from the store on
  `UserDefaults.didChangeNotification` (via a `UserDefaultsObserverBox` cleaned
  up in `deinit`) and when `ProviderProfilesView` appears, keeping the
  singleton Settings window in sync with menu-bar `AI 续写` toggles.
- Mutations update the published `preferences` only after
  `store.savePreferences(_:)` succeeds.

## Tests

- `RuntimePreferencesViewModelTests`
- `InputMethodRuntimePreferencesTests`
