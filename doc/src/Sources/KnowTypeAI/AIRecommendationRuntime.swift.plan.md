# AIRecommendationRuntime.swift

## Responsibility

- Own recommendation request budgeting, payload single-flight, response
  sanitization, caching, and caller-visible hard timeout behavior.

## Boundaries

- Provider concurrency, lane isolation, generation fencing, and cooldown
  ownership remain in `ProviderRequestGate`; input-method publication remains
  outside this file.

## Behavior Notes

- `Defaults.debounceMilliseconds` is `0` so the provider runtime does not add a
  second 350 ms sleep after `InputAIRecommendationRuntime`'s 450 ms input-method
  debounce; callers that want standalone provider-layer debounce can still pass
  an explicit `debounceMilliseconds`.
- All `ProviderRequestGate` interactions use `ProviderRequestLane.interactive`,
  so background `AIContextMemoryRuntime` digests never block live typing.
- The single-flight owner uses the gate's hard-timeout execution seam (backed by
  a single-resume 3-state `TimeoutRace` continuation). Waiters share that
  attempt and cannot multiply timeout failures.
- When all waiters for an in-flight payload fingerprint are cancelled, the
  shared attempt task is cancelled and tracked before resuming the final waiter;
  `drainCancellingAttempts` caps its wait to `cancellingDrainGraceMilliseconds`
  (100 ms by default) so slow-unwinding transports do not stall new typing
  keystrokes.
- Failure thresholds and cooldowns are owned solely by `ProviderRequestGate`
  (the redundant `AIHealthMonitor` has been removed).
- `join(prefix:continuation:)` inserts a space only when `prefix` ends with Han
  (`\p{Han}$`) and `continuation` starts with `[A-Za-z0-9]`, preventing spurious
  spaces between adjacent ASCII words/suffixes.
- `contextVersion` includes `request.feedbackContext?.sha256` alongside ENV,
  correction, and lexical profile hashes.
- A hard timeout returns to recommendation callers immediately while a
  cancellation-resistant transport keeps its interactive gate lease until actual
  completion.

## Tests

- `AIRecommendationRuntimeTests` covers zero default provider debounce,
  in-flight task cancellation and bounded drain grace, shared-payload timeout
  ownership, `withTimeout` race safety, `join(prefix:continuation:)` spacing,
  `feedbackContext` cache-key sensitivity, `AIRequestBudget` parity, and
  fail-open gate behavior.
