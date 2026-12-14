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
  instead of partially decoded.
- `FileProviderProfileStore` coordinates readers and writers with the
  `providers.v2.json.lock` sidecar. Read-only `loadProfiles()` opens `.lock`
  with `O_RDONLY | O_CLOEXEC | O_NOFOLLOW` (double-checked on `ENOENT`) so cold
  reads never create `.lock` and succeed in `0500` read-only directories.
  Mutations reload under an exclusive `flock`, compare the expected revision,
  write mode-`0600` temp files plus atomic rename (eliminating any `0644`
  window), and increment the revision exactly once.
- Post-commit claim cleanup (`finishLegacyFilePreparation` and obsolete snapshot
  removal) runs best-effort outside rollback `do/catch` blocks so cleanup errors
  never roll back or destroy committed canonical or legacy files.
- Exclusive legacy creation and claim restoration use `renamex_np(..., RENAME_EXCL)`
  (with hard-link fallback on `ENOTSUP`) to prevent pre-v2 writer TOCTOU
  overwrites.
- `DistributedProviderProfileRevisionSignal.validatedRevision(from:)` rejects
  `CFBoolean`, floating-point, and negative values via `JSONValueTyping` before
  yielding revisions.
- `ProviderProfileResolver` trims resolved Keychain secrets (rejecting
  whitespace-only values as `.missingAPIKey`) and requires finite positive
  `timeoutSeconds`.
- `providers.v2.json` is canonical. The installer migrates numeric legacy
  `providers.json`, snapshots its exact bytes to `providers.legacy.json`, rekeys
  available credentials to fresh immutable Keychain references, and leaves an
  incompatible tombstone at the legacy path. This storage-generation boundary
  prevents a pre-v2 Settings binary from overwriting canonical metadata.
- Canonical reads ignore a stale legacy rewrite. New writes fail closed until
  the conflict is resolved, and migration never overwrites the late writer's
  payload. A missing canonical file after a completed migration is reported
  rather than treated as empty settings.
- Migration holds the canonical sidecar lock, rejects occupied credential
  destinations, refreshes the legacy snapshot on retry, publishes a provisional
  `canonicalExpected=false` tombstone through an atomic compare-and-claim, writes
  canonical metadata, then promotes the tombstone to `canonicalExpected=true`.
  If the process stops before canonical publication, ordinary reads and writes
  remain blocked; the next explicit migration restores the exact legacy snapshot
  only when a matching compare-and-claim artifact proves the interrupted cutover,
  then retries. It also verifies that no pre-v2 writer replaced the tombstone
  during cutover. Normal canonical
  saves use the same non-overwriting tombstone preparation. If two legacy writes
  race around the claim, the intermediate payload remains permission-restricted
  as `providers.legacy-conflict.<UUID>.json` instead of being discarded. It
  never deletes a newly copied credential unless
  failed metadata was conclusively rolled back. The explicit install rollback restores legacy
  metadata before removing canonical-only credentials and requires the exact
  migration revision, so later Settings saves make a stale rollback fail closed.
- Explicit app rollback uses `downgradeCanonicalProfilesForLegacyRuntime()`
  before publishing a pre-v2 binary. It writes the current canonical profile set
  as schema v1, preserves current Keychain references, and removes canonical
  metadata only after the legacy payload is verified. If migration stopped at
  the provisional tombstone or compare-and-claim step, downgrade restores the
  exact snapshot only when the matching claim proves ownership; it never
  replaces recoverable profiles with an empty legacy payload.
- `ProviderProfileStorageCommand` is the shared privacy-safe command surface for
  migration, exact-revision rollback, and legacy downgrade. Both the standalone
  input-source helper and the input-method app compatibility CLI delegate to it,
  so persistence semantics and output contracts cannot drift.
- A successful production commit posts only the new revision through
  `ProviderProfileRevisionSignaling`; the default signal crosses process
  boundaries and exposes no profile or credential contents.
- `DistributedProviderProfileRevisionSignal.revisionUpdates()` is the runtime
  observation surface. It yields only monotonic revision numbers and never
  causes profile reads on the ordinary key path.
- Validation differs for local and remote OpenAI-compatible profiles: local
  profiles may leave model blank for discovery, remote profiles may not.
- Saved profiles override seeded defaults.
- The default file store has an explicit no-create mode for runtime cold start:
  a genuinely new profile store loads empty without creating the `KnowType`
  Application Support directory. Legacy or incomplete migrated state fails
  closed. Saves still create the directory.

## Tests

- `ProviderProfileTests`
- `ProviderProfilesViewModelTests`
