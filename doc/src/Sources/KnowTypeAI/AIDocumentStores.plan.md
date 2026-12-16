# AIDocumentStores

## Responsibility

Maintains bounded, fail-open local AI context documents under `~/.knowtype`.

## Boundaries

- `EnvironmentDocumentStore` owns `ENV.md` creation, stat-cached read-only
  snapshot loading, graceful parsing/extraction, generated-section replacement,
  single-write migration backup, and best-effort `ENV.digest-schedule.json`
  persistence (storing only `lastDigestAt` and up to 64 finite
  `successfulDigestTimestamps`, with backwards-compatible decoding for legacy
  `lastSuccessfulDigestAt`). It does not create 2PC digest-claim or
  archive-receipt sidecars and does not re-verify existing backups byte-by-byte
  with SHA-256.
- Canonical `ENV.md` contains one document title, one managed generated marker
  pair (`<!-- KNOWTYPE:BEGIN GENERATED -->` / `<!-- KNOWTYPE:END GENERATED -->`),
  and one `## User Notes` section. Markerless documents and user-edited layouts
  (such as duplicate `## User Notes` headings or disturbed/overlapping markers)
  fail open on read by extracting usable generated text and user notes without
  throwing `ambiguousMigration`; `loadSnapshot()` is strictly read-only on
  existing files, and `replaceGeneratedSection(with:)` writes a single `0600`
  backup when migrating an existing file and normalizes the disk layout cleanly
  while preserving raw user notes intact on disk.
- Digest candidates are validated as one non-empty markdown string within 4 KiB
  and 200 lines containing no KnowType markers or structural headings. Invalid
  candidates are rejected with `EnvironmentDocumentError.invalidDigestCandidate`
  before updating `ENV.md` or archiving events.
- Scan input is capped at 1 MiB (`EnvironmentDocumentError.scanLimitExceeded`).
  In-memory snapshots fail open on budget overflow: generated content is
  truncated to 4 KiB, `User Notes` are truncated to fit both the 4 KiB notes cap
  and the 8 KiB `ENV.md` projection cap on valid UTF-8 scalar boundaries (without
  mutating user notes on disk).
- `CorrectionInstructionStore` owns `CORRECTION.md` creation and stat-cached
  loading: reads a bounded `4 KiB + 64B` prefix via `readFilePrefix`, trims an
  incomplete trailing UTF-8 scalar if the file exceeded the prefix window,
  rejects genuinely invalid UTF-8 (`EnvironmentDocumentError.invalidUTF8`), and
  truncates cleanly to 4 KiB on a valid UTF-8 scalar boundary instead of
  throwing budget errors.
- Both stores cache loaded snapshots keyed by `FileStatStamp`
  (`mtime`, `size`, `inode`) so repeated AI recommendation keystrokes do not
  re-read or re-parse unchanged files, and neither store calls `chmod` on reads
  (mode `0600` is enforced on writes via `AIStoragePrimitives.secureAtomicWrite`).
- `AIUserDirectory` also exposes the readable accepted-learning mirror path
  `~/.knowtype/ACCEPTED_AI_LEARNING.md`; canonical accepted-learning JSON files
  live under Application Support.

## Tests

- `EnvironmentDocumentStoreTests`
- `AIContextMemoryRuntimeTests`
- `AIRecommendationRuntimeTests`
