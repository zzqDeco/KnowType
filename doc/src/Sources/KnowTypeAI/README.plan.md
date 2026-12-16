# KnowTypeAI

`KnowTypeAI` owns AI capability runtime behavior that must stay outside the IMK keydown path.

Current responsibilities:

- `AIRecommendationRuntime` builds real-time provider requests from raw input, optional user-confirmed `lockedPrefix`, app context, `ENV.md`, `CORRECTION.md`, and optional `LEXICAL_PROFILE.md`.
- `AIRecommendationRuntime` debounces for 350 ms by default for non-IMK direct callers, hard-times out after 10 seconds by default, caches, sanitizes returned continuations when a locked prefix exists, and reports ready/unavailable/ineligible state through `AIRecommendationState`.
- Caller-visible timeout returns immediately, while cancellation-resistant
  started transport keeps the shared identity lease until it actually ends;
  only the single-flight owner records that timeout failure.
- `AIRecommendationRuntime` treats `CancellationError` and URL-session
  cancellation as normal stale-control cancellation. These paths return idle,
  record cancellation diagnostics, and do not mark provider health failed or
  enter cooldown.
- `LazyDefaultAIRecommendationRuntime` can be constructed with
  `debounceMilliseconds: 0` for the input-method path, where
  `InputAIRecommendationRuntime` owns the trailing debounce, keeps started
  transport running, and generation-fences stale completion.
- `AIRecommendationDiagnosticSink` records request substates through macOS unified logging by default. Events carry request/composition identifiers, lengths, counts, elapsed milliseconds, and normalized reasons, but never raw input, candidate text, context document bodies, or API keys.
- `LexicalContextBuilder` produces top-K local lexical and tone summaries from recent commits, selection history, accepted AI summaries, and stored Rime userdb terms; current composition candidates, full DB files, full accepted-learning history, and raw logs are not sent. When the same accepted text appears in both accepted-AI summary and current recent commits, accepted-AI summary is the canonical source and the duplicate current commit is filtered. Input-method callers construct this context only after cheap AI schedule eligibility passes, and sanitization uses cached regular expressions.
- `LexicalProfileStore` initializes lazily, serves lock-free reads, and persists canonical lexical profile JSON under Application Support plus `~/.knowtype/LEXICAL_PROFILE.md` via simple atomic `0600` writes.
- `AIAcceptedLearningStore` and `AIAcceptedFeedbackStore` initialize lazily, serve lock-free `FileStatStamp`-cached reads, append incrementally using their in-memory windows, fail open by skipping corrupt JSONL rows with a diagnostic count (self-healing on compaction/rebuild), and mirror bounded diagnostics to `~/.knowtype/ACCEPTED_AI_LEARNING.md` / `ACCEPTED_AI_FEEDBACK.md`; only summaries feed prompt context.
- `AIRecommendationRuntime` only hard-blocks cloud AI recommendation when raw
  input or confirmed `lockedPrefix` contains secret-like credentials.
- Input-method callers keep noisy Level 0/protected app commits and protected
  app selection history out of lexical profile inputs, but those correction
  protection rules are not the cloud-AI disabled-state gate.
- `AIContextMemoryRuntime` records committed typing events and periodically asks the provider (on `ProviderRequestLane.background`) to summarize them into `ENV.md`, failing open on corrupt or clock-skewed `ENV.digest-schedule.json`.
- `ProviderRuntimeRegistry` owns process-level provider leases, cancels tracked
  active operations and fences recommendation/context results when the revision
  generation changes, and uses a `stat()`-cached revision fallback before
  eligible AI dispatch.
- Production shares one `AIContextMemoryRuntime` actor across all input
  controllers. `TypingEventStore` appends JSONL via a single `O_WRONLY | O_APPEND`
  write (mode `0600` on creation/rewrite only) and archives processed prefixes
  while `ENV.md` updates remain guarded by the current provider generation.
- `EnvironmentDocumentStore` and `CorrectionInstructionStore` load `~/.knowtype/ENV.md`
  and `~/.knowtype/CORRECTION.md` with `FileStatStamp`-keyed snapshot caching,
  mode `0600` on writes only (never `chmod` on reads), relaxed parsing of user
  edits, and fail-open UTF-8 scalar-boundary budget truncation so oversized user
  notes never disable AI.
- `ProviderRequestGate` is the single provider failure-threshold, lane-isolated
  concurrency, and cooldown coordinator (replacing the redundant
  `AIHealthMonitor`).

Testing concerns:

- provider requests must carry context documents; current-page Rime candidates must not be sent to providers or become locked prefixes unless the user has confirmed them
- when `lockedPrefix` is absent, provider `text` is a full commit-ready recommendation inferred from raw input and context, not a suffix that must be attached to a candidate hint
- no-locked-prefix real-time recommendation can trigger once raw input reaches three visible characters; locked-prefix recommendation keeps the stricter two-Han-or-six-visible-character threshold
- when `lockedPrefix` is present, returned text must stay prefix-locked
- lexical profile hash changes must invalidate AI recommendation cache entries
- Rime userdb parser tests must cover malformed rows, protected-token filtering, frequency ranking, and UTF-8 Chinese terms
- `AI 已禁用` must be reserved for secret-like raw input or locked prefixes;
  normal technical text, commands, paths, URLs, and protected app contexts stay
  eligible for real-time AI recommendation
- diagnostic tests should use an injected sink and assert stage names without relying on OSLog
- failure cooldown must suppress repeated provider calls
- cancellation must not enter failure cooldown or surface `AI 暂不可用`
- context digest must preserve `User Notes` in `ENV.md`, fail open on corrupt schedule state, and isolate background digests from interactive recommendations
- one pending context snapshot must produce at most one process-level digest;
  stale generations must not write ENV or archive newly appended events
- accepted AI learning and feedback must skip secret-like content, skip corrupt JSONL lines fail-open (self-healing on compaction/rebuild), and never write Rime userdb
