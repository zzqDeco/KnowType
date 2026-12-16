# OpenAIResponsesProvider

## Responsibility

`OpenAIResponsesProvider` adapts OpenAI Responses API requests into the shared
provider interface.

## Boundaries

- Responses API output item shapes stay in this adapter.
- Callers should not distinguish chat versus responses providers after
  normalization.

## Behavior Notes

- The adapter maps task-specific prompts into a non-streaming Responses request.
- It requires completed output, skips reasoning and other non-message items,
  traverses every message and `output_text` content item, falls through to
  top-level `output_text` when `output` is absent or JSON `null`, and decodes
  the concatenated text once.
- Any refusal, incomplete response, non-empty `incomplete_details.reason`, or
  incomplete message is rejected before structured decoding, even if an earlier
  text item looks parseable. When `status == "completed"`, an empty
  `"incomplete_details": {}` (or null/whitespace `reason`) is tolerated.
- Requests use dynamic `max_output_tokens` from
  `LLMOutputContract.maxOutputTokens(for:)` and cascade through
  `.jsonSchema -> .jsonObject -> .promptOnly` (omitting `text` in `.promptOnly`)
  via the shared `ProviderCapabilityFallbackExecutor`.
- For Volcengine Ark / BytePlus ModelArk hosts, requests send
  `thinking: { type: "disabled" }` by default and fall back (with per-endpoint
  capability caching) if a specific model rejects disabling thinking.
- HTTP 404 and model-not-found errors invalidate any cached discovered model ID
  without retrying in place, and HTTP 200 non-JSON responses map to
  `ProviderError.invalidResponse`.

## Tests

- `ProviderAdapterTests`
