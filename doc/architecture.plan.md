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
signal is recovered by a lightweight `stat()`-cached file revision check before
eligible AI work and again before accepting provider completion or guarded
persistence; ordinary key handling never polls provider storage. Generation
changes cancel active tracked operations, invalidate old results and gate
generations, and clear provider-dependent recommendation cache and
structured-output capability state without resetting digest success timing;
cancellation-resistant transports remain tracked on their lane until their
actual completion. A caller-visible hard timeout returns immediately while
cancellation-resistant transport retains its lane lease until real completion.
Each real gate attempt records at most one failure: the single-flight owner
records a hard timeout against a gate-issued attempt id before the timeout is
visible to its caller, while cancellation-marked late transport errors only
release that same attempt's lease. Failure counts clamp at 16 in memory and
persisted state.
Persisted gate state (`provider-request-gate.json`) is a fail-open best-effort
ephemeral cache: unreadable, undecodable, oversized, or corrupt cache state
emits `provider_gate_persistence_reset`, removes the corrupt file best-effort,
resets in-memory persisted entries, and lets new provider attempts proceed
normally without locking out AI.

The seeded default provider is local OpenAI-compatible at `http://127.0.0.1:8317/v1`, with a blank model for `/v1/models` discovery and no embedded API key. Existing saved provider profiles override seeded defaults. Local OpenAI-compatible runtimes may leave the model blank for discovery. Remote OpenAI-compatible profiles require an explicit model ID.

## AI Layer

`KnowTypeAI` is the only layer that owns AI-specific input-method behavior:

- `AIRecommendationRuntime` builds real-time recommendation requests from raw input, optional user-confirmed `lockedPrefix`, app context, `ENV.md`, `CORRECTION.md`, and optional `LEXICAL_PROFILE.md`. Current-page Rime candidates are not sent to AI and do not become locked prefixes. Raw-input-only requests can trigger after three visible characters; confirmed locked prefixes keep the stricter two-Han-or-six-visible-character threshold.
- One process-wide `AIContextMemoryRuntime` records committed typing events and
  periodically summarizes them into the generated section of
  `~/.knowtype/ENV.md`. Registry-backed recording requires a usable provider
  lease before appending, so events entered while a provider is missing or
  disabled are not retained for a later provider. `TypingEventStore` appends via
  a single `O_WRONLY | O_APPEND` write (setting `0600` only on file creation or
  atomic compaction/archive rewrites) and maintains a path-shared
  `FileStatStamp`-validated inventory so ordinary append and scheduling
  decisions avoid JSONL decoding and track the oldest retained event timestamp
  as the pending-age anchor. Pending data is capped at 500 events/1 MiB
  (compacting to 450 events/768 KiB) and digest batches at 50 events/48 KiB.
  Production digest eligibility requires either 50 pending events or a 24-hour
  pending age, at least 6 hours since the last successful digest, and fewer than
  four successful digests in the preceding rolling 24 hours.
  The runtime follows a clean 3-step flow:
  1. read a bounded pending batch (archiving protected-only, blank, malformed,
     or single-oversized-line prefixes locally without advancing provider
     cadence);
  2. call the provider on `ProviderRequestLane.background` respecting
     `ProviderRequestGate` (local `ENV.md` or file commit errors never pollute
     provider gate cooldowns) and atomically update `ENV.md`'s generated
     section inside a synchronous `ProviderRuntimeRegistry.commitIfCurrent`
     guard;
  3. archive the exact processed prefix to `events/processed/` (best-effort
     pruning to 7 days, 100 files, and 10 MiB while protecting the new archive)
     and best-effort update `ENV.digest-schedule.json` (`lastDigestAt` + rolling
     24h success timestamps).
  Schedule persistence fails open: if `ENV.digest-schedule.json` fails to decode
  or contains invalid/future timestamps, the runtime logs
  `context_schedule_reset`, clears the corrupt file, resets schedule state
  cleanly, and never blocks `record(_:)` or imposes a 24-hour blackout.
  A single actor-owned deadline task (tracked via monotonic `deadlineToken` so
  firing tasks clear their handle without cancelling themselves) sleeps to the
  real batch-age, cadence, provider-cooldown, or shared-gate-availability
  deadline without polling; calls arriving during an active digest coalesce into
  one post-completion re-evaluation unless a gate availability waiter is already
  active.
- `EnvironmentDocumentStore` (`ENV.md`) and `CorrectionInstructionStore`
  (`CORRECTION.md`) use `FileStatStamp`-keyed snapshot caching, enforce mode
  `0600` on writes only (never `chmod` on reads), and fail open on budget
  overflow by truncating oversized `User Notes` or `CORRECTION.md` content
  cleanly on a valid UTF-8 scalar boundary in memory instead of throwing budget
  errors and disabling AI. `EnvironmentDocumentStore` tolerates user-edited
  marker or `## User Notes` variations on read (read-only), rejects invalid
  digest candidates before writes, and normalizes canonical layout with a single
  `0600` migration backup on the next digest write while keeping full raw
  `User Notes` intact on disk.
- `LexicalProfileStore` initializes lazily (zero `flock` or disk I/O on startup),
  serves lock-free reads, and writes canonical JSON (`lexical-profile.json`) plus
  the readable `~/.knowtype/LEXICAL_PROFILE.md` mirror via simple atomic `0600`
  writes (`write temp -> rename`).
- `AIAcceptedLearningStore` and `AIAcceptedFeedbackStore` initialize lazily
  (zero `flock` or disk I/O on IMK controller startup), keep sliding windows of
  500 records by default, serve lock-free `FileStatStamp`-cached `snapshot()`
  reads, append incrementally using their in-memory windows (compacting only
  when crossing `maxRecordCount` or self-healing skipped corrupt rows), and fail
  open on corrupt JSONL lines by skipping undecodable rows with a privacy-safe
  warning count instead of bricking appends, snapshots, or rebuilds. Summary
  callbacks run outside store and file locks for changed schemas so
  `LexicalProfileRuntime` can refresh.
- `AIAcceptedLearningMaintenance` shares the history lock: `status` reports
  corrupt-line counts; `rebuild` fails open by skipping undecodable JSONL rows,
  rewriting bounded valid rows to self-heal, and reporting skipped-line warnings;
  confirmed `clear --yes` removes accepted-learning and feedback files (plus any
  legacy evicted-commits file), writes clear markers for live stores, removes
  the derived lexical profile cache files (`lexical-profile.json` and
  `LEXICAL_PROFILE.md`, which regenerate from Rime userdb on subsequent typing)
  so no retained or evicted accepted-AI commits can survive, and never touches
  Rime, provider profiles, Keychain, `ENV.md`, or `CORRECTION.md`.
- `ProviderRequestGate` is the single provider failure/cooldown coordinator
  (replacing the redundant `AIHealthMonitor`). Single-flight concurrency and
  retryable cooldowns are isolated per `(identityHash, lane)` (`.interactive`
  for live typing recommendations vs `.background` for context digests), while
  rate-limit (429) and auth (401/403) cooldowns are shared per identity. Valid
  429 hints are clamped to `1s...30m` (`Retry-After` takes precedence over
  bounded structured JSON hints); 429 without a hint uses `[15s, 30s, 60s,
  180s, 300s]` and resets after expiry. Retryable errors require 3 consecutive
  failures before `[15s, 30s, 60s, 180s]` per-lane cooldown; invalid output is
  diagnostic-only; auth errors require 2 consecutive failures for a 60s shared
  cooldown. The digest rolling budget does not apply to realtime recommendation.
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
