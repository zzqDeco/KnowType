# ProviderRuntimeRegistry

## Responsibility

- Own the process-level provider revision, generation, opaque fingerprint, and
  provider lease used by recommendation and context-memory runtimes.
- Share the process-level `ProviderRequestGate` with recommendation and digest;
  cancel tracked active operations and reject stale generations on config
  change while keeping cancellation-resistant started transports tracked on
  their gate lane until real completion.

## Boundaries

- Profile persistence and the cross-process revision signal belong to
  `KnowTypeProviders`.
- Recommendation prompts, response sanitization, and context snapshot policy
  stay in their existing AI runtimes.
- The registry must never run from the ordinary key hot path or expose endpoint,
  model, header, profile name, or secret values in diagnostics.

## Behavior Notes

- The distributed revision signal invalidates active leases immediately.
- Every eligible AI dispatch checks the file revision as a missed-signal
  fallback using `ProviderRuntimeLoader.makeDefaultRevisionLoader` (backed by
  `StatCachedProviderRevisionReader`), avoiding repeated `flock(LOCK_SH)` and
  JSON decode when `providers.v2.json` metadata (`mtime`/`inode`/`size`) is
  unchanged. Operation completion and guarded persistence check it again before
  accepting provider work; ineligible recommendation and protected-only pending
  digest paths do not.
- Configured and genuinely unconfigured (`isUnconfigured == true`, including
  deterministic missing API keys) leases take
  the same fast path when no publication is pending, whereas transient
  credential/load failures (`provider == nil && !isUnconfigured`) remain
  retryable on subsequent dispatches at the same revision; cold-start and
  revision transitions publish the loaded lease directly without double-loading.
- A generation change cancels all tracked `activeOperations`, invalidates the
  old gate generation, clears structured-output capability state, and fences
  late results. It does not reset the digest's last successful commit time.
  Per-generation recommendation runtimes supply fresh caches. The registry
  creates one actor-owned transition with an explicit target generation before
  awaiting gate invalidation. It keeps the latest accepted/pending revision
  monotonic and publishes the target generation, a provider-less provisional
  lease, and that revision before clearing the transition or waking waiters. A
  runtime load can fill that provisional lease in the same generation when its
  fingerprint is unchanged or the provisional fingerprint is unavailable. A
  different real fingerprint at the same revision starts a bounded new
  generation transition; one eligible-dispatch lookup attempts at most one such
  replacement and returns the current provider-less lease on fingerprint
  oscillation, allowing a later lookup to retry instead of remaining permanently
  pending. Repeated signals for one revision are ignored; higher revisions merge
  into a monotonic pending target while a transition is active and then form a
  later transition. Every await return rechecks the transition token and the
  generation, revision, and lease before accepting state, so stale disk reads
  cannot overwrite a newer signal. Cancellation-resistant transports remain
  tracked on their gate lane until work actually ends. A caller timeout records
  the timeout failure immediately, and a late transport success does not erase
  any recorded cooldown state. Only the task owning a real gate attempt records
  its timeout; a cancellation-marked late error releases the lease without
  recording a second provider failure.
- `perform(using:)` refreshes disk revision and checks generation before
  accepting either success or failure. `commitIfCurrent(using:)` repeats the
  refresh before persistence, so missed notifications still produce only a
  stale drop.
- Diagnostics contain revision, generation, configured state, and only the
  first 12 hexadecimal characters of the SHA-256 fingerprint;
  `InputDebugProviderRuntimeDiagnosticSink.record` checks
  `InputDebugDiagnostics.isEnabled(.ai)` before constructing fields.
- The shared gate persists cooldown state best-effort under `~/.knowtype` using
  bounded atomic mode-0600 storage (set on write only). It contains only the
  privacy-safe identity hash, optional lane, cooldown deadline, failure class,
  and bounded counts; it never stores in-flight state, endpoint, model, prompt,
  input, output, or credentials. Expired, successful, invalidated, and
  superseded-generation entries are removed; corrupt or unreadable cache files
  are auto-reset fail-open with `provider_gate_persistence_reset` so AI is never
  locked out. Writes use stable ordering, bounded entry trimming, and a strict
  64 KiB encoded limit. Cooldown waiters are actor-owned per lane and
  invalidation wakes them immediately instead of sleeping an old deadline.
  Test-created gates are in-memory unless a temporary persistence URL is
  explicitly supplied. Failure counts clamp at 16 in memory and on disk.

## Tests

- `ProviderRuntimeRegistryTests`
- `AIContextMemoryRuntimeTests`
- `InputAIRecommendationRuntimeTests`
