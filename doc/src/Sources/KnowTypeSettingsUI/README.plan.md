# Sources/KnowTypeSettingsUI

`KnowTypeSettingsUI` owns the reusable SwiftUI settings surface.

It is intentionally separate from `KnowTypeSettingsApp` so the standalone settings app and the InputMethodKit preferences window render the same controls and use the same stores.

Current settings cover:

- overview status, common actions, and Rime user data shortcut (`OverviewSettingsView.swift`);
- AI continuation, provider management (add, edit, delete, custom HTTP headers, explicit API key clear, read-only connection test, and corrupt-config recovery) (`AISettingsView.swift`);
- input mode defaults for punctuation and symbol width, candidate page size/layout, and privacy rules (`InputExperienceSettingsView.swift`);
- read-only install/runtime/Rime/AI diagnostics (backed by `InstallationDiagnosticsSnapshot`) and end-user troubleshooting guidance (`AdvancedDiagnosticsSettingsView.swift`).

The module persists user choices through shared `com.knowtype.preferences` defaults and provider/secret stores. It does not import `KnowTypeInputMethod`.

Settings copy is Simplified Chinese only through `SettingsLocalization` (`zh-Hans.lproj`).
