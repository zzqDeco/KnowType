# ProviderRequestGate

## Responsibility

- Own per-lane single-flight provider attempts (`ProviderRequestLane`:
  `.interactive` vs `.background`) per privacy-safe identity hash, generation
  fencing, failure thresholds/classification, fail-open best-effort cooldown
  cache persistence, and availability wakeups.

## Boundaries

- It never persists provider identity, configuration, credentials, input, or
  output, and it does not release a started-transport lane lease at
  caller-visible timeout.

## Behavior Notes

- Single-flight concurrency (`inFlight`) and retryable cooldowns are isolated
  per `(identityHash, lane)`, so background `AIContextMemoryRuntime` digests
  (`.background`) never block interactive typing recommendations
  (`.interactive`) with `.busy`. Rate-limit (429) and auth (401/403) cooldowns
  remain shared per `identityHash` across both lanes.
- Every admitted dispatch receives a non-reusable attempt id. Timeout failure is
  atomically recorded for that id before timeout is visible to the caller.
- The actor associates each active attempt id and generation with the exact
  phase fence and exactly-once completion callback used by its operation task.
  Generation invalidation (and implicit generation advancement in `preflight`,
  `beginAttempt`, and `recordFailure` via the shared `applyGenerationChange`
  helper) atomically aborts an admitted attempt, clears only that id, wakes
  waiters, and runs completion without cooldown (`invalidate` awaits completion
  inline; synchronous implicit-advance callers schedule completion via
  `Task.detached`). A started or started-timeout-owned transport retains the
  active lane lease until its real stale-fenced completion. Registry
  invalidation supplies an explicit target generation; phase/state mutation and
  waiter wake are linearized before an aborted attempt's asynchronous completion
  callback runs.
- `ProviderRequestAttemptFence` distinguishes `.abortedByCancellation` from
  `.abortedByInvalidation`. `beginTransport` succeeds only from the admitted
  phase; invalidated attempts throw `ProviderRequestGateError.staleGeneration`
  instead of `CancellationError`, and `perform` re-checks
  `state.generation == attempt.generation` before invoking `operation()`. If
  timeout ownership wins first, the gate records the failure (and persists only
  when cooldown is updated once threshold is met), releases that matching
  attempt, wakes waiters, and runs attempt completion without starting the
  provider. If transport already started, timeout records once (without
  duplicate persistence when `finishSuccess`/`finishFailure` observes
  `timedOut == true`) while the lane lease remains until the real operation
  completes.
- Caller cancellation after admission but before transport registration aborts
  only that attempt, wakes availability waiters, and creates no failure or
  cooldown. Once transport starts, its attempt remains owned until the real
  operation reaches its fenced completion path.
- Late success, cancellation, or error can release only its own attempt. A
  timeout-marked late result preserves the existing cooldown and cannot count a
  second failure or mutate a newer attempt.
- Failure thresholds and backoffs:
  - Retryable errors (`.timeout`, `.server5xx`, `.transport`): require
    `retryableFailureThreshold = 3` consecutive failures on a lane before
    starting per-lane cooldown `[15s, 30s, 60s, 180s]`, keeping
    `max(existing, candidate)` when an active lane cooldown is already longer.
  - `.invalidOutput`: diagnostic-only (`provider_gate_invalid_output`); never
    triggers global or lane cooldown.
  - `.auth` (401/403/missingAPIKey): requires `authFailureThreshold = 2`
    consecutive failures before a `60s` shared cooldown (cleared immediately on
    generation change).
  - `.rateLimit` (429): valid recovery hints clamp to `[1s, 1800s]` (1s..30m,
    `maximumCooldownInterval`). Without a hint, rate limiting uses
    `[15s, 30s, 60s, 180s, 300s]` (5-minute cap) and resets
    `rateLimitWithoutHintCount` to `0` once the cooldown naturally expires (with
    a 5-minute in-memory decay window after expiry so consecutive 429s escalate
    while hours-later 429s start fresh at 15s).
- Local `ENV.md` or file commit failures do not pollute provider gate cooldowns
  (`recordLocalCommitFailure` is removed).
- Persisted cache (`provider-request-gate.json`) is best-effort and fail-open:
  - Read paths never call `chmod` (`0600` is enforced on write via
    `secureAtomicWrite` in `AIStoragePrimitives`).
  - Missing files start empty. Read, decode, oversized (>64 KiB), non-regular
    file, invalid entry, or permission failures emit
    `provider_gate_persistence_reset`, best-effort unlink the corrupt file
    (without following symlinks or touching directories), reset in-memory
    persisted entries to empty, and proceed normally without locking out AI.
  - Write failures emit a reset diagnostic and keep in-memory state intact.
- An internal value-only `preflight(providerIdentity:generation:lane:)` reports
  `.available`, `.busy`, `.cooldown(until:)`, or `.staleGeneration` without
  acquiring an attempt.
- Persisted and in-memory cooldown deadlines are bounded to
  `maximumCooldownInterval` (30 minutes) before admission or waiter creation,
  returning the original `Date` unchanged when `interval <= maximumCooldownInterval`
  to avoid 1-ULP spurious rewrites; `rateLimitEscalationExpiresAt` is bounded to
  `maximumCooldownInterval + rateLimitWithoutHintDecayWindow`.
  Deadline-to-nanosecond conversion is explicit and saturating.
- `adoptPersistedGenerationIfNeeded` writes the adopted generation back to
  `states[key]` across `preflight`, `beginAttempt`, `recordFailure`, and
  `waitForAvailability` so subsequent stale generations are rejected and higher
  generations clear prior persisted cooldowns.
- `recordFailure` ignores budget, cancellation, and stale errors and resets
  lane/shared cooldowns when advancing generations.
- `waitForAvailability` and `registerAvailabilityWaiter` return immediately
  when `generation > state.generation` and `!laneState.inFlight`, and wait only
  for in-flight transport completion on that lane when an earlier attempt is
  still running.

## Tests

- `ProviderRuntimeRegistryTests` covers lane separation (`.interactive` vs
  `.background` in-flight isolation and shared 429/auth cooldown), 3-failure
  retryable threshold and `[15s, 30s, 60s, 180s]` backoff, `.invalidOutput`
  non-cooldown, 2-failure `.auth` 60s cooldown, `[1s, 1800s]` 429 hint clamp,
  `[15s, 30s, 60s, 180s, 300s]` no-hint ladder and post-expiry reset, fail-open
  corrupt/oversized/unreadable cache auto-reset, admission-to-transport
  cancellation, pre-transport timeout/invalidation rejection, single-failure
  ownership, started-transport generation fencing, and waiter release.
- `AIStoragePrimitivesTests` covers persisted generation adoption, pre-persistence
  failure filtering, and higher-generation availability waiter release.
