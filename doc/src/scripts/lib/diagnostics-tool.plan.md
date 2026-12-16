# scripts/lib/diagnostics-tool.sh

## Responsibility

- Provide the shell helper (`knowtype_diagnostics_tool`) that locates a prebuilt
  `KNOWTYPE_DIAGNOSTICS_TOOL` executable or builds `knowtype-diagnostics-tool`
  via SwiftPM for `scripts/diagnose-inputmethod.sh` and `scripts/package-dmg.sh`.

## Boundaries

- Must never duplicate JSON parsing or provider/backup/learning diagnostics logic
  in Bash or Python; all parsing lives in `InstallationDiagnosticsSnapshot`.
- When `KNOWTYPE_DIAGNOSTICS_TOOL` points to a prebuilt executable (for example
  inside a read-only DMG volume), it validates executability without invoking
  `codesign --force`.

## Behavior Notes

- Mirrors the build/override discovery pattern of `scripts/lib/inputsource-tool.sh`.
- Keeps `scripts/diagnose-inputmethod.sh` free of inline Python blocks that
  previously drifted from Swift persistence formats.

## Tests

- `InputMethodBundleInfoTests`
- `scripts/smoke-inputmethod-install.sh`
