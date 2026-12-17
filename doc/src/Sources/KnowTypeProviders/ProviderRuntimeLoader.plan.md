# ProviderRuntimeLoader

## Responsibility

`ProviderRuntimeLoader` resolves saved provider profiles and creates the
revisioned runtime source used by the input method.

## Boundaries

- It resolves metadata and secrets; it does not own UI validation or prompt
  policy.
- Core and input-method code should receive an optional `LLMProvider` rather
  than provider-specific configuration.

## Behavior Notes

- Only an uninitialized empty profile store (`isUninitializedEmpty`, i.e.
  `revision == 0 && profiles.isEmpty`) falls back to `ProviderProfileTemplates`;
  an explicitly emptied store (`revision > 0 && profiles.isEmpty`) resolves to
  `provider: nil` without resurrecting default templates.
- `loadDefaultProviderRuntime()` stays strictly read-only: existing profiles
  apply retired-template migration in memory inside `profileStore.withSharedLock`
  without calling `transactProfiles(...)`, writing `providers.v2.json`, or
  emitting revision notifications. Persistent transactional migration stays on
  explicit settings/storage save paths.
- `secretName` values resolve through `SecretStore` inside
  `profileStore.withSharedLock` so endpoint metadata and Keychain credentials
  are read atomically under the same `flock(LOCK_SH)` lock that serializes
  concurrent `transactProfiles` writers.
- IMK cold-start paths use `loadDefaultProvider(createProfileDirectory: false)`
  through lazy AI runtimes. This reads an existing profile when present but does
  not create `Application Support/KnowType` only because the host was launched.
- Runtime loading should fail transparently enough for diagnostics without
  leaking secret values.
- Runtime load results carry the canonical revision, an opaque SHA-256
  fingerprint of the resolved configuration, the optional provider, and
  `isUnconfigured` (`true` when no default profile exists or resolution fails
  with deterministic missing credentials — `ProviderError.missingAPIKey` or
  `KeychainError.osStatus(errSecItemNotFound)` — distinguishing genuinely
  unconfigured setups from transient Keychain/IPC or builder failures so
  `ProviderRuntimeRegistry` can fast-path the former while retrying the latter).
  Failing seeded-default loads normalize their random template UUID to
  `"seeded-default"` so consecutive failures keep a stable fingerprint, and
  non-finite `timeoutSeconds` values encode canonically so they never collide
  with `"provider:none"`.
- `loadProviderRevision()` and `makeDefaultRevisionLoader` /
  `makeStatCachedRevisionLoader` (`StatCachedProviderRevisionReader`) provide
  the lightweight missed-notification fallback used by
  `ProviderRuntimeRegistry` before eligible AI dispatch, caching non-`nil` file
  revisions against `stat()` (`device`/`inode`/`size`/`mtime`/`ctime`) metadata
  so unchanged files avoid repeated `flock(LOCK_SH)` and JSON decode. It never
  caches `nil` revision failures, and treats only `ENOENT` as `.missing` (other
  `stat()` errors yield an uncacheable `nil` signature).

## Tests

- `ProviderProfileTests`
- `ProviderProfilesViewModelTests`
- `ProviderRuntimeRegistryTests`
