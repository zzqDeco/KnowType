# ResponseNormalizer

## Responsibility

`ResponseNormalizer` converts provider text into normalized `LLMResponse`
candidate lists.

## Boundaries

- It handles provider-output cleanup, not HTTP transport.
- It must not weaken core prefix-lock enforcement.

## Behavior Notes

- Providers may return JSON, plain text, full sentences, repeated prefixes, or
  blank text.
- Plain-text line cleanup strips only leading bullet/numbered list markers so
  trailing digits, parentheses, and dots (`P99`, `(MVP)`, `HTTP/2.`) are
  preserved.
- Numeric `confidence` extraction uses `JSONValueTyping.finiteDouble` to reject
  Darwin-bridged booleans.
- Continuation candidates must be usable by `PrefixContinuationEngine`
  sanitization before display.
- Empty usable output should surface as no candidates or a diagnostic failure
  depending on caller context.

## Tests

- `ProviderAdapterTests`
- `PrefixContinuationEngineTests`
