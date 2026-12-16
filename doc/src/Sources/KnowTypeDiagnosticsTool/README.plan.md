# KnowTypeDiagnosticsTool

## Responsibility

- Provide the `knowtype-diagnostics-tool` CLI executable wrapping
  `InstallationDiagnosticsSnapshot` for `scripts/diagnose-inputmethod.sh` and
  local troubleshooting.

## Boundaries

- Must remain strictly read-only and never import AppKit, InputMethodKit, or
  Keychain secret-reading paths.
- Input-source registration, TIS status, and HIToolbox plist repair stay in
  `KnowTypeInputSourceTool`.

## Behavior Notes

- Supports `snapshot [--json|--shell-summary] [--strict] [--bundle-path ...]
  [--install-state-path ...] [--backup-root ...] [--app-support-dir ...]
  [--rime-user-data-dir ...] [--home-dir ...]`.
- Unknown flags or missing flag values exit non-zero with usage diagnostics on
  stderr; `--strict` exits non-zero when `snapshot.failures` is non-empty.

## Tests

- `InstallationDiagnosticsSnapshotTests`
- `InputMethodBundleInfoTests`
- `scripts/smoke-inputmethod-install.sh`
