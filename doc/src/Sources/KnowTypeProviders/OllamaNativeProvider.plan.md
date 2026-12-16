# OllamaNativeProvider

## Responsibility

`OllamaNativeProvider` adapts Ollama `/api/chat` requests into
`LLMProvider.complete`.

## Boundaries

- Ollama-native chat envelopes stay in `KnowTypeProviders`.
- Local Ollama behavior must still normalize into the same `LLMResponse`
  consumed by core and input-method code.

## Behavior Notes

- The adapter disables streaming for the MVP request/response path, sets
  `"format": "json"` on `/api/chat` requests, resolves `/api/chat` via throwing
  `ProviderConfiguration.endpoint(path:)` (deduplicating `/api`), and sets
  `options.num_predict` dynamically from `LLMOutputContract.maxOutputTokens(for:)`.
- Local endpoints may omit API keys.
- HTTP 200 non-JSON bodies and missing `message.content` map to
  `ProviderError.invalidResponse`.

## Tests

- `ProviderAdapterTests`
