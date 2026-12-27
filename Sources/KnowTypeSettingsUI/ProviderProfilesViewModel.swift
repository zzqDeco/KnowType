import Combine
import Foundation
import KnowTypeCore
import KnowTypeProviders

@MainActor
public final class ProviderProfilesViewModel: ObservableObject {
    public typealias ConnectionTester = @Sendable (ProviderConfiguration) async throws -> ProviderConnectionDiagnosticResult

    @Published public private(set) var profiles: [ProviderProfile]
    @Published public var selectedProfileID: String?
    @Published public var draft: ProviderProfileDraft {
        didSet {
            if draft != oldValue {
                resetDraftConnectionStatus()
            }
        }
    }
    @Published public private(set) var validationErrors: [String]
    @Published public private(set) var lastErrorMessage: String?
    @Published public private(set) var isPersistenceBlocked: Bool
    @Published public private(set) var draftConnectionStatus: ProviderConnectionStatus
    @Published public private(set) var savedConnectionStatus: ProviderConnectionStatus
    @Published public private(set) var draftSyncRevision: UInt64 = 0
    @Published public var draftHeaderValidationErrors: [String] = []

    private let profileStore: any ProviderProfileStore
    private let secretStore: any SecretStore
    private let loadDefaultsWhenEmpty: Bool
    private let connectionTester: ConnectionTester
    private var file: ProviderProfilesFile
    private var persistenceBlockedError: Error?
    private var draftConnectionTestGeneration: UInt64 = 0
    private var savedConnectionTestGeneration: UInt64 = 0
    private let draftConnectionTestTaskBox = CancellableConnectionTaskBox()
    private let savedConnectionTestTaskBox = CancellableConnectionTaskBox()

    public init(
        profileStore: any ProviderProfileStore,
        secretStore: any SecretStore,
        loadDefaultsWhenEmpty: Bool = true,
        connectionTester: @escaping ConnectionTester = { configuration in
            try await ProviderConnectionDiagnostic().test(configuration: configuration)
        }
    ) {
        self.profileStore = profileStore
        self.secretStore = secretStore
        self.loadDefaultsWhenEmpty = loadDefaultsWhenEmpty
        self.connectionTester = connectionTester
        self.validationErrors = []
        self.draftConnectionStatus = .idle
        self.savedConnectionStatus = .idle

        let resolvedFile: ProviderProfilesFile
        let resolvedProfiles: [ProviderProfile]
        let resolvedErrorMessage: String?

        do {
            let loaded = try ProviderProfileTemplates.loadProfilesApplyingRetiredModelMigrationsInMemory(
                from: profileStore
            )
            if loaded.isUninitializedEmpty && loadDefaultsWhenEmpty {
                resolvedFile = loaded
                resolvedProfiles = Self.unpersistedSeededDefaultProfiles()
            } else {
                resolvedFile = loaded
                resolvedProfiles = loaded.profiles
            }
            resolvedErrorMessage = nil
        } catch {
            resolvedFile = ProviderProfilesFile()
            resolvedProfiles = []
            resolvedErrorMessage = ProviderUserFacingErrorFormatter.message(for: error)
        }

        let firstProfile = resolvedProfiles.first
        self.file = resolvedFile
        self.profiles = resolvedProfiles
        self.selectedProfileID = firstProfile?.id
        var fallbackProfile = ProviderProfileTemplates.defaultProfile(kind: .openAIChat, isDefault: true)
        fallbackProfile.secretName = nil
        self.draft = ProviderProfileDraft(
            profile: firstProfile ?? fallbackProfile
        )
        self.lastErrorMessage = resolvedErrorMessage
        self.persistenceBlockedError = resolvedErrorMessage.map(ProviderProfilesViewModelError.loadFailed)
        self.isPersistenceBlocked = self.persistenceBlockedError != nil
    }

    deinit {
        draftConnectionTestTaskBox.cancel()
        savedConnectionTestTaskBox.cancel()
    }

    public convenience init() throws {
        #if canImport(Security)
        try self.init(profileStore: FileProviderProfileStore.defaultStore(), secretStore: KeychainSecretStore())
        #else
        try self.init(profileStore: FileProviderProfileStore.defaultStore(), secretStore: InMemorySecretStore())
        #endif
    }

    public var hasSavedSecretForDraft: Bool {
        guard draft.secretName != nil else {
            return false
        }
        return file.profiles.first(where: { $0.id == draft.id })?.secretName != nil
    }

    public var canDeleteSelectedProfile: Bool {
        selectedProfileID != nil
    }

    public var isEditingNewDraft: Bool {
        !profiles.contains(where: { $0.id == draft.id })
    }

