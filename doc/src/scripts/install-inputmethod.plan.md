# scripts/install-inputmethod.sh

## Responsibility

Installs the locally built KnowType input method bundle into
`~/Library/Input Methods/KnowType.app`.

## Boundaries

- The script copies and prepares the local development bundle (`KnowType.app`
  only; `KnowTypePreferencePane` is retired).
- It does not prove target-app typing behavior; manual acceptance still must
  type in real host apps.

## Behavior Notes

- The script can install from four sources: a release-config local build, an
  existing `KnowType.app` via `--from-bundle`, a release archive via
  `--from-release-zip`, or a mounted Developer Preview DMG root via
  `--from-dmg-payload`.
- Developer Preview DMG installs record `source=dmg-dev-preview`, release
  commit/tag, and manifest digest in install state. Packaged copies do not
  require the source-tree `Resources/InputMethod/Info.plist`; source version
  lookup is limited to local-build mode.
- Release archive provenance is accepted only when the extracted archive has a
  single unambiguous `release-manifest.json`; older archives may still use a
  sibling `release-manifest-zip.json` or `release-manifest.json` beside the zip.
  Any present sibling `<zip>.sha256` file is verified **before** running
  `ditto -x -k`, and manifest `artifacts.checksum` names must be strict basenames.
- Source artifacts are built and validated (`prepare_source_artifacts`) **before**
  quiescing (`quiesce_before_replace`) so compile or incoming-bundle validation
  failures never tear down the running input method.
- In `--dry-run` build mode, the script reads
  `KnowTypeProviderProfileStorageGeneration` directly from
  `Resources/InputMethod/Info.plist` instead of reporting current v2 builds as
  pre-v2.
- Before replacing an existing app, it archives any legacy unpacked managed
  backups in place and creates a best-effort install-artifact backup under
  `~/Library/Application Support/KnowType/Backups/` unless `--no-backup` is
  passed. New backups store a single `KnowType.app.zip` archive and a compact
  `manifest.json` (`backupID`, `version`, `build`, `timestamp`, `source`,
  `bundleIdentifier`, `appArchive`) so LaunchServices never re-indexes unpacked
  backup `.app` bundles; they do not contain user data. If the existing
  installed `KnowType.app` fails `codesign --verify`, backup is skipped with a
  warning so recovery installs are never blocked.
- Successful installs write
  `~/Library/Application Support/KnowType/install-state.json` with source,
  version/build, commit/tag when known, installed bundle path, and previous
  backup id.
- If replacement fails after a backup is created, the script validates that
  backup before attempting recovery. App recovery copies are staged before the
  canonical target changes.
- The script keeps the newest three backups by default. Use `--keep-backups N`
  to adjust retention.
- After building and validating the incoming bundle, the script switches away
  from any current KnowType source, disables existing KnowType TIS rows,
  restarts text-input menu agents, asks a remaining `KnowTypeInputMethodApp` to
  exit with `TERM`, closes standalone KnowType Settings if open (never quitting
  or aborting over macOS System Settings), replaces
  `~/Library/Input Methods/KnowType.app` atomically via sibling temp staging and
  swap, safely removes any leftover retired non-symlink
  `com.knowtype.preferencepane` bundle, clears quarantine, and refreshes the
  installed path with `lsregister -f`.
- Before LaunchServices or TIS registration, the standalone
  `knowtype-inputsource-tool` runs the explicit `migrate-provider-profiles`
  command. It migrates
  numeric `providers.json` metadata to generation-separated `providers.v2.json`,
  snapshots the legacy bytes, and rekeys available Keychain credentials.
  Migration output contains only state, revision, and counts. Failure enters the
  existing validated artifact rollback path.
- A pre-v2 source bundle never receives the unknown migration command. Before
  replacement, the standalone helper transactionally
  downgrades provider metadata; without such an executable, the installer
  requires already-compatible numeric legacy metadata and no canonical,
  snapshot, or compare-and-claim file.
  Otherwise installation fails before publishing the older app.
- If a later step fails, the installer checks the backup app's declared storage
  generation before publishing it. For a pre-v2 backup, the still-canonical new
  app either rolls back the exact migrated revision or transactionally
  downgrades the latest provider state. The shell never restores provider files
  from an earlier snapshot, so a late legacy writer cannot be overwritten. If
  compatibility cannot be proven, the installer keeps the new app rather than
  pairing a pre-v2 binary with incompatible v2 metadata. Revision conflicts or
  competing writes fail closed and remain intact.
- `--force-stop-host` is an explicit development escape hatch. The default path
  never sends `KILL`; if `TERM` does not quiesce the host, the install fails
  with instructions instead of risking an unplanned process kill.
