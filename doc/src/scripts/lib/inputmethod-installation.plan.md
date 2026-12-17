# scripts/lib/inputmethod-installation.sh

`scripts/lib/inputmethod-installation.sh` contains shared local install,
backup, LaunchServices, and host-process helpers for KnowType's traditional IMK
bundle.

It owns path discovery for `~/Library/Input Methods/KnowType.app`, shared
running-process helpers (`knowtype_input_method_host_is_running`,
`knowtype_stop_input_method_host`, `knowtype_settings_host_pids`, matching the
current user's executable path via `ps -xo pid=,comm=` without matching command
arguments), LaunchServices
registration parsing/cleanup (`knowtype_parse_launchservices_paths_for_identity`
matching Swift's `KnowTypeLaunchServicesSupport`, resetting on `--------` and
non-bundle headers while ignoring `canonical id:`), duplicate local KnowType
bundle detection, atomic `KnowType.app` replacement, install-state paths,
lightweight app backups, and incoming bundle preflight validation.

The helper uses the current shared input-source IDs from
`scripts/lib/inputsource-ids.sh`, including the parent input method, visible
`.Hans` input mode, and legacy `.Mode` cleanup list.
Install preflight rejects incoming bundles that do not declare exactly one
visible input mode matching `com.knowtype.inputmethod.KnowType.Hans`, and runs
`codesign --verify --deep --strict` when verification is enabled.

`knowtype_replace_local_inputmethod_bundle_atomically` validates the incoming
bundle, copies it into a sibling temp directory, moves any existing local
`KnowType.app` aside, and atomically swaps the staged copy into place (restoring
the moved-aside copy if the swap fails).

`KnowTypePreferencePane` is retired. The library retains only
`knowtype_remove_stale_preferencepane_if_safe`, which removes a leftover
`~/Library/PreferencePanes/KnowType.prefPane` only when neither the bundle nor
its parent directory is a symlink and `CFBundleIdentifier` equals
`com.knowtype.preferencepane`. Foreign or symlinked entries are warned and left
untouched.

The shared pre-v2 provider compatibility validator accepts only a complete
schema-v1 envelope that the legacy Swift decoder can consume. The shared
generation-2 migration runner resolves `knowtype_inputsource_tool` and validates
its privacy-safe status before rollback proceeds; it never launches the
installed IMK app executable.

Install backups are best-effort artifact backups of `KnowType.app` only:
- `knowtype_create_install_backup` runs a single `ditto -c -k --sequesterRsrc --keepParent`
  archive to `KnowType.app.zip` and writes a compact `manifest.json` (`backupID`,
  `version`, `build`, `timestamp`, `source`, `bundleIdentifier`, `appArchive`).
- If the existing installed `KnowType.app` fails `codesign --verify`, backup
  warns and skips cleanly (`return 0`, leaving `KNOWTYPE_CREATED_BACKUP_*`
  empty) so users can always recover from a broken install.
- Backup discovery and restore materialization accept either archived
  (`KnowType.app.zip`) or legacy unpacked (`KnowType.app`) artifacts, while
  rejecting symlinks or ambiguous dual entries. `knowtype_backup_manifest_field`
  also falls back to legacy `sourceVersion`, `sourceBuild`, and `createdAt`
  fields for existing backups.
- `knowtype_archive_legacy_unpacked_backups` archives legacy unpacked managed
  `KnowType.app` directories and unregisters their stale LaunchServices paths.
- `knowtype_validate_install_backup_for_restore` validates the managed backup
  directory, manifest `backupID`/`bundleIdentifier`/`version`/`build`, bundle
  structure, and `codesign --verify --deep --strict`.

Related scripts:

- `scripts/install-inputmethod.sh`
- `scripts/diagnose-inputmethod.sh`
- `scripts/repair-inputmethod-selection.sh`
- `scripts/rollback-inputmethod.sh`
- `scripts/uninstall-inputmethod.sh`
- `scripts/smoke-inputmethod-install.sh`
