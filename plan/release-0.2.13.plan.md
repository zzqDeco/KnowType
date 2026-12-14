# KnowType v0.2.13 Developer Preview Release

Status: Active

## Summary

Release `v0.2.13` as a GitHub Developer Preview from single-trunk `main`
(building on `main@141134f`). This is the first release cut through the
retired-`dev` workflow: bump version metadata via PR into `main`, then push an
immutable `release/v0.2.13` archive branch directly from the resulting `main`
tip to trigger `.github/workflows/release.yml`, which validates parity, builds,
tests, packages DMG/ZIP assets, creates the permanent annotated `v0.2.13` tag,
and publishes the GitHub Release.

Distribution remains the prerelease channel: Developer Preview DMG plus local
MVP zip, both ad-hoc signed (`CODESIGN_IDENTITY=-`) and not notarized.

## Scope

- Bump `CFBundleShortVersionString` to `0.2.13` in both
  `Resources/InputMethod/Info.plist` and `Resources/PreferencePane/Info.plist`
  while keeping both template `CFBundleVersion` values at `2` (CI packaging
  injects `GITHUB_RUN_NUMBER`).
- Update current DMG checksum and local MVP zip installation examples in
  `README.md` and `README_CN.md` from `v0.2.12` to `v0.2.13`.
- Move `plan/release-0.2.12.plan.md` to `Delivered` and record this release plan
  in `plan/README.md`.

## Included Changes Since v0.2.12

- **IMK Apple Music / host focus & backup safety** (PR `#238`): avoid reverse-XPC
  queries during idle `deactivateServer`/`commitComposition`, and archive
  install backups as `ditto` zip archives so LaunchServices never registers
  stale backup `.app` bundles.
- **Full-repo bug audit fixes (`#239` / `#240`–`#244`)**:
  - Privacy, core & system preference safety (PR `#248`): block secret-like
    credentials (including decoded JOSE JWT headers, prefixed env vars, URL
    userinfo, and private keys) across `TextProtection`, `LexicalContext`,
    `AIContextMemoryRuntime`, and `CorrectionEngine`; preserve whole-word
    passthrough and LHS command pipelines; fail closed on system preference
    plist repair and harden TIS/LaunchServices helpers.
  - Providers protocol, HTTP security & storage (PR `#245`): fix Gemini/Anthropic
    native protocols (drop invalid Gemini `additionalProperties`, 3-tier
    structured fallback, thinking models, dynamic token budgets), prevent
    redirect credential leaks, bound model discovery TTL/invalidation, and make
    provider profile + Keychain writes transactional.
  - IMK main path, Rime & candidate panel (PR `#249`): fix `markedRange` offsets
    for punctuation and AI feedback tracking, harden `NativeRimeSession`
    lifecycle and repeated incremental native commits, fix candidate panel
    paging and pending async content updates, and enforce `NSRange` safety.
  - AI concurrency, gate & storage resilience (PR `#247`, `#250`): close
    `AIContextMemoryRuntime` cross-`await` reentrancy and `UInt64` deadline
    overflow, enforce persisted `ProviderRequestGate` generation adoption, bound
    recommendation caches, and unify `0600` atomic writes, file locks, JSONL
    `0x0A`-only splitting, CRLF userdb parsing, and UTF-8 byte-budget truncation.
  - Settings UI, PreferencePane & packaging scripts (PR `#246`): remove
    main-thread lexicon stalls, preserve Keychain credentials on draft kind
    toggle, fix `KnowType.prefPane` `minos 13.0` and SwiftUI layout width,
    exclude test bundles from `KnowType.app`, and harden install/rollback/
    uninstall/diagnostic/Rime scripts.
- **Prior `dev` stabilization & cleanup** (PR `#232`–`#237`, merged via `#251`):
  bare-domain URL regex tightening, AI single-flight cancellation & trailing
  debounce, Rime prewarm reuse & non-ASCII bypass, accepted-learning store
  sliding-window cap, legacy `CompositionBuffer` isolation, and learning
  integrity recovery.
- **Single-trunk branching & immutable release workflow** (PR `#252`): retire
  `dev`, align `ci.yml` and `release.yml` with `main` + immutable
  `release/vX.Y.Z` branches, and normalize `release-manifest.json` tag metadata.

## Verification

- `plutil -lint Resources/InputMethod/Info.plist Resources/PreferencePane/Info.plist`
- `git diff --check`
- Required `Swift build and test` CI on the version-bump PR into `main`
- Automated `Release` workflow (`validate` -> `build-package` -> `publish`) on
  immutable `release/v0.2.13`
