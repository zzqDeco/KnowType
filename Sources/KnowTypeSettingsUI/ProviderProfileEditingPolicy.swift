import Foundation
import KnowTypeProviders

struct ProviderHeaderRow: Identifiable, Equatable, Sendable {
    let id: UUID
    var key: String
    var value: String

    init(id: UUID = UUID(), key: String, value: String) {
        self.id = id
        self.key = key
        self.value = value
    }
}

enum ProviderProfileEditingPolicy {
    typealias SecretResolver = (String) throws -> String?

    static var defaultProviderValidationError: String {
        SettingsLocalization.string("settings.provider.validation.defaultProviderRequired")
    }

    struct SavePlan {
        var profile: ProviderProfile
        var updatedProfiles: [ProviderProfile]
        var updatedFile: ProviderProfilesFile
        var selectedProfileID: String
        var postSaveDraft: ProviderProfileDraft
        var secretMutation: SecretMutation
    }

    enum SecretMutation: Equatable {
        case none
        case set(value: String, secretName: String, supersededSecretName: String?)

        var newSecret: (value: String, name: String)? {
            guard case .set(let value, let secretName, _) = self else {
                return nil
            }
            return (value, secretName)
        }

        var supersededSecretName: String? {
            guard case .set(_, _, let supersededSecretName) = self else {
                return nil
            }
            return supersededSecretName
        }
    }

    static func secretName(for profileID: String) -> String {
        "knowtype.provider.\(profileID).apiKey"
    }

    static func areKindsSecretCompatible(_ lhs: ProviderKind, _ rhs: ProviderKind) -> Bool {
        if lhs == rhs {
            return true
        }
        switch (lhs, rhs) {
        case (.openAIChat, .openAIResponses), (.openAIResponses, .openAIChat):
            return true
        default:
            return false
        }
    }

    static func profileScopedSecrets(_ profiles: [ProviderProfile]) -> [ProviderProfile] {
        profiles.map { profile in
            var scoped = profile
            if scoped.secretName != nil {
                scoped.secretName = secretName(for: scoped.id)
            }
            return scoped
        }
    }

