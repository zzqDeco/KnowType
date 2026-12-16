# KnowType Architecture

KnowType is split into focused package layers:

- `KnowTypeCore`: product rules, correction, protected-input detection, prefix locking, and continuation sanitization.
- `KnowTypeProviders`: provider profile resolution, HTTP adapters, model discovery, and response normalization.
- `KnowTypeAI`: non-blocking AI recommendation, context-memory, correction-instruction, and provider-health runtimes.
- `KnowTypeInputMethod`: macOS input-method integration, marked text, key behavior, candidate state, and candidate-window presentation.
- `KnowTypeSettingsUI`: reusable SwiftUI settings for provider profiles, runtime preferences, privacy, local install guidance, and local lexicon status.
- `KnowTypeSettingsApp` / `KnowTypePreferencePane`: hosts for the shared settings UI.

The product boundary is strict: correction may refine the prefix, but continuation may only append text after the locked prefix. The input method does not expose a locked-prefix rewrite path.

## Input Pipeline

```text
raw input
  -> RimeConversionEngine / librime session
  -> current-page Rime candidates
  -> host compatibility policy
  -> IMK marked text or commit-only candidate panel
  -> KnowTypeAI recommendation slot
  -> commit
```

KnowType separates process-wide input mode from host carrier compatibility.
`ProcessInputModeStateRuntime` owns one host-lifetime state shared by all IMK
controllers. It starts in linked Chinese input plus Chinese punctuation, keeps
symbol width independent, and synchronizes punctuation whenever text mode
changes. App or window focus never reloads a bundle-specific mode.
`HostCompatibilityProfile` owns only the marked-text carrier. Standard text
clients, browsers, editors, IDEs, Electron shells, JetBrains-style clients, and
unknown AppKit-style clients default to inline attributed preedit so the
focused text field shows the raw composition. Terminal-style hosts start from
the same Chinese mode but use a full-width-space `NSAttributedString`
placeholder during Chinese composition for IMK ownership and candidate anchoring.
The real raw/preedit string is rendered in KnowType's candidate panel only when
the host receives a placeholder carrier. A UserDefaults write-mode override can
force any bundle into `commitOnlyComposition`; committed text still goes through
`insertText`. When the global text mode is ASCII, idle half-width printable
input passes through regardless of carrier profile; full-width printable input
is transformed and inserted by KnowType.

Level 0 protected input remains a correction/local-protection concept: it avoids
rewriting URLs, paths, commands, code-like text, and protected app contexts.
Real-time AI recommendation uses a narrower secret-only hard block, so normal
technical text can still ask for AI continuation. The production IMK hot path no
longer uses the clean-room `TraditionalInputEngine` as a Chinese conversion
fallback; when Rime is unavailable, KnowType keeps raw input usable and reports
degraded conversion state instead of synthesizing hidden local candidates.

## Core Layer

`KnowTypeCore` owns model-neutral behavior:

- `TextProtection` detects Level 0 correction-protection input such as secrets,
  URLs, emails, paths, commands (including shell pipes and redirections),
  code-like snippets, and protected app contexts (`isProtectedAppBundleID`), and
  separately exposes secret-like credential detection for cloud AI hard blocks.
  `requiresNoCorrection` includes `containsSecretLikeContent` so secrets are
  also blocked from local correction, lexical profile capture, and
  selection-history persistence without changing the secret-only real-time cloud
  AI gate. Unschemed bare-domain URL matching uses explicit TLD allowlists
  rather than defaulting unknown dotted pairs to URLs: classic/reserved domains
  (such as `github.com`, `openai.com`, `ark.cn-beijing.volces.com`, `self.com`)
  and non-code-prefixed short/tech domains (`go.dev`, `knowtype.ai`,
  `printer.local`, `nic.bar`, `cocktail.bar`) keep URL protection, while unknown
  dotted pairs and code-prefixed tech-TLD identifiers (`Mr.Smith`, `Dr.Zhang`,
  `hello.world`, `ok.thanks`, `v1.beta`, `account.id`, `user.io`, `data.ai`,
  `config.dev`, `item.to`, `KnowType.app`, `install.sh`, `main.cc`, `self.info`,
  `config.local`, `foo.test`) stay excluded unless given an explicit scheme,
  `www.`, port, or path. Slash commands (`/help`, `/今天`) are excluded from
  `file_path`, and mid-sentence prose semicolons (`I agree; however, ...`) do
  not trigger code-like protection. Sub-`url` ranges covered by `email`,
  `file_path`, or wider `url` matches are suppressed. Dotted calls, including
  bare `.bar` followed by `(` after optional whitespace, remain code-protected.
  This is lexical disambiguation, not DNS or intent validation, and it does not
  change the secret-only cloud AI gate.
