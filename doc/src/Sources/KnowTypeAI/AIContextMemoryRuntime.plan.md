# AIContextMemoryRuntime

## Responsibility

- Record sanitized committed typing events only while a usable provider lease is
  available, and serialize process-wide context digest work.
- Execute a clean 3-step digest flow: read a bounded pending JSONL batch, call
  the provider on `ProviderRequestLane.background` and atomically update the
  generated section of `ENV.md`, then archive processed events and best-effort
  persist `ENV.digest-schedule.json`.
- Keep append, retry, request, and archive costs bounded while failing open on
  corrupt or clock-skewed schedule state.

## Boundaries

- Provider generation and shared request gating belong to
  `ProviderRuntimeRegistry` and `ProviderRequestGate`; started transports are
  tracked rather than cancelled by new input.
- Provider request mapping and response normalization stay in
  `KnowTypeProviders`.
- The runtime does not record marked text and does not send protected-only
  batches to a provider. `sanitized(_:)` evaluates both original `rawInput` and
  `committedText`: secret-like content on either side symmetrically labels both
  fields `"protected:secret"` (taking precedence over URL/path/email/command),
  protected-app external deletes use `TextProtection.isProtectedAppBundleID`
  to label `"protected:delete"`, and content-based Level 0 matches (URLs,
  paths, emails, commands, code-like text) symmetrically replace both fields
  with the same `"protected:*"` label so `TypingEventStore.isProtectedOnlyEvent`
  archives the event locally without invoking cloud digest — without blanking
  ordinary Chinese/English prose typed in Xcode or Terminal to
  `"protected:command"`.
- `TypingEventStore` keeps the JSONL persistence and exact-prefix archive
  boundary. Its process-local inventory is shared by normalized path and is
  rebuilt only when `FileStatStamp` metadata changes.
- Does not maintain 2PC claim/receipt sidecars (`ENV.digest-claim.json`,
  `ENV.digest-archive-receipt.json`), claim-recovery loops, or 24-hour
  schedule-blackout latches.

## Behavior Notes

- Production injects one actor into every `KnowTypeInputController`, so
  `digestInFlight`, success history, and failure cooldown are process-wide.
- Registry-backed recording obtains a usable provider lease before appending an
  event and applies generation changes before append. A missing or disabled
  provider leaves no new JSONL event. All `ProviderRequestGate` calls run on
  `ProviderRequestLane.background` so background digests never block interactive
  typing recommendations. Batch, interval, protected-only, and cooldown gates
  check `TypingEventStore.inventory()` before decoding JSONL.
- One actor-owned deadline task (tracked via monotonic `deadlineToken` so firing
  tasks clear their handle without cancelling themselves) wakes batch-age,
  interval, local-failure-cooldown, coalesced-rerun, and shared-gate
  availability events. Calls arriving while `digestInFlight` is true coalesce
  via `digestRerunRequested` into a single post-completion rerun unless a
  gate-availability waiter is already active.
- Eligibility requires `>= 50` pending events or `>= 24h` oldest event age, at
  least 6 hours since the last successful digest, and fewer than 4 successful
  digests in the preceding rolling 24 hours.
- Schedule state (`ENV.digest-schedule.json`) stores only `lastDigestAt` and
  recent 24h `successfulDigestTimestamps` (best-effort persisted on success).
  Minor backward NTP clock skew (`<= 60s`) is tolerated (and retained in rolling
  history); on decode error or timestamps beyond the tolerance, the runtime
  fails open: logs `context_schedule_reset`, clears the corrupt file, resets
  schedule state, and never blocks `record(_:)` or creates a 24-hour blackout.
- Step 2 validates `ProviderRequestBudget` before entering `ProviderRequestGate`
  and runs `ENV.md` update + prefix archive inside
  `eventStore.commitPendingEvents(matching:beforeArchive:)` wrapped by
  `providerRegistry.commitIfCurrent(using:)` so stale generations never write
  `ENV.md` or archive events, and local file errors never pollute provider gate
  cooldowns. `recordDigestSuccess` runs only when `archiveResult.archived` is
  `true`; `markDigestFailure` anchors at post-LLM `nowProvider()`; and
  `pendingContentChanged` (plus `staleGeneration` when `providerRegistry != nil`)
  sets `digestRerunRequested = true`.
- Protected-only, blank, malformed, or single-oversized-line batches (including
  corrupt/whitespace-only files with `unprotectedEventCount == 0`, and skipping
  the 24-hour pending-age deferral when `oldestEventTimestamp == nil`) are
  archived locally without calling the provider or advancing the provider
  success cadence, and rearm the deadline when an unprotected tail remains.
- Provider lease application is strictly monotonic using
  `invalidatedProviderGeneration` and `providerLeaseHasProvider`; generation
  invalidation only clears state when `(requestIdentity, requestGeneration)`
  still matches the active lease (otherwise it coalesces a rerun on the newer
  generation).
- `context_event_truncated`, `context_backlog_trimmed`,
  `context_digest_deferred`, `context_archive_pruned`, and
  `context_schedule_reset` diagnostics carry counts, durations, and normalized
  reasons only, never typed text or provider output.
- `deadlineNanoseconds` guards `nanoseconds < Double(UInt64.max)` before
  converting to `UInt64`, `hardTimeoutMilliseconds` clamps before `* 1_000_000`,
  `emitDeferredDiagnostic` guards `.isFinite` and clamps deadline and cooldown
  seconds to `0...Double(Int.max / 2)` (with negative cooldowns clamped to `0`),
  and `deinit` cancels any active `deadlineTask`.

## Tests

- `AIContextMemoryRuntimeTests`
- `AIStoragePrimitivesTests`
- `ProviderRuntimeRegistryTests`
