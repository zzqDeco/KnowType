# Epic #255: Defensive Architecture Remediation & Cleanup

Status: Delivered

Short delivered record covering Epic #255 (`#256`–`#261`), removing over-defensive
failure traps, retiring dead legacy subsystems, unifying diagnostics, and
replacing static source-grep assertions with behavioral tests.

## Delivered Behavior

- **#256 — Provider Request Gate & AI Latency**: split interactive vs background
  request lanes, tuned retryable/429/auth cooldown thresholds, made corrupt gate
  cache fail-open, removed duplicate provider debounce, and fixed `withTimeout`
  race safety.
- **#257 — Core Privacy, Sanitization & Candidate Panel**: tightened secret-like
  false positives, relaxed short-prefix continuation echo rules, fixed CJK/ASCII
  spacing, unified Rime C-bridge locking, and fixed candidate panel lifecycle &
  paging edge cases.
- **#258 — IMK Hot Path & Stability**: eliminated transient Rime failure bricking,
  fixed prewarm preemption, guarded delayed re-anchor & feedback tracker races,
  and removed hot-path blocking disk I/O.
- **#259 — AI Context Memory & Storage Simplification**: replaced 5-file 2PC
  digest sidecars with a fail-open 3-step digest flow, stat-cached `ENV.md` and
  `CORRECTION.md` reads without read-path `chmod`, made JSONL stores tolerate
  corrupt lines, and removed evicted-commits ledger bloat.
- **#260 — Provider Storage & Settings UI Refactor**: simplified v1→v2 provider
  migration without tombstone traps, stabilized Keychain account names, added
  profile deletion / custom HTTP header editor / explicit API key clear / corrupt
  config recovery, retired `KnowTypePreferencePane`, and simplified Settings UI
  to Simplified Chinese.
- **#261 — Scripts, CLI, Resources, Retired Code, Tests & Docs**:
  - Fixed install/diagnose/rollback/packaging scripts, compressed input-method
    TIFF icon (<100 KB), simplified install backups, and retired dead local
    Pinyin engine (`TraditionalInputEngine`, `CorrectionEngine`,
    `ManagedLexiconPack`, `KnowTypeLexiconTool`, `CompositionBuffer`,
    `SessionSuggestionPipeline`, `InputSessionController`,
    `InputMethodLexiconRuntime`, dead Lexicon Settings tab, `ResponseNormalizer`,
    and unused `RimeMaintenanceService.syncUserDataIfIdle`).
  - Unified Swift/CLI/Settings diagnostics on `InstallationDiagnosticsSnapshot`
    and `knowtype-diagnostics-tool`, removing drifted inline Python parsing from
    `scripts/diagnose-inputmethod.sh`.
  - Modernized `KnowTypeDemo`, replaced unused `Package.swift` `__Snapshots__`
    resource copy with `exclude` (and added on-demand CLI build fallback in
    subprocess tests instead of linking `.executableTarget`s into `.xctest`),
    replaced ~787 static source-grep assertions with real behavioral/artifact
    tests, deleted 23 zombie `XCTSkip` tests, split monolithic coordinator and
    provider test suites, fixed subprocess `Pipe` deadlocks, and eliminated
    `/tmp` leaks in Rime tests.
  - Deduplicated `doc/src/Sources/KnowTypeAI/`, fixed `.Hans` doc contradictions,
    removed retired source notes, and retired 157 absorbed historical plans.

## Verification

- `bash -n scripts/*.sh scripts/lib/*.sh`
- `swift build`
- `swift test --skip CandidatePanelSnapshotTests`
- `./scripts/smoke-inputmethod-install.sh`
- `./scripts/perf-input-hotpath.sh`
- `./scripts/diagnose-inputmethod.sh`
- `git diff --check` and full markdown link validation (0 broken links)

## Docs Absorbed By

- [architecture.plan.md](../doc/architecture.plan.md)
- [interfaces.plan.md](../doc/interfaces.plan.md)
- [README.md](../README.md) & [README_CN.md](../README_CN.md)
- [doc/src/README.md](../doc/src/README.md)
- [InstallationDiagnosticsSnapshot.plan.md](../doc/src/Sources/KnowTypeAI/InstallationDiagnosticsSnapshot.plan.md)
- [KnowTypeDiagnosticsTool](../doc/src/Sources/KnowTypeDiagnosticsTool/README.plan.md)
- [ProviderRequestGate.plan.md](../doc/src/Sources/KnowTypeAI/ProviderRequestGate.plan.md)
- [AIContextMemoryRuntime.plan.md](../doc/src/Sources/KnowTypeAI/AIContextMemoryRuntime.plan.md)
- [AIDocumentStores.plan.md](../doc/src/Sources/KnowTypeAI/AIDocumentStores.plan.md)
- [AIRecommendationRuntime.plan.md](../doc/src/Sources/KnowTypeAI/AIRecommendationRuntime.plan.md)

## Retirement Criteria

- Retire once the next release cycle ships cleanly and all ongoing invariants
  remain stable in `doc/` and `doc/src/`.