    public var hasUnsavedChanges: Bool {
        guard let savedProfile = profiles.first(where: { $0.id == draft.id }) else {
            return true
        }
        if !draftHeaderValidationErrors.isEmpty {
            return true
        }
        var normalizedDraft = draft
        normalizedDraft.apiKey = draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedDraft != ProviderProfileDraft(profile: savedProfile)
    }

    public var canSaveDraft: Bool {
        guard !isPersistenceBlocked else {
            return false
        }
        return isEditingNewDraft || hasUnsavedChanges
    }

    @discardableResult
    public func reloadProfilesOnWindowReopen() -> Bool {
        if isPersistenceBlocked || !hasUnsavedChanges {
            return reloadProfiles()
        }
        return refreshProfilesReadOnlyPreservingDraft()
    }

    public func selectProfile(id: String) {
        guard let profile = profiles.first(where: { $0.id == id }) else {
            return
        }
        selectedProfileID = id
        draft = ProviderProfileDraft(profile: profile)
        validationErrors = []
        markDraftHeadersSynchronized()
        resetDraftConnectionStatus()
    }

    public func createProfile(kind: ProviderKind) {
        var profile = ProviderProfileTemplates.defaultProfile(
            kind: kind,
            isDefault: !profiles.contains(where: \.isDefault)
        )
        profile.secretName = nil
        selectedProfileID = profile.id
        draft = ProviderProfileDraft(profile: profile)
        validationErrors = []
        markDraftHeadersSynchronized()
        resetDraftConnectionStatus()
    }

    public func changeDraftKind(_ kind: ProviderKind) {
        guard draft.kind != kind else {
            return
        }

        if ProviderProfileEditingPolicy.areKindsSecretCompatible(draft.kind, kind) {
            draft.kind = kind
            validationErrors = []
            resetDraftConnectionStatus()
            return
        }

        let existingProfile = profiles.first(where: { $0.id == draft.id })
        if let existingProfile, ProviderProfileEditingPolicy.areKindsSecretCompatible(existingProfile.kind, kind) {
            draft.kind = kind
            draft.baseURL = existingProfile.baseURL.absoluteString
            draft.model = existingProfile.model
            draft.timeoutSeconds = existingProfile.timeoutSeconds
            draft.headers = existingProfile.headers
            draft.secretName = existingProfile.secretName
            draft.apiKey = ""
            draft.customBodyTemplate = existingProfile.customBodyTemplate ?? ""
            draft.customResponsePath = existingProfile.customResponsePath ?? ""
        } else {
            let template = ProviderProfileTemplates.defaultProfile(kind: kind)
            draft.kind = kind
            draft.baseURL = template.baseURL.absoluteString
            draft.model = template.model
            draft.timeoutSeconds = template.timeoutSeconds
            draft.headers = template.headers
            draft.secretName = nil
            draft.apiKey = ""
            draft.customBodyTemplate = template.customBodyTemplate ?? ""
            draft.customResponsePath = template.customResponsePath ?? ""
        }
        validationErrors = []
        markDraftHeadersSynchronized()
        resetDraftConnectionStatus()
    }

