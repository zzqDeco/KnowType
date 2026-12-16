# AI Concurrency, Gate Generation Fencing, and Storage Resilience

Status: Delivered

Short delivered record for Issue #243 (Part of #239), implemented on
`fix/ai-concurrency-gate-and-storage`.

## Delivered Behavior

- Added shared storage primitives in `Sources/KnowTypeAI/AIStoragePrimitives.swift`
  with `0600` private temporary staging, POSIX `rename(2)` atomic replacement,
  `EINTR`-safe `O_CREAT|O_RDWR` and read-only double-checked `O_RDONLY` `flock`
  helpers enforcing the acyclic global lock-ordering DAG, raw `0x0A` JSONL line
  splitting, and `pread`-checked JSONL line appending.
- Hardened `AIContextMemoryRuntime`: monotonic lease application
  (`invalidatedProviderGeneration`, `providerLeaseHasProvider`), guarded
  generation-matched invalidation, closed post-await reentrancy windows in
  `processIfNeeded` and unified `record(_:)`, pre-preflight capture of
  `(requestIdentity, requestGeneration)`, transient gate-persistence recovery
  rescheduling, IEEE-754-safe `deadlineNanoseconds` saturation, and `deinit`
  cancellation of `deadlineTask`.
- Hardened `ProviderRequestGate`: persisted generation adoption persisted back
  to `states[key]` across `preflight`, `beginAttempt`, `recordFailure`, and
  `waitForAvailability`; pre-persistence filtering of budget/cancel/stale errors
  in `recordFailure` with full state reset on generation advance; immediate
  release of higher-generation availability waiters when idle (waiting only for
  in-flight transport when busy); and `secureAtomicWrite` persistence.
- Hardened `AIRecommendationRuntime`: monotonic observed/invalidated generation
  tracking in `LazyDefaultAIRecommendationRuntime`, bounded 256-entry LRU + TTL
  cache eviction, and stored/cancelled timeout tasks in
  `AttemptCompletionSignal.wait`.
- Hardened `RimeUserDBLexicalProfile`, `LexicalContext`, and `AIRequestBudget`:
  serialized lexical profile commit/publish/rollback under
  `withLexicalProfileFileLock` -> `LexicalProfileStore.lock` with atomic
  `rename` rollback and `0600` staging/backups; finite positive frequency
  checks, non-tab line trimming, and column-0-only Rime-code penalty in
  `RimeUserDBTextParser`; grapheme-safe UTF-8 byte caps in
  `LexicalContextSnapshot.renderMarkdown` (`<= 6,144` B) and
  `AIAcceptedFeedbackStore.renderContextMarkdown` (`<= 4,096` B).
- Hardened `AIAcceptedLearning`, `AIAcceptedFeedbackLearning`,
  `AIAcceptedLearningMaintenance`, `AIDocumentStores`, `TypingEventStore`, and
  `KnowTypeAcceptedLearningTool`: raw `0x0A` JSONL handling (preserving PR #237
  strict throwing decode and clear-pin guarantees), single-lock
  `scheduleSummaryRebuild()` + `deinit` task cancellation, 500-record sliding
  window and cross-process reload with deduplicated latest-8
  `replacementPatterns` in `AIAcceptedFeedbackStore`, throwing feedback reads in
  `rebuild()`, unreadable-before-missing warning precedence and read-locked
  `status()`, structural markdown scrubbing without extra trailing newlines,
  `.invalidUTF8` classification in `CorrectionInstructionStore`, non-optional
  inventory cache metadata in `TypingEventStore`, and strict CLI flag/stream
  handling in `knowtype-accepted-learning-tool`.

## Verification

- `swift build`
- `swift test --skip CandidatePanelSnapshotTests` (1,430 tests executed across
  all 5 test targets, 0 failures; `KnowTypeAITests`: 325 executed, 0 failures,
  including 27 new regression tests across `AIStoragePrimitivesTests`,
  `LexicalProfileStoreTests`, `AIAcceptedFeedbackStoreTests`,
  `AIAcceptedLearningStoreTests`, and `EnvironmentDocumentStoreTests`).
- `git diff --check`

## Docs Absorbed By

- [AIStoragePrimitives](../doc/src/Sources/KnowTypeAI/AIStoragePrimitives.plan.md)
- [AIContextMemoryRuntime](../doc/src/Sources/KnowTypeAI/AIContextMemoryRuntime.plan.md)
- [ProviderRequestGate](../doc/src/Sources/KnowTypeAI/ProviderRequestGate.plan.md)
- [AIRecommendationRuntime](../doc/src/Sources/KnowTypeAI/AIRecommendationRuntime.plan.md)
- [RimeUserDBLexicalProfile](../doc/src/Sources/KnowTypeAI/RimeUserDBLexicalProfile.plan.md)
- [LexicalContext](../doc/src/Sources/KnowTypeAI/LexicalContext.plan.md)
- [AIAcceptedLearning](../doc/src/Sources/KnowTypeAI/AIAcceptedLearning.plan.md)
- [AIDocumentStores](../doc/src/Sources/KnowTypeAI/AIDocumentStores.plan.md)
- [TypingEventStore](../doc/src/Sources/KnowTypeAI/TypingEventStore.plan.md)

## Retirement Criteria

- Retire once all Issue #239 follow-up batches have landed on `main` and the
  updated `doc/src/Sources/KnowTypeAI/` notes have been stable across a release.
