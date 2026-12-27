import Foundation
import XCTest
@testable import KnowTypeProviders
@testable import KnowTypeSettingsUI

final class ProviderProfileEditingPolicyTests: XCTestCase {
    func testValidationRejectsInvalidDraftFields() {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .anthropicMessages))
        draft.displayName = " "
        draft.baseURL = "not a url"
        draft.model = " "
        draft.timeoutSeconds = 0

        let errors = ProviderProfileEditingPolicy.validate(draft)

        XCTAssertTrue(errors.contains("显示名称不能为空。"))
        XCTAssertTrue(errors.contains("Base URL 必须是有效的 HTTP 或 HTTPS URL，且不能包含用户名、密码或 fragment。"))
        XCTAssertTrue(errors.contains("模型不能为空。"))
        XCTAssertTrue(errors.contains("超时时间必须大于 0。"))
    }

    func testValidationRejectsCustomHTTPMissingTemplateAndResponsePath() {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .customHTTP))
        draft.customBodyTemplate = " "
        draft.customResponsePath = ""

        let errors = ProviderProfileEditingPolicy.validate(draft)

        XCTAssertTrue(errors.contains("Custom HTTP 请求体模板不能为空。"))
        XCTAssertTrue(errors.contains("Custom HTTP 响应路径不能为空。"))
    }

    func testValidationRejectsRemoteOpenAIPlaceholderModel() {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .openAIResponses))
        draft.baseURL = "https://api.openai.com"
        draft.model = "<model>"

        let errors = ProviderProfileEditingPolicy.validate(draft)

        XCTAssertTrue(errors.contains("模型不能为空。"))
    }

    func testMakeSavePlanUsesStablePerProfileSecretAccount() throws {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .openAIResponses))
        draft.id = "work"
        draft.displayName = "Work OpenAI"
        draft.apiKey = " \n sk-work \t "
        draft.isDefault = true

        let plan = try ProviderProfileEditingPolicy.makeSavePlan(
            draft: draft,
            profiles: [],
            file: ProviderProfilesFile(),
            secretResolver: { _ in nil }
        )

        XCTAssertEqual(plan.profile.id, "work")
        XCTAssertEqual(plan.profile.secretName, "knowtype.provider.work.apiKey")
        XCTAssertEqual(plan.selectedProfileID, "work")
        XCTAssertEqual(plan.postSaveDraft.id, "work")
        XCTAssertEqual(plan.postSaveDraft.apiKey, "")
        XCTAssertEqual(plan.updatedProfiles.map(\.id), ["work"])
        XCTAssertEqual(plan.updatedFile.profiles.map(\.id), ["work"])
        XCTAssertEqual(
            plan.secretMutation,
            .set(
                value: "sk-work",
                secretName: "knowtype.provider.work.apiKey",
                supersededSecretName: nil
            )
        )
    }

    func testMakeSavePlanSupersedesLegacyUUIDSecretWhenAPIKeyIsUpdated() throws {
        let legacyUUID = "knowtype.provider.work.credential.00000000-0000-0000-0000-000000000001"
        let existing = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIResponses,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: legacyUUID,
            isDefault: true
        )
        var draft = ProviderProfileDraft(profile: existing)
        draft.apiKey = "sk-updated"

        let plan = try ProviderProfileEditingPolicy.makeSavePlan(
            draft: draft,
            profiles: [existing],
            file: ProviderProfilesFile(profiles: [existing]),
            secretResolver: { _ in "sk-old" }
        )

        XCTAssertEqual(plan.profile.secretName, "knowtype.provider.work.apiKey")
        XCTAssertEqual(
            plan.secretMutation,
            .set(
                value: "sk-updated",
                secretName: "knowtype.provider.work.apiKey",
                supersededSecretName: legacyUUID
            )
        )
    }

    func testMakeSavePlanPreservesLegacyUUIDSecretWhenAPIKeyIsBlank() throws {
        let legacyUUID = "knowtype.provider.work.credential.00000000-0000-0000-0000-000000000001"
        let existing = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIResponses,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: legacyUUID,
            isDefault: true
        )
        var draft = ProviderProfileDraft(profile: existing)
        draft.displayName = "Work Renamed"
        draft.apiKey = ""

        let plan = try ProviderProfileEditingPolicy.makeSavePlan(
            draft: draft,
            profiles: [existing],
            file: ProviderProfilesFile(profiles: [existing]),
            secretResolver: { name in name == legacyUUID ? "sk-old" : nil }
        )

        XCTAssertEqual(plan.profile.secretName, legacyUUID)
        XCTAssertEqual(plan.secretMutation, .none)
    }

    func testMakeSavePlanKeepsSingleDefaultWhenUpdatingProfile() throws {
        let first = ProviderProfile(
            id: "first",
            displayName: "Local",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "",
            isDefault: true
        )
        let second = ProviderProfile(
            id: "second",
            displayName: "Ollama",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2"
        )
        var draft = ProviderProfileDraft(profile: second)
        draft.isDefault = true

        let plan = try ProviderProfileEditingPolicy.makeSavePlan(
            draft: draft,
            profiles: [first, second],
            file: ProviderProfilesFile(profiles: [first, second]),
            secretResolver: { _ in nil }
        )

        XCTAssertEqual(plan.updatedProfiles.filter(\.isDefault).map(\.id), ["second"])
        XCTAssertEqual(plan.secretMutation, .none)
    }

    func testSaveValidationRejectsRemovingOnlyDefault() {
        let profile = ProviderProfile(
            id: "only",
            displayName: "Only",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        var draft = ProviderProfileDraft(profile: profile)
        draft.isDefault = false

        let errors = ProviderProfileEditingPolicy.saveValidationErrors(draft: draft, profiles: [profile])

        XCTAssertTrue(errors.contains(ProviderProfileEditingPolicy.defaultProviderValidationError))
    }

    func testBlankAPIKeyRetainsExistingSecretAcrossHostPortPathAndCompatibleOpenAIKinds() throws {
        let existing = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com/v1")!,
            model: "gpt-4.1-mini",
            secretName: "knowtype.provider.work.apiKey",
            isDefault: true
        )

        // Switching openAIChat -> openAIResponses and changing host/port/path keeps existing secret.
        var draft = ProviderProfileDraft(profile: existing)
        draft.kind = .openAIResponses
        draft.baseURL = "https://proxy.openrouter.ai:8443/api/v2"
        draft.apiKey = ""

        let plan = try ProviderProfileEditingPolicy.makeSavePlan(
            draft: draft,
            profiles: [existing],
            file: ProviderProfilesFile(profiles: [existing]),
            secretResolver: { name in
                name == "knowtype.provider.work.apiKey" ? "sk-existing" : nil
            }
        )

        XCTAssertEqual(plan.profile.kind, .openAIResponses)
        XCTAssertEqual(plan.profile.secretName, "knowtype.provider.work.apiKey")
        XCTAssertEqual(plan.secretMutation, .none)

        let connectionConfig = try ProviderProfileEditingPolicy.makeConnectionConfiguration(
            draft: draft,
            profiles: [existing],
            secretResolver: { name in
                name == "knowtype.provider.work.apiKey" ? "sk-existing" : nil
            }
        )
        XCTAssertEqual(connectionConfig.apiKey, "sk-existing")
    }

    func testBlankRemoteToLocalOpenAIDoesNotSilentlyDeleteExistingSecret() throws {
        let existing = ProviderProfile(
            id: "work",
            displayName: "Remote",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: "knowtype.provider.work.apiKey",
            isDefault: true
        )
        var draft = ProviderProfileDraft(profile: existing)
        draft.baseURL = "http://127.0.0.1:8317/v1"
        draft.model = ""
        draft.apiKey = ""

        let plan = try ProviderProfileEditingPolicy.makeSavePlan(
            draft: draft,
            profiles: [existing],
            file: ProviderProfilesFile(profiles: [existing]),
            secretResolver: { _ in "sk-remote" }
        )

        XCTAssertEqual(plan.profile.secretName, "knowtype.provider.work.apiKey")
        XCTAssertEqual(plan.secretMutation, .none)
    }

    func testIncompatibleKindChangeDoesNotReuseRequiredSecret() {
        let existing = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIResponses,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: "knowtype.provider.work.apiKey",
            isDefault: true
        )
        var draft = ProviderProfileDraft(profile: existing)
        draft.kind = .anthropicMessages
        draft.apiKey = ""

        XCTAssertThrowsError(
            try ProviderProfileEditingPolicy.makeSavePlan(
                draft: draft,
                profiles: [existing],
                file: ProviderProfilesFile(profiles: [existing]),
                secretResolver: { _ in "sk-existing" }
            )
        ) { error in
            XCTAssertEqual(error as? ProviderProfilesViewModelError, .missingAPIKey)
        }
    }

    func testConnectionConfigurationUsesTransientDraftAPIKey() throws {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .openAIResponses))
        draft.apiKey = " \n sk-transient \t "

        let configuration = try ProviderProfileEditingPolicy.makeConnectionConfiguration(
            draft: draft,
            profiles: [],
            secretResolver: { _ in nil }
        )

        XCTAssertEqual(configuration.apiKey, "sk-transient")
        XCTAssertEqual(configuration.kind, .openAIResponses)
        XCTAssertEqual(configuration.baseURL.absoluteString, "https://api.openai.com")
    }

    func testSharedOldSecretRemainsReferencedByAnotherProfile() {
        let updatedProfiles = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIResponses,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.work.apiKey"
            ),
            ProviderProfile(
                id: "shared",
                displayName: "Shared",
                kind: .anthropicMessages,
                baseURL: URL(string: "https://api.anthropic.com")!,
                model: "claude-3-5-haiku-latest",
                secretName: "legacy.shared"
            )
        ]

        XCTAssertTrue(ProviderProfileEditingPolicy.isSecretReferenced("legacy.shared", in: updatedProfiles))
    }

    func testValidationRejectsUserInfoAndFragmentButAllowsQuery() {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .openAIResponses))
        draft.model = "gpt-test"

        draft.baseURL = "https://user:pass@example.com/v1"
        XCTAssertFalse(ProviderProfileEditingPolicy.validate(draft).isEmpty)

        draft.baseURL = "https://example.com/v1#debug"
        XCTAssertFalse(ProviderProfileEditingPolicy.validate(draft).isEmpty)

        draft.baseURL = "https://example.com/v1?runtime=compatible"
        XCTAssertTrue(ProviderProfileEditingPolicy.validate(draft).isEmpty)
    }

    func testCanReuseExistingSecretChecksCompatibleKindAndSecretReference() {
        let nilSecretExisting = ProviderProfile(
            id: "local",
            displayName: "Local",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "",
            secretName: nil
        )
        XCTAssertFalse(
            ProviderProfileEditingPolicy.canReuseExistingSecret(
                for: nilSecretExisting,
                existingProfile: nilSecretExisting
            )
        )

        var existingWithSecret = nilSecretExisting
        existingWithSecret.secretName = "knowtype.provider.local.apiKey"
        XCTAssertTrue(
            ProviderProfileEditingPolicy.canReuseExistingSecret(
                for: existingWithSecret,
                existingProfile: existingWithSecret
            )
        )

        var switchedToResponses = existingWithSecret
        switchedToResponses.kind = .openAIResponses
        XCTAssertTrue(
            ProviderProfileEditingPolicy.canReuseExistingSecret(
                for: switchedToResponses,
                existingProfile: existingWithSecret
            )
        )

        var switchedToAnthropic = existingWithSecret
        switchedToAnthropic.kind = .anthropicMessages
        XCTAssertFalse(
            ProviderProfileEditingPolicy.canReuseExistingSecret(
                for: switchedToAnthropic,
                existingProfile: existingWithSecret
            )
        )

        var draftClearedSecret = existingWithSecret
        draftClearedSecret.secretName = nil
        XCTAssertFalse(
            ProviderProfileEditingPolicy.canReuseExistingSecret(
                for: draftClearedSecret,
                existingProfile: existingWithSecret
            )
        )

        let ollamaWithOptionalSecret = ProviderProfile(
            id: "ollama",
            displayName: "Ollama",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            secretName: "knowtype.provider.ollama.apiKey"
        )
        XCTAssertTrue(ProviderProfileEditingPolicy.acceptsOptionalSecret(ollamaWithOptionalSecret))
        XCTAssertFalse(ProviderProfileEditingPolicy.requiresSecret(ollamaWithOptionalSecret))
        XCTAssertTrue(
            ProviderProfileEditingPolicy.canReuseExistingSecret(
                for: ollamaWithOptionalSecret,
                existingProfile: ollamaWithOptionalSecret
            )
        )
        XCTAssertFalse(
            ProviderProfileEditingPolicy.canReuseExistingSecret(
                for: ollamaWithOptionalSecret,
                existingProfile: existingWithSecret
            )
        )
    }

    func testOllamaNativeAcceptsOptionalSecretOnSaveAndConnectionTest() throws {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .ollamaNative))
        draft.id = "ollama-auth"
        draft.baseURL = "https://ollama.knowtype.test"
        draft.model = "llama3.2"
        draft.apiKey = "sk-ollama-proxy"
        draft.isDefault = true

        let plan = try ProviderProfileEditingPolicy.makeSavePlan(
            draft: draft,
            profiles: [],
            file: ProviderProfilesFile(),
            secretResolver: { _ in nil }
        )
        XCTAssertEqual(plan.profile.secretName, "knowtype.provider.ollama-auth.apiKey")
        XCTAssertEqual(
            plan.secretMutation,
            .set(
                value: "sk-ollama-proxy",
                secretName: "knowtype.provider.ollama-auth.apiKey",
                supersededSecretName: nil
            )
        )

        let transientConfig = try ProviderProfileEditingPolicy.makeConnectionConfiguration(
            draft: draft,
            profiles: [],
            secretResolver: { _ in nil }
        )
        XCTAssertEqual(transientConfig.apiKey, "sk-ollama-proxy")

        var savedDraft = ProviderProfileDraft(profile: plan.profile)
        savedDraft.apiKey = ""
        let savedConfig = try ProviderProfileEditingPolicy.makeConnectionConfiguration(
            draft: savedDraft,
            profiles: [plan.profile],
            secretResolver: { name in
                name == "knowtype.provider.ollama-auth.apiKey" ? "sk-ollama-proxy" : nil
            }
        )
        XCTAssertEqual(savedConfig.apiKey, "sk-ollama-proxy")
    }

    func testValidationRejectsOutOfRangeOrNonFiniteTimeoutsAndPlaceholderCustomHTTP() {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .customHTTP))
        draft.baseURL = "https://proxy.example.com/complete"
        draft.timeoutSeconds = .nan
        let nanErrors = ProviderProfileEditingPolicy.validate(draft)
        XCTAssertTrue(nanErrors.contains("超时时间必须在 1 到 120 秒之间。"))
        XCTAssertTrue(nanErrors.contains(SettingsLocalization.string("settings.provider.validation.customHTTPPlaceholder")))

        draft.baseURL = "https://proxy.knowtype.test/complete"
        draft.timeoutSeconds = .infinity
        XCTAssertTrue(ProviderProfileEditingPolicy.validate(draft).contains("超时时间必须在 1 到 120 秒之间。"))

        draft.timeoutSeconds = 121
        XCTAssertTrue(ProviderProfileEditingPolicy.validate(draft).contains("超时时间必须在 1 到 120 秒之间。"))

        draft.timeoutSeconds = 120
        XCTAssertTrue(ProviderProfileEditingPolicy.validate(draft).isEmpty)
    }

    func testHeaderRowValidationRejectsBlankKeyDuplicatesAndNewlines() {
        XCTAssertTrue(
            ProviderProfileEditingPolicy.validateHeaderRows([
                ProviderHeaderRow(key: "   ", value: "   "),
                ProviderHeaderRow(key: "X-Org", value: "knowtype")
            ]).isEmpty
        )

        let errors = ProviderProfileEditingPolicy.validateHeaderRows([
            ProviderHeaderRow(key: "  ", value: "orphan"),
            ProviderHeaderRow(key: "X-Org", value: "a"),
            ProviderHeaderRow(key: "x-org", value: "b"),
            ProviderHeaderRow(key: "X-Bad\r\nKey", value: "ok")
        ])
        XCTAssertTrue(errors.contains(SettingsLocalization.string("settings.provider.validation.headerKeyRequired")))
        XCTAssertTrue(errors.contains { $0.contains("x-org") })
        XCTAssertTrue(errors.contains(SettingsLocalization.string("settings.provider.validation.headerNewline")))
    }
}
