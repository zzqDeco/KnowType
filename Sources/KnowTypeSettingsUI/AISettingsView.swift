import KnowTypeCore
import KnowTypeDesignSystem
import KnowTypeProviders
import SwiftUI

struct AISettingsView: View {
    private enum PendingDraftAction {
        case selectProfile(String)
        case createProfile(ProviderKind)
    }

    @ObservedObject var viewModel: ProviderProfilesViewModel
    @ObservedObject var runtimePreferencesViewModel: RuntimePreferencesViewModel

    @State private var showDeleteConfirmation = false
    @State private var showClearAPIKeyConfirmation = false
    @State private var showResetConfirmation = false
    @State private var showDiscardChangesConfirmation = false
    @State private var pendingDraftAction: PendingDraftAction?

    var body: some View {
        let draftPresentation = ProviderProfileDraftPresentation(draft: viewModel.draft)
        let savedConnectionPresentation = ProviderConnectionStatusPresentation(status: viewModel.savedConnectionStatus)
        let draftConnectionPresentation = ProviderConnectionStatusPresentation(status: viewModel.draftConnectionStatus)
        let validationPresentation = ProviderValidationPresentation(errors: viewModel.validationErrors)
        let lastErrorPresentation = ProviderLastErrorPresentation(message: viewModel.lastErrorMessage)

        SettingsForm(title: SettingsSection.aiProvider.title) {
            if viewModel.isPersistenceBlocked {
                Section(settingsString("settings.provider.recovery.title")) {
                    InlineNoticeBanner(
                        tone: .danger,
                        title: settingsString("settings.provider.recovery.title"),
                        messages: [
                            settingsString("settings.provider.recovery.description"),
                            viewModel.lastErrorMessage
                        ].compactMap { $0 }
                    ) {
                        HStack(spacing: DesignSpacing.md) {
                            Button {
                                _ = viewModel.reloadProfiles()
                            } label: {
                                Label(settingsString("settings.provider.recovery.reload"), systemImage: "arrow.clockwise")
                            }
                            Button(role: .destructive) {
                                showResetConfirmation = true
                            } label: {
                                Label(settingsString("settings.provider.recovery.reset"), systemImage: "arrow.counterclockwise")
                            }
                        }
                    }
                }
            }

            Section(settingsString("settings.provider.section.continuation")) {
                Toggle(settingsString("settings.provider.cloudContinuation"), isOn: cloudContinuationEnabledBinding)
                if let message = runtimePreferencesViewModel.lastErrorMessage {
                    InlineNoticeBanner(tone: .danger, message: message)
                }
            }

            Section(settingsString("settings.provider.section.service")) {
                if viewModel.isPersistenceBlocked {
                    InlineNoticeBanner(tone: .danger, message: settingsString("settings.overview.ai.loadFailed"))
                } else if viewModel.profiles.isEmpty {
                    InlineNoticeBanner(
                        tone: .info,
                        message: settingsString("settings.provider.noProfiles.userFacing")
                    )
                } else {
                    Picker(settingsString("settings.provider.currentProfile"), selection: profileSelectionBinding) {
                        ForEach(viewModel.profiles) { profile in
                            let item = ProviderProfileListItemPresentation(profile: profile)

                            Text("\(item.title) · \(item.subtitle)")
                                .tag(Optional(item.id))
                        }
                    }
                    .disabled(viewModel.isPersistenceBlocked)
                }

                LabeledContent(settingsString("settings.provider.serviceSummary"), value: currentServiceSummary)

                AsyncActionButton(
                    title: savedConnectionPresentation.testButtonLabel,
                    systemImage: "network",
                    isBusy: savedConnectionPresentation.isTesting,
                    isDisabled: viewModel.isPersistenceBlocked || activeProfileID == nil
                ) {
                    Task {
                        await viewModel.testSavedProfileConnection()
                    }
                }

                if !savedConnectionPresentation.showsProgress,
                   let message = savedConnectionPresentation.message {
                    connectionStatusBanner(message)
                }
            }

            Section(settingsString("settings.provider.section.profile")) {
                HStack(spacing: DesignSpacing.md) {
                    Menu {
                        ForEach(ProviderKind.allCases, id: \.self) { kind in
                            Button(kind.settingsDisplayName) {
                                requestDraftAction(.createProfile(kind))
                            }
                        }
                    } label: {
                        Label(settingsString("settings.provider.add"), systemImage: "plus")
                    }
                    .disabled(viewModel.isPersistenceBlocked)

                    if !viewModel.isEditingNewDraft && viewModel.hasUnsavedChanges {
                        StatusPillBadge(
                            text: settingsString("settings.provider.unsavedChanges"),
                            systemImage: "pencil.circle.fill",
                            tone: .warning
                        )
                    }

                    Spacer()

                    if viewModel.canDeleteSelectedProfile {
                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label(settingsString("settings.provider.delete"), systemImage: "trash")
                        }
                        .disabled(viewModel.isPersistenceBlocked)
                    }
                }

                if !viewModel.profiles.isEmpty || isEditingUnsavedDraft {
                    Picker(settingsString("settings.provider.editProfile"), selection: editProfileSelectionBinding) {
                        if isEditingUnsavedDraft {
                            let unsavedItem = ProviderProfileListItemPresentation(unsavedDraft: viewModel.draft)

                            Text("\(unsavedItem.title) · \(unsavedItem.subtitle)")
                                .tag(Optional(unsavedItem.id))
                        }
                        ForEach(viewModel.profiles) { profile in
                            let item = ProviderProfileListItemPresentation(profile: profile)

                            Text("\(item.title) · \(item.subtitle)")
                                .tag(Optional(item.id))
                        }
                    }
                    .disabled(viewModel.isPersistenceBlocked)
                }

                TextField(draftPresentation.displayNameFieldLabel, text: $viewModel.draft.displayName)
                Picker(
                    draftPresentation.kindPickerLabel,
                    selection: Binding(
                        get: { viewModel.draft.kind },
                        set: { viewModel.changeDraftKind($0) }
                    )
                ) {
                    ForEach(ProviderKind.allCases, id: \.self) { kind in
                        Text(kind.settingsDisplayName).tag(kind)
                    }
                }
                TextField(draftPresentation.baseURLFieldLabel, text: $viewModel.draft.baseURL)
                TextField(draftPresentation.modelFieldLabel, text: $viewModel.draft.model)
                Toggle(draftPresentation.defaultProviderLabel, isOn: $viewModel.draft.isDefault)

                Divider()

                Text(draftPresentation.secret.sectionTitle)
                    .font(DesignTypography.Settings.sectionHeading)
                SecureField(draftPresentation.secret.apiKeyFieldPrompt, text: $viewModel.draft.apiKey)
                if let reference = draftPresentation.secret.reference {
                    LabeledContent(reference.label, value: reference.value)
                        .font(DesignTypography.Settings.monospacedCaption)
                }
                Text(draftPresentation.secret.helpText)
                    .font(DesignTypography.Settings.caption)
                    .foregroundStyle(.secondary)
                if viewModel.hasSavedSecretForDraft {
                    Button(role: .destructive) {
                        showClearAPIKeyConfirmation = true
                    } label: {
                        Label(settingsString("settings.provider.clearAPIKey"), systemImage: "key.slash")
                    }
                    .disabled(viewModel.isPersistenceBlocked)
                }

                DisclosureGroup(settingsString("settings.provider.advancedParams")) {
                    Stepper(value: $viewModel.draft.timeoutSeconds, in: 1...120, step: 1) {
                        Text(draftPresentation.timeoutLabel)
                    }

                    Divider()

                    ProviderHeadersSection(
                        draftID: viewModel.draft.id,
                        syncRevision: viewModel.draftSyncRevision,
                        headers: $viewModel.draft.headers,
                        validationErrors: $viewModel.draftHeaderValidationErrors
                    )

                    if draftPresentation.showsCustomHTTPFields {
                        Divider()
                        Text(settingsString("settings.provider.advancedCustomHTTP"))
                            .font(DesignTypography.Settings.sectionHeading)
                        TextEditor(text: $viewModel.draft.customBodyTemplate)
                            .font(DesignTypography.Settings.monospacedBody)
                            .frame(minHeight: SettingsLayoutTokens.customHTTPEditorMinHeight)
                        TextField(draftPresentation.customResponsePathLabel, text: $viewModel.draft.customResponsePath)
                    }
                }

                Divider()

                HStack {
                    AsyncActionButton(
                        title: draftConnectionPresentation.testButtonLabel,
                        systemImage: "network",
                        isBusy: draftConnectionPresentation.isTesting,
                        isDisabled: viewModel.isPersistenceBlocked
                    ) {
                        Task {
                            await viewModel.testDraftConnection()
                        }
                    }

                    Spacer()

                    Button {
                        _ = viewModel.saveDraft()
                    } label: {
                        Label(settingsString("settings.action.save"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(!viewModel.canSaveDraft)
                    .keyboardShortcut("s", modifiers: [.command])
                }

                if !draftConnectionPresentation.showsProgress,
                   let message = draftConnectionPresentation.message {
                    connectionStatusBanner(message)
                }
            }

            if validationPresentation.isVisible {
                Section(validationPresentation.title) {
                    InlineNoticeBanner(
                        tone: .danger,
                        messages: validationPresentation.messages
                    )
                }
            }

            if !viewModel.isPersistenceBlocked, let lastErrorMessage = lastErrorPresentation.message {
                Section(lastErrorPresentation.title) {
                    InlineNoticeBanner(tone: .danger, message: lastErrorMessage)
                }
            }
        }
        .confirmationDialog(
            settingsString("settings.provider.delete.confirm.title"),
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(settingsString("settings.provider.delete.confirm.action"), role: .destructive) {
                _ = viewModel.deleteSelectedProfile()
            }
            Button(settingsString("settings.action.cancel"), role: .cancel) {}
        } message: {
            Text(settingsFormat("settings.provider.delete.confirm.message", deletingProfileDisplayName))
        }
        .confirmationDialog(
            settingsString("settings.provider.clearAPIKey.confirm.title"),
            isPresented: $showClearAPIKeyConfirmation,
            titleVisibility: .visible
        ) {
            Button(settingsString("settings.provider.clearAPIKey.confirm.action"), role: .destructive) {
                _ = viewModel.clearAPIKey()
            }
            Button(settingsString("settings.action.cancel"), role: .cancel) {}
        } message: {
            Text(settingsString("settings.provider.clearAPIKey.confirm.message"))
        }
        .confirmationDialog(
            settingsString("settings.provider.recovery.reset.confirm.title"),
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button(settingsString("settings.provider.recovery.reset.confirm.action"), role: .destructive) {
                _ = viewModel.resetToDefaultProfiles()
            }
            Button(settingsString("settings.action.cancel"), role: .cancel) {}
        } message: {
            Text(settingsString("settings.provider.recovery.reset.confirm.message"))
        }
        .confirmationDialog(
            settingsString("settings.provider.discardChanges.confirm.title"),
            isPresented: $showDiscardChangesConfirmation,
            titleVisibility: .visible
        ) {
            Button(settingsString("settings.provider.discardChanges.confirm.action"), role: .destructive) {
                let action = pendingDraftAction
                pendingDraftAction = nil
                if let action {
                    performDraftAction(action)
                }
            }
            Button(settingsString("settings.action.cancel"), role: .cancel) {
                pendingDraftAction = nil
            }
        } message: {
            Text(settingsString("settings.provider.discardChanges.confirm.message"))
        }
    }

    private func requestDraftAction(_ action: PendingDraftAction) {
        if viewModel.hasUnsavedChanges {
            pendingDraftAction = action
            showDiscardChangesConfirmation = true
        } else {
            performDraftAction(action)
        }
    }

    private func performDraftAction(_ action: PendingDraftAction) {
        switch action {
        case .selectProfile(let id):
            viewModel.selectProfile(id: id)
        case .createProfile(let kind):
            viewModel.createProfile(kind: kind)
        }
    }

    private var deletingProfileDisplayName: String {
        if let selectedID = viewModel.selectedProfileID,
           let saved = viewModel.profiles.first(where: { $0.id == selectedID }) {
            let trimmed = saved.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? saved.kind.settingsDisplayName : trimmed
        }
        let trimmed = viewModel.draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? viewModel.draft.kind.settingsDisplayName : trimmed
    }

    private var currentServiceSummary: String {
        if let profile = viewModel.profiles.first(where: \.isDefault) {
            return serviceSummary(for: profile)
        }
        return settingsString("settings.provider.serviceSummary.empty")
    }

    private func serviceSummary(for profile: ProviderProfile) -> String {
        let model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            return profile.displayName
        }
        return "\(profile.displayName) · \(model)"
    }

    private var profileSelectionBinding: Binding<String?> {
        Binding(
            get: { activeProfileID },
            set: { id in
                if let id {
                    do {
                        try viewModel.setDefaultProfile(id: id)
                    } catch {
                        // setDefaultProfile already surfaces the localized error.
                    }
                }
            }
        )
    }

    private var editProfileSelectionBinding: Binding<String?> {
        Binding(
            get: { viewModel.selectedProfileID },
            set: { id in
                guard let id, id != viewModel.selectedProfileID else {
                    return
                }
                requestDraftAction(.selectProfile(id))
            }
        )
    }

    private var activeProfileID: String? {
        viewModel.profiles.first(where: \.isDefault)?.id
    }

    private var isEditingUnsavedDraft: Bool {
        guard let selectedProfileID = viewModel.selectedProfileID,
              selectedProfileID == viewModel.draft.id else {
            return false
        }
        return !viewModel.profiles.contains { $0.id == selectedProfileID }
    }

    private var cloudContinuationEnabledBinding: Binding<Bool> {
        Binding(
            get: { runtimePreferencesViewModel.preferences.cloudContinuationEnabled },
            set: { runtimePreferencesViewModel.setCloudContinuationEnabled($0) }
        )
    }

    @ViewBuilder
    private func connectionStatusBanner(_ message: ProviderStatusMessagePresentation) -> some View {
        switch message.tone {
        case .secondary:
            InlineNoticeBanner(tone: .verified, message: message.text)
        case .error:
            InlineNoticeBanner(tone: .danger, message: message.text)
        }
    }
}

private struct ProviderHeadersSection: View {
    let draftID: String
    let syncRevision: UInt64
    @Binding var headers: [String: String]
    @Binding var validationErrors: [String]
    @State private var rows: [KeyValueEditorRow] = []

