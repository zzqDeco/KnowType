# AIContextMemoryRuntime.swift

## Responsibility

- Own the process-wide Context Digest actor (`AIContextMemoryRuntime`), provider
  lease fencing, 3-step digest execution, and fail-open schedule cadence.

## Boundaries

- Does not own provider protocol encoding, input-method UI, or cross-process
  digest locking.
- Does not maintain 2PC claim/receipt sidecars (`ENV.digest-claim.json`,
  `ENV.digest-archive-receipt.json`), claim-recovery loops, or 24-hour
  schedule-blackout latches.
- `TypingEventStore` owns JSONL bounds, inventory, and prefix archival;
  `EnvironmentDocumentStore` owns `ENV.md` and `ENV.digest-schedule.json`.

## Behavior Notes

- Calls arriving while `digestInFlight` is true coalesce via
  `digestRerunRequested` into a single post-completion rerun (unless a
  gate-availability waiter is already active).
- Every scheduled deadline task (`scheduleDeadline`, `scheduleCoalescedRerun`,
  `scheduleGateAvailabilityWake`) binds to a monotonic `deadlineToken` and
  clears its handle without self-cancelling before calling `processIfNeeded`.
- All `ProviderRequestGate` operations run on `ProviderRequestLane.background`;
  local budget failures and local `ENV.md` / file commit errors stay outside
  gate cooldown accounting.
- Corrupt or future-timestamp `ENV.digest-schedule.json` triggers
  `resetScheduleState(reason:)`: deletes the corrupt schedule file best-effort,
  resets `lastDigestAt` and `successfulDigestTimestamps`, emits
  `context_schedule_reset`, and proceeds fail-open.
- After a successful commit, `recordDigestSuccess(at:)` updates in-memory
  rolling 24h history (capped at `maximumDigestsPerWindow`), persists
  `ENV.digest-schedule.json` best-effort, and rearms or cancels the deadline
  depending on whether tail events remain.

## Tests

- `AIContextMemoryRuntimeTests` covers the 3-step digest flow, User Notes
  preservation, fail-open corrupt/future schedule reset, cadence/rolling-budget
  enforcement, background/interactive lane isolation, local-error gate
  non-pollution, protected-only local archival, registry fencing, and
  `TypingEventStore` hot-path append/compaction/pruning.
- `AIStoragePrimitivesTests` covers stale-generation rerun preservation,
  reentrancy prevention, and `deadlineNanoseconds` saturation.
