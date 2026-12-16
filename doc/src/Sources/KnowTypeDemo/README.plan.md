# Sources/KnowTypeDemo

`KnowTypeDemo` is a package-level local demo executable for exercising KnowType's live primitives without running the signed macOS input-method bundle.

It wires:

- `RimeConversionEngine` (when `librime` and Rime data are available, degrading cleanly to raw input when unavailable)
- `TextProtection` (Level 0 detection and protected-range reporting)
- `PrefixContinuationEngine` (local fallback continuations with prefix-lock sanitization)
- `CandidatePanelRenderer` and `InputCompositionController`

Supported options:

- `--locale zh-CN|en-US|mixed`
- `--action space|tab|optionN`
- `--` to separate options from positional input

Unknown `--*` or `-*` flags fail fast with a non-zero exit code instead of being silently treated as input text. The executable is intentionally local-only; cloud provider configuration remains in `KnowTypeProviders`.
