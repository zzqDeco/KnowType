import KnowTypeCore
import SwiftUI

struct InputExperienceSettingsView: View {
    @ObservedObject var inputModeViewModel: InputModePreferencesViewModel

    var body: some View {
        SettingsForm(title: SettingsSection.input.title) {
            Section(settingsString("settings.input.section.symbols")) {
                Picker(settingsString("settings.input.defaultWidth"), selection: globalWidthBinding) {
                    Text(settingsString("settings.input.width.half")).tag(InputSymbolWidth.halfWidth)
                    Text(settingsString("settings.input.width.full")).tag(InputSymbolWidth.fullWidth)
                }
                Text(settingsString("settings.input.symbolPolicy.note"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                LabeledContent(settingsString("settings.input.punctuationShortcut"), value: "Option + .")
                LabeledContent(settingsString("settings.input.textModeShortcut"), value: "Option + /")
                LabeledContent(settingsString("settings.input.widthShortcut"), value: "Shift + Space")
                Button {
                    inputModeViewModel.resetToDefaults()
                } label: {
                    Label(settingsString("settings.action.restoreDefaults"), systemImage: "arrow.counterclockwise")
                }
                if let message = inputModeViewModel.lastErrorMessage {
                    Text(message)
                        .foregroundStyle(.red)
                }
            }

            Section(settingsString("settings.input.section.behavior")) {
                DisclosureGroup(settingsString("settings.input.disclosure.workflow")) {
                    LabeledContent(settingsString("settings.input.host"), value: settingsString("settings.input.host.value"))
                    LabeledContent(settingsString("settings.input.compositionMode"), value: settingsString("settings.input.compositionMode.value"))
                    LabeledContent(settingsString("settings.input.basicCommit"), value: settingsString("settings.input.basicCommit.value"))
                    LabeledContent(settingsString("settings.input.continuationCommit"), value: settingsString("settings.input.continuationCommit.value"))
                    Text(settingsString("settings.input.prefixLock.note"))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var globalWidthBinding: Binding<InputSymbolWidth> {
        Binding(
            get: { inputModeViewModel.preferences.globalSymbolWidth },
            set: { inputModeViewModel.setGlobalSymbolWidth($0) }
        )
    }
}

struct CandidateSettingsView: View {
    @ObservedObject var viewModel: RuntimePreferencesViewModel

    var body: some View {
        SettingsForm(title: SettingsSection.candidates.title) {
            Section(settingsString("settings.candidates.section.display")) {
                Picker(settingsString("settings.candidates.pageSize"), selection: candidatePageSizeBinding) {
                    Text("6").tag(6)
                    Text("9").tag(9)
                }
                Picker(settingsString("settings.candidates.layout"), selection: candidateLayoutModeBinding) {
                    Text(settingsString("settings.candidates.layout.adaptive")).tag(CandidatePanelLayoutMode.adaptive)
                    Text(settingsString("settings.candidates.layout.vertical")).tag(CandidatePanelLayoutMode.verticalPreferred)
                }
                LabeledContent(settingsString("settings.candidates.adaptivePage"), value: settingsString("settings.candidates.adaptivePage.value"))
                LabeledContent(settingsString("settings.candidates.verticalPage"), value: settingsString("settings.candidates.verticalPage.value"))
                if let message = viewModel.lastErrorMessage {
                    Text(message)
                        .foregroundStyle(.red)
                }
            }

            Section(settingsString("settings.candidates.section.behavior")) {
                DisclosureGroup(settingsString("settings.candidates.section.order")) {
                    LabeledContent(settingsString("settings.candidates.rimeCandidates"), value: settingsString("settings.candidates.rimeCandidates.value"))
                    LabeledContent(settingsString("settings.candidates.aiContinuation"), value: settingsString("settings.candidates.aiContinuation.value"))
                    LabeledContent(settingsString("settings.candidates.rawInput"), value: settingsString("settings.candidates.rawInput.value"))
                }
                DisclosureGroup(settingsString("settings.candidates.section.shortcuts")) {
                    LabeledContent("Space", value: settingsString("settings.candidates.shortcut.space.value"))
                    LabeledContent(settingsString("settings.candidates.shortcut.number.label"), value: settingsString("settings.candidates.shortcut.number.value"))
                    LabeledContent("Tab", value: settingsString("settings.candidates.shortcut.tab.value"))
                    LabeledContent("Option + 1...9", value: settingsString("settings.candidates.shortcut.optionNumber.value"))
                }
            }
        }
    }

    private var candidatePageSizeBinding: Binding<Int> {
        Binding(
            get: { viewModel.preferences.candidatePageSize },
            set: { viewModel.setCandidatePageSize($0) }
        )
    }

    private var candidateLayoutModeBinding: Binding<CandidatePanelLayoutMode> {
        Binding(
            get: { viewModel.preferences.candidateLayoutMode },
            set: { viewModel.setCandidateLayoutMode($0) }
        )
    }
}

struct PrivacySettingsView: View {
    @ObservedObject var runtimePreferencesViewModel: RuntimePreferencesViewModel

    var body: some View {
        SettingsForm(title: SettingsSection.privacy.title) {
            Section(settingsString("settings.privacy.section.cloud")) {
                LabeledContent(
                    settingsString("settings.privacy.providerCalls"),
                    value: runtimePreferencesViewModel.preferences.cloudContinuationEnabled
                        ? settingsString("settings.privacy.providerCalls.enabled")
                        : settingsString("settings.privacy.providerCalls.disabled")
                )
                LabeledContent(
                    settingsString("settings.privacy.localFallback"),
                    value: runtimePreferencesViewModel.preferences.localContinuationEnabledWhenNoProvider
                        ? settingsString("settings.privacy.localFallback.enabled")
                        : settingsString("settings.privacy.localFallback.disabled")
                )
            }

            Section(settingsString("settings.privacy.section.level0")) {
                LabeledContent(settingsString("settings.privacy.urlEmail"), value: settingsString("settings.privacy.localOnly"))
                LabeledContent(settingsString("settings.privacy.pathCommand"), value: settingsString("settings.privacy.localOnly"))
                LabeledContent(settingsString("settings.privacy.codeInput"), value: settingsString("settings.privacy.localOnly"))
                LabeledContent("Terminal, iTerm, Xcode", value: settingsString("settings.privacy.localOnly"))
            }

            Section(settingsString("settings.privacy.section.technicalTokens")) {
                Text(settingsString("settings.privacy.technicalTokens.note"))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
