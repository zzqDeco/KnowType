# ProviderConfiguration

## Responsibility

`ProviderConfiguration` is the resolved runtime configuration passed into
provider adapters.

## Boundaries

- It is built from profiles and secrets before adapter creation.
- It should not persist secrets or UI draft state.

## Behavior Notes

- `endpoint(path:)` throws `ProviderError.invalidResponse` instead of force
  unwrapping, resolves relative URLs (`resolvingAgainstBaseURL: true`),
  manipulates `percentEncodedPath` to preserve encoded `%2F` segments,
  deduplicates exact `/api` prefixes, and avoids duplicating versioned API
  segments (`v<N>`, `v<N>alpha<M>`, `v<N>beta<M>`) when the configured base URL
  already ends in an API version segment (for example Volcengine Ark `/api/v3`,
  `/api/plan/v3`, or Zhipu `/api/paas/v4`).
- `ProviderRateLimitError` and `ProviderRequestBudgetError` conform to
  `LocalizedError`.
- Timeout, model, headers, base URL, API key, and custom HTTP mapping are
  resolved before the adapter runs.

## Tests

- `ProviderProfileTests`
- `ProviderAdapterTests`