    static func validate(_ draft: ProviderProfileDraft) -> [String] {
        var errors: [String] = []
        if draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(SettingsLocalization.string("settings.provider.validation.displayNameRequired"))
        }
        let validBaseURL = validHTTPURL(draft.baseURL)
        if validBaseURL == nil {
            errors.append(SettingsLocalization.string("settings.provider.validation.baseURLHTTP"))
        }
        if requiresModel(kind: draft.kind, baseURL: validBaseURL) {
            let model = draft.model.trimmingCharacters(in: .whitespacesAndNewlines)
            if model.isEmpty || isRemoteOpenAIPlaceholderModel(
                kind: draft.kind,
                baseURL: validBaseURL,
                model: model
            ) {
                errors.append(SettingsLocalization.string("settings.provider.validation.modelRequired"))
            }
        }
        if !draft.timeoutSeconds.isFinite {
            errors.append(SettingsLocalization.string("settings.provider.validation.timeoutRange"))
        } else if draft.timeoutSeconds <= 0 {
            errors.append(SettingsLocalization.string("settings.provider.validation.timeoutPositive"))
        } else if draft.timeoutSeconds > 120 {
            errors.append(SettingsLocalization.string("settings.provider.validation.timeoutRange"))
        }
        if draft.kind == .customHTTP {
            if let validBaseURL, isPlaceholderCustomHTTPURL(validBaseURL) {
                errors.append(SettingsLocalization.string("settings.provider.validation.customHTTPPlaceholder"))
            }
            if draft.customBodyTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append(SettingsLocalization.string("settings.provider.validation.customHTTPBodyRequired"))
            }
            if draft.customResponsePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append(SettingsLocalization.string("settings.provider.validation.customHTTPResponsePathRequired"))
            }
        }
        errors.append(contentsOf: validateHeaders(draft.headers))
        return errors
    }

    static func isPlaceholderCustomHTTPURL(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false)?.lowercased() else {
            return false
        }
        return host == "example.com" || host.hasSuffix(".example.com")
    }

    static func validateHeaders(_ headers: [String: String]) -> [String] {
        let rows = headers.keys.sorted().map { key in
            ProviderHeaderRow(key: key, value: headers[key] ?? "")
        }
        return validateHeaderRows(rows)
    }

    static func validateHeaderRows(_ rows: [ProviderHeaderRow]) -> [String] {
        var errors: [String] = []
        var hasBlankKeyError = false
        var hasNewlineError = false
        var seenLowercasedKeys = Set<String>()
        var reportedDuplicateKeys = Set<String>()

        for row in rows {
            if containsHeaderNewline(row.key) || containsHeaderNewline(row.value) {
                hasNewlineError = true
            }
            let trimmedKey = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedValue = row.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedKey.isEmpty {
                if !trimmedValue.isEmpty {
                    hasBlankKeyError = true
                }
                continue
            }
            let canonical = trimmedKey.lowercased()
            if !seenLowercasedKeys.insert(canonical).inserted,
               reportedDuplicateKeys.insert(canonical).inserted {
                errors.append(
                    String(
                        format: SettingsLocalization.string("settings.provider.validation.headerDuplicate"),
                        trimmedKey
                    )
                )
            }
        }

        if hasBlankKeyError {
            errors.insert(SettingsLocalization.string("settings.provider.validation.headerKeyRequired"), at: 0)
        }
        if hasNewlineError {
            errors.append(SettingsLocalization.string("settings.provider.validation.headerNewline"))
        }
        return errors
    }

    static func normalizedHeaders(from rows: [ProviderHeaderRow]) -> [String: String] {
        var result: [String: String] = [:]
        var seenLowercasedKeys = Set<String>()
        for row in rows {
            let trimmedKey = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedKey.isEmpty else {
                continue
            }
            let canonical = trimmedKey.lowercased()
            guard seenLowercasedKeys.insert(canonical).inserted else {
                continue
            }
            result[trimmedKey] = row.value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    private static func containsHeaderNewline(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0 == "\r" || $0 == "\n" }
    }

    static func saveValidationErrors(draft: ProviderProfileDraft, profiles: [ProviderProfile]) -> [String] {
        var errors = validate(draft)
        if !draft.isDefault && !profiles.contains(where: { $0.id != draft.id && $0.isDefault }) {
            errors.append(defaultProviderValidationError)
        }
        return errors
    }

    static func saveOnlyValidationErrors(from errors: [String]) -> [String] {
        errors.filter { $0 == defaultProviderValidationError }
    }

    static func mergedValidationErrors(_ groups: [String]...) -> [String] {
        var seen = Set<String>()
        var merged: [String] = []
        for error in groups.flatMap({ $0 }) where seen.insert(error).inserted {
            merged.append(error)
        }
        return merged
    }

    static func makeSavePlan(
        draft: ProviderProfileDraft,
        profiles: [ProviderProfile],
        file: ProviderProfilesFile,
        secretResolver: SecretResolver
    ) throws -> SavePlan {
        var profile = try draft.makeProfile()
        let existingProfile = profiles.first(where: { $0.id == profile.id })
        let mutation = secretMutation(
            for: profile,
            existingProfile: existingProfile,
            draftAPIKey: draft.apiKey
        )
        try validateSecretAvailability(
            for: profile,
            existingProfile: existingProfile,
            mutation: mutation,
            secretResolver: secretResolver
        )

        switch mutation {
        case .set(_, let secretName, _):
            profile.secretName = secretName
        case .none:
            if requiresSecret(profile) {
                profile.secretName = existingProfile?.secretName ?? profile.secretName ?? secretName(for: profile.id)
            } else if acceptsOptionalSecret(profile),
                      canReuseExistingSecret(for: profile, existingProfile: existingProfile) {
                profile.secretName = try retainedOptionalSecretName(
                    from: existingProfile,
                    secretResolver: secretResolver
                )
            } else {
                profile.secretName = nil
            }
        }

        var updatedProfiles = profiles
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) {
            updatedProfiles[index] = profile
        } else {
            updatedProfiles.append(profile)
        }

        if profile.isDefault {
            updatedProfiles = updatedProfiles.map { existing in
                var updated = existing
                updated.isDefault = existing.id == profile.id
                return updated
            }
        }

        var updatedFile = file
        updatedFile.profiles = updatedProfiles
        return SavePlan(
            profile: profile,
            updatedProfiles: updatedProfiles,
            updatedFile: updatedFile,
            selectedProfileID: profile.id,
            postSaveDraft: ProviderProfileDraft(profile: profile),
            secretMutation: mutation
        )
    }

    static func makeConnectionConfiguration(
        draft: ProviderProfileDraft,
        profiles: [ProviderProfile],
        secretResolver: SecretResolver
    ) throws -> ProviderConfiguration {
        var profile = try draft.makeProfile()
        let existingProfile = profiles.first(where: { $0.id == profile.id })
        let trimmedAPIKey = draft.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let apiKey: String?
        if trimmedAPIKey.isEmpty {
            if canReuseExistingSecret(for: profile, existingProfile: existingProfile) {
                apiKey = try resolvedExistingSecret(for: profile, secretResolver: secretResolver)
            } else {
                apiKey = nil
            }
            if requiresSecret(profile), apiKey == nil {
                throw ProviderProfilesViewModelError.missingAPIKey
            }
        } else if requiresSecret(profile) || acceptsOptionalSecret(profile) {
            apiKey = trimmedAPIKey
        } else {
            apiKey = nil
        }

        profile.secretName = apiKey == nil ? nil : profile.secretName
        return ProviderConfiguration(
            kind: profile.kind,
            baseURL: profile.baseURL,
            apiKey: apiKey,
            model: profile.model,
            timeoutSeconds: profile.timeoutSeconds,
            headers: profile.headers,
            customBodyTemplate: profile.customBodyTemplate,
            customResponsePath: profile.customResponsePath
        )
    }

    static func requiresSecret(_ profile: ProviderProfile) -> Bool {
        switch profile.kind {
        case .openAIChat, .openAIResponses:
            return !isLocalBaseURL(profile.baseURL)
        case .anthropicMessages, .geminiNative:
            return true
        case .ollamaNative, .customHTTP:
            return false
        }
    }

    static func acceptsOptionalSecret(_ profile: ProviderProfile) -> Bool {
        switch profile.kind {
        case .openAIChat, .openAIResponses:
            return isLocalBaseURL(profile.baseURL)
        case .customHTTP:
            return true
        case .anthropicMessages, .geminiNative, .ollamaNative:
            return false
        }
    }

    static func canReuseExistingSecret(for profile: ProviderProfile, existingProfile: ProviderProfile?) -> Bool {
        guard requiresSecret(profile) || acceptsOptionalSecret(profile),
              let existingProfile,
              let existingSecretName = existingProfile.secretName,
              profile.secretName == existingSecretName else {
            return false
        }
        return areKindsSecretCompatible(profile.kind, existingProfile.kind)
    }

    private static func validateSecretAvailability(
        for profile: ProviderProfile,
        existingProfile: ProviderProfile?,
        mutation: SecretMutation,
        secretResolver: SecretResolver
    ) throws {
        guard requiresSecret(profile), case .none = mutation else {
            return
        }
        guard canReuseExistingSecret(for: profile, existingProfile: existingProfile) else {
            throw ProviderProfilesViewModelError.missingAPIKey
        }
        guard let secretName = profile.secretName,
              let existingSecret = try secretResolver(secretName),
              !existingSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ProviderProfilesViewModelError.missingAPIKey
        }
    }

    private static func retainedOptionalSecretName(
        from existingProfile: ProviderProfile?,
        secretResolver: SecretResolver
    ) throws -> String? {
        guard let secretName = existingProfile?.secretName else {
            return nil
        }
        guard let existingSecret = try secretResolver(secretName),
              !existingSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return secretName
    }

    private static func resolvedExistingSecret(
        for profile: ProviderProfile,
        secretResolver: SecretResolver
    ) throws -> String? {
        guard let secretName = profile.secretName,
              let existingSecret = try secretResolver(secretName) else {
            return nil
        }
        let trimmed = existingSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func secretMutation(
        for profile: ProviderProfile,
        existingProfile: ProviderProfile?,
        draftAPIKey: String
    ) -> SecretMutation {
        let trimmedAPIKey = draftAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAPIKey.isEmpty,
              requiresSecret(profile) || acceptsOptionalSecret(profile) else {
            // Never silently delete a stored Keychain secret on blank API key input;
            // deletion only occurs via explicit clearAPIKey() or deleteProfile().
            return .none
        }

        let targetSecretName = secretName(for: profile.id)
        let superseded: String?
        if let existingSecretName = existingProfile?.secretName,
           existingSecretName != targetSecretName {
            superseded = existingSecretName
        } else {
            superseded = nil
        }
        return .set(
            value: trimmedAPIKey,
            secretName: targetSecretName,
            supersededSecretName: superseded
        )
    }

    private static func requiresModel(kind: ProviderKind, baseURL: URL?) -> Bool {
        switch kind {
        case .anthropicMessages, .geminiNative, .ollamaNative:
            return true
        case .openAIChat, .openAIResponses:
            guard let baseURL else {
                return false
            }
            return !isLocalBaseURL(baseURL)
        case .customHTTP:
            return false
        }
    }

    private static func isRemoteOpenAIPlaceholderModel(
        kind: ProviderKind,
        baseURL: URL?,
        model: String
    ) -> Bool {
        switch kind {
        case .openAIChat, .openAIResponses:
            guard let baseURL,
                  !isLocalBaseURL(baseURL) else {
                return false
            }
            return OpenAICompatibleModelDiscovery.requiresDiscovery(model)
        case .anthropicMessages, .geminiNative, .ollamaNative, .customHTTP:
            return false
        }
    }

    private static func isLocalBaseURL(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false)?.lowercased() else {
            return false
        }
        return host == "localhost"
            || host == "127.0.0.1"
            || host == "::1"
            || host.hasSuffix(".local")
    }

    static func isSecretReferenced(_ secretName: String, in profiles: [ProviderProfile]) -> Bool {
        profiles.contains { $0.secretName == secretName }
    }

    private static func validHTTPURL(_ value: String) -> URL? {
        ProviderEndpointURLPolicy.validatedHTTPURL(value)
    }
}