    public func setDraftHeader(key: String, value: String, replacing oldKey: String? = nil) {
        let trimmedKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var updatedHeaders = draft.headers
        if let oldKey, oldKey != trimmedKey {
            updatedHeaders.removeValue(forKey: oldKey)
        }
        if !trimmedKey.isEmpty {
            updatedHeaders[trimmedKey] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        draft.headers = updatedHeaders
    }

    public func removeDraftHeader(key: String) {
        var updatedHeaders = draft.headers
        updatedHeaders.removeValue(forKey: key)
        draft.headers = updatedHeaders
    }

    @discardableResult
    public func saveDraft() -> Bool {
        if let persistenceBlockedError {
            lastErrorMessage = persistenceBlockedError.localizedDescription
            return false
        }

        validationErrors = ProviderProfileEditingPolicy.mergedValidationErrors(
            ProviderProfileEditingPolicy.saveValidationErrors(draft: draft, profiles: profiles),
            draftHeaderValidationErrors
        )
        guard validationErrors.isEmpty else {
            return false
        }

        let baseline = file
        do {
            let plan = try ProviderProfileEditingPolicy.makeSavePlan(
                draft: draft,
                profiles: profiles,
                file: file,
                secretResolver: { try secretStore.secret(named: $0) }
            )

            var writtenSecretName: String?
            var previousSecret: String?
            let committedFile = try profileStore.transactProfiles(
                expectedRevision: baseline.revision,
                { current in
                    guard Self.migratedInMemory(current) == baseline else {
                        throw ProviderProfileStoreError.revisionConflict(
                            expected: baseline.revision,
                            actual: current.revision
                        )
                    }
                    if let newSecret = plan.secretMutation.newSecret {
                        previousSecret = try secretStore.secret(named: newSecret.name)
                        try secretStore.setSecret(newSecret.value, named: newSecret.name)
                        writtenSecretName = newSecret.name
                    }
                    return plan.updatedFile
                },
                onCommitFailure: {
                    guard let writtenSecretName else {
                        return
                    }
                    if let previousSecret {
                        try? secretStore.setSecret(previousSecret, named: writtenSecretName)
                    } else {
                        try? secretStore.deleteSecret(named: writtenSecretName)
                    }
                }
            )
            profiles = committedFile.profiles
            file = committedFile
            selectedProfileID = plan.selectedProfileID
            draft = plan.postSaveDraft
            markDraftHeadersSynchronized()
            lastErrorMessage = cleanupMessage(
                for: plan.secretMutation.supersededSecretName,
                committedProfiles: committedFile.profiles
            )
            resetConnectionStatus()
            return true
        } catch {
            if isRevisionConflict(error) {
                refreshAfterRevisionConflict()
            } else {
                lastErrorMessage = ProviderUserFacingErrorFormatter.message(for: error)
            }
            return false
        }
    }

    @discardableResult
    public func clearAPIKey() -> Bool {
        if let persistenceBlockedError {
            lastErrorMessage = persistenceBlockedError.localizedDescription
            return false
        }

        let targetID = draft.id
        guard let existingPersisted = file.profiles.first(where: { $0.id == targetID }),
              let oldSecretName = existingPersisted.secretName else {
            draft.secretName = nil
            draft.apiKey = ""
            if let index = profiles.firstIndex(where: { $0.id == targetID }) {
                profiles[index].secretName = nil
            }
            resetDraftConnectionStatus()
            return true
        }

        let updatedProfiles = profiles.map { profile in
            var updated = profile
            if updated.id == targetID {
                updated.secretName = nil
            }
            return updated
        }

        var updatedFile = file
        updatedFile.profiles = updatedProfiles
        let baseline = file

        do {
            let committedFile = try commit(updatedFile, against: baseline)
            profiles = committedFile.profiles
            file = committedFile
            draft.secretName = nil
            draft.apiKey = ""
            lastErrorMessage = cleanupMessage(
                for: oldSecretName,
                committedProfiles: committedFile.profiles
            )
            resetConnectionStatus()
            return true
        } catch {
            if isRevisionConflict(error) {
                refreshAfterRevisionConflict()
            } else {
                lastErrorMessage = ProviderUserFacingErrorFormatter.message(for: error)
            }
            return false
        }
    }

    @discardableResult
    public func deleteSelectedProfile() -> Bool {
        guard let selectedProfileID else {
            return false
        }
        return deleteProfile(id: selectedProfileID)
    }

    @discardableResult
    public func deleteProfile(id: String) -> Bool {
        if let persistenceBlockedError {
            lastErrorMessage = persistenceBlockedError.localizedDescription
            return false
        }

        guard let targetProfile = profiles.first(where: { $0.id == id }) else {
            guard draft.id == id else {
                return false
            }
            selectFallbackProfileAfterDeletion()
            validationErrors = []
            resetDraftConnectionStatus()
            return true
        }

        var remaining = profiles.filter { $0.id != id }
        if targetProfile.isDefault,
           !remaining.isEmpty,
           !remaining.contains(where: \.isDefault) {
            remaining[0].isDefault = true
        }

        if file.isUninitializedEmpty,
           !file.profiles.contains(where: { $0.id == id }) {
            profiles = remaining
            if selectedProfileID == id {
                selectFallbackProfileAfterDeletion()
            } else if let activeDefaultID = remaining.first(where: \.isDefault)?.id {
                reconcileDraftDefaultState(activeProfileID: activeDefaultID)
            }
            validationErrors = []
            resetConnectionStatus()
            return true
        }

        var updatedFile = file
        updatedFile.profiles = remaining
        let baseline = file

        do {
            let committedFile = try commit(updatedFile, against: baseline)
            profiles = committedFile.profiles
            file = committedFile
            lastErrorMessage = cleanupMessage(
                for: targetProfile.secretName,
                committedProfiles: committedFile.profiles
            )

            if selectedProfileID == id {
                selectFallbackProfileAfterDeletion()
            } else if let activeDefaultID = committedFile.profiles.first(where: \.isDefault)?.id {
                reconcileDraftDefaultState(activeProfileID: activeDefaultID)
            }
            validationErrors = []
            resetConnectionStatus()
            return true
        } catch {
            if isRevisionConflict(error) {
                refreshAfterRevisionConflict()
            } else {
                lastErrorMessage = ProviderUserFacingErrorFormatter.message(for: error)
            }
            return false
        }
    }

    @discardableResult
    public func reloadProfiles() -> Bool {
        do {
            let loaded = try ProviderProfileTemplates.loadProfilesApplyingRetiredModelMigrationsInMemory(
                from: profileStore
            )
            let resolvedProfiles: [ProviderProfile]
            if loaded.isUninitializedEmpty && loadDefaultsWhenEmpty {
                resolvedProfiles = Self.unpersistedSeededDefaultProfiles()
            } else {
                resolvedProfiles = loaded.profiles
            }

            file = loaded
            profiles = resolvedProfiles
            persistenceBlockedError = nil
            isPersistenceBlocked = false
            lastErrorMessage = nil
            validationErrors = []

            if let currentID = selectedProfileID,
               let matching = resolvedProfiles.first(where: { $0.id == currentID }) {
                selectedProfileID = matching.id
                draft = ProviderProfileDraft(profile: matching)
                markDraftHeadersSynchronized()
            } else {
                selectFallbackProfileAfterDeletion()
            }
            resetConnectionStatus()
            return true
        } catch {
            let message = ProviderUserFacingErrorFormatter.message(for: error)
            profiles = []
            selectedProfileID = nil
            lastErrorMessage = message
            persistenceBlockedError = ProviderProfilesViewModelError.loadFailed(message)
            isPersistenceBlocked = true
            markDraftHeadersSynchronized()
            return false
        }
    }

    @discardableResult
    public func resetToDefaultProfiles() -> Bool {
        let defaults = Self.unpersistedSeededDefaultProfiles()
        let baselineRevision = file.revision
        do {
            let resetFile: ProviderProfilesFile
            let resolvedFileStore: FileProviderProfileStore?
            if let fileStore = profileStore as? FileProviderProfileStore {
                resolvedFileStore = fileStore
            } else if let retryableStore = profileStore as? RetryableDefaultProviderProfileStore {
                resolvedFileStore = try retryableStore.resolveFileStore()
            } else {
                resolvedFileStore = nil
            }
            if let fileStore = resolvedFileStore {
                let outcome = try fileStore.backupCorruptFileAndReset(
                    to: defaults,
                    minimumRevision: baselineRevision
                )
                resetFile = outcome.file
            } else {
                guard baselineRevision < UInt64.max else {
                    throw ProviderProfileStoreError.revisionOverflow
                }
                let timeFloor = UInt64(max(1, Int64(Date().timeIntervalSince1970)))
                let replacement = ProviderProfilesFile(
                    schemaVersion: ProviderProfilesFile.currentSchemaVersion,
                    revision: max(baselineRevision + 1, timeFloor),
                    profiles: defaults
                )
                try profileStore.saveProfiles(replacement)
                resetFile = replacement
            }

            file = resetFile
            profiles = resetFile.profiles
            persistenceBlockedError = nil
            isPersistenceBlocked = false
            lastErrorMessage = nil
            validationErrors = []
            selectFallbackProfileAfterDeletion()
            resetConnectionStatus()
            return true
        } catch {
            lastErrorMessage = ProviderUserFacingErrorFormatter.message(for: error)
            return false
        }
    }

    public func setDefaultProfile(id: String) throws {
        if let persistenceBlockedError {
            lastErrorMessage = persistenceBlockedError.localizedDescription
            throw persistenceBlockedError
        }

        guard let profile = profiles.first(where: { $0.id == id }) else {
            return
        }
        let activatedProfile: ProviderProfile
        do {
            activatedProfile = try validatedCurrentServiceProfile(profile)
        } catch {
            savedConnectionStatus = .failure(ProviderUserFacingErrorFormatter.message(for: error))
            throw error
        }
        let updatedProfiles = profiles.map { existing in
            var updated = existing.id == id ? activatedProfile : existing
            updated.isDefault = existing.id == id
            return updated
        }

        var updatedFile = file
        updatedFile.profiles = updatedProfiles
        let baseline = file
        do {
            updatedFile = try commit(updatedFile, against: baseline)
        } catch {
            if isRevisionConflict(error) {
                refreshAfterRevisionConflict()
                throw ProviderProfilesViewModelError.staleBaseline
            }
            lastErrorMessage = ProviderUserFacingErrorFormatter.message(for: error)
            throw error
        }
        profiles = updatedFile.profiles
        file = updatedFile
        lastErrorMessage = nil
        reconcileDraftDefaultState(activeProfileID: id)
        resetSavedConnectionStatus()
    }

    @discardableResult
    public func testDraftConnection() async -> Bool {
        if let persistenceBlockedError {
            let message = persistenceBlockedError.localizedDescription
            lastErrorMessage = message
            draftConnectionStatus = .failure(message)
            return false
        }

        let snapshot = ConnectionTestSnapshot(
            selectedProfileID: selectedProfileID,
            draft: draft
        )

        let connectionValidationErrors = ProviderProfileEditingPolicy.mergedValidationErrors(
            ProviderProfileEditingPolicy.validate(snapshot.draft),
            draftHeaderValidationErrors
        )
        guard connectionValidationErrors.isEmpty else {
            validationErrors = ProviderProfileEditingPolicy.mergedValidationErrors(
                connectionValidationErrors,
                ProviderProfileEditingPolicy.saveOnlyValidationErrors(from: validationErrors)
            )
            draftConnectionStatus = .failure(SettingsLocalization.string("settings.provider.connection.fixValidationBeforeTesting"))
            return false
        }
        validationErrors = ProviderProfileEditingPolicy.saveOnlyValidationErrors(from: validationErrors)

        draftConnectionTestGeneration &+= 1
        let generation = draftConnectionTestGeneration
        draftConnectionStatus = .testing
        let profileStore = self.profileStore
        let secretStore = self.secretStore
        let profilesSnapshot = self.profiles
        let isSeededUninitialized = self.file.isUninitializedEmpty
        let connectionTester = self.connectionTester
        let draftSnapshot = snapshot.draft
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let configuration = try Self.resolveDraftConnectionConfiguration(
                for: draftSnapshot,
                profiles: profilesSnapshot,
                isSeededUninitialized: isSeededUninitialized,
                profileStore: profileStore,
                secretStore: secretStore
            )
            try Task.checkCancellation()
            return try await connectionTester(configuration)
        }
        draftConnectionTestTaskBox.replace(with: task)
        defer {
            draftConnectionTestTaskBox.clearIfCurrent(task)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard isCurrentConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            draftConnectionStatus = .success(
                String(
                    format: SettingsLocalization.string("settings.provider.connection.success"),
                    result.providerName,
                    Int64(result.candidateCount)
                )
            )
            return true
        } catch {
            guard isCurrentConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            if isRevisionConflict(error) {
                refreshProfilesReadOnlyPreservingDraft()
            }
            draftConnectionStatus = .failure(ProviderUserFacingErrorFormatter.message(for: error))
            return false
        }
    }

