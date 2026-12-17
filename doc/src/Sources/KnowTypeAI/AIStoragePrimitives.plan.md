# AIStoragePrimitives

## Responsibility

- Provide shared low-level atomic file write, exclusive cross-process file lock,
  POSIX `stat` metadata stamping, bounded file reading, private append, and
  fail-open raw-byte JSONL primitives for `KnowTypeAI` stores and maintenance tools.
- Centralize the in-process locks that pair with interprocess `flock` handles so
  the acyclic global lock-ordering DAG is enforced in one place.

## Boundaries

- Owns POSIX `open`/`fchmod`/`write`/`pread`/`stat`/`rename`/`flock` mechanics
  and shared storage helpers (`isStorageNoSuchFileError`, `FileStatStamp`,
  `readBoundedData`, `readFilePrefix`, `appendPrivateData`, `decodeJSONLLines`);
  domain schema validation, retention policies, and provider request logic stay
  in their respective stores and runtimes.
- Never holds any lock across an `await` suspension point.

## Behavior Notes

- Global lock-ordering DAG (never invert and never hold across `await`):
  - `acceptedLearningFileLock (+ flock)`
    - `AIAcceptedLearningStore.lock`
    - `acceptedFeedbackFileLock (+ flock)` -> `AIAcceptedFeedbackStore.lock`
    - `lexicalProfileFileLock (+ flock)` -> `LexicalProfileStore.lock` -> `LexicalProfileRefreshGate.lock`
  - `typingEventFileLock (+ flock, events/typing-events.lock)` (disjoint from the
    accepted-learning DAG; wraps `TypingEventStore` I/O and may invoke
    `EnvironmentDocumentStore.replaceGeneratedSection` via `beforeArchive`)
- `FileStatStamp` / `fileStatStamp(at:)` wraps POSIX `stat(2)` returning device
  (`st_dev`), inode, size, and nanosecond mtime for lightweight lock-free cache
  validation on document, event, learning, feedback, and lexical read paths.
- `isStorageNoSuchFileError(_:)` unifies missing-file error classification
  (`NSFileReadNoSuchFileError`, `NSFileNoSuchFileError`, `ENOENT`) across all
  `KnowTypeAI` stores and `ProviderRequestGate`.
- `readBoundedData(at:limit:)` / `readBoundedData(from:limit:)` enforce an
  explicit byte limit plus one detection byte (guarding `limit + 1` against
  integer overflow) without allocating unbounded files;
  `readFilePrefix(at:maxBytes:)` reads a bounded prefix for fail-open document
  truncation. `maximumAcceptedStoreFileByteCount` (8 MiB) caps persisted reads
  for accepted-learning, feedback, and lexical-profile stores.
- `writePrivateTemporaryFile` creates hidden temporary files with
  `open(O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600)`, enforces mode `0600`
  with `fchmod`, writes via an `EINTR`-safe partial-write loop, and unlinks the
  temporary file on any failure. `atomicRename` replaces destinations via a
  single POSIX `rename(2)` call without `fileExists` TOCTOU races.
- `secureAtomicWrite` composes private temporary staging and `atomicRename`
  while preserving `beforeWrite`, `beforePermissions`, and `beforeRename` hooks
  for file-type safety checks and tests. Mode `0600` is enforced on writes only;
  read paths do not call `chmod`.
- `appendPrivateData(_:to:fileManager:)` creates missing files atomically with
  mode `0600` via `secureAtomicWrite` and appends to existing files with a single
  `open(O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW)` write without repeated `chmod`.
- `withExclusiveFileLock` opens lock files with
  `O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW` (mode `0600`) and retries `flock`
  on `EINTR`.
- `withExistingExclusiveFileLock` opens existing lock files with
  `O_RDONLY | O_CLOEXEC` and double-checks lock appearance after an unlocked
  read (and after an unlocked throw, retrying `body()` under the lock if the
  lock file now exists) when absent. It never creates directories or lock files
  and works inside `0500` read-only directories and on `0400` lock files.
- `splitJSONLLines(in:)` splits strictly on raw `0x0A` bytes (stripping a
  trailing `0x0D` and ignoring ASCII-whitespace-only lines), preserving literal
  `U+2028`, `U+2029`, and `U+0085` inside JSON strings and isolating bad UTF-8
  bytes to the affected row. `decodeJSONLLines(_:from:decoder:)` fails open by
  collecting decodable records and returning `corruptedLineCount` for any skipped
  undecodable rows.
- `appendJSONLLine(_:to:fileManager:)` creates missing files atomically with
  mode `0600`, or opens existing files with `O_RDWR | O_CLOEXEC | O_NOFOLLOW`,
  checks the final byte via `pread` to prepend `0x0A` whenever a non-empty file
  lacks a trailing line feed, checks `Darwin.close(fd)` errors, and returns the
  written byte count (`@discardableResult`).

## Tests

- `AIStoragePrimitivesTests`
- `AIAcceptedLearningStoreTests`
- `AIAcceptedFeedbackStoreTests`
- `LexicalProfileStoreTests`
- `EnvironmentDocumentStoreTests`
- `ProviderRuntimeRegistryTests`
