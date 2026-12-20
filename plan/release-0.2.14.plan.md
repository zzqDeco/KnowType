# KnowType v0.2.14 Developer Preview Release

Status: Active

## Summary

Prepare release metadata on `main` for **KnowType `v0.2.14` Developer Preview**
(building on `main@9c05d96`). Once this preparation PR merges into `main`, cut
the permanent immutable `release/v0.2.14` archive branch directly from the
resulting `main` tip so `.github/workflows/release.yml` validates version and
branch parity, builds, tests, packages DMG/ZIP assets, creates the permanent
annotated `v0.2.14` tag, and publishes the GitHub Pre-release.

## Scope

- Bump `CFBundleShortVersionString` from `0.2.13` to `0.2.14` in
  `Resources/InputMethod/Info.plist` while keeping template `CFBundleVersion`
  at `2` (CI packaging injects `GITHUB_RUN_NUMBER`).
- Update DMG checksum and local MVP zip installation examples in `README.md`
  and `README_CN.md` from `v0.2.13` to `v0.2.14`.
- Record this active release plan in `plan/README.md`.
- Distribution remains the prerelease channel: ad-hoc signed
  (`CODESIGN_IDENTITY=-`), non-notarized Developer Preview DMG plus local MVP
  zip.

## Implementation

### Included Changes Since `v0.2.13` (`30c35b9..9c05d96`)

- **Direct Volcengine Ark provider support** (PR `#254`): direct Volcengine
  Ark endpoint normalization and thinking-disable configuration support.
- **Epic `#255` defensive architecture remediation & cleanup** (`#256`–`#261`,
  PRs `#262`–`#268`):
  - Fail-open self-healing `ProviderRequestGate` with split interactive vs
    background lanes and tuned retryable/429/auth cooldown thresholds.
  - Fail-open 3-step context digest and corrupt-line-tolerant JSONL stores.
  - Simplified v2 provider profile store and Settings UI (profile deletion,
    custom HTTP headers, explicit API key clear, corrupt config recovery,
    Simplified Chinese-only localization).
  - Retired `KnowTypePreferencePane` and the legacy local Pinyin engine/lexicon,
    unified Swift/CLI/Settings diagnostics on `InstallationDiagnosticsSnapshot`,
    compressed the input-method TIFF icon (<100 KB), and replaced static
    source-grep assertions with behavioral tests.
- **Epic `#269` post-audit bug fixes & contract alignment** (`#270`–`#273`,
  PRs `#274`–`#277`):
  - CJK-adjacent secret detection in `TextProtection` and CRLF `ENV.md`
    `## User Notes` preservation.
  - `TypingEventStore` cross-process `flock` serialization and
    generation-guarded cache reloads.
  - Rime prewarm commit-text replay, quote context after CJK punctuation,
    dynamic dark-mode candidate-panel redraw, removal of 3 unwired AI settings
    controls (preserving legacy decode tolerance), and Privacy UI/doc alignment
    confirming real-time cloud continuation only blocks high-confidence secrets.
  - Runtime install/rollback/uninstall/diagnose scripts freed from `python3`
    dependencies, zip SHA-256 pre-verification before extraction, split
    `release-manifest-dmg.json` and `release-manifest-zip.json` release assets,
    and full repository documentation sync.
- **Chromium/Electron candidate-anchor sentinel fix** (PR `#278`): restored
  strict rejection of all `height <= minimumCaretHeight` (`3` pt) anchor rects
  so zero-height origin sentinels such as `(0, 0, 1, 0)` no longer pin the
  candidate panel to the bottom-left screen corner on single or stacked
  multi-display setups.

### Two-Step Release Procedure

1. Merge this preparation PR (`chore/prepare-v0.2.14`) into `main` after
   required `Swift build and test` CI and review pass.
2. Create `refs/heads/release/v0.2.14` at the exact resulting `origin/main`
   commit SHA to trigger `.github/workflows/release.yml`.

## Test Plan

Pre-merge checks:

- `plutil -lint Resources/InputMethod/Info.plist` and confirm
  `CFBundleShortVersionString == 0.2.14`.
- `git diff --check` and verify relative markdown links in `plan/README.md`
  and `plan/release-0.2.14.plan.md`.
- Local pre-flight dry-run of `scripts/package-release.sh` and
  `scripts/package-dmg.sh` verifying SHA-256 checksums and split manifests.
- Required `Swift build and test` CI pass on the prep PR into `main`.

Planned post-merge release checks:

- Automated `.github/workflows/release.yml` stages on `release/v0.2.14`:
  `validate` -> `build-package` -> `publish`.
- Verify the published `v0.2.14` GitHub Pre-release attaches all 6 assets
  (`KnowType-v0.2.14-macos-dev-preview.dmg`, `.dmg.sha256`,
  `KnowType-v0.2.14-macos-local-mvp.zip`, `.zip.sha256`,
  `release-manifest-dmg.json`, and `release-manifest-zip.json`) and that both
  manifests match `tag: "v0.2.14"`, the merged `main` commit SHA, and
  `shortVersion: "0.2.14"`.

## Assumptions

- Single-trunk `main` and immutable `release/v*` / `v*` GitHub rulesets remain
  active.
- Developer ID signing and macOS notarization remain out of scope for this
  Developer Preview release.