- `TraditionalInputEngine` provides clean-room MVP pinyin decoding with compact segmentation, indexed lexicon lookup, typo normalization, same-pinyin candidates, partial-syllable handling, and initial abbreviations.
- `TraditionalInputEngine` is retained for core/offline tests, package-level demos, and lexicon tooling, but it is retired from the production IMK key path.
- `TraditionalInputEngine` raw-range segment metadata is legacy/offline behavior; the production IMK frontend no longer generates or applies those segment candidates.
- `TraditionalInputSeedLexicon` loads the clean-room seed lexicon from a bundled TSV resource across app, framework, and `KnowType.prefPane` host bundles (checking both `Contents/Resources/seed.tsv` and flat `seed.tsv`) instead of embedding the table in Swift source.
- `TraditionalInputEngine` can also be initialized with authorized local lexicon entries. Those entries use the same private index as the seed lexicon, so larger dictionaries, future bundled resources, and local user lexicons do not need a separate parser path.
- `TraditionalInputLexiconResourceLoader` parses audited JSON or TSV lexicon resources into the same entry shape before they enter the engine.
- `TraditionalInputLexiconCatalogLoader` composes multiple local resources, keeps valid entries when one resource fails, and records per-resource diagnostics for settings or debug UI.
- `TraditionalInputLexiconFileSource` reads JSON/TSV resources from explicit files or a directory, then hands them to the catalog path.
- `ManagedLexiconPackInstaller` can install the recommended Rime Pinyin Simplified pack by downloading a pinned Apache-2.0 source, verifying SHA256, converting it to local TSV with finite positive weight filtering, validating single-segment non-symlink target paths, and transactionally publishing the TSV plus metadata with rollback on failure.
- `CorrectionEngine` can boost generated prefix candidates from local user selection history without adding new dictionary entries or sending selection data to providers.
- English and mixed-input paths preserve technical tokens such as `API`, `JSON`, `FastAPI`, `iOS`, `macOS`, and `InputMethodKit`.
- `CorrectionEngine` may ask a configured provider for unknown pinyin-shaped input only in legacy correction/demo paths when `TraditionalInputEngine` reports no local candidate and the input is not protected technical or English text.
- `PrefixContinuationEngine` sanitizes provider output so continuation candidates do not repeat or rewrite the locked prefix.

Current Chinese-input coverage includes examples such as:

- `wo jue de zhege fagnan -> 我觉得这个方案`
- `wojuedezhegefagnan -> 我觉得这个方案`
- `nishishei -> 你是谁`
- `xianz -> 现在`
- `wsm -> 为什么`
- `sm -> 什么`
- `zmb -> 怎么办`
- `zhongguoren -> 中国人`
- `zhege api latnecy youdian gao -> 这个 API latency 有点高`

The bundled seed engine is intentionally small but should behave like a normal input method for the MVP cases it claims to support. Broader coverage enters through managed or user-owned local lexicons after license review; unknown pinyin-shaped gaps may use provider fallback only when the local engine has no candidate.

## Provider Layer

Every provider implements:

```text
func complete(_ request: LLMRequest) async throws -> LLMResponse
```

Provider-specific request and response shapes stay inside `KnowTypeProviders`. Core and input-method code only consume normalized `LLMResponse`.

Provider runtime loading uses:

- `ProviderProfile`: persisted metadata such as display name, kind, base URL, model, timeout, headers, custom HTTP mapping, and `secretName`.
- `ProviderProfileTemplates`: shared seeded defaults used by settings and runtime loading.
- `ProviderProfileResolver`: resolves `secretName` through `SecretStore`.
- `ProviderFactory`: builds the adapter for `openai_chat`, `openai_responses`, `anthropic_messages`, `gemini_native`, `ollama_native`, or `custom_http`.
- `ProviderConnectionDiagnostic`: settings-facing provider verification that sends a small prefix-locked continuation request and reports a normalized success or provider error.
- `KeychainSecretStore`: macOS storage for API keys under the `KnowType` service.
- `ProviderEndpointURLPolicy`: rejects credential-bearing or fragmented Base
  URLs and renders diagnostics without userinfo, query, or fragment.

Profile JSON schema v2 stores metadata, secret names, and a monotonic revision.
The production store serializes cross-process writers with a sidecar `flock` and
expected-revision transaction, then posts a revision-only change signal. API key
values never enter JSON. Changed keys receive immutable credential references so
a stale endpoint cannot resolve a newer key; old unreferenced items are cleaned
only after metadata commit. Custom headers are persisted as configured, so the
MVP docs warn users not to place bearer tokens directly in headers.

`ProviderRuntimeRegistry` observes that signal and owns process-level leases with
revision, generation, opaque configuration fingerprint, and provider. A missed
signal is recovered by checking the file revision before eligible AI work and
again before accepting provider completion or guarded persistence; ordinary key
handling never polls provider storage. Generation changes invalidate old results
and gate generations while started transports remain tracked until their actual
completion. A caller-visible hard timeout returns immediately but does not
release a shared-gate lease held by cancellation-resistant transport. Generation
changes clear provider-dependent recommendation cache, health, and
structured-output capability state without resetting digest success timing.
Each real gate attempt records at most one failure: the single-flight owner
records a hard timeout against a gate-issued attempt id before the timeout is
visible to its caller, while cancellation-marked late transport errors only
release that same attempt's lease. Failure counts clamp at 16 in memory and
persisted state.
Unreadable, undecodable, or unwritable persistent gate state blocks new provider
attempts until the state is verifiably repaired; generation invalidation never
turns that persistence failure into an empty cooldown state. A value-only gate
preflight exposes that state before recommendation context projection or digest
snapshot decoding. The shared gate retries a reload or rewrite on an actor-owned
5-to-60-second backoff, leaves the filesystem untouched between deadlines, and
allows the first new Provider generation to force one immediate revalidation.
Recovery preserves valid cooldowns and started-transport ownership; callers do
not keep process-lifetime persistence-blocked latches.

