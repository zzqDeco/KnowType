# AnthropicMessagesProvider

## Responsibility

`AnthropicMessagesProvider` adapts Anthropic Messages requests into
`LLMProvider.complete`.

## Boundaries

- Anthropic request and response fields stay inside `KnowTypeProviders`.
- Callers receive only normalized `LLMResponse`.

## Behavior Notes

- The adapter builds a non-streaming Messages request from `LLMRequest` with
  dynamic `max_tokens` from `LLMOutputContract.maxOutputTokens(for:)`.
- It applies authentication (`x-api-key`) and version headers through provider
  configuration and sends `output_config.format = { type: "json_schema", schema }`.
- Default requests omit `temperature`, `top_p`, and `top_k` for current-model
  compatibility.
- Structured-output attempts, fallback attempts (scoped with `providerName`
  and executed via the shared `ProviderCapabilityFallbackExecutor`),
  ordinary completion, and connection diagnostics all use the same request
  builder.
- For Volcengine Ark / BytePlus ModelArk hosts, requests send
  `thinking: { type: "disabled" }` by default and fall back (with per-endpoint
  capability caching) if a specific model rejects disabling thinking.
- Response extraction traverses `content` blocks, collects and concatenates only
  `type == "text"` blocks (skipping `thinking` and `redacted_thinking`), and
  maps HTTP 200 non-JSON bodies to `ProviderError.invalidResponse`.

## Tests

- `ProviderAdapterTests`
