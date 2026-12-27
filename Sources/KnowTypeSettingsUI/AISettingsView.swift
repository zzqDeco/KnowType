import KnowTypeCore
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
                    Text(settingsString("settings.provider.recovery.description"))
                        .foregroundStyle(.secondary)
                    if let message = viewModel.lastErrorMessage {
                        Text(message)
                            .foregroundStyle(.red)
                    }
                    HStack {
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

            Section(settingsString("settings.provider.section.continuation")) {
                Toggle(settingsString("settings.provider.cloudContinuation"), isOn: cloudContinuationEnabledBinding)
                if let message = runtimePreferencesViewModel.lastErrorMessage {
                    Text(message)
                        .foregroundStyle(.red)
                }
            }

            Section(settingsString("settings.provider.section.service")) {
                if viewModel.isPersistenceBlocked {
                    Text(settingsString("settings.overview.ai.loadFailed"))
                        .foregroundStyle(.red)
                } else if viewModel.profiles.isEmpty {
                    Text(settingsString("settings.provider.noProfiles.userFacing"))
                        .foregroundStyle(.secondary)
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

                Button {
                    Task {
                        await viewModel.testSavedProfileConnection()
                    }
                } label: {
                    Label(savedConnectionPresentation.testButtonLabel, systemImage: "network")
                }
                .disabled(viewModel.isPersistenceBlocked || activeProfileID == nil || savedConnectionPresentation.isTesting)

                if savedConnectionPresentation.showsProgress {
                    ProgressView()
                } else if let message = savedConnectionPresentation.message {
                    connectionStatusMessage(message)
                }
            }

            Section(settingsString("settings.provider.section.profile")) {
                HStack {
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
                        Text(settingsString("settings.provider.unsavedChanges"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14), in: Capsule())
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
                    .font(.headline)
                SecureField(draftPresentation.secret.apiKeyFieldPrompt, text: $viewModel.draft.apiKey)
                if let reference = draftPresentation.secret.reference {
                    LabeledContent(reference.label, value: reference.value)
                        .font(.caption)
                }
                Text(draftPresentation.secret.helpText)
                    .font(.caption)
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

                    ProviderHeadersEditor(
                        draftID: viewModel.draft.id,
                        syncRevision: viewModel.draftSyncRevision,
                        headers: $viewModel.draft.headers,
                        validationErrors: $viewModel.draftHeaderValidationErrors
                    )

                    if draftPresentation.showsCustomHTTPFields {
                        Divider()
                        Text(settingsString("settings.provider.advancedCustomHTTP"))
                            .font(.headline)
                        TextEditor(text: $viewModel.draft.customBodyTemplate)
                            .font(.system(.body, design: .monospaced))
                            .frame(minHeight: 120)
                        TextField(draftPresentation.customResponsePathLabel, text: $viewModel.draft.customResponsePath)
                    }
                }

                Divider()

                HStack {
                    Button {
                        Task {
                            await viewModel.testDraftConnection()
                        }
                    } label: {
                        Label(draftConnectionPresentation.testButtonLabel, systemImage: "network")
                    }
                    .disabled(viewModel.isPersistenceBlocked || draftConnectionPresentation.isTesting)

                    Spacer()

                    Button {
                        _ = viewModel.saveDraft()
                    } label: {
                        Label(settingsString("settings.action.save"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(!viewModel.canSaveDraft)
                    .keyboardShortcut("s", modifiers: [.command])
                }

                if draftConnectionPresentation.showsProgress {
                    ProgressView()
                } else if let message = draftConnectionPresentation.message {
                    connectionStatusMessage(message)
                }
            }

            if validationPresentation.isVisible {
                Section(validationPresentation.title) {
                    ForEach(validationPresentation.messages, id: \.self) { error in
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }
            }

            if !viewModel.isPersistenceBlocked, let lastErrorMessage = lastErrorPresentation.message {
                Section(lastErrorPresentation.title) {
                    Text(lastErrorMessage)
                        .foregroundStyle(.red)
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
    private func connectionStatusMessage(_ message: ProviderStatusMessagePresentation) -> some View {
        switch message.tone {
        case .secondary:
            Text(message.text)
                .foregroundStyle(.secondary)
        case .error:
            Text(message.text)
                .foregroundStyle(.red)
        }
    }
}

private struct ProviderHeadersEditor: View {
    let draftID: String
    let syncRevision: UInt64
    @Binding var headers: [String: String]
    @Binding var validationErrors: [String]
    @State private var rows: [ProviderHeaderRow] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(settingsString("settings.provider.headers"))
                    .font(.headline)
                Spacer()
                Button {
                    rows.append(ProviderHeaderRow(key: "", value: ""))
                } label: {
                    Label(settingsString("settings.provider.headers.add"), systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }

            if rows.isEmpty {
                Text(settingsString("settings.provider.headers.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach($rows) { $row in
                    HStack(spacing: 8) {
                        TextField(settingsString("settings.provider.headers.keyPlaceholder"), text: $row.key)
                            .onChange(of: row.key) { _ in
                                syncRowsToHeaders()
                            }
                        TextField(settingsString("settings.provider.headers.valuePlaceholder"), text: $row.value)
                            .onChange(of: row.value) { _ in
                                syncRowsToHeaders()
                            }
                        Button(role: .destructive) {
                            rows.removeAll { $0.id == row.id }
                            syncRowsToHeaders()
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help(settingsString("settings.provider.headers.remove"))
                    }
                }
            }

            ForEach(validationErrors, id: \.self) { error in
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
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
            if validationErrors.isEmpty,
               ProviderProfileEditingPolicy.normalizedHeaders(from: rows) != newHeaders {
                loadRowsFromHeaders()
            }
        }
    }

    private func loadRowsFromHeaders() {
        rows = headers.keys.sorted().map { key in
            ProviderHeaderRow(key: key, value: headers[key] ?? "")
        }
        let rowErrors = ProviderProfileEditingPolicy.validateHeaderRows(rows)
        if validationErrors != rowErrors {
            validationErrors = rowErrors
        }
    }

    private func syncRowsToHeaders() {
        let rowErrors = ProviderProfileEditingPolicy.validateHeaderRows(rows)
        if validationErrors != rowErrors {
            validationErrors = rowErrors
        }
        guard rowErrors.isEmpty else {
            return
        }
        let updated = ProviderProfileEditingPolicy.normalizedHeaders(from: rows)
        if headers != updated {
            headers = updated
        }
    }
}
