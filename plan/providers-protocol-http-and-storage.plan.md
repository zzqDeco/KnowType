# Provider Protocol, HTTP Security, And Transactional Profile Storage Fixes (#241)

Status: Delivered

Delivered record for Batch 2 of Issue #239 (Issue #241).

## Delivered Behavior

- Added `JSONValueTyping` (CoreFoundation `CFBooleanGetTypeID()` /
  `CFNumberIsFloatType()` discrimination) and `ProviderCredentialFingerprint`
  (SHA-256 endpoint/credential hashing) to eliminate Darwin `Bool`-vs-number
  misclassification and plaintext/weak-hash cache keys across `KnowTypeProviders`.
- Fixed Gemini native protocol compliance: recursively strips
  `additionalProperties` from `generationConfig.responseSchema`, moves auth from
  `?key=` query strings to `x-goog-api-key` headers, separates system prompts
  into top-level `systemInstruction`, sanitizes `model` (trim, strip `models/`,
  reject `.`/`..`, percent-encode `/`), and traverses `candidates[0].content.parts`
  skipping `thought: true` blocks.
- Fixed Anthropic Messages protocol compliance: `output_config.format` sends only
  `{ type, schema }` and response parsing traverses `content` collecting only
  `type == "text"` blocks while skipping `thinking` / `redacted_thinking`.
- Added dynamic task- and length-aware `LLMOutputContract.maxOutputTokens(for:)`
  (`4096` for `.contextDigest`, `512...1536` for `.correction`, `352...2048` for
  `.continuation`) across all five native providers, implemented 3-tier
  cascading structured-output fallback (`.jsonSchema -> .jsonObject -> .promptOnly`)
  in OpenAI Chat and Responses, scoped `"text"`/`'text'`/`text.format` markers
  to `openai_responses`, added `"unknown name"`/`"cannot find field"` markers,
  and allowed `"output": null` in OpenAI Responses to fall through to
  `output_text`.
- Hardened response normalization and custom HTTP handling: explicit `NSNull`
  maps to `nil` for optional `confidence`/`reason`, `ResponseNormalizer` uses a
  leading-only list-marker regex, all six adapters plus model discovery map HTTP
  200 non-JSON bodies to `ProviderError.invalidResponse`, and `CustomHTTPProvider`
  throws on missing explicit `customResponsePath` while supporting plain markdown
  extraction (with JSON-in-string schema validation) for `.contextDigest`.
- Hardened HTTP transport, endpoint URLs, model discovery, diagnostics, and
  runtime loader: `URLSessionHTTPClient` uses a shared `.ephemeral` session with
  redirect blocking, 120s resource timeout, query/userinfo-scrubbed `URLError`s,
  8 KiB UTF-8-boundary error-body truncation, and sanitized timeouts;
  `ProviderRateLimitError` and `ProviderRequestBudgetError` conform to
  `LocalizedError`; `ProviderConfiguration.endpoint(path:)` throws without force
  unwraps, resolves relative URLs, preserves `%2F`, and deduplicates
  `/v1`/`/v1beta`/`/api`; `ProviderEndpointURLPolicy` enforces port `1...65535`;
  `OpenAICompatibleModelDiscovery` uses SHA-256 keys, 300s TTL, and
  404/model-not-found invalidation; `ProviderConnectionDiagnostic` returns the
  sanitized suffix; and `ProviderRuntimeLoader` uses deterministic
  `"seeded-default"` failure fingerprints and canonical non-finite float encoding.
- Hardened `FileProviderProfileStore` and `KeychainSecretStore`: moved all
  post-commit `finishLegacyFilePreparation` cleanups outside rollback `do/catch`
  blocks, wrote all files via `0600` temp files plus atomic rename, used
  `renamex_np(..., RENAME_EXCL)` with hard-link fallback for exclusive legacy
  writes and claim restoration, made read-only `LOCK_SH` open `.lock` with
  `O_RDONLY | O_CLOEXEC | O_NOFOLLOW` (double-checked on `ENOENT`), validated
  distributed revision numbers against booleans/floats/negatives, trimmed
  Keychain secrets and validated finite positive timeouts in
  `ProviderProfileResolver`, and added injectable `KeychainBackend`,
  `errSecDuplicateItem` update retry, `KeychainError.invalidUTF8Data`, and
  `LocalizedError` conformance.

## Verification

- `swift build`
- `swift test --skip CandidatePanelSnapshotTests` (including updated and expanded
  `ProviderAdapterTests` and `ProviderProfileTests`)
- `git diff --check`

## Docs Absorbed By

- [KnowType Interfaces](../doc/interfaces.plan.md)
- [Sources/KnowTypeProviders Source Notes](../doc/src/Sources/KnowTypeProviders/README.plan.md)

## Retirement Criteria

- Retire this record once Issue #239 closes and the provider protocol, HTTP, and
  transactional storage behaviors have shipped in a tagged release.
