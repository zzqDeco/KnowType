# KnowTypePreferencePlistSupport

## Responsibility

`KnowTypePreferencePlistSupport` owns fail-closed macOS preference plist
loading, typed array extraction, and non-empty fallback selection repair for
`com.apple.HIToolbox` and `com.apple.inputsources`.

## Boundaries

- It reads and validates plist payloads and computes safe `AppleSelectedInputSources`
  replacements without directly invoking `CFPreferences` writes or TIS mutations.
- Command-line orchestration and plist write sequencing stay in
  `KnowTypeInputSourceTool`.

## Behavior Notes

- `loadDictionary(at:)` returns `.missing` only for explicit `ENOENT` /
  `NSFileReadNoSuchFileError` when no symlink entry exists at the path. Corrupt
  plists, unreadable files, directories, dangling symlinks, and non-dictionary
  roots always throw `KnowTypePreferencePlistError` instead of returning `[:]`.
- `arrayValue(in:key:url:)` returns `[]` only when the key is absent; any
  non-array value or array containing non-dictionary elements throws
  `.nonArrayValue`.
- `safeSelectedInputSources(...)` never writes an empty `[]` for
  `AppleSelectedInputSources`: if removing KnowType leaves no retained entries,
  it prefers live non-KnowType entries synchronized from `cfprefsd`, then picks
  a fallback layout/mode from `AppleInputSourceHistory` /
  `AppleEnabledInputSources` (preferring `preferredLayoutName`), and returns
  `refusedEmpty: true` when no safe fallback exists.

## Tests

- `KnowTypeInputSourceSupportTests`
