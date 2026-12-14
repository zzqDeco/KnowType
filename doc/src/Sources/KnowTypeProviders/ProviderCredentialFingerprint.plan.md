# ProviderCredentialFingerprint

## Responsibility

`ProviderCredentialFingerprint` hashes sensitive endpoint and credential context
with SHA-256 for provider-layer capability and discovery cache keys.

## Boundaries

- Internal to `KnowTypeProviders`.
- Raw API keys, custom header values, URL userinfo, and URL query strings must
  never be written directly into cache keys.

## Behavior Notes

- `endpointFingerprint(_:)` resolves relative URLs, preserves the safe
  scheme/host/port/path prefix, and hashes userinfo, query, and fragment with
  SHA-256.
- `apiKeyFingerprint(_:)` and `headersFingerprint(_:)` produce deterministic
  SHA-256 digests without relying on process-random `Hashable.hashValue`.

## Tests

- `ProviderAdapterTests`
