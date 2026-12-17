# InputMethodRuntimePreferences

`InputMethodRuntimePreferences` is the shared preference model for runtime behavior that must be visible in settings and consumed by the input method.

It persists through the same `com.knowtype.preferences` defaults domain as punctuation preferences. The stored values cover candidate page size, candidate layout mode, and cloud continuation enablement. Legacy persisted `"inputScheme"` JSON keys and `runtime.input.scheme` defaults keys, as well as the retired unwired continuation keys (`localContinuationEnabledWhenNoProvider`, `continuationLengthLevel`, `maxContinuationCandidates` and their `runtime.ai.*` defaults), are ignored on load.

Adaptive candidate layout defaults to six visible rows and caps the effective page size at six even if an older stored preference says nine. Vertical-list mode uses the stored page size, up to the global maximum of nine. `candidatePageSize` (`1...9`) clamps in `init`, `didSet`, and custom `Codable` `init(from:)`. `UserDefaultsInputMethodRuntimePreferenceStore` validates stored types strictly via `CFBooleanGetTypeID()` and integer-only `CFNumber` checks (`!CFNumberIsFloatType`), falling back to `.standard` instead of coercing corrupt values to `0`/`false`.

The input method reads these preferences at startup and at new composition boundaries. It does not reload them on every key event and does not mutate an active marked-text composition when a setting changes.
