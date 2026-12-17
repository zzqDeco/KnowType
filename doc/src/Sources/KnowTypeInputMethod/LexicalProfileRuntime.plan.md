# LexicalProfileRuntime

Status: Active

`Sources/KnowTypeInputMethod/LexicalProfileRuntime.swift` owns the input-method side of persistent lexical profile refresh.

It keeps userdb snapshot reads, Rime userdb parsing, accepted-AI summary merging, lexical profile merging, profile file writes, and AI diagnostic logging outside `InputControllerCoordinator`. `InputLexicalCommitRuntime` passes recent commit/selection snapshots and a schema id after a commit or selection, while this runtime schedules the delayed background work and writes `LEXICAL_PROFILE.md` through `LexicalProfileStore.saveIfCurrent`.

Back-to-back `scheduleRefresh` calls from a single commit or burst of events within the 500 ms debounce window are coalesced in-place into one pending refresh task rather than cancelling and spawning duplicate tasks (only when `refreshGate.isCurrent` still holds, and `claimPendingRefreshState` verifies the expected generation before clearing `isDebouncePending`). Parsed `.userdb.txt` terms are cached by POSIX `stat` metadata (`mtime`, `size`, `inode`, `st_dev`) for real snapshot files on disk; before trusting the cache, the runtime re-locates the winning snapshot URL via `RimeUserDBTextSnapshotLocating` (when supported), compares pre-read/post-read/post-parse stamps so concurrent edits cannot poison the cache, and guards `storeCachedUserDBParse` on `!Task.isCancelled && refreshGate.isCurrent(expectedGeneration)`.

Accepted-AI summary rebuilds can finish after the first commit-triggered profile refresh. The runtime subscribes to summary-ready metadata and schedules a second background refresh for the latest matching schema so the persistent markdown/JSON mirrors eventually include `accepted-ai` source counts.

Summary-ready observation is tracked per `AIAcceptedLearningStore` provider via weak registrations so distinct providers never evict each other, while multiple runtimes sharing the same provider dispatch only to the runtime that most recently scheduled a refresh. Refresh task cancellation/generation updates are serialized so inactive controllers cannot replace the shared profile with stale commit or selection context. Both `cancelRefresh()` and `deinit` cancel pending refresh tasks and clear observer registrations so controller teardown cannot be followed by a stale profile write.

The runtime reads only existing Rime userdb text snapshots through `RimeMaintenanceService`'s `RimeUserDBTextSnapshotProviding` surface. It must not call explicit `sync_user_data`; sync remains a maintenance/manual/idle concern owned by `RimeMaintenanceService`.

AI request construction may ask through `InputLexicalCommitRuntime` for a request-local `LexicalContextSnapshot`, which merges persisted profile terms, accepted-AI summaries, and in-memory recent commits/selections. Current-page Rime candidates and full accepted-AI history are not sent. This read is strictly memory-only and safe for the IMK hot path: if persisted accepted-AI entries have been cleared externally, `lexicalContextSnapshot` filters them out in memory immediately and dispatches a coalesced background reload (tagged with `backgroundReloadToken` before clearing) instead of calling synchronous `store.reloadFromDisk()` on the main thread.
