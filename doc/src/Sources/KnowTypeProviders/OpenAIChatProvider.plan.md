# OpenAIChatProvider

## Responsibility

`OpenAIChatProvider` adapts OpenAI-compatible `/v1/chat/completions` endpoints.

## Boundaries

- OpenAI-compatible chat request and response fields do not leave the provider
  layer.
- Model discovery is coordinated by `ProviderModelDiscovery`, not by callers.

## Behavior Notes

- Local OpenAI-compatible runtimes may use a blank model so discovery can select
  a completion-capable model.
- Remote OpenAI-compatible profiles require an explicit model ID.
- The adapter builds non-streaming requests and normalizes text into
  `LLMResponse`.
- Requests use dynamic `max_tokens` from `LLMOutputContract.maxOutputTokens(for:)`
  and cascade through `.jsonSchema -> .jsonObject -> .promptOnly` (omitting
  `response_format` in `.promptOnly`) on structured-output capability failures
  via the shared `ProviderCapabilityFallbackExecutor`.
- Fallback capability is cached by provider/base URL/model/auth fingerprint so
  the input method does not pay repeated failed schema preflights in a session
  without contaminating another API key or tenant on the same endpoint.
- For Volcengine Ark / BytePlus ModelArk hosts, requests send
  `thinking: { type: "disabled" }` by default and fall back (with per-endpoint
  capability caching) if a specific model rejects disabling thinking.
- HTTP 404 and model-not-found errors invalidate any cached discovered model ID
  without retrying in place, and HTTP 200 non-JSON responses map to
  `ProviderError.invalidResponse`.

## Tests

- `ProviderAdapterTests`
- Env-gated `ProviderLiveSmokeTests`