    @discardableResult
    public func testSavedProfileConnection(id profileID: String? = nil) async -> Bool {
        if let persistenceBlockedError {
            let message = persistenceBlockedError.localizedDescription
            lastErrorMessage = message
            savedConnectionStatus = .failure(message)
            return false
        }

        guard let cachedProfile = savedConnectionProfile(id: profileID) else {
            savedConnectionStatus = .failure(SettingsLocalization.string("settings.provider.serviceSummary.empty"))
            return false
        }

        savedConnectionTestGeneration &+= 1
        let generation = savedConnectionTestGeneration
        let snapshot = SavedConnectionTestSnapshot(profile: cachedProfile)
        savedConnectionStatus = .testing
        let profileStore = self.profileStore
        let secretStore = self.secretStore
        let isSeededUninitialized = self.file.isUninitializedEmpty
        let connectionTester = self.connectionTester
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let configuration = try Self.resolveSavedConnectionConfiguration(
                for: cachedProfile,
                isSeededUninitialized: isSeededUninitialized,
                profileStore: profileStore,
                secretStore: secretStore
            )
            try Task.checkCancellation()
            return try await connectionTester(configuration)
        }
        savedConnectionTestTaskBox.replace(with: task)
        defer {
            savedConnectionTestTaskBox.clearIfCurrent(task)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            guard isCurrentSavedConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            savedConnectionStatus = .success(
                String(
                    format: SettingsLocalization.string("settings.provider.connection.success"),
                    result.providerName,
                    Int64(result.candidateCount)
                )
            )
            return true
        } catch {
            guard isCurrentSavedConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            if isRevisionConflict(error) {
                refreshProfilesReadOnlyPreservingDraft()
            }
            savedConnectionStatus = .failure(ProviderUserFacingErrorFormatter.message(for: error))
            return false
        }
    }

    public func validate(_ draft: ProviderProfileDraft) -> [String] {
        ProviderProfileEditingPolicy.validate(draft)
    }

    private func selectFallbackProfileAfterDeletion() {
        if let next = profiles.first(where: \.isDefault) ?? profiles.first {
            selectedProfileID = next.id
            draft = ProviderProfileDraft(profile: next)
        } else {
            selectedProfileID = nil
            var emptyProfile = ProviderProfileTemplates.defaultProfile(kind: .openAIChat)
            emptyProfile.secretName = nil
            emptyProfile.isDefault = true
            draft = ProviderProfileDraft(profile: emptyProfile)
        }
        markDraftHeadersSynchronized()
    }

    private func markDraftHeadersSynchronized() {
        draftHeaderValidationErrors = []
        draftSyncRevision &+= 1
    }

    private static func unpersistedSeededDefaultProfiles() -> [ProviderProfile] {
        ProviderProfileTemplates.defaultProfiles().map { profile in
            var unpersisted = profile
            unpersisted.secretName = nil
            return unpersisted
        }
    }

    nonisolated private static func migratedInMemory(_ file: ProviderProfilesFile) -> ProviderProfilesFile {
        var migrated = file
        migrated.profiles = ProviderProfileTemplates.migratingRetiredModels(in: file.profiles)
        return migrated
    }

    private func resetConnectionStatus() {
        resetDraftConnectionStatus()
        resetSavedConnectionStatus()
    }

    nonisolated private static func resolveDraftConnectionConfiguration(
        for draft: ProviderProfileDraft,
        profiles: [ProviderProfile],
        isSeededUninitialized: Bool,
        profileStore: any ProviderProfileStore,
        secretStore: any SecretStore
    ) throws -> ProviderConfiguration {
        let trimmedAPIKey = draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedAPIKey.isEmpty,
              let draftSecretName = draft.secretName else {
            return try ProviderProfileEditingPolicy.makeConnectionConfiguration(
                draft: draft,
                profiles: profiles,
                secretResolver: { _ in nil }
            )
        }

        let originalProfile = profiles.first(where: { $0.id == draft.id })
        return try profileStore.withSharedLock { latestFile in
            if isSeededUninitialized && latestFile.isUninitializedEmpty {
                return try ProviderProfileEditingPolicy.makeConnectionConfiguration(
                    draft: draft,
                    profiles: profiles,
                    secretResolver: { try secretStore.secret(named: $0) }
                )
            }

            let migratedLatest = migratedInMemory(latestFile)
            guard let originalProfile,
                  let persisted = migratedLatest.profiles.first(where: { $0.id == draft.id }),
                  persisted.secretName == draftSecretName,
                  originalProfile.secretName == draftSecretName,
                  ProviderProfileEditingPolicy.areKindsSecretCompatible(persisted.kind, originalProfile.kind),
                  let persistedOrigin = URLOrigin(persisted.baseURL),
                  persistedOrigin == URLOrigin(originalProfile.baseURL) else {
                throw ProviderProfilesViewModelError.staleBaseline
            }

            return try ProviderProfileEditingPolicy.makeConnectionConfiguration(
                draft: draft,
                profiles: migratedLatest.profiles,
                secretResolver: { try secretStore.secret(named: $0) }
            )
        }
    }

    nonisolated private static func resolveSavedConnectionConfiguration(
        for cachedProfile: ProviderProfile,
        isSeededUninitialized: Bool,
        profileStore: any ProviderProfileStore,
        secretStore: any SecretStore
    ) throws -> ProviderConfiguration {
        let targetID = cachedProfile.id
        return try profileStore.withSharedLock { latestFile in
            let currentProfile: ProviderProfile
            if isSeededUninitialized && latestFile.isUninitializedEmpty {
                currentProfile = cachedProfile
            } else {
                let migratedLatest = migratedInMemory(latestFile)
                guard let persisted = migratedLatest.profiles.first(where: { $0.id == targetID }) else {
                    throw ProviderProfilesViewModelError.staleBaseline
                }
                currentProfile = persisted
            }

            let savedDraft = ProviderProfileDraft(profile: currentProfile)
            if let message = ProviderProfileEditingPolicy.validate(savedDraft).first {
                throw ProviderProfilesViewModelError.validationFailed(message)
            }

            var resolvableProfile = currentProfile
            if !ProviderProfileEditingPolicy.requiresSecret(currentProfile),
               !ProviderProfileEditingPolicy.acceptsOptionalSecret(currentProfile) {
                resolvableProfile.secretName = nil
            } else if ProviderProfileEditingPolicy.acceptsOptionalSecret(currentProfile),
                      let secretName = currentProfile.secretName {
                let rawSecret = try secretStore.secret(named: secretName)
                if rawSecret?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                    resolvableProfile.secretName = nil
                }
            } else if ProviderProfileEditingPolicy.requiresSecret(currentProfile),
                      currentProfile.secretName == nil {
                throw ProviderProfilesViewModelError.missingAPIKey
            }

            do {
                return try ProviderProfileResolver(secretStore: secretStore)
                    .configuration(for: resolvableProfile)
            } catch ProviderError.missingAPIKey {
                throw ProviderProfilesViewModelError.missingAPIKey
            }
        }
    }

    private func validatedCurrentServiceProfile(_ profile: ProviderProfile) throws -> ProviderProfile {
        let savedDraft = ProviderProfileDraft(profile: profile)
        if let message = ProviderProfileEditingPolicy.validate(savedDraft).first {
            throw ProviderProfilesViewModelError.validationFailed(message)
        }
        let configuration = try ProviderProfileEditingPolicy.makeConnectionConfiguration(
            draft: savedDraft,
            profiles: profiles,
            secretResolver: { try secretStore.secret(named: $0) }
        )
        var normalizedProfile = profile
        if (!ProviderProfileEditingPolicy.requiresSecret(profile)
            && !ProviderProfileEditingPolicy.acceptsOptionalSecret(profile))
            || (ProviderProfileEditingPolicy.acceptsOptionalSecret(profile) && configuration.apiKey == nil) {
            normalizedProfile.secretName = nil
        }
        return normalizedProfile
    }

    private func commit(
        _ updatedFile: ProviderProfilesFile,
        against baseline: ProviderProfilesFile
    ) throws -> ProviderProfilesFile {
        try profileStore.transactProfiles(expectedRevision: baseline.revision) { current in
            guard Self.migratedInMemory(current) == baseline else {
                throw ProviderProfileStoreError.revisionConflict(
                    expected: baseline.revision,
                    actual: current.revision
                )
            }
            return updatedFile
        }
    }

    private func refreshAfterRevisionConflict() {
        guard refreshProfilesReadOnlyPreservingDraft() else {
            return
        }
        lastErrorMessage = ProviderProfilesViewModelError.staleBaseline.localizedDescription
        resetConnectionStatus()
    }

    @discardableResult
    private func refreshProfilesReadOnlyPreservingDraft() -> Bool {
        do {
            let currentFile = try ProviderProfileTemplates.loadProfilesApplyingRetiredModelMigrationsInMemory(
                from: profileStore
            )
            file = currentFile
            if currentFile.isUninitializedEmpty && loadDefaultsWhenEmpty {
                profiles = Self.unpersistedSeededDefaultProfiles()
            } else {
                profiles = currentFile.profiles
            }
            return true
        } catch {
            let message = ProviderUserFacingErrorFormatter.message(for: error)
            profiles = []
            selectedProfileID = nil
            lastErrorMessage = message
            persistenceBlockedError = ProviderProfilesViewModelError.loadFailed(message)
            isPersistenceBlocked = true
            return false
        }
    }

    private func isRevisionConflict(_ error: Error) -> Bool {
        if error as? ProviderProfilesViewModelError == .staleBaseline {
            return true
        }
        guard let storeError = error as? ProviderProfileStoreError else {
            return false
        }
        if case .revisionConflict = storeError {
            return true
        }
        return false
    }

    private func cleanupMessage(
        for secretName: String?,
        committedProfiles: [ProviderProfile]
    ) -> String? {
        guard let secretName,
              !ProviderProfileEditingPolicy.isSecretReferenced(secretName, in: committedProfiles) else {
            return nil
        }
        do {
            try profileStore.deleteSecretIfUnreferenced(secretName, from: secretStore)
            return nil
        } catch {
            return String(
                format: SettingsLocalization.string("settings.provider.error.credentialCleanupFailed"),
                ProviderUserFacingErrorFormatter.message(for: error)
            )
        }
    }

    private func reconcileDraftDefaultState(activeProfileID: String) {
        let shouldBeDefault = draft.id == activeProfileID
        if draft.isDefault != shouldBeDefault {
            draft.isDefault = shouldBeDefault
        }
    }

    private func resetDraftConnectionStatus() {
        draftConnectionTestGeneration &+= 1
        draftConnectionTestTaskBox.cancel()
        draftConnectionStatus = .idle
    }

    private func resetSavedConnectionStatus() {
        savedConnectionTestGeneration &+= 1
        savedConnectionTestTaskBox.cancel()
        savedConnectionStatus = .idle
    }

    private func isCurrentConnectionTest(
        generation: UInt64,
        snapshot: ConnectionTestSnapshot
    ) -> Bool {
        generation == draftConnectionTestGeneration
            && selectedProfileID == snapshot.selectedProfileID
            && draft == snapshot.draft
    }

    private func isCurrentSavedConnectionTest(
        generation: UInt64,
        snapshot: SavedConnectionTestSnapshot
    ) -> Bool {
        generation == savedConnectionTestGeneration
            && savedConnectionProfile(id: snapshot.profile.id) == snapshot.profile
    }

    private func savedConnectionProfile(id profileID: String?) -> ProviderProfile? {
        if let profileID {
            return profiles.first { $0.id == profileID }
        }
        return profiles.first(where: \.isDefault)
    }
}

