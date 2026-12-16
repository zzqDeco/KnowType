# scripts/uninstall-inputmethod.sh

## Responsibility

Removes the locally installed KnowType input method bundle from the developer
machine.

## Boundaries

- It is a local cleanup script, not a production uninstaller.
- It should not remove unrelated Text Input Source preferences or user data
  unless explicitly documented.

## Behavior Notes

- Use after manual acceptance or when replacing local builds.
- By default, the script creates a best-effort `KnowType.app` artifact backup
  before removing local bundles (skipping with a warning if the existing bundle
  fails `codesign --verify` so uninstall is never blocked). Use `--no-backup`
  only when a rollback point is not wanted.
- Existing backups are preserved after uninstall. Use `--purge-backups`
  explicitly to delete them; purge mode skips creating a new backup because the
  backup root will be removed. User data is still left in place.
- Any leftover retired `~/Library/PreferencePanes/KnowType.prefPane` is removed
  only when neither it nor its parent directory is a symlink and
  `CFBundleIdentifier` equals `com.knowtype.preferencepane`; foreign or
  symlinked entries trigger a warning and are left untouched.
- Before stopping the host (graceful `SIGTERM` via `knowtype_stop_input_method_host`)
  and removing bundles, it resolves `INPUTSOURCE_TOOL` once, calls
  `switch-away`, and calls `disable` for the KnowType parent bundle.
- After real removal, it reuses `$INPUTSOURCE_TOOL` to run scoped input-source
  preference cleanup with `--remove-parent-anchor` so enabled preferences do not
  retain KnowType parent anchors pointing at an uninstalled bundle, then
  restarts `cfprefsd`, `TextInputMenuAgent`, and `TextInputSwitcher`. It still
  leaves unrelated input sources and KnowType user data untouched.

## Tests

- `scripts/smoke-inputmethod-install.sh`
- Manual local install/uninstall checks
