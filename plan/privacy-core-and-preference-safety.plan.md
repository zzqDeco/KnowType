# Privacy Guardrails, Core Sanitization, and Preference Plist Safety (Issue #240)

Delivered record for Issue #240 (Part of #239) on branch `fix/privacy-core-and-preference-safety`.

## Delivered Behavior

- **Level 0 secret privacy gate & symmetric redaction**:
  - `TextProtection.requiresNoCorrection` now includes `containsSecretLikeContent`, preventing secret credentials from entering local correction, lexical profile sanitization, or selection-history persistence while preserving the secret-only real-time cloud AI gate.
  - `AIContextMemoryRuntime.sanitized(_:)` and `protectedLabel(for:)` evaluate original `rawInput` and `committedText` symmetrically, prioritizing `"protected:secret"` and ensuring protected-only batches archive locally without triggering cloud digests.
- **Secret, URL, email, and shell command detection**:
  - Expanded `secretLikePatterns` to cover prefixed env/camelCase assignments, quoted secrets with spaces and unclosed quotes (excluding unquoted `true`/`false`/`null`/`none`/`nil`), URL userinfo credentials, `Authorization: Token`, PGP/SSH2 PEM headers, decoded JOSE header-validated JWS/JWE tokens (recognizing whitespace-padded JSON headers as well as compact `eyJ...`), and prefixed sensitive query parameters (without prefixing bare `key`).
  - Removed ambiguous `app`/`sh`/`cc`/`info`/`local`/`test` from `unambiguousBareDomainTLDs` while preserving `.bar` protection (PR #237), explicit schemes/paths/ports, and `printer.local`; suppressed sub-`url` ranges covered by `email`, `file_path`, or wider `url` matches; added longest-first shell operator matching and pipe/redirection target validation.
- **Prefix continuation sanitization**:
  - Guarded `maxCandidates <= 0` in `PrefixContinuationEngine`, made protocol joiner trimming leading-only (preserving trailing `|` in Markdown tables), stripped residual leading `|`/`｜` after duplicate boundary punctuation removal while keeping ordinary leading spaces, and expanded `suffixBoundaryPunctuation` with `！`/`!`/`？`/`?`/`、`.
- **Fail-closed preference plist & TIS/LaunchServices hardening**:
  - Added `KnowTypePreferencePlistSupport` for fail-closed plist loading, strict array validation, and non-empty `AppleSelectedInputSources` repair with `cfprefsd` sync and fallback selection.
  - Hardened `KnowTypeTISSupport` (`CFGetTypeID`), `KnowTypeLaunchServicesSupport` (record-scoped `lsregister -dump` parsing and lossy UTF-8 decoding), `KnowTypeInputSourceTool` (fail-closed plist repair, non-truncated failure exit code, non-deduplicated disable + TIS notification), and `KnowTypeInputMethodApp` (`IMKServer != nil` guard, non-deduplicated disable + notification, skip 2-second wait on select failure).
- **Lexicon, runtime preferences, diagnostics, and offline engine fixes**:
  - Hardened `ManagedLexiconPack` (path traversal/symlink/dir checks, transactional 2-file install with rollback, finite positive Rime weights + BOM/CRLF), `TraditionalInputSeedLexicon` (`Bundle(for:)` + `Contents/Resources/seed.tsv`), `InputMethodRuntimePreferences` (`didSet` + `Codable` clamping + strict CF type validation), `InputDebugDiagnostics` (disabled fast path + finite non-negative latency budget), lexicon resource/file/directory loaders (BOM, CRLF line numbers, symlink regular-file check, `~` expansion + canonical dedupe), `CorrectionEngine` (recomputed `protectedRanges`, punctuation-stripped technical/acronym/dotted token preservation, finite non-empty cloud candidates), `PinyinTables` (`lue`/`nue`), and `TraditionalInputEngine` (memo-before-budget + hoisted `tails` + no-poison memoization, spaced compact segmentation with single-token fallback, confidence-sorted first-character `LexiconIndex`, untrimmed strict `segmentCandidates`).

## Verification

- `swift build`
- `swift test --skip CandidatePanelSnapshotTests` (all targets pass with 0 failures)
- `git diff --check`

## Docs Absorbed By

- [doc/architecture.plan.md](../doc/architecture.plan.md)
- [doc/debug-diagnostics.plan.md](../doc/debug-diagnostics.plan.md)
- [doc/src/Sources/KnowTypeCore/TextProtection.plan.md](../doc/src/Sources/KnowTypeCore/TextProtection.plan.md)
- [doc/src/Sources/KnowTypeCore/PrefixContinuationEngine.plan.md](../doc/src/Sources/KnowTypeCore/PrefixContinuationEngine.plan.md)
- [doc/src/Sources/KnowTypeCore/CorrectionEngine.plan.md](../doc/src/Sources/KnowTypeCore/CorrectionEngine.plan.md)
- [doc/src/Sources/KnowTypeCore/TraditionalInputEngine.plan.md](../doc/src/Sources/KnowTypeCore/TraditionalInputEngine.plan.md)
- [doc/src/Sources/KnowTypeCore/PinyinTables.plan.md](../doc/src/Sources/KnowTypeCore/PinyinTables.plan.md)
- [doc/src/Sources/KnowTypeCore/ManagedLexiconPack.plan.md](../doc/src/Sources/KnowTypeCore/ManagedLexiconPack.plan.md)
- [doc/src/Sources/KnowTypeCore/TraditionalInputSeedLexicon.plan.md](../doc/src/Sources/KnowTypeCore/TraditionalInputSeedLexicon.plan.md)
- [doc/src/Sources/KnowTypeCore/InputMethodRuntimePreferences.plan.md](../doc/src/Sources/KnowTypeCore/InputMethodRuntimePreferences.plan.md)
- [doc/src/Sources/KnowTypeCore/InputDebugDiagnostics.plan.md](../doc/src/Sources/KnowTypeCore/InputDebugDiagnostics.plan.md)
- [doc/src/Sources/KnowTypeCore/TraditionalInputLexiconResourceLoader.plan.md](../doc/src/Sources/KnowTypeCore/TraditionalInputLexiconResourceLoader.plan.md)
- [doc/src/Sources/KnowTypeCore/TraditionalInputLexiconFileSource.plan.md](../doc/src/Sources/KnowTypeCore/TraditionalInputLexiconFileSource.plan.md)
- [doc/src/Sources/KnowTypeCore/TraditionalInputLexiconDirectoryResolver.plan.md](../doc/src/Sources/KnowTypeCore/TraditionalInputLexiconDirectoryResolver.plan.md)
- [doc/src/Sources/KnowTypeAI/AIContextMemoryRuntime.plan.md](../doc/src/Sources/KnowTypeAI/AIContextMemoryRuntime.plan.md)
- [doc/src/Sources/KnowTypeInputSourceSupport/README.plan.md](../doc/src/Sources/KnowTypeInputSourceSupport/README.plan.md)
- [doc/src/Sources/KnowTypeInputSourceSupport/KnowTypePreferencePlistSupport.plan.md](../doc/src/Sources/KnowTypeInputSourceSupport/KnowTypePreferencePlistSupport.plan.md)
- [doc/src/Sources/KnowTypeInputSourceTool/README.plan.md](../doc/src/Sources/KnowTypeInputSourceTool/README.plan.md)
- [doc/src/Sources/KnowTypeInputMethodApp/README.plan.md](../doc/src/Sources/KnowTypeInputMethodApp/README.plan.md)

## Retirement Criteria

- Retire once Issue #239 follow-up batches land on `dev` and release notes no longer need a standalone Batch 1 record.
