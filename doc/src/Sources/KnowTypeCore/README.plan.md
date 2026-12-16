# Sources/KnowTypeCore

`KnowTypeCore` contains the product invariants:

- shared request/response models
- pure linked input-mode state transitions plus the persisted global width model
- runtime preferences (`InputMethodRuntimePreferences`)
- privacy-safe debug/performance diagnostics helpers (`InputDebugDiagnostics`)
- text protection and Level 0 detection (`TextProtection`)
- prefix-locked continuation sanitization and fallback (`PrefixContinuationEngine`)

Level 0 detection is pure core policy. It covers secret-like credentials, URLs, emails, file paths, command-like input, code-like tokens, and protected app bundle IDs for Terminal, iTerm2, and Xcode.

`PrefixContinuationEngine` uses deterministic local fallback continuations only when no provider is configured. Once a provider is present, continuation candidates must come from that provider and pass prefix-lock sanitization; provider failures or unusable provider responses return no continuations so the input method keeps showing Rime prefix candidates rather than mock AI text.

Chinese Pinyin conversion is handled exclusively by Rime in `KnowTypeInputMethod` (the earlier clean-room `TraditionalInputEngine` and `CorrectionEngine` local lexicon stack have been retired). Provider-specific protocol details must not be added here.
