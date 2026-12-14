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
  manipulates `percentEncodedPath` to preserve encoded `%2F` segments, and
  deduplicates `/v1`, `/v1beta`, and `/api` base prefixes.
- `ProviderRateLimitError` and `ProviderRequestBudgetError` conform to
  `LocalizedError`.
- Timeout, model, headers, base URL, API key, and custom HTTP mapping are
  resolved before the adapter runs.

## Tests

- `ProviderProfileTests`
- `ProviderAdapterTests`
