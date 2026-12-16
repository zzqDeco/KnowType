# InstallationDiagnosticsSnapshot

## Responsibility

- Provide the single Swift source of truth for read-only installation, provider
  storage, accepted AI learning/feedback, Rime user data, and install backup
  diagnostics shared by `KnowTypeDiagnosticsTool` (CLI / shell scripts) and
  `InstallationDiagnosticsStatus` (Settings UI).

## Boundaries

- Must remain strictly read-only: never launch the input-method host, mutate
  preferences, trigger Rime compilation, or read Keychain secret values.
- Never print raw API keys, raw endpoint userinfo/query/fragment, or raw typed
  text; provider endpoint summaries must flow through
  `ProviderEndpointURLPolicy.privacySafeSummary(rawValue:)`.
- Text Input Source (`TIS`) and HIToolbox plist inspection stay in
  `KnowTypeInputSourceTool` and `KnowTypeInputSourceSupport`.

## Behavior Notes

- Reads provider storage metadata (`providers.v2.json` plus legacy
  `providers.json` detection), accepted-learning status directly through
  `AIAcceptedLearningMaintenance.status()`, accepted-feedback JSONL line counts
  (tolerating malformed lines), simplified v2 and legacy v1 backup manifests
  (flagging dangling backup symlinks and dual `.zip` + `.app` entries), and
  Rime/AI user-data file presence.
- Exposes both structured `Codable` JSON (`InstallationDiagnosticsSnapshot`) and
  shell-consumable summary lines (`shellSummaryLines()`) so
  `scripts/diagnose-inputmethod.sh` does not duplicate JSON parsing in Python.

## Tests

- `InstallationDiagnosticsSnapshotTests`
- `InstallationDiagnosticsStatusTests`
- `InputMethodBundleInfoTests`
- `scripts/smoke-inputmethod-install.sh`
