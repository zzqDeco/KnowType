# KnowType v0.2.14 Developer Preview Release

Status: Delivered

Short delivered record for the **KnowType `v0.2.14` Developer Preview** release,
cut from single-trunk `main` into the permanent immutable archive branch
`release/v0.2.14` and published via `.github/workflows/release.yml` (ad-hoc
signed, non-notarized Developer Preview DMG and local MVP zip).

## Delivered Behavior

Release metadata updates:

- Bumped `CFBundleShortVersionString` to `0.2.14` in
  `Resources/InputMethod/Info.plist` (template `CFBundleVersion` remains `2`;
  CI packaging injects `GITHUB_RUN_NUMBER`).
- Updated DMG checksum and local MVP zip installation examples in `README.md`
  and `README_CN.md` from `v0.2.13` to `v0.2.14`.

Shipped changes since `v0.2.13` (`30c35b9..9c05d96`):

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

## Verification

- `plutil -lint Resources/InputMethod/Info.plist` and
  `CFBundleShortVersionString == 0.2.14`.
- `git diff --check` and markdown relative-link verification.
- Local dry-run of `scripts/package-release.sh` and `scripts/package-dmg.sh`
  producing verified SHA-256 checksums and split manifests (`tag: "v0.2.14"`).
- Required `Swift build and test` CI and Codex Review on the prep PR into
  `main`.
- Automated `.github/workflows/release.yml` (`validate` -> `build-package` ->
  `publish`) on immutable `release/v0.2.14` producing tag `v0.2.14` and the
  GitHub Pre-release with all 6 assets.

## Docs Absorbed By

- [architecture.plan.md](../doc/architecture.plan.md)
- [interfaces.plan.md](../doc/interfaces.plan.md)
- [README.md](../README.md)
- [README_CN.md](../README_CN.md)

## Retirement Criteria

- Retire once a subsequent `v0.2.x` release ships cleanly and this release
  summary is no longer needed for recent branch archaeology.