The seeded default provider is local OpenAI-compatible at `http://127.0.0.1:8317/v1`, with a blank model for `/v1/models` discovery and no embedded API key. Existing saved provider profiles override seeded defaults. Local OpenAI-compatible runtimes may leave the model blank for discovery. Remote OpenAI-compatible profiles require an explicit model ID.

## AI Layer

`KnowTypeAI` is the only layer that owns AI-specific input-method behavior:

- `AIRecommendationRuntime` builds real-time recommendation requests from raw input, optional user-confirmed `lockedPrefix`, app context, `ENV.md`, `CORRECTION.md`, and optional `LEXICAL_PROFILE.md`. Current-page Rime candidates are not sent to AI and do not become locked prefixes. Raw-input-only requests can trigger after three visible characters; confirmed locked prefixes keep the stricter two-Han-or-six-visible-character threshold.
- One process-wide `AIContextMemoryRuntime` records committed typing events and
  periodically summarizes them into the generated section of
  `~/.knowtype/ENV.md`. Its snapshot claim, ENV update, and archive commit are
  serialized so later appends remain pending and stale provider generations
  cannot persist results; registry-backed claim creation starts inside the same
  final current-lease guard as ENV and archive persistence. Registry-backed
  recording, including the gate-persistence-blocked append-only fallback,
  requires a usable provider lease before appending, so events entered while a
  provider is missing or disabled are not retained for a later provider. A
  usable fallback lease applies the current generation semantics but starts no
  network request, and applying that lease preserves the gate-persistence retry
  deadline already scheduled by the blocked preflight. After the asynchronous
  lease lookup, recovery is revalidated: a new claim backoff drops the event,
  completed recovery returns to normal append and scheduling, and only a still
  blocked episode uses the append-only fallback. A path-shared inventory makes
  ordinary append and scheduling decisions constant-cost after the first scan and keeps
  the oldest retained event timestamp as the pending-age anchor. Pending
  data is capped at 500 events/1 MiB, digest claims at 50 events/48 KiB, and a
  same-generation failure cooldown or shared gate-persistence backoff returns
  before digest snapshot decoding. Production digest eligibility requires either
  50 pending events or a 24-hour pending age, at least 6 hours since the last
  successful digest, and fewer than four successful digests in the preceding
  rolling 24 hours. Successful timestamps and the next deadline are stored in
  the existing privacy-safe schedule file, so restart does not reset the
  budget. Schedule loading keeps the storage-bounded history sorted and exactly
  deduplicated without applying the startup clock's rolling-window cutoff.
  Eligibility checks normalize a temporary copy, so stale anchors do not block
  forward-clock work while supported completion-time rollback can re-evaluate
  every loaded anchor. A live provider success samples wall time inside the
  final current-generation persistence operation, after provider completion and
  all registry generation/revision waits. The completion sample is the success
  anchor unless clock rollback requires the prior anchor's smallest
  representable successor; that monotonic value must remain inside the existing
  future-anchor bound. Completion-relative history normalization includes the
  actor's prior last-success anchor only while it remains inside the
  completion-relative rolling window and future bound, then sorts and
  deduplicates it. A prior anchor
  within the schedule's `<1 ms` semantic tolerance of the retained history's
  latest entry represents that same prior success and does not consume another
  slot; other anchors, including the current success, retain exact identity.
  After the current success anchor is included, live success and completed-claim
  recovery keep only the newest runtime-budget slots, including that anchor. The
  same final anchor drives the receipt, history, last-success state, recovery
  pending-tail bound/fallback, and persisted/in-memory deadline, so request
  latency cannot consume the next 6-hour or rolling-budget window. If the prior
  anchor already equals the completion sample's upper bound, the commit fails
  before claim, ENV, archive, receipt, or schedule-success mutation; pending data
  and the existing budget remain intact for the local commit-failure cooldown path. A
  successful prefix with a pending tail waits for the next 6-hour window instead
  of starting a catch-up request. A single actor-owned deadline
  task sleeps to the real batch-age, cadence, provider-cooldown, or
  shared-gate-availability deadline, including a multi-day 429 recovery hint.
  The first below-batch pending event receives its own forced deadline. While the actor is
  waiting for a busy gate, new records append only and return before another
  digest snapshot decode; malformed or oversized local prefixes rearm the same
  deadline when a tail remains. Calls received during an active digest set one
  coalesced rerun signal, which re-evaluates pending work once after the current
  success, failure, or stale-generation completion. An installed gate
  availability waiter takes precedence over that signal and wakes exactly one
  backlog re-evaluation after the gate becomes available.
- Context Digest success archives only its claimed prefix and then best-effort
  retains processed history for at most 7 days, 100 files, and 10 MiB. Existing
  history is not pruned during startup or installation. Protected-only eligible
  data archives locally without reading provider configuration and does not
  advance the provider-success interval; any unprotected tail is scheduled by
  the ordinary pending rules.
