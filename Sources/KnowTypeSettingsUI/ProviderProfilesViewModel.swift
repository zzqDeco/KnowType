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

    private let profileStore: any ProviderProfileStore
    private let secretStore: any SecretStore
    private let loadDefaultsWhenEmpty: Bool
    private let connectionTester: ConnectionTester
    private var file: ProviderProfilesFile
    private var persistenceBlockedError: Error?
    private var draftConnectionTestGeneration: UInt64 = 0
    private var savedConnectionTestGeneration: UInt64 = 0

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
            let loaded = try ProviderProfileTemplates.loadProfilesMigratingRetiredModels(
                from: profileStore
            )
            if loaded.isUninitializedEmpty && loadDefaultsWhenEmpty {
                let defaults = ProviderProfileEditingPolicy.profileScopedSecrets(ProviderProfileTemplates.defaultProfiles())
                resolvedFile = loaded
                resolvedProfiles = defaults
            } else {
                resolvedFile = loaded
                resolvedProfiles = loaded.profiles
            }
            resolvedErrorMessage = nil
        } catch {
            resolvedFile = ProviderProfilesFile()
            resolvedProfiles = []
            resolvedErrorMessage = error.localizedDescription
        }

        let firstProfile = resolvedProfiles.first
        self.file = resolvedFile
        self.profiles = resolvedProfiles
        self.selectedProfileID = firstProfile?.id
        self.draft = ProviderProfileDraft(
            profile: firstProfile ?? ProviderProfileTemplates.defaultProfile(kind: .openAIChat, isDefault: true)
        )
        self.lastErrorMessage = resolvedErrorMessage
        self.persistenceBlockedError = resolvedErrorMessage.map(ProviderProfilesViewModelError.loadFailed)
        self.isPersistenceBlocked = self.persistenceBlockedError != nil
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

    public func selectProfile(id: String) {
        guard let profile = profiles.first(where: { $0.id == id }) else {
            return
        }
        selectedProfileID = id
        draft = ProviderProfileDraft(profile: profile)
        validationErrors = []
        resetDraftConnectionStatus()
    }

    public func createProfile(kind: ProviderKind) {
        var profile = ProviderProfileTemplates.defaultProfile(kind: kind)
        profile.secretName = nil
        selectedProfileID = profile.id
        draft = ProviderProfileDraft(profile: profile)
        validationErrors = []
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
        if let existingProfile, existingProfile.kind == kind {
            draft.kind = existingProfile.kind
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

        validationErrors = ProviderProfileEditingPolicy.saveValidationErrors(draft: draft, profiles: profiles)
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
                    guard current == baseline else {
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
                lastErrorMessage = error.localizedDescription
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
                lastErrorMessage = error.localizedDescription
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
                lastErrorMessage = error.localizedDescription
            }
            return false
        }
    }

    @discardableResult
    public func reloadProfiles() -> Bool {
        do {
            let loaded = try ProviderProfileTemplates.loadProfilesMigratingRetiredModels(
                from: profileStore
            )
            let resolvedProfiles: [ProviderProfile]
            if loaded.isUninitializedEmpty && loadDefaultsWhenEmpty {
                resolvedProfiles = ProviderProfileEditingPolicy.profileScopedSecrets(
                    ProviderProfileTemplates.defaultProfiles()
                )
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
            } else {
                selectFallbackProfileAfterDeletion()
            }
            resetConnectionStatus()
            return true
        } catch {
            let message = error.localizedDescription
            lastErrorMessage = message
            persistenceBlockedError = ProviderProfilesViewModelError.loadFailed(message)
            isPersistenceBlocked = true
            return false
        }
    }

    @discardableResult
    public func resetToDefaultProfiles() -> Bool {
        let defaults = ProviderProfileEditingPolicy.profileScopedSecrets(
            ProviderProfileTemplates.defaultProfiles()
        )
        let baselineRevision = file.revision
        do {
            let resetFile: ProviderProfilesFile
            if let fileStore = profileStore as? FileProviderProfileStore {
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
            lastErrorMessage = error.localizedDescription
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
            savedConnectionStatus = .failure(error.localizedDescription)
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
            lastErrorMessage = error.localizedDescription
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

        let connectionValidationErrors = ProviderProfileEditingPolicy.validate(snapshot.draft)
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
        do {
            let configuration = try resolveDraftConnectionConfiguration(for: snapshot.draft)
            draftConnectionStatus = .testing
            let result = try await connectionTester(configuration)
            guard isCurrentConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            draftConnectionStatus = .success(
                String(
                    format: SettingsLocalization.string("settings.provider.connection.success"),
                    result.providerName,
                    result.candidateCount
                )
            )
            return true
        } catch {
            guard isCurrentConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            draftConnectionStatus = .failure(error.localizedDescription)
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
        do {
            let configuration = try resolveSavedConnectionConfiguration(for: cachedProfile)
            savedConnectionStatus = .testing
            let result = try await connectionTester(configuration)
            guard isCurrentSavedConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            savedConnectionStatus = .success(
                String(
                    format: SettingsLocalization.string("settings.provider.connection.success"),
                    result.providerName,
                    result.candidateCount
                )
            )
            return true
        } catch {
            guard isCurrentSavedConnectionTest(generation: generation, snapshot: snapshot) else {
                return false
            }
            savedConnectionStatus = .failure(error.localizedDescription)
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
    }

    private func resetConnectionStatus() {
        resetDraftConnectionStatus()
        resetSavedConnectionStatus()
    }

    private func resolveDraftConnectionConfiguration(
        for draft: ProviderProfileDraft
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
        let isSeededUninitialized = file.isUninitializedEmpty
        return try profileStore.withSharedLock { latestFile in
            if isSeededUninitialized && latestFile.isUninitializedEmpty {
                return try ProviderProfileEditingPolicy.makeConnectionConfiguration(
                    draft: draft,
                    profiles: profiles,
                    secretResolver: { try secretStore.secret(named: $0) }
                )
            }

            guard let originalProfile,
                  let persisted = latestFile.profiles.first(where: { $0.id == draft.id }),
                  persisted.secretName == draftSecretName,
                  originalProfile.secretName == draftSecretName,
                  ProviderProfileEditingPolicy.areKindsSecretCompatible(persisted.kind, originalProfile.kind),
                  let persistedOrigin = URLOrigin(persisted.baseURL),
                  persistedOrigin == URLOrigin(originalProfile.baseURL) else {
                throw ProviderProfilesViewModelError.staleBaseline
            }

            return try ProviderProfileEditingPolicy.makeConnectionConfiguration(
                draft: draft,
                profiles: latestFile.profiles,
                secretResolver: { try secretStore.secret(named: $0) }
            )
        }
    }

    private func resolveSavedConnectionConfiguration(
        for cachedProfile: ProviderProfile
    ) throws -> ProviderConfiguration {
        let targetID = cachedProfile.id
        let isSeededUninitialized = file.isUninitializedEmpty
        return try profileStore.withSharedLock { latestFile in
            let currentProfile: ProviderProfile
            if isSeededUninitialized && latestFile.isUninitializedEmpty {
                currentProfile = cachedProfile
            } else {
                guard let persisted = latestFile.profiles.first(where: { $0.id == targetID }) else {
                    throw ProviderProfilesViewModelError.staleBaseline
                }
                currentProfile = persisted
            }

            let savedDraft = ProviderProfileDraft(profile: currentProfile)
            if let message = ProviderProfileEditingPolicy.validate(savedDraft).first {
                throw ProviderProfilesViewModelError.validationFailed(message)
            }
            if isPlaceholderCustomHTTPProfile(currentProfile) {
                throw ProviderProfilesViewModelError.validationFailed(
                    SettingsLocalization.string("settings.provider.validation.customHTTPPlaceholder")
                )
            }

            var resolvableProfile = currentProfile
            if ProviderProfileEditingPolicy.acceptsOptionalSecret(currentProfile),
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
        if isPlaceholderCustomHTTPProfile(profile) {
            throw ProviderProfilesViewModelError.validationFailed(
                SettingsLocalization.string("settings.provider.validation.customHTTPPlaceholder")
            )
        }
        let configuration = try ProviderProfileEditingPolicy.makeConnectionConfiguration(
            draft: savedDraft,
            profiles: profiles,
            secretResolver: { try secretStore.secret(named: $0) }
        )
        var normalizedProfile = profile
        if ProviderProfileEditingPolicy.acceptsOptionalSecret(profile),
           configuration.apiKey == nil {
            normalizedProfile.secretName = nil
        }
        return normalizedProfile
    }

    private func isPlaceholderCustomHTTPProfile(_ profile: ProviderProfile) -> Bool {
        guard profile.kind == .customHTTP,
              let host = profile.baseURL.host(percentEncoded: false)?.lowercased() else {
            return false
        }
        return host == "example.com" || host.hasSuffix(".example.com")
    }

    private func commit(
        _ updatedFile: ProviderProfilesFile,
        against baseline: ProviderProfilesFile
    ) throws -> ProviderProfilesFile {
        try profileStore.transactProfiles(expectedRevision: baseline.revision) { current in
            guard current == baseline else {
                throw ProviderProfileStoreError.revisionConflict(
                    expected: baseline.revision,
                    actual: current.revision
                )
            }
            return updatedFile
        }
    }

    private func refreshAfterRevisionConflict() {
        do {
            let currentFile = try profileStore.loadProfiles()
            file = currentFile
            if currentFile.isUninitializedEmpty && loadDefaultsWhenEmpty {
                profiles = ProviderProfileEditingPolicy.profileScopedSecrets(
                    ProviderProfileTemplates.defaultProfiles()
                )
            } else {
                profiles = currentFile.profiles
            }
            lastErrorMessage = ProviderProfilesViewModelError.staleBaseline.localizedDescription
            resetConnectionStatus()
        } catch {
            lastErrorMessage = error.localizedDescription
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
                error.localizedDescription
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
        draftConnectionStatus = .idle
    }

    private func resetSavedConnectionStatus() {
        savedConnectionTestGeneration &+= 1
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
        for (rawKey, rawValue) in headers {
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