    var body: some View {
        KeyValueRowsEditor(
            title: settingsString("settings.provider.headers"),
            addButtonTitle: settingsString("settings.provider.headers.add"),
            emptyMessage: settingsString("settings.provider.headers.empty"),
            keyPlaceholder: settingsString("settings.provider.headers.keyPlaceholder"),
            valuePlaceholder: settingsString("settings.provider.headers.valuePlaceholder"),
            removeHelpText: settingsString("settings.provider.headers.remove"),
            rows: $rows,
            validationErrors: validationErrors,
            onRowsChanged: syncRowsToHeaders
        )
        .onAppear {
            loadRowsFromHeaders()
        }
        .onChange(of: draftID) { _ in
            loadRowsFromHeaders()
        }
        .onChange(of: syncRevision) { _ in
            loadRowsFromHeaders()
        }
        .onChange(of: headers) { newHeaders in
            let headerRows = rows.map { ProviderHeaderRow(id: $0.id, key: $0.key, value: $0.value) }
            if validationErrors.isEmpty,
               ProviderProfileEditingPolicy.normalizedHeaders(from: headerRows) != newHeaders {
                loadRowsFromHeaders()
            }
        }
    }

    private func loadRowsFromHeaders() {
        rows = headers.keys.sorted().map { key in
            KeyValueEditorRow(key: key, value: headers[key] ?? "")
        }
        let headerRows = rows.map { ProviderHeaderRow(id: $0.id, key: $0.key, value: $0.value) }
        let rowErrors = ProviderProfileEditingPolicy.validateHeaderRows(headerRows)
        if validationErrors != rowErrors {
            validationErrors = rowErrors
        }
    }

    private func syncRowsToHeaders() {
        let headerRows = rows.map { ProviderHeaderRow(id: $0.id, key: $0.key, value: $0.value) }
        let rowErrors = ProviderProfileEditingPolicy.validateHeaderRows(headerRows)
        if validationErrors != rowErrors {
            validationErrors = rowErrors
        }
        guard rowErrors.isEmpty else {
            return
        }
        let updated = ProviderProfileEditingPolicy.normalizedHeaders(from: headerRows)
        if headers != updated {
            headers = updated
        }
    }
}