- `EnvironmentDocumentStore` creates and updates `~/.knowtype/ENV.md` as one
  managed marker pair plus one canonical User Notes section. It treats
  markerless files as user content, backs up abnormal files by content hash with
  mode 0600, recognizes managed boundaries only on exact marker lines, rejects
  invalid digest candidates before writes, and exposes a
  privacy-safe digest claim for recovery, plus bounded 0600 schedule state and
  archive receipt metadata containing only timestamps, counts, and hashes. The
  schedule accepts legacy JSON without the rolling-success list and uses its
  last-success timestamp as the existing cadence anchor.
  A live success writes its final-anchor receipt before processed archive
  creation or claimed-prefix removal; if that write fails, the claimed prefix
  remains pending and no processed archive is created. The receipt preserves
  time but is not archive proof. Recovery validates claim and ENV plus the
  processed archive's byte count and SHA-256 or the exact pending prefix. Before
  any recovery archive it validates or creates the receipt and then reuses that
  timestamp for schedule persistence. A missing receipt uses bounded recovery
  time, including the legacy boundary where the archive is already valid.
  Truncated or unreadable
  pending evidence remains blocked. A claim
  whose generated hash is not yet present in ENV remains blocked, and corrupt
  claim evidence is retried at most once per bounded 60-second actor deadline;
  intervening records are rejected without another recovery read or append. A
  first recovery establishes an actor-owned single-flight before its first
  cross-actor await, so concurrent record and process calls share one claim,
  gate, ENV, archive, and pending validation result. Only the current flight
  owner updates recovery latches or retry scheduling; a generation reset
  supersedes the old token without allowing it to clear newer state. A
  successful or claim-missing retry clears that local latch. Corrupt
  schedule state, including impossible date ordering or excessive future
  deadlines, is replaced by a conservative cadence deadline or stays
  fail-closed. Existing ENV content is chmod 0600 before any read; User Notes
  headings overlapping or preceding the managed pair are ambiguous, and an
  existing deterministic backup must be a matching regular non-symlink file.
- `LexicalProfileStore` persists top-K lexical context from Rime userdb sync exports, recent commits, and selection history. The readable mirror is `~/.knowtype/LEXICAL_PROFILE.md`; the canonical JSON lives under Application Support.
- `AIAcceptedLearningStore` keeps accepted-AI history in a sliding window of
  500 records by default and a separate eviction ledger capped at 4,096 digests
  during ordinary compaction. Every nonblank JSONL row must decode before
  append, startup compaction, or delayed rebuild can proceed; undecodable rows
  keep their original bytes rather than being silently dropped. Existing cached
  state survives failed reads, and fully decodable repaired history resumes
  normal bounded retention. A complete EOF row without LF is safely separated
  on append; a truncated tail remains untouched. Applied peer changes emit schema
  invalidations, including nonempty surviving schemas, even if the subsequent local append
  fails. Callbacks run outside both the store and file locks, without replaying
  unchanged metadata-current events, so lexical-profile observers can refresh.
- `AIAcceptedLearningMaintenance` shares the history lock and refuses rebuild
  on undecodable rows; read-only status reports invalid-row warnings. Confirmed
  clear remains destructive, including undecodable rows. Before changing the
  ledger or deleting history, clear pins prior retry entries, the ledger, and
  active-record digests in optional `pendingEvictedCommitEntries` within the
  existing schema-version-1 `accepted-ai-learning.clear.json` marker. No new sidecar is
  added. Ordinary appends may rotate the ledger but do not change these pins.
  Pin-write failure leaves ledger/history unchanged; after a successful pin,
  later failures still synchronize peers against actual retained disk history.
  Clear removes the ledger only after lexical JSON/markdown scrub succeeds,
  then rewrites the marker without the pending field. Old markers without that
  field remain readable; old maintenance writers do not retain it, so mixed
  old/new clear writers have no seamless recovery guarantee.
- `CorrectionInstructionStore` creates `~/.knowtype/CORRECTION.md`; it and
  pending/processed typing-event files enforce mode 0600 on creation, rewrite,
  and existing-file access. AI correction/recommendation prompts read
  instructions from this file, while the traditional engine remains
  deterministic.
- `AIHealthMonitor` counts provider timeouts, 429/5xx errors, and malformed responses. After repeated failures it enters cooldown so the input method can show an unavailable AI slot without sending more requests.
- The shared provider gate honors valid 429 recovery hints from 15 seconds
  through 7 days. `Retry-After` takes precedence over bounded structured JSON
  body hints. A 429 without a hint uses a dedicated 15-minute-through-24-hour
  sequence; non-429 backoff is unchanged. The digest rolling budget does not
  apply to realtime recommendation, while both paths still share gate health,
  generation fencing, cooldown, and one in-flight request per provider identity.
- `AIRecommendationDiagnosticSink` records privacy-preserving AI substates to macOS unified logging so provider latency, empty responses, prefix-lock filtering, stale drops, and cooldown can be diagnosed without logging raw input.
- Provider prompts are task-specific: real-time continuation uses suffix-only text when a locked prefix exists and full commit-ready text when only raw input and context are available, while correction and context digest keep separate instructions.

