# AIAcceptedLearning

`Sources/KnowTypeAI/AIAcceptedLearning.swift` owns local learning from AI
recommendations the user explicitly accepts.

It initializes lazily (zero `flock` or disk I/O on IMK controller startup),
appends accepted-AI history to Application Support JSONL under a bounded
sliding-window capacity (`maxRecordCount`, defaulting to
`AIAcceptedLearningStore.defaultMaxRecordCount = 500` and clamped to at least
`1`), builds a bounded language summary over the retained window, and writes a
readable diagnostics mirror (`~/.knowtype/ACCEPTED_AI_LEARNING.md`).
Provider requests never receive the raw JSONL history; they receive only the
bounded accepted summary after `LexicalProfileRuntime` merges it into
`LEXICAL_PROFILE.md`.

Read and write path behavior:

- `snapshot()`, `snapshot(schemaID:)`, and `allRecords()` are lock-free on the
  filesystem: they validate an in-memory cache against `FileStatStamp`
  `(device, inode, size, mtime)` for both `accepted-ai-learning.jsonl` and
  `accepted-ai-learning.clear.json`, reloading via `readBoundedData`
  (`maximumAcceptedStoreFileByteCount`, 8 MiB) only when disk metadata changes
  and never creating directories, lock files, or mirrors on missing history.
  `syncFromDiskIfNeeded` captures a monotonic `stateGeneration: UInt64` before
  reading disk and skips committing (and emitting `summaryReady`) if any
  mutation advanced it; `JSONEncoder`/`JSONDecoder` are instantiated per
  operation; `summary(_:matches:)` compares count and `historyHash` directly
  without rebuilding `buildSummary()`; and `loadRecordsFailOpen` treats only
  `isStorageNoSuchFileError` as empty history (propagating errors such as
  `EACCES`).
- `append(_:)` reuses the in-memory record window when `FileStatStamp` is
  unchanged (avoiding full-file re-read and decode on every append), appends a
  single JSONL line via `AIStoragePrimitives.appendJSONLLine`, and compacts
  (atomically rewriting only the latest `maxRecordCount` valid rows) only when
  crossing `maxRecordCount` or self-healing skipped corrupt rows.
- JSONL decoding uses `AIStoragePrimitives.decodeJSONLLines` (raw `0x0A`
  splitting preserving `U+2028`/`U+2029`/`U+0085`) and **fails open**:
  corrupted or truncated rows are skipped while recording a privacy-safe
  diagnostic count (`accepted_learning_corrupted_rows:<n>`) instead of bricking
  snapshots, appends, or rebuilds. Compaction and maintenance `rebuild` rewrite
  only valid bounded rows so the file self-heals.
- Summary rebuilds are delayed and run on a utility task; `scheduleSummaryRebuild()`
  cancels and replaces `summaryTask` under the store lock, and `deinit` cancels
  any pending rebuild task. Summary-ready metadata contains only schema id,
  history hash, and counts (never raw input or accepted text), emitted outside
  both store and file locks only for changed schemas (including zero-count
  invalidations when a schema's last record is evicted).

`AIAcceptedLearningMaintenance` (`Sources/KnowTypeAI/AIAcceptedLearningMaintenance.swift`)
powers `knowtype-accepted-learning-tool` and `scripts/accepted-learning.sh`:

- `status` performs read-only inspection (using read-only `O_RDONLY` existing
  file locks) and reports `invalid_history_lines:<count>` and
  `invalid_feedback_history_lines:<count>` when corrupt rows are present.
- `rebuild` fails open on corrupt JSONL lines: skips undecodable rows in both
  accepted-learning and feedback histories, self-heals by rewriting bounded
  valid rows, rebuilds summaries/mirrors, and reports
  `skipped_invalid_history_lines:<count>` /
  `skipped_invalid_feedback_history_lines:<count>` in `status.warnings`.
- `clear --yes` removes accepted-learning and feedback history/summary/mirror
  files (plus any legacy `accepted-ai-learning.evicted-commits.json`), writes
  clear markers (`accepted-ai-learning.clear.json` and
  `accepted-ai-feedback.clear.json`) so active stores invalidate cached state
  immediately, removes the derived lexical profile cache files
  (`lexical-profile.json` and `LEXICAL_PROFILE.md`, checking
  `pathExistsOrIsSymlink` inside `withLexicalProfileFileLock`; they regenerate
  from Rime userdb on subsequent typing) so zero retained or previously evicted
  accepted-AI commits survive a clear or retried clear, and never touches Rime,
  provider profiles, Keychain data, `ENV.md`, or `CORRECTION.md`.
- `knowtype-accepted-learning-tool` validates flags strictly (`--yes` is rejected
  with exit code 2 for `status`/`rebuild`) and emits JSON to `stdout` and errors
  to `stderr`.

Privacy rules:

- skip the whole accepted-learning record when raw input, locked prefix, or
  accepted text contains secret-like content
- gate `AIAcceptedTermExtractor.extractTerms`, `buildSummary`, and
  `boundedCommit` on `TextProtection.containsSecretLikeContent` (rather than
  `requiresNoCorrection`) so developer sentences containing technical
  identifiers (`snake_case`, `camelCase`, `FastAPI`, `Swift`, `JSON`), code
  expressions, or embedded paths still contribute extracted technical terms and
  recent commits; `extractTerms` masks `url`/`email`/`file_path` spans before
  token extraction and `boundedCommit` still omits standalone URL/email/path
  entries
- do not log accepted text or raw input
- never write Rime userdb or call `sync_user_data`

`Sources/KnowTypeAI/AIAcceptedFeedbackLearning.swift` owns the separate
negative-signal data path. It shares the same lazy initialization, lock-free
`FileStatStamp`-cached `snapshot()`/`allRecords()` (with `stateGeneration`
stale-commit protection, 8 MiB `readBoundedData` caps, per-operation JSON
codecs, direct `historyHash` matching, and `isStorageNoSuchFileError`-only
empty-history handling), incremental `append()`, and fail-open JSONL decoding
(`accepted_feedback_corrupted_rows:<n>`) with self-healing compaction and
rebuild. It lazily caches rendered `AIAcceptedFeedbackContextSnapshot` values
(global and per-schema, cleared on summary updates), records only verified
post-accept edits under a bounded 500-record window, builds a bounded summary
with deduplicated latest-8 `replacementPatterns` (guarding range-addition
overflow in `replacementDeletedText`), strips/rejects internal `\r`/`\n` (and
Unicode line breaks) and `TextProtection.containsSecretLikeContent` in avoid
terms and replacement summaries using hoisted `static let` regexes, and renders
`AI_FEEDBACK.md` capped at `AIRequestBudget.feedback` (4,096 UTF-8 bytes) on
grapheme boundaries.
