import KnowTypeCore
import KnowTypeDesignSystem
import SwiftUI

struct InputExperienceSettingsView: View {
    @ObservedObject var inputModeViewModel: InputModePreferencesViewModel
    @ObservedObject var diagnosticsViewModel: InstallationDiagnosticsViewModel

    var body: some View {
        SettingsForm(title: SettingsSection.input.title) {
            Section(settingsString("settings.input.section.symbols")) {
                Picker(settingsString("settings.input.defaultWidth"), selection: globalWidthBinding) {
                    Text(settingsString("settings.input.width.half")).tag(InputSymbolWidth.halfWidth)
                    Text(settingsString("settings.input.width.full")).tag(InputSymbolWidth.fullWidth)
                }
                Text(settingsString("settings.input.symbolPolicy.note"))
                    .font(DesignTypography.Settings.footnote)
                    .foregroundStyle(.secondary)
                LabeledContent(settingsString("settings.input.punctuationShortcut")) {
                    ShortcutKeycapsView(shortcut: "Option + .")
                }
                LabeledContent(settingsString("settings.input.textModeShortcut")) {
                    ShortcutKeycapsView(shortcut: "Option + /")
                }
                LabeledContent(settingsString("settings.input.widthShortcut")) {
                    ShortcutKeycapsView(shortcut: "Shift + Space")
                }
                Button {
                    inputModeViewModel.resetToDefaults()
                } label: {
                    Label(settingsString("settings.action.restoreDefaults"), systemImage: "arrow.counterclockwise")
                }
                if let message = inputModeViewModel.lastErrorMessage {
                    InlineNoticeBanner(tone: .danger, message: message)
                }
            }

            Section(settingsString("settings.input.section.accessibility")) {
                LabeledContent(settingsString("settings.input.accessibility.status")) {
                    StatusPillBadge(
                        text: accessibilityStatusValue,
                        systemImage: accessibilityStatusSymbol,
                        tone: accessibilityStatusTone
                    )
                }
                Text(settingsString("settings.input.accessibility.note"))
                    .font(DesignTypography.Settings.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    openSystemURL(SettingsSupportURLs.accessibilityPrivacySettings)
                } label: {
                    Label(
                        settingsString("settings.input.accessibility.openSettings"),
                        systemImage: "hand.raised"
                    )
                }
            }

            Section(settingsString("settings.input.section.behavior")) {
                DisclosureGroup(settingsString("settings.input.disclosure.workflow")) {
                    LabeledContent(settingsString("settings.input.host"), value: settingsString("settings.input.host.value"))
                    LabeledContent(settingsString("settings.input.compositionMode"), value: settingsString("settings.input.compositionMode.value"))
                    LabeledContent(settingsString("settings.input.basicCommit"), value: settingsString("settings.input.basicCommit.value"))
                    LabeledContent(settingsString("settings.input.continuationCommit"), value: settingsString("settings.input.continuationCommit.value"))
                    Text(settingsString("settings.input.prefixLock.note"))
                        .font(DesignTypography.Settings.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task {
            await diagnosticsViewModel.refreshIfNeeded()
        }
    }

    private var accessibilityStatusValue: String {
        guard let status = diagnosticsViewModel.status else {
            return settingsString("settings.overview.input.checking")
        }
        return settingsString(
            status.accessibilityTrusted
                ? "settings.input.accessibility.trusted"
                : "settings.input.accessibility.notTrusted"
        )
    }

    private var accessibilityStatusTone: DesignSemanticTone {
        guard let status = diagnosticsViewModel.status else {
            return .neutral
        }
        return status.accessibilityTrusted ? .verified : .neutral
    }

    private var accessibilityStatusSymbol: String {
        guard let status = diagnosticsViewModel.status else {
            return "hourglass"
        }
        return status.accessibilityTrusted ? "checkmark.circle.fill" : "hand.raised.fill"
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
        let isAdaptive = viewModel.preferences.candidateLayoutMode == .adaptive

        SettingsForm(title: SettingsSection.candidates.title) {
            Section(settingsString("settings.candidates.section.display")) {
                Picker(settingsString("settings.candidates.layout"), selection: candidateLayoutModeBinding) {
                    Text(settingsString("settings.candidates.layout.adaptive")).tag(CandidatePanelLayoutMode.adaptive)
                    Text(settingsString("settings.candidates.layout.vertical")).tag(CandidatePanelLayoutMode.verticalPreferred)
                }
                Picker(settingsString("settings.candidates.pageSize"), selection: candidatePageSizeBinding) {
                    ForEach(CandidatePageSizeOption.allCases) { option in
                        Text("\(option.rawValue)").tag(option)
                    }
                }
                .disabled(isAdaptive)
                if isAdaptive {
                    Text(settingsString("settings.candidates.pageSize.adaptiveNote"))
                        .font(DesignTypography.Settings.footnote)
                        .foregroundStyle(.secondary)
                }
                LabeledContent(settingsString("settings.candidates.adaptivePage"), value: settingsString("settings.candidates.adaptivePage.value"))
                LabeledContent(settingsString("settings.candidates.verticalPage"), value: settingsString("settings.candidates.verticalPage.value"))
                if let message = viewModel.lastErrorMessage {
                    InlineNoticeBanner(tone: .danger, message: message)
                }
            }

            Section(settingsString("settings.candidates.section.behavior")) {
                DisclosureGroup(settingsString("settings.candidates.section.order")) {
                    LabeledContent(settingsString("settings.candidates.rimeCandidates"), value: settingsString("settings.candidates.rimeCandidates.value"))
                    LabeledContent(settingsString("settings.candidates.aiContinuation"), value: settingsString("settings.candidates.aiContinuation.value"))
                    LabeledContent(settingsString("settings.candidates.rawInput"), value: settingsString("settings.candidates.rawInput.value"))
                }
                DisclosureGroup(settingsString("settings.candidates.section.shortcuts")) {
                    LabeledContent {
                        Text(settingsString("settings.candidates.shortcut.space.value"))
                            .foregroundStyle(.secondary)
                    } label: {
                        ShortcutKeycapsView(shortcut: "Space")
                    }
                    LabeledContent {
                        Text(settingsString("settings.candidates.shortcut.number.value"))
                            .foregroundStyle(.secondary)
                    } label: {
                        HStack(spacing: DesignSpacing.sm) {
                            Text(settingsString("settings.candidates.shortcut.number.label"))
                            ShortcutKeycapsView(shortcut: "1...9")
                        }
                    }
                    LabeledContent {
                        Text(settingsString("settings.candidates.shortcut.tab.value"))
                            .foregroundStyle(.secondary)
                    } label: {
                        ShortcutKeycapsView(shortcut: "Tab")
                    }
                    LabeledContent {
                        Text(settingsString("settings.candidates.shortcut.optionNumber.value"))
                            .foregroundStyle(.secondary)
                    } label: {
                        ShortcutKeycapsView(shortcut: "Option + 1...9")
                    }
                }
            }
        }
    }

    private var candidatePageSizeBinding: Binding<CandidatePageSizeOption> {
        Binding(
            get: {
                CandidatePageSizeOption.effectiveSelection(
                    storedValue: viewModel.preferences.candidatePageSize,
                    layoutMode: viewModel.preferences.candidateLayoutMode
                )
            },
            set: { viewModel.setCandidatePageSize($0.rawValue) }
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
    @ObservedObject var aiMaintenanceViewModel: AIMaintenanceViewModel

    var body: some View {
        let isCloudEnabled = runtimePreferencesViewModel.preferences.cloudContinuationEnabled

        SettingsForm(title: SettingsSection.privacy.title) {
            Section(settingsString("settings.privacy.section.cloud")) {
                LabeledContent(settingsString("settings.privacy.providerCalls")) {
                    StatusPillBadge(
                        text: isCloudEnabled
                            ? settingsString("settings.privacy.providerCalls.enabled")
                            : settingsString("settings.privacy.providerCalls.disabled"),
                        systemImage: isCloudEnabled ? "sparkles" : "lock.fill",
                        tone: isCloudEnabled ? .aiAccent : .neutral
                    )
                }
            }

            Section(settingsString("settings.privacy.section.cloudFiltering")) {
                LabeledContent(
                    settingsString("settings.privacy.secrets"),
                    value: settingsString("settings.privacy.localOnly")
                )
                LabeledContent(
                    settingsString("settings.privacy.ordinaryContext"),
                    value: settingsString("settings.privacy.allowedWhenEnabled")
                )
                Text(settingsString("settings.privacy.cloudFiltering.note"))
                    .font(DesignTypography.Settings.footnote)
                    .foregroundStyle(.secondary)
            }

            Section(settingsString("settings.privacy.section.aiContextAndLearning")) {
                Text(settingsString("settings.privacy.aiContextAndLearning.note"))
                    .font(DesignTypography.Settings.footnote)
                    .foregroundStyle(.secondary)
                AIMaintenanceControlsView(
                    maintenanceViewModel: aiMaintenanceViewModel,
                    includeDocumentEditors: true
                )
            }

            Section(settingsString("settings.privacy.section.technicalTokens")) {
                Text(settingsString("settings.privacy.technicalTokens.note"))
                    .font(DesignTypography.Settings.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
