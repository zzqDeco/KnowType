# AIStoragePrimitives

## Responsibility

- Provide shared low-level atomic file write, exclusive cross-process file lock,
  and raw-byte JSONL primitives for `KnowTypeAI` stores and maintenance tools.
- Centralize the in-process locks that pair with interprocess `flock` handles so
  the acyclic global lock-ordering DAG is enforced in one place.

## Boundaries

- Owns POSIX `open`/`fchmod`/`write`/`pread`/`rename`/`flock` mechanics only;
  domain schema validation, retention policies, and provider request logic stay
  in their respective stores and runtimes.
- Never holds any lock across an `await` suspension point.

## Behavior Notes

- Global lock-ordering DAG (never invert and never hold across `await`):
  - `acceptedLearningFileLock (+ flock)`
    - `AIAcceptedLearningStore.lock`
    - `acceptedFeedbackFileLock (+ flock)` -> `AIAcceptedFeedbackStore.lock`
    - `lexicalProfileFileLock (+ flock)` -> `LexicalProfileStore.lock` -> `LexicalProfileRefreshGate.lock`
- `writePrivateTemporaryFile` creates hidden temporary files with
  `open(O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600)`, enforces mode `0600`
  with `fchmod`, writes via an `EINTR`-safe partial-write loop, and unlinks the
  temporary file on any failure. `atomicRename` replaces destinations via a
  single POSIX `rename(2)` call without `fileExists` TOCTOU races.
- `secureAtomicWrite` composes private temporary staging and `atomicRename`
  while preserving `beforeWrite`, `beforePermissions`, and `beforeRename` hooks
  for store test probes and file-type safety checks.
- `withExclusiveFileLock` opens lock files with
  `O_CREAT | O_RDWR | O_CLOEXEC` (mode `0600`) and retries `flock` on `EINTR`.
- `withExistingExclusiveFileLock` opens existing lock files with
  `O_RDONLY | O_CLOEXEC` and double-checks lock appearance after an unlocked
  read when absent. It never creates directories or lock files and works inside
  `0500` read-only directories and on `0400` lock files.
- `splitJSONLLines(in:)` splits strictly on raw `0x0A` bytes (stripping a
  trailing `0x0D` and ignoring ASCII-whitespace-only lines), preserving literal
  `U+2028`, `U+2029`, and `U+0085` inside JSON strings and isolating bad UTF-8
  bytes to the affected row.
- `appendJSONLLine(_:to:fileManager:)` creates missing files atomically with
  mode `0600`, or opens existing files and checks the final byte via `pread` to
  prepend `0x0A` whenever a non-empty file lacks a trailing line feed.

## Tests

- `AIStoragePrimitivesTests`
- `AIAcceptedLearningStoreTests`
- `AIAcceptedFeedbackStoreTests`
- `LexicalProfileStoreTests`
- `EnvironmentDocumentStoreTests`
- `ProviderRuntimeRegistryTests`
