# scripts/rollback-inputmethod.sh

## Responsibility

Restores a local KnowType install artifact backup created by the install or
uninstall scripts.

## Boundaries

- Rollback restores `KnowType.app` only (`KnowTypePreferencePane` is retired).
  User data values remain in place. When the backup predates provider storage
  generation 2, the current generation-2 executable first converts canonical
  profile metadata to the numeric legacy schema without changing profiles or
  Keychain secrets.
- It does not restore or delete Rime userdb, Keychain secrets, ENV.md,
  CORRECTION.md, LEXICAL_PROFILE.md, or local lexicons.
- It is a local development recovery tool, not a notarized production updater.

## Behavior Notes

- `--list` prints managed, restorable backup ids with version/build metadata.
- `--latest` restores the newest managed backup; `--to <backup-id>` restores a
  specific backup.
- `--dry-run` shows target app path and refresh steps without changing
  files or input-source state.
- Rollback preflight materializes archived (`KnowType.app.zip`) or legacy
  unpacked backup bundles into a temporary directory and validates the backup
  manifest (`backupID`, `bundleIdentifier`, `version`/`build`), bundle
  structure, visible `.Hans` mode, and `codesign --verify --deep --strict`
  before replacing the current bundle.
- A real rollback switches away from KnowType, disables active KnowType rows,
  restarts text-input menu agents, and sends graceful `SIGTERM` with a short
  wait (`knowtype_stop_input_method_host`) to `KnowTypeInputMethodApp`
  (`LSUIElement=true`) instead of demanding the user manually quit an invisible
  daemon. Pass `--force-stop-host` only if `TERM` hangs. It also closes
  standalone KnowType Settings if open (never quitting or aborting over macOS
  System Settings). Each app declares `KnowTypeProviderProfileStorageGeneration`
  in `Info.plist`. Before a pre-v2 backup becomes canonical, the standalone
  input-source helper runs the explicit privacy-safe provider downgrade command;
  without a usable helper, canonical metadata or interrupted migration evidence
  fails closed. After a generation-2 backup is published, the helper's explicit
  migration command converts any legacy metadata before the previous app is
  discarded or registration begins; failure restores the previous app only after
  metadata compatibility is proven. Only then does rollback refresh
  LaunchServices, repair scoped input-source preferences, run helper bootstrap
  without `--select`, and write `install-state.json`.
- Rollback never executes the restored bundle's main IMK executable directly;
  provider compatibility and TIS bootstrap both stay in the standalone helper,
  cached once in the parent shell via `ensure_provider_profile_tool` and reused
  across switch-away, provider storage downgrade/migration, and bootstrap.
- Rollback does not start the restored input-method host or initialize Rime user
  data; the user still verifies real typing after selecting KnowType manually.

## Tests

- `scripts/smoke-inputmethod-install.sh`
- Manual local rollback after installing a newer build