The input-method keydown path never awaits this layer. It publishes raw marked text and current-page Rime candidates first, then receives AI slot updates asynchronously. `InputAIRecommendationRuntime` owns request ids, generations, task cancellation, stale-result diagnostics, and stale-result validation for the IMK side of the real-time recommendation flow (releasing `stateLock` before invoking `@MainActor` state callbacks). Matching AI results update only the coordinator's fixed AI slot after request id, generation, composition id, raw revision, and raw input all still match. They cannot change Rime selection, marked text, base candidates, or panel visibility. `InputAIAcceptanceRuntime` owns post-commit AI acceptance side effects: accepted-learning records, typing-context events, accepted-feedback tracking orchestration, and protected/secret gates. It does not write host text or refresh candidate UI. `InputLexicalCommitRuntime` owns local lexical commit/selection side effects: bounded recent commits, protected selection-history recording, lexical profile refresh scheduling, and commit/selection event payload construction. `InputCompositionLifecycleRuntime` owns composition begin/finish lifecycle plans and first-begin trace-once state. `InputCommitDecisionRuntime` owns Space, Tab, Option-number, selected-row, AI acceptance, and prefix-learning commit decisions as value plans. `InputCommitApplicationRuntime` owns commit-result plan and context construction only; the coordinator still performs Rime processing, segment mutation, host insertion, marked-text cleanup, Rime reset, candidate-panel hide, anchor reset, AI/lexical runtime calls, and lifecycle event publication in order. Rime userdb sync is a maintenance action and is not part of commit. Commit/selection profile refresh is executed by `LexicalProfileRuntime` and reads only an already exported userdb snapshot; explicit `sync_user_data` is owned by `RimeMaintenanceService` for manual or idle maintenance paths. Keydown, Space, number selection, paging, and panel refresh do not read the userdb or touch disk for profile generation. Stale AI results are dropped by composition id and raw input before they can update the panel. `InputAIRecommendationRuntime` uses one 450 ms debounce (`AIRecommendationRuntime` defaults `debounceMilliseconds` to `0` so provider dispatch does not stack a second debounce), keeps an already-started transport running as stale during non-empty `input_changed` updates while coalescing the newest revision into `trailingWork` (which re-enters the 450 ms `startDeferred` debounce when the in-flight request completes), and immediately cancels any in-flight transport on session-ending resets (empty input, `reset`, `commit`, `escape`, `deactivate`, or `close`) so `AIRecommendationRuntime` drains the cancelled attempt after a cache miss and releases the shared `ProviderRequestGate` lease for the next session. Its logical and HTTP budgets are 32 KiB and 64 KiB; digest uses 64 KiB and 96 KiB, and local over-limit input is skipped without provider failure accounting. OpenAI-compatible adapters perform aggregate logical-payload preflight before model discovery and serialized-body preflight before completion transport.
Provider-generation stale results clear their own normal pending slot to idle only
while they still own the current publish slot; an older stale request cannot
clear a newer request, overwrite a newer skip state, or reach the panel callback.
Before a provider request starts, `InputAIRecommendationSchedulePolicy` makes the
pure schedule/skip decision for input stability, trigger length, secret-like
text, cloud-continuation preference, and provider availability. The coordinator
constructs the current input context and applies the returned AI state to the
candidate panel; request construction, deferred-dispatch cancellation, stale-result
checks, and lifecycle diagnostics live in `InputAIRecommendationRuntime`.
Current suggestion state is owned separately by
`InputSuggestionStateRuntime`. It stores the latest Rime-facing
`SuggestionResponse` plus the raw input that produced it, builds commit
snapshots for the existing commit policy, and clears only
resolved-composition no-provider fallback continuation rows after provider
availability becomes known. It does not restart the retired async
local-candidate path.

## Settings Layer

`KnowTypeSettingsUI` owns reusable user-facing configuration and status surfaces. `KnowTypeSettingsApp`, `KnowType.prefPane`, and the InputMethodKit preferences window host the same SwiftUI root view (`KnowTypeSettingsRootView`). The primary UI is a macOS settings surface with a sidebar, search, and grouped-form detail pages for input, candidates, Rime/user data, AI continuation, privacy, and diagnostics. Localized settings strings default to Simplified Chinese; English resources remain available for explicit English locale queries and missing-key fallback.

- `KnowTypeSettingsRootView` owns `ProviderProfilesViewModel` and `RuntimePreferencesViewModel` lazily through `@StateObject(wrappedValue:)` autoclosures (`= nil` default parameters) and passes them to `ProviderProfilesView` as `@ObservedObject`. View-local models (`LexiconSettingsViewModel`, `InputModePreferencesViewModel`, and the shared `InstallationDiagnosticsViewModel`) are likewise lazily initialized inside `@StateObject(wrappedValue:)` so SwiftUI body re-evaluations never trigger eager ViewModel construction.
- `ProviderProfilesViewModel` edits provider profile metadata, rejects stale
  revision baselines, preserves drafts on conflict, and coordinates secret-first
  immutable API-key updates through `SecretStore`. Changing draft provider kind
  clears transient `draft.apiKey` and restores the saved profile's transport
  fields and `secretName` when returning to its saved kind.
- Canonical provider metadata lives in generation-separated
  `providers.v2.json`. Install-time migration snapshots the legacy payload,
  uses a recoverable provisional tombstone until canonical metadata is durable,
  then finalizes the tombstone so a pre-v2 Settings writer cannot overwrite
  runtime state.
