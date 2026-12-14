# KeychainSecretStore

## Responsibility

`KeychainSecretStore` stores provider API keys in macOS Keychain under the
KnowType service.

## Boundaries

- Provider JSON stores `secretName`, not secret values.
- Settings and runtime code should use the `SecretStore` protocol rather than
  Keychain APIs directly.

## Behavior Notes

- Secret mutations are coordinated with provider profile saves so failed writes
  do not publish half-saved profiles.
- `setSecret(_:named:)` retries `SecItemUpdate` if `SecItemAdd` races and
  returns `errSecDuplicateItem`.
- `secret(named:)` throws `KeychainError.invalidUTF8Data` instead of returning
  `nil` when stored Keychain bytes are not valid UTF-8.
- `KeychainError` conforms to `LocalizedError`.
- An internal injectable `KeychainBackend` allows deterministic unit tests
  without touching the macOS login Keychain; callers can also use in-memory
  `SecretStore` implementations.

## Tests

- `ProviderProfileTests`
- `ProviderProfilesViewModelTests`
