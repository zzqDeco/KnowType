import Foundation

struct DebugInstallStep: Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let detail: String
}

enum DebugInstallGuidance {
    static var steps: [DebugInstallStep] {
        [
            DebugInstallStep(
                id: "enable",
                title: SettingsLocalization.string("settings.diagnostics.step.enable.title"),
                detail: SettingsLocalization.string("settings.diagnostics.step.enable.detail")
            ),
            DebugInstallStep(
                id: "switch",
                title: SettingsLocalization.string("settings.diagnostics.step.switch.title"),
                detail: SettingsLocalization.string("settings.diagnostics.step.switch.detail")
            ),
            DebugInstallStep(
                id: "logs",
                title: SettingsLocalization.string("settings.diagnostics.step.logs.title"),
                detail: SettingsLocalization.string("settings.diagnostics.step.logs.detail")
            )
        ]
    }
}
