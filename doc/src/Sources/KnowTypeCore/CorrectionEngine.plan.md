# CorrectionEngine

## Responsibility

`CorrectionEngine` owns local prefix correction and candidate ranking before any
continuation is considered.

## Boundaries

- It may call a configured correction provider only through the core
  `LLMProvider` protocol and only when the input is eligible.
- It must not know provider-specific request or response shapes.
- It must not create continuation candidates; that belongs to
  `PrefixContinuationEngine`.

## Behavior Notes

- Level 0 protected input returns local identity candidates and stays on the
  no-provider path.
- Chinese input routes through `TraditionalInputEngine` when the locale allows
  it. English input stays on the English correction path.
- `InputContext.userSelectionHistory` can boost already-generated local
  candidates, but it must not manufacture candidates or leave the local process.
- Technical tokens such as `API`, `JSON`, `macOS`, `snake_case`, and
  `camelCase`, multi-character acronyms (such as `HTTP`, `P95`), and dotted
  technical identifiers (such as `System.out`, `self.coordinator`) are preserved
  even when wrapped in outer punctuation, and `protectedRanges` are recomputed
  against normalized spellcheck output rather than stale raw offsets.
- Standalone protected-token checks compare Swift `Character` counts against
  `TextProtection.detectProtectedRanges` offsets rather than UTF-16 lengths.
- Cloud correction candidates are trimmed, empty candidates are dropped, and
  non-finite or out-of-range confidences are normalized into `0...1`.

## Tests

- `CorrectionEngineTests`
- `ChineseInputRegressionCorpusTests`
- `TraditionalInputEngineTests` for local Chinese candidate behavior