private final class CancellableConnectionTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<ProviderConnectionDiagnosticResult, Error>?

    func replace(with newTask: Task<ProviderConnectionDiagnosticResult, Error>?) {
        lock.lock()
        let previous = task
        task = newTask
        lock.unlock()
        previous?.cancel()
    }

    func clearIfCurrent(_ expected: Task<ProviderConnectionDiagnosticResult, Error>) {
        lock.lock()
        if task == expected {
            task = nil
        }
        lock.unlock()
    }

    func cancel() {
        replace(with: nil)
    }

    deinit {
        cancel()
    }
}

private struct ConnectionTestSnapshot: Equatable {
    var selectedProfileID: String?
    var draft: ProviderProfileDraft
}

private struct SavedConnectionTestSnapshot: Equatable {
    var profile: ProviderProfile
}

private struct URLOrigin: Equatable {
    let scheme: String
    let host: String
    let port: Int?

    init?(_ url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        self.scheme = scheme
        self.host = host
        if let port = components.port {
            self.port = port
        } else if scheme == "https" {
            self.port = 443
        } else if scheme == "http" {
            self.port = 80
        } else {
            self.port = nil
        }
    }
}

public enum ProviderProfilesViewModelError: Error, Equatable, LocalizedError {
    case loadFailed(String)
    case missingAPIKey
    case staleBaseline
    case validationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .loadFailed(let message):
            return message
        case .missingAPIKey:
            return SettingsLocalization.string("settings.provider.error.missingAPIKey")
        case .staleBaseline:
            return SettingsLocalization.string("settings.provider.error.staleBaseline")
        case .validationFailed(let message):
            return message
        }
    }
}