- Provider profile connection tests are transient and do not save profile metadata or draft API keys.
- `InputModePreferencesViewModel` edits punctuation language and symbol-width defaults stored in the shared `com.knowtype.preferences` defaults domain. The Input page's Restore Defaults action resets only `InputModePreferencesViewModel` and does not alter `RuntimePreferencesViewModel`.
- `RuntimePreferencesViewModel` edits candidate paging/layout and AI continuation behavior through the same shared defaults domain. The legacy input-scheme value remains persisted for compatibility but is not exposed in the Rime-only settings UI.
- `LexiconSettingsViewModel` reports the local JSON/TSV lexicon directory status by reusing `KnowTypeCore` directory resolution and lexicon file loading.
- Lexicon settings can create missing directories, create a non-overwriting sample TSV file, install the recommended managed lexicon pack, and display installed pack metadata.
- `InstallationDiagnosticsViewModel` (shared across Overview and Advanced Diagnostics via `ProviderProfilesView`) loads `InstallationDiagnosticsStatus` asynchronously off the main thread (`Task.detached` with a generation guard that drops stale results), avoiding synchronous filesystem and SHA-256 I/O during view rendering. Diagnostics read install-state, bundle metadata, Rime runtime presence, AI provider summary and storage-generation state, user-data file timestamps, and backup availability. They display rollback commands but do not execute rollback from inside the running input-method/settings process.

Settings status does not import the IMK frontend and does not own dictionary licensing. The macOS Keyboard/Input Sources page still only enables/selects the input method; KnowType-specific controls live in the IMK preferences window, with the prefPane retained only as an optional compatibility host.

## CLI And Local Tooling

KnowType includes small executable and shell-tooling targets for local
development, diagnostics, and lexicon management:

- `knowtype-demo` exercises the package-level correction, continuation, and
  commit flow without installing the input method.
- `knowtype-inputsource-tool` owns macOS Text Input Source status,
  TIS registration, legacy-mode disablement, selection calls, and explicit
  provider-storage migration commands used by local scripts. Provider metadata
  commands delegate to `KnowTypeProviders`; keeping them in the standalone
  helper avoids launching the installed IMK host during install or rollback.
- `knowtype-lexicon-tool` installs managed local lexicon packs through
  `ManagedLexiconPackInstaller`.
- `scripts/build-inputmethod-bundle.sh` packages the local InputMethodKit app
  bundle into `dist/KnowType.app`.
- `scripts/install-inputmethod.sh`, `scripts/diagnose-inputmethod.sh`,
  `scripts/rollback-inputmethod.sh`, `scripts/select-inputmethod.sh`,
  `scripts/repair-inputmethod-selection.sh`, and
  `scripts/uninstall-inputmethod.sh` form the local install, rollback, and
  acceptance workflow. `scripts/package-dmg.sh` builds the unsigned/not
  notarized Developer Preview DMG used as the default GitHub Release download.
- `scripts/smoke-inputmethod-install.sh` is the CI-safe script smoke path; it
  does not mutate Text Input Source state or prove target-app typing behavior.

Tooling is intentionally separate from product behavior. Scripts may prepare,
diagnose, or repair a local development installation, but manual acceptance in
real host apps remains the evidence for IMK behavior.
Install and rollback scripts swap only app/prefPane artifacts and preserve user
data in place. They use `knowtype-inputsource-tool` for registration and scoped
legacy cleanup without launching the input-method host, selecting KnowType, or
initializing Rime user data during installation. `install-state.json` and backup
manifests provide traceability for local upgrade testing without becoming
product runtime dependencies.
Backup manifest schema `2` binds each included artifact to its checksum,
bundle/version/build metadata, and code-signing requirement/identity. Rollback
validates the backup and staged copy before replacement. Shared canonical-path
and bundle-ID guards prevent any destructive installer path from treating a
same-name foreign PreferencePane as KnowType.
If the previous input-method host is still running, install/rollback stop before
replacement instead of killing the process, because shutdown can flush live Rime
LevelDB state.

## Input Method Layer

`KnowTypeInputMethod` is the macOS front end:

- `KnowTypeInputController` is the thin IMK bridge for lifecycle, key events, marked text, commit, and palette visibility.
- `KnowTypeInputController.recognizedEvents` registers only `keyDown`, preserving
  InputMethodKit's default click-outside `commitComposition(_:)` behavior.
  Shortcut modifiers are derived from each key-down event's flags, so separate
  `keyUp` and `flagsChanged` registration is not required.
- `KnowTypeInputController.didCommand(by:client:)` forwards standard responder
  navigation selectors to the coordinator. The selector path and raw key-event
  path share one candidate-navigation intent and handled contract; unknown
  selectors remain available to the focused host.
- Command/Control key-down maps to a host-shortcut intent. An active symbol
  session is cancelled before the event returns to the host, while key-up and
  flags-changed remain outside the production event registration.
- `InputSessionController` remains available for core suggestion and commit policy, but the active IMK path uses Rime prefix snapshots for keydown responsiveness and delegates AI recommendation to `KnowTypeAI`.
- `CompositionBuffer` remains available for legacy/session tests, but native Rime preedit is the production marked-text source during active Chinese composition.
- `InputMethodLexiconRuntime` remains available for legacy demos/tests and settings visibility, but local lexicon rebuilds are not part of the IMK key path.
- Runtime preferences are loaded at controller startup and new composition boundaries; active marked text is not rewritten when settings change.
- External runtime-preference refreshes reproject an active symbol session
  instead of publishing a normal suggestion frame over its candidate overlay;
  the panel uses the page size captured by that session.
- Text-to-symbol transitions use the native full-composition commit path and
  open symbol candidates only after text reaches idle. Focus and click-outside
  lifecycle first synchronizes the shared input-mode generation, then commits
  only when the current host identity and cursor ranges match the symbol
  session's captured host snapshot; generation or host-context changes cancel
  the symbol without a host write.
