# ProviderProfile

## Responsibility

`ProviderProfile` and its stores define persisted provider metadata.

## Boundaries

- API key values are never stored in provider JSON.
- Draft UI state belongs in settings ViewModels.
- Adapter-native payloads belong in individual providers.

## Behavior Notes

- Persisted fields include display name, kind, base URL, model, timeout,
  headers, custom HTTP mapping, default status, and `secretName`.
- `ProviderProfilesFile` schema v2 adds a monotonic `revision`. Schema-v1 files
  without that field decode as revision `0`. Unknown future schemas are rejected
  instead of partially decoded. `isUninitializedEmpty` (`revision == 0 &&
  profiles.isEmpty`) distinguishes a genuinely uninitialized store from a store
  that was explicitly emptied by deleting all profiles (`revision > 0 &&
  profiles.isEmpty`).
- `FileProviderProfileStore` coordinates readers and writers with the
  `providers.v2.json.lock` sidecar. Read-only `loadProfiles()` and
  `withSharedLock(_:)` open `.lock` with `O_RDONLY | O_CLOEXEC | O_NOFOLLOW`
  (double-checked on `ENOENT`) so cold reads never create `.lock` and succeed in
  `0500` read-only directories while keeping `flock(LOCK_SH)` held across paired
  metadata + Keychain secret resolution.
  Mutations reload under an exclusive `flock`, compare the expected revision,
  write mode-`0600` temp files plus atomic rename (eliminating any `0644`
  window), and increment the revision exactly once. `transactProfiles(_:_:onCommitFailure:)`
  runs its failure rollback callback while still holding `flock(LOCK_EX)`, and
  `deleteSecretIfUnreferenced(_:from:)` re-checks the latest persisted profiles
  under the same exclusive lock before deleting a Keychain item so concurrent
  replacement key writes and cleanups are mutually serialized.
- `providers.v2.json` is the canonical storage path. Fresh installs and normal
  saves write only `providers.v2.json` and never create a fake legacy
  `providers.json` tombstone.
- If `providers.v2.json` is deleted to reset configuration (even if a legacy
  tombstone `providers.json` remains from an older install), `loadProfiles()`
  treats it cleanly as an empty `ProviderProfilesFile()` instead of failing
  closed.
- Forward-only legacy upgrade: when `providers.v2.json` does not exist and a
  valid v1 `providers.json` exists, `loadProfiles()` transparently reads the v1
  payload without mutating disk. The first save (`transactProfiles`) or explicit
  `migrateLegacyProfiles` copies the raw v1 bytes to `providers.legacy.json`
  (`0600`), writes `providers.v2.json` (`0600`), and removes `providers.json`.
- `backupCorruptFileAndReset(to:minimumRevision:timestamp:)` supports UI
  recovery from corrupt configuration files by best-effort extracting any
  `"revision"` integer below `UInt64.max` from the corrupt bytes (ignoring
  `UInt64.max` hints so corrupt input cannot block reset), computing a strictly
  monotonic reset revision `max(max(extractedRevision, minimumRevision) + 1, timeFloor)`
  (guarded against `UInt64.max` overflow on `minimumRevision`), moving the
  unreadable file to `<filename>.corrupt.<timestamp>.bak` (best-effort `0600`
  via `O_NOFOLLOW` + `fchmod`, skipping symlinks), writing default profiles, and
  posting the new revision signal so running IMK hosts never ignore the reset.
- `rollbackLegacyMigration` and `downgradeCanonicalProfilesForLegacyRuntime`
  remain available for `ProviderProfileStorageCommand` and install/rollback
  scripts without relying on legacy tombstones.
- `DistributedProviderProfileRevisionSignal.validatedRevision(from:)` rejects
  `CFBoolean`, floating-point, and negative values via `JSONValueTyping` before
  yielding revisions.
- `ProviderProfileResolver` trims resolved Keychain secrets (rejecting
  whitespace-only values as `.missingAPIKey`) and requires finite positive
  `timeoutSeconds`.
- A successful production commit posts only the new revision through
  `ProviderProfileRevisionSignaling`; the default signal crosses process
  boundaries and exposes no profile or credential contents.
- `DistributedProviderProfileRevisionSignal.revisionUpdates()` is the runtime
  observation surface. It yields only monotonic revision numbers and never
  causes profile reads on the ordinary key path.
- The default file store has an explicit no-create mode for runtime cold start:
  a genuinely new profile store loads empty without creating the `KnowType`
  Application Support directory. Saves still create the directory.

## Tests

- `ProviderProfileTests`
- `ProviderProfilesViewModelTests`
