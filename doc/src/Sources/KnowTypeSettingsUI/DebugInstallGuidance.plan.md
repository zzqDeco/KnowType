# DebugInstallGuidance

## Responsibility

`DebugInstallGuidance` defines concise end-user troubleshooting steps shown in
the Advanced diagnostics page of Settings.

## Boundaries

- Displays only end-user macOS guidance (enabling/authorizing the input source,
  switching to KnowType, and inspecting logs/support folders).
- Must not render repository-relative developer shell scripts (`./scripts/...`)
  in end-user Settings UI.
- Developer install, rollback, and maintenance script docs live in `doc/` and
  `scripts/`.

## Tests

- `DebugInstallGuidanceTests`
