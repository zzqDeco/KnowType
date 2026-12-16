# StructuredResponseNormalizer

## Responsibility

`StructuredResponseNormalizer` is the strict provider-output decoder for the
shared AI output contract.

## Boundaries

- It accepts JSON objects that satisfy the expected task contract after
  unwrapping optional Markdown code fences.
- It does not perform line-based text fallback.
- Custom HTTP response paths may point directly at a candidate array, but those
  candidate objects still use the same strict field-type validation.

## Behavior Notes

- Decode failures are surfaced as `ProviderError.invalidResponse` with a
  `structured_decode_error` reason.
- Leading and trailing Markdown code fences (such as `` ```json\n...\n``` `` or
  `` ```\n...\n``` ``, including CRLF and single-line fences) are unwrapped
  before `JSONSerialization.jsonObject`.
- Extra unexpected keys on top-level `candidates`/`markdown` objects and
  individual candidate objects are tolerated instead of rejected, while required
  and optional known fields retain strict type validation (`candidates`,
  `markdown`, `text`, finite non-boolean `confidence`, and string `reason`).
- Optional `confidence` and `reason` fields map explicit JSON `null` (`NSNull`)
  to `nil`, and `confidence` is validated with `JSONValueTyping.finiteDouble` so
  numeric `0`/`1`/`1.0` are accepted while booleans `true`/`false` are rejected.
- Context digests decode `{ markdown: string }` before being wrapped into the
  common `LLMResponse` shape.

## Tests

- `ProviderAdapterTests`
