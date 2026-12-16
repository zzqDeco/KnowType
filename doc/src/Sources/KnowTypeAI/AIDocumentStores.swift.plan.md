# AIDocumentStores.swift

## Responsibility

- Own fail-open `ENV.md` and `CORRECTION.md` snapshot loading, stat-based
  caching, User Notes preservation, generated-section updates, and best-effort
  `ENV.digest-schedule.json` persistence.

## Boundaries

- Does not persist provider output outside the managed `ENV.md` generated
  section or expose user text through schedule or diagnostic metadata.
- Does not create or manage 2PC digest-claim or archive-receipt sidecar files,
  and does not re-verify existing backup files byte-by-byte with SHA-256.

## Behavior Notes

- Both `EnvironmentDocumentStore` and `CorrectionInstructionStore` hold a small
  lock-protected `DocumentSnapshotCache` keyed by `FileStatStamp`
  `(inode, size, mtime)`. Cache hits skip file reads and parsing completely;
  writes invalidate/update the cache.
- File mode `0600` is applied on creation and atomic rewrites via
  `secureAtomicWrite`; read paths never `chmod` existing files.
- `EnvironmentDocumentStore.parse` tolerates user-edited documents (duplicate
  `## User Notes` headings, notes before/inside markers, missing/reversed
  markers) and extracts usable `generated` and `userNotes` sections cleanly.
  `replaceGeneratedSection(with:)` saves a `0600` backup once when normalizing a
  non-canonical file and writes canonical `ENV.md` preserving the full raw
  `User Notes` on disk while truncating only the in-memory provider projection
  to stay within `AIRequestBudget`.
- `EnvironmentDigestScheduleState` persists only `lastDigestAt` and bounded
  `successfulDigestTimestamps` (up to 64 finite timestamps) in
  `ENV.digest-schedule.json`, retaining backwards-compatible decoding for legacy
  `lastSuccessfulDigestAt`.

## Tests

- `EnvironmentDocumentStoreTests` covers fail-open UTF-8 budget truncation,
  relaxed marker/heading extraction, stat-based snapshot caching, no `chmod` on
  read, and schedule state persistence/legacy decoding.