- The postflight unregisters stale LaunchServices records for source,
  `dist/KnowType.app`, release extraction, and backup paths, then registers only
  the canonical installed app at `~/Library/Input Methods/KnowType.app`.
  Registering `dist/KnowType.app` directly is not a supported local install
  state because it can split helper/TIS state from the real menu-bar state.
- It switches away, disables stale `.Mode` TIS modes, registers/enables the
  parent anchor and visible `.Hans` mode, and repairs scoped preference rows
  through `knowtype-inputsource-tool`. Installer paths never execute the
  installed bundle's main IMK executable directly.
  These default install steps return before the app run loop starts and do not
  select KnowType.
- After `bootstrap`, it runs one scoped `repair-preferences` call and then
  restarts `cfprefsd`, `TextInputMenuAgent`, and `TextInputSwitcher`.
- The switch-away helper also removes KnowType from HIToolbox
  `AppleSelectedInputSources`; otherwise macOS can relaunch the host from stale
  selected preferences even when the live current source is ABC.
- If `KnowTypeInputMethodApp` keeps running after switch-away, disable, menu
  agent refresh, and `TERM`, the installer aborts before replacement unless
  `--force-stop-host` was explicitly passed. The process check matches the full
  process command basename rather than a truncated process name.
- If source preparation, bundle validation, or another pre-replacement preflight
  fails after quiescing, the failure trap re-registers/re-enables the existing
  canonical install, unregisters non-canonical LaunchServices records, and
  repairs scoped preferences. A failed local build or bad release archive must
  not leave the previously working input source disabled. Once `TARGET_REPLACED=1`
  is set without a verified backup, failed-install recovery refuses to register
  the unverified replacement bundle.
- Non-dry-run `--from-bundle` installs stage the source bundle into
  `SOURCE_TEMP_DIR` before removing existing or duplicate bundles under
  `~/Library/Input Methods/`.
- `ensure_inputsource_tool` resolves and caches `INPUTSOURCE_TOOL` in the parent
  shell so `knowtype-inputsource-tool` is resolved at most once per install.
- Local installs inject a timestamp `CFBundleVersion` by default so
  LaunchServices and TIS do not keep reusing stale metadata from a previous
  development build with the same source-controlled version.
- It uses `knowtype-inputsource-tool repair-preferences --add-active` around the
  installed app registration to keep local development caches aligned with the
  current parent-plus-mode model: enabled preferences contain the parent anchor
  and `.Hans`; history repair keeps `.Hans` available without moving it ahead of
  the retained current source. The install path does not pass
  `--include-selected`, so it does not rewrite the user's selected input source.
- Apart from the explicit provider storage migration, the install step
  must not initialize Rime user data, AI learning/profile files, `ENV.md`,
  `CORRECTION.md`, or `~/.knowtype`. A genuinely new install writes no
  `providers.json` tombstone; canonical defaults remain lazily persisted by
  Settings. Real typing after the user manually selects KnowType may initialize
  Rime as normal product use.
- Runtime JSON state writes (`install-state.json`, backup `manifest.json`) and
  legacy provider compatibility checks run through `knowtype-inputsource-tool`,
  and scalar reads use `/usr/bin/plutil`, so DMG installs never depend on
  `/usr/bin/python3` / Xcode Command Line Tools.
- Postflight runs `diagnose-inputmethod.sh --strict --json --path "$TARGET_PATH"`
  as a static install snapshot check (treating a non-zero exit as a postflight
  warning). Full text `--strict` diagnostics remain explicit because TIS
  diagnostics may cause macOS to prelaunch the IMK host on some systems.
- Runtime cold-start boundaries are the primary protection: if macOS does
  prelaunch the host during TIS or LaunchServices work, the controller and
  Rime/provider/learning stores must remain read-only until real input or an
  explicit maintenance action.
- The primary settings entry is the input-method menu's localized settings item,
  defaulting to `KnowType 设置...`; the script does not install a standalone
  settings app or System Settings PreferencePane.
- If a leftover `~/Library/PreferencePanes/KnowType.prefPane` exists, the
  installer removes it only when it is a non-symlink directory under a
  non-symlink parent declaring `CFBundleIdentifier=com.knowtype.preferencepane`.
  Foreign or symlinked entries trigger a warning and are left untouched.
- TIS registration and enablement are performed by the dedicated SwiftPM helper;
  explicit selection belongs to `scripts/select-inputmethod.sh` or
  `scripts/repair-inputmethod-selection.sh`, not the default installer.
- macOS 15 local policy issues may still require the SystemPolicyRule profile
  flow before selection works reliably.

## Tests

- `scripts/smoke-inputmethod-install.sh`
- Manual `doc/mvp-acceptance.plan.md` install gate
