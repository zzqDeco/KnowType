# GeminiNativeProvider

## Responsibility

`GeminiNativeProvider` adapts Gemini native `generateContent` requests into the
normalized provider interface.

## Boundaries

- Gemini native payload and candidate envelopes stay inside this adapter.
- Core and input-method code must not depend on Gemini-specific fields.

## Behavior Notes

- Model IDs are sanitized before URL construction: trim whitespace, strip a
  leading `models/` prefix, reject empty or `.`/`..` path segments, and
  percent-encode `/` (`%2F` is preserved by `ProviderConfiguration.endpoint`).
- Authentication uses the `x-goog-api-key` HTTP header rather than `?key=` query
  parameters so credentials do not leak into URLs or transport errors.
- System prompts are placed in top-level `systemInstruction`; `contents` carries
  only the user JSON payload.
- `generationConfig` uses `LLMOutputContract.maxOutputTokens(for:)` and runs
  through `ProviderCapabilityFallbackExecutor` in three cached stages:
  `.jsonSchema` (`responseMimeType: "application/json"` plus
  `geminiResponseSchema(for:)` with `additionalProperties` stripped) ->
  `.jsonObject` (keeps `responseMimeType: "application/json"`, omits
  `responseSchema`) -> `.promptOnly` (omits both `responseMimeType` and
  `responseSchema` for models such as Gemma or proxies that reject JSON MIME
  enforcement).
- Response extraction traverses `candidates[0].content.parts`, skips parts with
  genuine boolean `thought == true` (via `JSONValueTyping`), and concatenates
  all text parts before strict normalization.
- HTTP 200 non-JSON responses map to `ProviderError.invalidResponse`.

## Tests

- `ProviderAdapterTests`
- `ProviderAdapterRegressionTests`
