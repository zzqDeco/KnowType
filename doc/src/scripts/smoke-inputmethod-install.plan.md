# scripts/smoke-inputmethod-install.sh

## Responsibility

Runs CI-safe smoke checks for local input-method scripts and bundle packaging.

## Boundaries

- The smoke script must avoid mutating CI Text Input Source state.
- It does not install, select, or type through the input method in CI.

## Behavior Notes

- It checks shell syntax, help paths, bundle packaging resources, ad-hoc signing
  smoke, and local SystemPolicyRule profile payload shape.
- Its SwiftPM Rime runtime check uses `--package-path` with the repository root
  and runs from that root as the working directory, so the smoke can be invoked
  from outside the repo working directory while still resolving source-tree Rime
  resources.
- It uses temporary install/support directories to cover install dry-run,
  install-state backup manifest creation, rollback list/dry-run, uninstall
  backup preservation, and diagnostics JSON without touching real Text Input
  Source state.
- Integrity and resilience smoke covers compact backup manifests, signature
  tampering rejection, best-effort backup skipping for broken existing bundles,
  atomic `KnowType.app` replacement, legacy unpacked backup archiving,
  `lsregister -dump` awk record scoping, build-mode `--dry-run` generation-2
  detection, safe stale retired `KnowType.prefPane` removal vs foreign/symlink
  preservation, and `diagnose-inputmethod.sh --strict --json` exit codes.
- A self-contained packaged-DMG fixture runs the copied installer without the
  repository `Resources/InputMethod/Info.plist`, preventing source-only version
  lookup from regressing the mounted-image install command.
- Static and dry-run checks verify build-before-quiesce ordering, provider-writer
  quiescing without quitting macOS System Settings, and the standalone helper's
  provider migration command before LaunchServices registration. A temporary
  empty-credential fixture executes legacy-to-canonical migration and rollback
  through `knowtype-inputsource-tool` with `KNOWTYPE_APP_SUPPORT_DIR`; CI does
  not access the user's real Keychain or Application Support files. Nested
  installer and rollback fixtures reuse that exact helper through
  `KNOWTYPE_INPUTSOURCE_TOOL` instead of rebuilding or re-signing it mid-smoke.
- The run validates the `KnowType.app` install path (including verifying that
  test resource bundles such as `KnowType_KnowTypeInputMethodTests.bundle` are
  absent from `Contents/Resources/`). `KnowTypePreferencePane` is retired and
  `--with-prefpane` has been removed.
- Passing CI smoke supports packaging confidence but not host-app behavior
  claims.

## Tests

- GitHub Actions `CI` workflow
- `doc/mvp-test-acceptance-matrix.plan.md`
