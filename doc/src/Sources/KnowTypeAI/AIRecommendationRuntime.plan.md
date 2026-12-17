# AIRecommendationRuntime

## Responsibility

`AIRecommendationRuntime` owns real-time provider dispatch, response-state
construction, cache interaction, health reporting, and the final
`AIRecommendationCandidate` presented to input-method callers.

## Boundaries

- `PrefixContinuationEngine` in `KnowTypeCore` owns locked-prefix response
  sanitization and repair.
- Provider-specific request and response formats stay in `KnowTypeProviders`.
- The runtime must not rewrite a confirmed locked prefix while constructing
  display text.

## Behavior Notes

- When a request has a locked prefix, every provider candidate passes through
  `sanitizeContinuationDetailed`; rejected candidates do not reach ready state.
- The original locked prefix is retained as `prefixText`. The sanitized suffix
  becomes `continuationText`, and their join becomes `displayText`.
  `join(prefix:continuation:)` inserts a space only when `prefix` ends with a
  Han character (`\p{Han}$`) and `continuation` starts with `[A-Za-z0-9]`,
  avoiding spurious spaces between adjacent ASCII alphanumeric tokens (such as
  `"KnowType" + "s"`).
- Repaired suffix punctuation from `PrefixContinuationEngine` is preserved in
  final display text, including Chinese and English comma, period, semicolon,
  and colon. A single exact duplicate at the prefix boundary stays removed.
- Sanitizer repair and rejection reasons are emitted through privacy-safe AI
  diagnostics without logging candidate text;
  `OSLogAIRecommendationDiagnosticSink.record` checks
  `InputDebugDiagnostics.isEnabled(.ai)` before building diagnostic fields.
- `LazyDefaultAIRecommendationRuntime` obtains a registry lease only after the
  request passes provider-dispatch eligibility. It caches one recommendation
  runtime per provider generation, so cache and health state do not cross a
  configuration change.
- The runtime validates UTF-8 budgets before dispatch using `AIRequestBudget`
  (forwarding to `ProviderRequestBudget`): raw input and locked
  prefix are each at most 4 KiB (checked via `.utf8.count` in both
  `recommendation(for:)` and `isEligibleForProviderDispatch` before loading a
  provider), the recommendation logical payload is at most
  32 KiB, and the adapter HTTP body is at most 64 KiB. Local budget rejection is
  not a provider failure.
- Cache keys use the actual budgeted request payload fingerprint (with
  `contextVersion` folding in `feedbackContext?.sha256` alongside ENV,
  correction, and lexical hashes). The shared `ProviderRequestGate` runs
  recommendations on `ProviderRequestLane.interactive` so background digests
  never block live typing, and enforces failure thresholds, generation fencing,
  and bounded cooldowns without a duplicate `AIHealthMonitor`.
- `Defaults.debounceMilliseconds` is `0` so the provider runtime does not add a
  second 350 ms sleep after `InputAIRecommendationRuntime`'s 450 ms input-method
  debounce; callers that want standalone provider-layer debounce can still pass
  an explicit `debounceMilliseconds`.
- When an individual waiter for an in-flight payload fingerprint is cancelled,
  that caller unblocks immediately with `.idle` while any surviving waiter keeps
  the shared attempt alive; when all waiters are cancelled, the shared attempt
  task is cancelled immediately and tracked per `(requestGate, providerIdentity)`.
  Subsequent misses wait at most `Defaults.cancellingDrainGraceMilliseconds`
  (100 ms by default, instead of stalling up to 10 s for a slow-unwinding HTTP
  call), with millisecond initializer inputs clamped before `* 1_000_000` and
  `drainDeadlineNanoseconds` computed right before `drainCancellingAttempts`
  (after debounce and store reads) using saturating addition, relying on
  generation/requestID fencing to drop late results.
- `withTimeout` (`TimeoutRace`) uses a 3-state lock machine so its
  `CheckedContinuation` is guaranteed to resume exactly once under any race of
  timeout, cancellation, or error. Single-flight waiters share the owner's
  attempt without multiplying timeout failures, and a hard timeout returns to
  callers immediately while any cancellation-resistant transport retains its
  interactive gate lease until actual completion.
- Registry generation changes fence the old runtime operation. A provider that
  ignores cancellation can finish, but its result is `.stale` and is dropped
  before candidate UI publication.
- `LazyDefaultAIRecommendationRuntime` tracks monotonic
  `highestObservedGeneration` and `highestInvalidatedGeneration` so out-of-order
  lower-generation leases or stale completions cannot downgrade a newer runtime.
- `AIRecommendationRuntime.cache` is bounded to 256 entries with TTL expiry and
  LRU eviction.
- `AttemptCompletionSignal.wait` stores its timeout `Task` per waiter and
  cancels it immediately on completion, cancellation, or timeout removal.

## Tests

- `AIRecommendationRuntimeTests`
- `AIStoragePrimitivesTests`
- `InputAIRecommendationRuntimeTests`
- `ProviderRuntimeRegistryTests`
