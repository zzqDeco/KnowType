# Sources/KnowTypeInputMethodApp

`KnowTypeInputMethodApp` is the macOS agent process entry point for the installable MVP bundle.

Normal input-method launch is serve-only. `applicationDidFinishLaunching` creates `IMKServer` with the stable connection name declared in `Info.plist` (`com.knowtype.inputmethod.KnowType_Connection`), checks `server != nil` (logging a fault and exiting non-zero if creation fails), and emits the launch log before the `LSUIElement` application services its event loop. It does not register, enable, select, poll for, or repair Text Input Source records. `KnowTypeInputMethodStartupPolicy` keeps this path separate from explicit command execution, so missing parent or visible-mode records cannot make normal host startup wait.

The only explicit command-line flag supported before `IMKServer` startup is `--knowtype-rime-smoke`, used by `scripts/smoke-inputmethod-install.sh` to verify bundled native Rime conversion in a temporary sandbox. All Text Input Source diagnostics, registration, legacy cleanup, and provider-storage migration commands live in the standalone `knowtype-inputsource-tool` executable so macOS never launches the IMK host binary for maintenance tasks. The actual per-client composition behavior lives in `KnowTypeInputController` inside `KnowTypeInputMethod`.

Local bundle assembly is intentionally script-based for v1:

- `scripts/build-inputmethod-bundle.sh` builds the executable and writes `dist/KnowType.app`.
- SwiftPM resource bundles such as `KnowType_KnowTypeCore.bundle` are copied into `Contents/Resources`, where the signed app bundle can contain them.
- `scripts/install-inputmethod.sh` copies the bundle into `~/Library/Input Methods`, then uses `knowtype-inputsource-tool` to register and enable the parent anchor plus visible `.Hans` mode and repair scoped preferences.
- `scripts/repair-inputmethod-selection.sh` cleans stale local LaunchServices records, stale `.Mode` preference rows, parent-only selected/history rows, and stale legacy TIS modes when repeated development installs make the input menu show duplicates or bounce back to another source. It uses helper bootstrap and selection to restore and verify `.Hans`, and rewrites HIToolbox selected preferences only after helper-local selection is verified.
- `scripts/uninstall-inputmethod.sh` removes that local bundle and uses scoped preference cleanup to clear enabled KnowType rows that would otherwise point at the removed bundle.