- Default runtime engine requests rebuild from current local lexicon directory contents instead of a process-wide static cache.
- The IMK controller publishes Rime preedit marked text and immediate current-page Rime prefix candidates on the keydown path, then updates the fixed AI recommendation slot asynchronously.
- Runtime local lexicon snapshot checks and engine rebuilds are retired from the IMK coordinator; Rime artifacts and shared data are validated by bundle smoke tests.
- `InputSelectionHistoryRuntime` records accepted prefix selections, skips
  protected selected text and raw input, persists selections through the local
  user-selection history store, and feeds only the active process's recent
  selection cache into lexical profile refresh.
- The input-method menu follows mature IMK inputs such as McBopomofo: common toggles appear first, user data and diagnostic folders are in the middle, and the localized settings item calls `showPreferences(_:)` to open the in-bundle settings window.
- `CandidatePanelRowBuilder` maps candidate-panel state into fixed and pageable
  semantic rows so selection, paging, and rendering share one ordering model.
- `CandidatePanelRenderer` projects those semantic rows into compact
  macOS-style render rows.
- `InputCandidatePanelPublicationRuntime` owns candidate-panel publication
  state, async stale-snapshot gating, explicit hide reasons, delayed re-anchor
  generation, panel diagnostics, and the `CandidatePanelPresenter`.
- `InputNativeCandidateNavigationRuntime` owns displayed native selection
  state, panel selection mapping, Rime highlight, current-page select, paging,
  and boundary paging decisions.
- `InputPunctuatorRuntime` resolves every production symbol rule to either final
  direct output or an immutable ordered candidate list. ASCII passthrough is a
  host-writer decision rather than a third symbol rule, and the coordinator
  applies that decision before punctuation context reads or rule evaluation.
- `InputActiveSessionRuntime` is the only active input-state owner. Its
  `ActiveInputSession` is mutually exclusive `none`, `text`, or `symbol`, and
  text and symbol sessions share one monotonic composition-id domain.
- `SymbolComposition` owns trigger, immutable candidates, selected index,
  revision, paging, captured host identity/ranges, lifecycle policies, and the
  latest successful presentation revision, carrier, and post-write host
  snapshot. `CandidatePanelState` is only its render projection.
- While a symbol session is active, arrow and paging navigation is consumed
  even when its clamped selection cannot move. The same trigger advances
  selection; printable fallthrough commits the current symbol and replays the
  original intent once. Ending the session restores ordinary host navigation.
- `InputCompositionStateRuntime` stores the text-session raw input,
  `CompositionBuffer`, revision, and delete-count state behind
  `InputActiveSessionRuntime`. The coordinator still owns Rime calls, host
  insertion, marked text, panel publication, AI cancellation, and lifecycle
  side effects.
- Symbol sessions expose the selected candidate through `composedString()` and
  an empty `originalString()`. Inline hosts receive the selected symbol as
  marked text; commit-only hosts receive the existing U+3000 placeholder while
  the panel preedit row shows the selected symbol. Selection changes update the
  same owned mark, while clamped navigation does not rewrite an unchanged
  revision.
- `InputCompositionLifecycleRuntime` owns composition begin/finish lifecycle
  plans, first-begin trace-once state, finish reason mapping, finished
  composition id capture, and owned marked-text clear intent.
- `InputSuggestionStateRuntime` owns current suggestion/raw-input snapshots,
  commit suggestion reads, and narrow no-provider fallback cleanup.
- `InputCommitDecisionRuntime` owns value-only Space, Tab, Option-number,
  selected-row, AI acceptance, and prefix-learning decisions. It can ask the
  coordinator to execute Rime Space, native candidate selection, segment
  application, or commit-result application.
- `InputCommitApplicationRuntime` owns commit-result plan mapping,
  AI/lexical side-effect context construction, accepted-feedback context
  construction. It returns values only; the coordinator remains the
  order-sensitive side-effect owner.
- `CandidatePanelPresenter` consumes `CandidatePanelFrame` values with
  composition id, raw revision, anchor source, panel model, and explicit
  visibility reason before touching the host's AppKit panel adapter.
- `CandidatePanelWindowController` owns the AppKit panel, mouse interaction, and row accessibility.
- `CandidateAnchorResolver` resolves panel geometry from host text-system rectangles.
- `CandidatePanelLayoutEngine` measures rendered rows before AppKit layout, chooses horizontal versus vertical
  presentation, computes panel size and edge avoidance, and compresses vertical rows when a constrained visible
  frame cannot fit the natural height.

The IMK controller uses `IMKTextInput.setMarkedText` during active composition. Inline hosts receive Rime preedit or the selected symbol as an attributed marked-text payload, including partial-commit text states where confirmed Chinese text and remaining raw input coexist. Terminal-style or override commit-only hosts receive only the full-width-space attributed placeholder; the candidate panel carries the real text or symbol preedit row above candidate rows for those hosts. Commit planning is value-only, then the coordinator clears KnowType-owned marked text and inserts raw input, the highlighted Rime candidate, an explicitly selected AI recommendation, or exactly one selected symbol depending on the active session.
`InputClientCompositionWriter` owns the host carrier write state, idle
half-width ASCII passthrough decisions, and KnowType-owned marked-text cleanup.
Owned marks are identified by both client and composition id so a stale symbol
transition cannot clear a newer composition.
The lower-level
`InputClientWriteCoordinator` still owns the actual `setMarkedText`/`insertText`
calls, `NSNotFound` replacement ranges, and privacy-safe diagnostics.

