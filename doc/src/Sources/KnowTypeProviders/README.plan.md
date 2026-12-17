# Sources/KnowTypeProviders

`KnowTypeProviders` maps external API protocols into the core `LLMProvider` interface.

Each adapter is responsible for:

- building a provider-native HTTP request
- setting authentication headers
- disabling streaming for v1 request/response simplicity
- extracting model text
- normalizing model text into `LLMResponse`

Adapters prefer provider-level structured output where the upstream protocol
supports it. The shared `LLMOutputContract` defines strict JSON Schema shapes
for candidate tasks and context digests. `StructuredResponseNormalizer` is the
local enforcement point and does not use line-based fallback for provider
outputs.

Runtime provider loading is profile-based:

- `ProviderProfile` stores provider metadata and `secretName`.
- `ProviderProfileTemplates` owns seeded provider profiles shared by the settings app and the input-method runtime.
- `FileProviderProfileStore` persists profile JSON under Application Support when using the default store.
- `ProviderProfileResolver` resolves `secretName` through `SecretStore`.
- `KeychainSecretStore` is the macOS secret-store implementation.
- `ProviderFactory` maps `ProviderKind` to the concrete adapter.
- `ProviderConnectionDiagnostic` builds a provider, sends a small prefix-locked continuation request, and returns the sanitized suffix to verify the configured endpoint.
- `ProviderConfiguration.endpoint(path:)` resolves relative base URLs, deduplicates exact `/api` prefixes and versioned API segments (`v<N>`, `v<N>alpha<M>`, `v<N>beta<M>`, including Volcengine Ark `/api/v3` and `/api/plan/v3`), preserves `%2F` via `percentEncodedPath`, and throws on invalid URLs instead of force unwrapping.
- `OpenAIChatProvider`, `OpenAIResponsesProvider`, and `AnthropicMessagesProvider` request `thinking: { type: "disabled" }` by default on Volcengine Ark / BytePlus ModelArk hosts for low-latency completion, with cached fallback when a model does not support disabling thinking.
- `OpenAICompatibleModelDiscovery` may resolve blank or placeholder model IDs only for local OpenAI-compatible runtimes, caches results under SHA-256 keys with a 300s TTL, invalidates cached entries on 404/model-not-found errors, and skips model IDs that are clearly not completion-capable.
- `JSONValueTyping` and `ProviderCredentialFingerprint` provide Darwin-safe boolean/number discrimination and SHA-256 credential/endpoint hashing across adapters, HTTP parsing, and storage.

Profile JSON must not store API key values represented by `secretName`. Custom headers are written to JSON as configured and should not contain secrets in the MVP.

When canonical `providers.v2.json` is uninitialized (`isUninitializedEmpty`, i.e.
missing or `revision == 0 && profiles.isEmpty`), runtime loading uses the same
seeded templates as settings. Legacy v1 `providers.json` is read transparently
only when `providers.v2.json` is absent, and is snapshotted to
`providers.legacy.json` (`0600`) and removed on migration or first write (no
`providers.json` tombstone is created). The
seeded default is a local OpenAI-compatible profile at
`http://127.0.0.1:8317/v1` with a blank model for `/v1/models` discovery and no
embedded API key.

`ProviderConnectionDiagnostic` treats empty candidate lists, blank candidate
text, and candidates rejected by prefix-locked continuation sanitization as
failed diagnostics so settings does not report an endpoint as usable without
usable model output.

Provider errors conform to `LocalizedError` so settings diagnostics can show the same readable messages used in tests and logs.

Adapter tests should use mock HTTP clients and must not call real network services.
