# TypingEventStore

## Responsibility

- Own the public Context Digest event-store API and the pending JSONL file at
  `events/typing-events.jsonl`.
- Maintain the process-local `FileStatStamp`-validated inventory used to make
  append, threshold, privacy, and failure-cooldown decisions without repeatedly
  decoding the backlog.
- Enforce pending, digest-batch, and event-string bounds plus best-effort
  processed-archive retention targets.

## Boundaries

- Provider selection, failure cooldown, single-flight scheduling, and `ENV.md`
  updates belong to `AIContextMemoryRuntime`.
- The JSONL persistence shape remains `AITypingEvent`; this store does not add
  claim/receipt sidecars or migrate existing files.
- Every successful write to `events/processed/` invokes best-effort retention
  pruning in the same process-local file-lock critical section, including local
  protected, invalid, and oversized-line archives. Startup, initialization, and
  installation do not scan or rewrite user data when no archive is written.

## Behavior Notes

- Inventory entries are shared by normalized file path keyed by non-optional
  `FileStatStamp` (missing files evict the cache entry) and are rescanned only
  when file metadata no longer matches the cached snapshot. If an existing file
  already exceeds 1 MiB, recovery first reads only a bounded suffix and rewrites
  the retained tail before inventory decoding; an oversized legacy line inside
  the 1 MiB hard limit is retained for bounded local prefix archive rather than
  provider decoding. Inventory, full-snapshot, and archive reads use
  `readBoundedData` capped at the pending hard limit plus one detection byte.
- `appendBounded(_:)` uses the stat-cached inventory (tracking `endsWithNewline`)
  and appends via a single `appendPrivateData` (`O_WRONLY | O_APPEND | O_CLOEXEC`)
  write without calling `chmod` on every append; mode `0600` is applied only on
  file creation or atomic compaction/archive rewrites via `secureAtomicWrite`.
- The inventory tracks the oldest finite decoded event timestamp (updated in O(1)
  on append and recomputed after compaction or archive) so a newly appended tail
  does not inherit the age of an archived prefix.
- Inventory counts undecodable lines toward backlog size and prefix batches but
  excludes them from protected/unprotected event classification and provider
  request content.
- Event text fields are bounded to 2,048 Unicode scalars before append;
  diagnostics expose only removed counts and bytes.
- Pending data is compacted atomically to the newest 450 events and at most
  768 KiB after crossing 500 events or 1 MiB.
- Every processed archive write applies the 7-day, 100-file, and 10 MiB
  retention policy immediately while the file lock is held, protecting the
  newly written archive destination from all deletion criteria.
- Digest batches read up to the oldest 50 lines and at most 48 KiB. Blank,
  undecodable, protected-only, or single-oversized-line prefixes are archived
  locally without calling the provider.
- Successful prefix archival (`commitPendingEvents(matching:beforeArchive:)`)
  verifies exact raw-byte prefix matching before running `beforeArchive`
  (`ENV.md` update) and writing `events/processed/`, leaving any concurrently
  appended tail events pending.

## Tests

- `AIContextMemoryRuntimeTests`
- `ProviderRuntimeRegistryTests`
- `swift test`