User selection history is stored under Application Support as
`user-selection-history.json`. This file is local candidate-learning data only;
it is not serialized into provider requests. Fresh IMK processes can load it for
local persistence continuity, but AI context receives only bounded lexical
summaries rather than the raw selection log.

## Candidate Window

KnowType uses a custom AppKit `NSPanel` as the primary candidate surface. It does not rely on `IMKCandidates` for active display because host-app behavior is inconsistent.

Candidate rows are flat and compact. `CandidatePanelRowBuilder` owns this row
order and `CandidatePanelState` and `CandidatePanelRenderer` both consume it:

- Rime prefix candidate 1 appears first
- the AI recommendation slot appears second when AI state is pending, ready, disabled, or unavailable
- remaining Rime prefix candidates appear after the AI slot
- legacy continuation candidates may still be represented by core/session tests, but the production IMK panel uses the AI slot for provider-backed continuation
- raw input appears only when no suggestion is available
- adaptive layout pages up to 6 visible rows; vertical-list mode can show up to 9 visible rows

Candidate-window layout keeps those row semantics but derives horizontal versus vertical presentation from measured
row widths. Horizontal layout targets 4-6 complete candidates; vertical layout is used when long phrases would
otherwise leave only 1-3 complete horizontal candidates. The panel uses AppKit popover material, dynamic system
colors, compact 16 pt candidate text, 11 pt monospaced shortcut labels, a 0.5 pt separator border, continuous
corners, and system shadowing. The layout layer does not drop selectable rows after shortcuts are assigned; on
constrained visible frames it compresses vertical row height and spacing, and hides only when the frame cannot fit
the current page at the minimum row height.

Panel publication is separate from Rime selection and commit decisions.
`InputCandidatePanelPublicationRuntime` applies visible or layout-impossible
frames only when raw input, raw revision, and composition id still match the
scheduled snapshot. It hides raw-empty and stale-suggestion snapshots with
explicit reasons, and delayed re-anchor callbacks can republish only the latest
same-raw-input, same-composition active panel.

Mouse hover selects enabled visible rows, click and VoiceOver press commit the
same target as keyboard selection, and disabled/status rows cannot commit.
Trackpad deltas accumulate to at most one page per began-to-ended gesture,
momentum is ignored, and phase-less wheel paging has a 120 ms cooldown.
`InputNativeCandidateNavigationRuntime` maps visible
panel selections to native selection identities and drives Rime navigation
keys. Arrow keys update Rime's highlighted candidate: right/down at the page end moves to the
next page's first row, while left/up at the page start moves to the previous page's last row. Explicit
`PageUp`/`PageDown` keep working while composition is active even if the panel is hidden.
Rime-compatible paging punctuation (`-`/`=`, `,`/`.`) also drives the native Rime page state before punctuation
commit fallback. Pending, unavailable, or ineligible AI state rows are visible but disabled; ready AI rows use Tab
as their visible shortcut and do not take ordinary number keys from Rime candidates. Row accessibility elements expose button-like
labels and press actions for enabled candidates, static-text semantics for disabled AI status, and selected-children notifications
when the highlighted row changes. Candidate-panel screenshot baselines live under
`Tests/KnowTypeInputMethodTests/__Snapshots__/` and cover light horizontal, dark vertical, and AI-status examples.

Candidate positioning is centralized in `CandidateAnchorResolver`. The resolver
uses fixed synchronous probe budgets and falls back in this order:

1. up to four deduplicated marked and selected `firstRect` ranges
2. unexpired last usable anchor scoped by composition, bundle, and an
   unambiguous current screen
3. up to four deduplicated strategic IMK-inline line-height positions
4. one Accessibility focused-range resolve when permission is already granted,
   throttled for 100 ms by composition and app from the actual monotonic attempt
   time
5. an otherwise valid scoped cache deferred by ambiguous multi-screen topology
6. stable safe point inside the screen visible frame

Pointer location is not used as a moving candidate anchor.

## AI And Provider Timing

When a provider is configured, KnowType publishes raw marked text and local prefix candidates immediately. The second slot enters a pending AI state and is updated only when `AIRecommendationRuntime` returns a current result. If the provider fails, local correction still works and commit remains available, but KnowType does not show local mock continuation text as AI output.

No-provider paths remain traditional-input usable. Production runtimes can show
`AI 未配置`, disabled, pending, ready, or unavailable state in the second slot.
Disabled real-time AI maps to secret-like raw input or locked prefixes; ordinary
technical text, paths, URLs, commands, and protected app contexts do not directly
produce `AI 已禁用`.

## Privacy And App Rules

Level 0 correction protection keeps these inputs from being rewritten by local
or cloud correction:

- URL, email, path, command-like, and code-like text commits unchanged by default.
- Terminal, iTerm, and Xcode contexts remain correction-protected by bundle
  identifier.
- Technical-token preservation does not automatically make an input Level 0;
  secret-like content determines the real-time AI hard block.

Cloud AI recommendation uses secret-only hard blocking. Candidate hints that
look like credentials are filtered before the request; safe hints remain usable.

Manual MVP acceptance must cover TextEdit, Safari, Chrome, Xcode, Terminal, WeChat, and Feishu because IMK behavior varies by host text system.
