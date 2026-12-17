# SettingsLocalization

`SettingsLocalization` owns settings-facing Simplified Chinese string lookup for
`KnowTypeSettingsUI` and the input-method settings menu.

## Responsibility

- Resolve settings copy directly from the bundled `zh-Hans.lproj/Localizable.strings`
  resource inside a `KnowType_KnowTypeSettingsUI.bundle` verified to contain
  `zh-Hans.lproj` (checking `Bundle.main`, marker bundle, and `Bundle.allBundles`
  without walking `Bundle.allFrameworks` or 6 ancestor levels; `#filePath` and
  `.build` scanning are gated behind `#if DEBUG && SWIFT_PACKAGE`).
- Fall back to the lookup key itself if a key is missing or the resource bundle
  cannot be located.

## Boundaries

- Settings UI is Simplified Chinese only (`en.lproj` is removed).
- This type does not choose macOS input-source display names; those stay in
  InputMethodKit `Resources/InputMethod/*.lproj/InfoPlist.strings`.
- Provider output, system errors, and external diagnostic text are not
  translated here.
- Settings views should consume keys through this helper instead of hard-coding
  user-visible copy.

## Tests

- `ProviderProfilesPresentationTests`
- `InputMethodMenuBuilderTests`