public enum ProviderConnectionStatus: Equatable, Sendable {
    case idle
    case testing
    case success(String)
    case failure(String)

    public var message: String? {
        switch self {
        case .idle, .testing:
            return nil
        case .success(let message), .failure(let message):
            return message
        }
    }

    public var isTesting: Bool {
        if case .testing = self {
            return true
        }
        return false
    }
}

public struct ProviderProfileDraft: Equatable, Sendable, Identifiable {
    public var id: String
    public var displayName: String
    public var kind: ProviderKind
    public var baseURL: String
    public var model: String
    public var timeoutSeconds: TimeInterval
    public var headers: [String: String]
    public var secretName: String?
    public var apiKey: String
    public var customBodyTemplate: String
    public var customResponsePath: String
    public var isDefault: Bool

    public init(profile: ProviderProfile) {
        self.id = profile.id
        self.displayName = profile.displayName
        self.kind = profile.kind
        self.baseURL = profile.baseURL.absoluteString
        self.model = profile.model
        self.timeoutSeconds = profile.timeoutSeconds
        self.headers = profile.headers
        self.secretName = profile.secretName
        self.apiKey = ""
        self.customBodyTemplate = profile.customBodyTemplate ?? ""
        self.customResponsePath = profile.customResponsePath ?? ""
        self.isDefault = profile.isDefault
    }

    public func makeProfile() throws -> ProviderProfile {
        guard let url = ProviderEndpointURLPolicy.validatedHTTPURL(baseURL) else {
            throw ProviderProfileDraftError.invalidBaseURL
        }
        var cleanedHeaders: [String: String] = [:]
        for rawKey in headers.keys.sorted() {
            guard let rawValue = headers[rawKey] else {
                continue
            }
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                continue
            }
            cleanedHeaders[key] = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ProviderProfile(
            id: id,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: kind,
            baseURL: url,
            model: model.trimmingCharacters(in: .whitespacesAndNewlines),
            timeoutSeconds: timeoutSeconds,
            headers: cleanedHeaders,
            secretName: secretName,
            customBodyTemplate: emptyToNil(customBodyTemplate),
            customResponsePath: emptyToNil(customResponsePath),
            isDefault: isDefault
        )
    }

    private func emptyToNil(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public enum ProviderProfileDraftError: Error, Equatable {
    case invalidBaseURL
}
