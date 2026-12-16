# LLMOutputContract

## Responsibility

`LLMOutputContract` owns the provider-facing JSON Schema used for AI provider
outputs.

## Boundaries

- It defines shape only; semantic prefix-lock validation remains in
  `PrefixContinuationEngine`.
- Candidate tasks share the `candidates` array contract. Continuation keeps the
  same `text`, `confidence`, and `reason` fields; it does not add a required
  base-selection field because Rime hints are contextual, not confirmed input.
- `contextDigest` uses a dedicated markdown object and is normalized only after
  strict decoding.

## Behavior Notes

- `maxOutputTokens(for:)` computes task- and length-aware output token limits
  (`4096` for `contextDigest`, `512...1536` for `correction`, and `352...2048`
  for `continuation`) shared by all five native providers.
- OpenAI adapters use the contract for strict `json_schema` requests and cascade
  through `StructuredOutputMode` (`.jsonSchema -> .jsonObject -> .promptOnly`).
- `geminiResponseSchema(for:)` recursively strips `additionalProperties` for
  Google OpenAPI 3.0 schema compatibility.
- `anthropicOutputConfig(for:)` sends only `{ format: { type: "json_schema", schema } }`.
- Fallback detection requires both a structured-output field marker and a
  capability-style error marker (including `"unknown name"` and
  `"cannot find field"`), so unrelated 400/422 errors such as unsupported models
  are not cached as schema failures. `"text"`, `'text'`, and `text.format`
  markers are scoped exclusively to `openai_responses`.
- Fallback capability keys hash URL userinfo/query, API keys, and headers via
  `ProviderCredentialFingerprint`. Raw secrets are never written into the cache
  key.
- `ProviderCapabilityFallbackExecutor` consolidates the structured-output and
  thinking-disable fallback retry loop shared across `OpenAIChatProvider`,
  `OpenAIResponsesProvider`, and `AnthropicMessagesProvider`.
- `ProviderThinkingPolicy`, `ThinkingDisableCapabilityCache`, and
  `ThinkingDisableFallback` request `thinking: { type: "disabled" }` by default
  for Volcengine Ark / BytePlus ModelArk hosts (`ark.*.volces.com`,
  `ark.*.volcengine.com`, `ark.*.bytepluses.com`) so real-time IME completion
  does not burn latency or output token budgets on chain-of-thought. If a
  specific model rejects `thinking` with HTTP 400/422 capability errors, the
  cache records the hashed capability key and retries without `thinking`;
  `ProviderRuntimeCapabilityState.reset()` clears both caches.

## Tests

- `ProviderAdapterTests`
