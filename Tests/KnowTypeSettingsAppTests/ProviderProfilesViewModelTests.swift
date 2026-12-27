import Foundation
import KnowTypeCore
import XCTest
@testable import KnowTypeProviders
@testable import KnowTypeSettingsUI

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

@MainActor
final class ProviderProfilesViewModelTests: XCTestCase {
    func testLoadsProviderDefaultsWhenStoreIsEmpty() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        XCTAssertEqual(viewModel.profiles.map(\.kind), ProviderKind.allCases)
        XCTAssertEqual(viewModel.profiles.filter(\.isDefault).map(\.kind), [.openAIChat])
        XCTAssertEqual(viewModel.profiles.first(where: { $0.kind == .openAIChat })?.displayName, "Local OpenAI Compatible")
        XCTAssertEqual(viewModel.profiles.first(where: { $0.kind == .openAIChat })?.baseURL.absoluteString, "http://127.0.0.1:8317/v1")
        XCTAssertEqual(viewModel.profiles.first(where: { $0.kind == .openAIChat })?.model, "")
        XCTAssertNil(viewModel.profiles.first(where: { $0.kind == .openAIChat })?.secretName)
        XCTAssertEqual(viewModel.profiles.first(where: { $0.kind == .ollamaNative })?.baseURL.absoluteString, "http://localhost:11434")
        XCTAssertEqual(viewModel.profiles.first(where: { $0.kind == .customHTTP })?.customResponsePath, "candidates")
    }

    func testLoadMigratesRetiredOfficialModelInMemoryWithoutWriting() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile(
            revision: 5,
            profiles: [
                ProviderProfile(
                    displayName: "Gemini",
                    kind: .geminiNative,
                    baseURL: URL(string: "https://generativelanguage.googleapis.com")!,
                    model: "gemini-1.5-flash",
                    secretName: "knowtype.provider.gemini.apiKey",
                    isDefault: true
                )
            ]
        ))
        let secrets = RecordingSecretStore(values: ["knowtype.provider.gemini.apiKey": "sk-gemini"])

        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        XCTAssertEqual(viewModel.profiles.first?.model, "gemini-3.5-flash")
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertFalse(viewModel.isPersistenceBlocked)

        viewModel.draft.displayName = "Gemini Updated"
        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertEqual(store.savedFiles.count, 1)
        XCTAssertEqual(store.savedFiles.last?.revision, 6)
    }

    func testSeededProviderDefaultsClearSecretNamesUntilPersisted() {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: InMemorySecretStore()
        )

        for profile in viewModel.profiles {
            XCTAssertNil(profile.secretName, "Expected unpersisted seeded profile \(profile.kind) to have nil secretName")
        }
        XCTAssertFalse(viewModel.hasSavedSecretForDraft)
    }

    func testValidationRejectsMissingRequiredFields() {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: InMemorySecretStore()
        )

        viewModel.draft.displayName = " "
        viewModel.draft.baseURL = "not a url"
        viewModel.draft.kind = .anthropicMessages
        viewModel.draft.model = " "
        viewModel.draft.timeoutSeconds = 0

        let errors = viewModel.validate(viewModel.draft)

        XCTAssertTrue(errors.contains("显示名称不能为空。"))
        XCTAssertTrue(errors.contains("Base URL 必须是有效的 HTTP 或 HTTPS URL，且不能包含用户名、密码或 fragment。"))
        XCTAssertTrue(errors.contains("模型不能为空。"))
        XCTAssertTrue(errors.contains("超时时间必须大于 0。"))
    }

    func testValidationRejectsBaseURLWithoutHost() {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: InMemorySecretStore()
        )

        viewModel.draft.baseURL = "https:"

        let errors = viewModel.validate(viewModel.draft)

        XCTAssertTrue(errors.contains("Base URL 必须是有效的 HTTP 或 HTTPS URL，且不能包含用户名、密码或 fragment。"))
    }

    func testSaveCreatesProfileAndWritesAPIKeyToStableSecretAccountOnly() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = InMemorySecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIResponses)
        viewModel.draft.displayName = "Work OpenAI"
        viewModel.draft.baseURL = "https://api.openai.com"
        viewModel.draft.model = "gpt-4.1"
        viewModel.draft.apiKey = "sk-secret"
        viewModel.draft.isDefault = true

        XCTAssertTrue(viewModel.saveDraft())

        let savedProfile = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(savedProfile.displayName, "Work OpenAI")
        XCTAssertEqual(savedProfile.kind, .openAIResponses)
        XCTAssertEqual(savedProfile.secretName, "knowtype.provider.\(savedProfile.id).apiKey")
        XCTAssertEqual(try secrets.secret(named: savedProfile.secretName ?? ""), "sk-secret")
        XCTAssertTrue(viewModel.hasSavedSecretForDraft)

        let savedJSON = String(data: try JSONEncoder().encode(store.savedFiles.last), encoding: .utf8)
        XCTAssertFalse(savedJSON?.contains("sk-secret") ?? true)
    }

    func testSaveStoresTrimmedAPIKey() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIResponses)
        viewModel.draft.displayName = "Work OpenAI"
        viewModel.draft.baseURL = "https://api.openai.com"
        viewModel.draft.model = "gpt-4.1"
        viewModel.draft.apiKey = " \n sk-trimmed \t "
        viewModel.draft.isDefault = true

        XCTAssertTrue(viewModel.saveDraft())

        XCTAssertEqual(secrets.setSecretCalls.count, 1)
        XCTAssertEqual(secrets.setSecretCalls.first?.value, "sk-trimmed")
        XCTAssertEqual(try secrets.secret(named: secrets.setSecretCalls.first?.name ?? ""), "sk-trimmed")
    }

    func testNewProfilesUseDistinctStablePerProfileSecretNames() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = InMemorySecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIChat)
        let firstID = viewModel.draft.id
        viewModel.draft.displayName = "Work OpenAI"
        viewModel.draft.apiKey = "sk-work"
        viewModel.draft.isDefault = true
        XCTAssertTrue(viewModel.saveDraft())

        viewModel.createProfile(kind: .openAIChat)
        let secondID = viewModel.draft.id
        viewModel.draft.displayName = "Personal OpenAI"
        viewModel.draft.apiKey = "sk-personal"
        viewModel.draft.isDefault = true
        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles)
        let first = try XCTUnwrap(saved.first(where: { $0.id == firstID }))
        let second = try XCTUnwrap(saved.first(where: { $0.id == secondID }))

        XCTAssertNotEqual(first.secretName, second.secretName)
        XCTAssertEqual(first.secretName, "knowtype.provider.\(firstID).apiKey")
        XCTAssertEqual(second.secretName, "knowtype.provider.\(secondID).apiKey")
        XCTAssertEqual(try secrets.secret(named: first.secretName ?? ""), "sk-work")
        XCTAssertEqual(try secrets.secret(named: second.secretName ?? ""), "sk-personal")
    }

    func testLegacyUUIDSecretIsPreservedOnBlankSaveAndMigratedToStableAccountOnKeyUpdate() async throws {
        let legacyUUIDSecret = "knowtype.provider.work.credential.00000000-0000-0000-0000-000000000001"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com/v1")!,
                model: "gpt-4.1-mini",
                secretName: legacyUUIDSecret,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [legacyUUIDSecret: "sk-legacy"])
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        // 1. Reading / testing uses legacy UUID secret seamlessly.
        let connected = await viewModel.testDraftConnection()
        XCTAssertTrue(connected)
        let testedConfigurations = await capture.configurations
        XCTAssertEqual(testedConfigurations.first?.apiKey, "sk-legacy")

        // 2. Same-key save (blank API key) preserves legacy UUID secret cleanly.
        viewModel.draft.displayName = "Work Renamed"
        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, legacyUUIDSecret)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)

        // 3. Entering a new API key writes to stable account and cleans up superseded legacy UUID key.
        viewModel.draft.apiKey = "sk-rotated"
        XCTAssertTrue(viewModel.saveDraft())
        let stableName = "knowtype.provider.work.apiKey"
        XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, stableName)
        XCTAssertEqual(try secrets.secret(named: stableName), "sk-rotated")
        XCTAssertNil(try secrets.secret(named: legacyUUIDSecret))
        XCTAssertEqual(secrets.deleteSecretCalls, [legacyUUIDSecret])

        // 4. Subsequent key updates overwrite the stable account in place without deleting it.
        viewModel.draft.apiKey = "sk-second-update"
        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, stableName)
        XCTAssertEqual(try secrets.secret(named: stableName), "sk-second-update")
        XCTAssertEqual(secrets.deleteSecretCalls, [legacyUUIDSecret])
    }

    func testSaveUpdatesExistingProfileAndKeepsSingleDefault() throws {
        var anthropic = ProviderProfileTemplates.defaultProfile(kind: .anthropicMessages)
        anthropic.secretName = "knowtype.anthropic_messages.apiKey"
        let existing = [
            ProviderProfileTemplates.defaultProfile(kind: .openAIChat, isDefault: true),
            anthropic
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(values: ["knowtype.anthropic_messages.apiKey": "sk-existing"])
        )

        let anthropicID = try XCTUnwrap(existing.first(where: { $0.kind == .anthropicMessages })?.id)
        viewModel.selectProfile(id: anthropicID)
        viewModel.draft.displayName = "Claude Fast"
        viewModel.draft.isDefault = true

        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles)
        XCTAssertEqual(saved.first(where: { $0.id == anthropicID })?.displayName, "Claude Fast")
        XCTAssertEqual(saved.filter(\.isDefault).map(\.id), [anthropicID])
    }

    func testChangingKindAppliesProviderTemplateDefaultsForIncompatibleKinds() throws {
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://openrouter.ai/api/v1")!,
                model: "openai/custom",
                headers: ["anthropic-version": "stale"],
                secretName: "knowtype.provider.work.apiKey",
                customBodyTemplate: #"{"stale":true}"#,
                customResponsePath: "stale",
                isDefault: true
            )
        ]
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile(profiles: existing)),
            secretStore: InMemorySecretStore()
        )

        viewModel.changeDraftKind(.geminiNative)

        XCTAssertEqual(viewModel.draft.kind, .geminiNative)
        XCTAssertEqual(viewModel.draft.baseURL, "https://generativelanguage.googleapis.com")
        XCTAssertEqual(viewModel.draft.model, "gemini-3.5-flash")
        XCTAssertTrue(viewModel.draft.headers.isEmpty)
        XCTAssertNil(viewModel.draft.secretName)
        XCTAssertEqual(viewModel.draft.customBodyTemplate, "")
        XCTAssertEqual(viewModel.draft.customResponsePath, "")
    }

    func testSwitchingBetweenOpenAIChatAndOpenAIResponsesRetainsURLModelHeadersAndSecret() async throws {
        let secretName = "knowtype.provider.work.apiKey"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work OpenAI",
                kind: .openAIChat,
                baseURL: URL(string: "https://proxy.example.com:8443/v1")!,
                model: "gpt-4.1-mini",
                timeoutSeconds: 30,
                headers: ["X-Org": "knowtype"],
                secretName: secretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "sk-openai"])
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_responses", candidateCount: 1)
            }
        )

        viewModel.changeDraftKind(.openAIResponses)
        viewModel.draft.baseURL = "https://gateway.example.org:9443/openai/v2"

        XCTAssertEqual(viewModel.draft.kind, .openAIResponses)
        XCTAssertEqual(viewModel.draft.model, "gpt-4.1-mini")
        XCTAssertEqual(viewModel.draft.timeoutSeconds, 30)
        XCTAssertEqual(viewModel.draft.headers, ["X-Org": "knowtype"])
        XCTAssertEqual(viewModel.draft.secretName, secretName)

        let connected = await viewModel.testDraftConnection()
        XCTAssertTrue(connected)
        let configurations = await capture.configurations
        XCTAssertEqual(configurations.first?.apiKey, "sk-openai")
        XCTAssertEqual(configurations.first?.kind, .openAIResponses)

        XCTAssertTrue(viewModel.saveDraft())
        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.kind, .openAIResponses)
        XCTAssertEqual(saved.baseURL.absoluteString, "https://gateway.example.org:9443/openai/v2")
        XCTAssertEqual(saved.secretName, secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(try secrets.secret(named: secretName), "sk-openai")
    }

    func testCreateProfileLeavesSecretNameNilForAllProviderKinds() {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )

        for kind in ProviderKind.allCases {
            viewModel.createProfile(kind: kind)
            XCTAssertNil(viewModel.draft.secretName, "New unsaved \(kind.rawValue) draft must not invent a secretName")
        }
    }

    func testTogglingKindBackToExistingLocalOpenAIChatPreservesTransportFieldsAndKeychainSecret() throws {
        let secretName = "knowtype.provider.local-chat.apiKey"
        let existing = [
            ProviderProfile(
                id: "local-chat",
                displayName: "Local Proxy",
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: "local-spark",
                timeoutSeconds: 42,
                headers: ["X-Proxy-Mode": "fast"],
                secretName: secretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "sk-local-proxy"])
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: secrets)

        viewModel.changeDraftKind(.ollamaNative)
        XCTAssertNil(viewModel.draft.secretName)
        XCTAssertEqual(viewModel.draft.apiKey, "")

        viewModel.changeDraftKind(.openAIChat)
        XCTAssertEqual(viewModel.draft.baseURL, "http://127.0.0.1:8317/v1")
        XCTAssertEqual(viewModel.draft.model, "local-spark")
        XCTAssertEqual(viewModel.draft.timeoutSeconds, 42)
        XCTAssertEqual(viewModel.draft.headers, ["X-Proxy-Mode": "fast"])
        XCTAssertEqual(viewModel.draft.secretName, secretName)

        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, secretName)
        XCTAssertEqual(try secrets.secret(named: secretName), "sk-local-proxy")
    }

    func testTogglingKindBackToExistingCustomHTTPPreservesTemplateAndKeychainSecret() throws {
        let secretName = "knowtype.provider.proxy.apiKey"
        let existing = [
            ProviderProfile(
                id: "proxy",
                displayName: "Custom Proxy",
                kind: .customHTTP,
                baseURL: URL(string: "https://proxy.knowtype.test/complete")!,
                model: "custom-1",
                timeoutSeconds: 33,
                headers: ["X-Tenant": "knowtype"],
                secretName: secretName,
                customBodyTemplate: #"{"req":{{request_json}}}"#,
                customResponsePath: "data.candidates",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "sk-custom-proxy"])
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: secrets)

        viewModel.changeDraftKind(.geminiNative)
        XCTAssertNil(viewModel.draft.secretName)

        viewModel.changeDraftKind(.customHTTP)
        XCTAssertEqual(viewModel.draft.baseURL, "https://proxy.knowtype.test/complete")
        XCTAssertEqual(viewModel.draft.model, "custom-1")
        XCTAssertEqual(viewModel.draft.timeoutSeconds, 33)
        XCTAssertEqual(viewModel.draft.headers, ["X-Tenant": "knowtype"])
        XCTAssertEqual(viewModel.draft.secretName, secretName)
        XCTAssertEqual(viewModel.draft.customBodyTemplate, #"{"req":{{request_json}}}"#)
        XCTAssertEqual(viewModel.draft.customResponsePath, "data.candidates")

        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, secretName)
        XCTAssertEqual(try secrets.secret(named: secretName), "sk-custom-proxy")
    }

    func testTogglingKindBackToExistingRemoteOpenAIChatPreservesSecretAndSavesWithoutReentry() throws {
        let secretName = "knowtype.provider.remote.apiKey"
        let existing = [
            ProviderProfile(
                id: "remote",
                displayName: "Remote Chat",
                kind: .openAIChat,
                baseURL: URL(string: "https://openrouter.ai/api/v1")!,
                model: "openai/gpt-4.1-mini",
                timeoutSeconds: 25,
                headers: ["HTTP-Referer": "https://knowtype.local"],
                secretName: secretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "sk-remote"])
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: secrets)

        viewModel.changeDraftKind(.anthropicMessages)
        XCTAssertNil(viewModel.draft.secretName)

        viewModel.changeDraftKind(.openAIChat)
        XCTAssertEqual(viewModel.draft.baseURL, "https://openrouter.ai/api/v1")
        XCTAssertEqual(viewModel.draft.model, "openai/gpt-4.1-mini")
        XCTAssertEqual(viewModel.draft.timeoutSeconds, 25)
        XCTAssertEqual(viewModel.draft.headers, ["HTTP-Referer": "https://knowtype.local"])
        XCTAssertEqual(viewModel.draft.secretName, secretName)

        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, secretName)
    }

    func testTogglingKindBackClearsTransientAPIKeyEnteredForAnotherKind() async throws {
        let cases: [(ProviderProfile, String, String)] = [
            (
                ProviderProfile(
                    id: "local-chat",
                    displayName: "Local Proxy",
                    kind: .openAIChat,
                    baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                    model: "local-spark",
                    secretName: "knowtype.provider.local-chat.apiKey",
                    isDefault: true
                ),
                "sk-local-original",
                "openai_chat"
            ),
            (
                ProviderProfile(
                    id: "custom-proxy",
                    displayName: "Custom Proxy",
                    kind: .customHTTP,
                    baseURL: URL(string: "https://proxy.knowtype.test/complete")!,
                    model: "custom-1",
                    secretName: "knowtype.provider.custom-proxy.apiKey",
                    customBodyTemplate: #"{"req":{{request_json}}}"#,
                    customResponsePath: "data.candidates",
                    isDefault: true
                ),
                "sk-custom-original",
                "custom_http"
            )
        ]

        for (existingProfile, originalKey, providerName) in cases {
            let secretName = try XCTUnwrap(existingProfile.secretName)
            let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [existingProfile]))
            let secrets = RecordingSecretStore(values: [secretName: originalKey])
            let capture = ConfigurationRecorder()
            let viewModel = ProviderProfilesViewModel(
                profileStore: store,
                secretStore: secrets,
                connectionTester: { configuration in
                    await capture.append(configuration)
                    return ProviderConnectionDiagnosticResult(providerName: providerName, candidateCount: 1)
                }
            )

            viewModel.changeDraftKind(.geminiNative)
            viewModel.draft.apiKey = "gemini-secret"

            viewModel.changeDraftKind(existingProfile.kind)
            XCTAssertEqual(viewModel.draft.apiKey, "")
            XCTAssertEqual(viewModel.draft.secretName, secretName)

            let connected = await viewModel.testDraftConnection()
            XCTAssertTrue(connected)
            let testedConfigurations = await capture.configurations
            XCTAssertEqual(testedConfigurations.count, 1)
            XCTAssertEqual(testedConfigurations.first?.apiKey, originalKey)

            XCTAssertTrue(viewModel.saveDraft())
            XCTAssertTrue(secrets.setSecretCalls.isEmpty)
            XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
            XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, secretName)
            XCTAssertEqual(try secrets.secret(named: secretName), originalKey)
        }
    }

    func testChangingCloudKindWithBlankAPIKeyRequiresNewSecret() throws {
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.work.apiKey",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: ["knowtype.provider.work.apiKey": "sk-existing"])
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.changeDraftKind(.anthropicMessages)

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "此 provider 需要 API Key。")
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
    }

    func testChangingKindToProviderWithoutSecretDoesNotSilentlyDeleteKeychain() throws {
        let secretName = "knowtype.provider.work.apiKey"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: secretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "sk-kept"])
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )
        viewModel.draft.apiKey = "sk-typed"

        viewModel.changeDraftKind(.ollamaNative)

        XCTAssertEqual(viewModel.draft.kind, .ollamaNative)
        XCTAssertNil(viewModel.draft.secretName)
        XCTAssertEqual(viewModel.draft.apiKey, "")

        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertNil(store.savedFiles.last?.profiles.first?.secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(try secrets.secret(named: secretName), "sk-kept")
    }

    func testSavingOllamaNativeAcceptsOptionalSecretWithoutReusingIncompatibleKindSecret() throws {
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.work.apiKey",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.changeDraftKind(.ollamaNative)
        XCTAssertNil(viewModel.draft.secretName)
        XCTAssertEqual(viewModel.draft.apiKey, "")

        viewModel.draft.apiKey = "sk-ollama-optional"
        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.kind, .ollamaNative)
        XCTAssertEqual(saved.secretName, "knowtype.provider.work.apiKey")
        XCTAssertEqual(try secrets.secret(named: "knowtype.provider.work.apiKey"), "sk-ollama-optional")
    }

    func testClearAPIKeyDeletesUnreferencedSecretAndClearsPersistedReference() throws {
        let secretName = "knowtype.provider.work.apiKey"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: "gpt-4.1-mini",
                secretName: secretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "sk-to-clear"])
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: secrets)

        XCTAssertTrue(viewModel.hasSavedSecretForDraft)

        XCTAssertTrue(viewModel.clearAPIKey())

        XCTAssertFalse(viewModel.hasSavedSecretForDraft)
        XCTAssertNil(viewModel.draft.secretName)
        XCTAssertEqual(viewModel.draft.apiKey, "")
        XCTAssertNil(store.savedFiles.last?.profiles.first?.secretName)
        XCTAssertEqual(secrets.deleteSecretCalls, [secretName])
        XCTAssertNil(try secrets.secret(named: secretName))
    }

    func testClearAPIKeyDoesNotDeleteSharedLegacySecret() throws {
        let sharedSecret = "knowtype.openai_chat.apiKey"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: sharedSecret,
                isDefault: true
            ),
            ProviderProfile(
                id: "personal",
                displayName: "Personal",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: sharedSecret
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [sharedSecret: "sk-shared"])
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: secrets)

        XCTAssertTrue(viewModel.clearAPIKey())

        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(try secrets.secret(named: sharedSecret), "sk-shared")
        let saved = try XCTUnwrap(store.savedFiles.last?.profiles)
        XCTAssertNil(saved.first(where: { $0.id == "work" })?.secretName)
        XCTAssertEqual(saved.first(where: { $0.id == "personal" })?.secretName, sharedSecret)
    }

    func testDeleteProfileRemovesProfileDeletesUnreferencedSecretAndPromotesNextDefault() throws {
        let firstSecret = "knowtype.provider.first.apiKey"
        let secondSecret = "knowtype.provider.second.apiKey"
        let first = ProviderProfile(
            id: "first",
            displayName: "First",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: firstSecret,
            isDefault: true
        )
        let second = ProviderProfile(
            id: "second",
            displayName: "Second",
            kind: .openAIResponses,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1",
            secretName: secondSecret,
            isDefault: false
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [first, second]))
        let secrets = RecordingSecretStore(values: [
            firstSecret: "sk-first",
            secondSecret: "sk-second"
        ])
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: secrets)

        XCTAssertEqual(viewModel.selectedProfileID, "first")
        XCTAssertTrue(viewModel.deleteSelectedProfile())

        XCTAssertEqual(viewModel.profiles.map(\.id), ["second"])
        XCTAssertEqual(viewModel.profiles.first?.isDefault, true)
        XCTAssertEqual(viewModel.selectedProfileID, "second")
        XCTAssertEqual(viewModel.draft.id, "second")
        XCTAssertTrue(viewModel.draft.isDefault)
        XCTAssertEqual(secrets.deleteSecretCalls, [firstSecret])
        XCTAssertNil(try secrets.secret(named: firstSecret))
        XCTAssertEqual(try secrets.secret(named: secondSecret), "sk-second")
    }

    func testDeleteProfilePreservesSharedSecretReferencedByAnotherProfile() throws {
        let sharedSecret = "knowtype.openai_chat.apiKey"
        let first = ProviderProfile(
            id: "first",
            displayName: "First",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: sharedSecret,
            isDefault: true
        )
        let second = ProviderProfile(
            id: "second",
            displayName: "Second",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: sharedSecret
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [first, second]))
        let secrets = RecordingSecretStore(values: [sharedSecret: "sk-shared"])
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: secrets)

        XCTAssertTrue(viewModel.deleteProfile(id: "first"))

        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(try secrets.secret(named: sharedSecret), "sk-shared")
        XCTAssertEqual(viewModel.profiles.map(\.id), ["second"])
    }

    func testDeleteLastProfileLeavesEmptyListCleanly() throws {
        let only = ProviderProfile(
            id: "only",
            displayName: "Only",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [only]))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )

        XCTAssertTrue(viewModel.deleteSelectedProfile())

        XCTAssertTrue(viewModel.profiles.isEmpty)
        XCTAssertNil(viewModel.selectedProfileID)
        XCTAssertFalse(viewModel.canDeleteSelectedProfile)
        XCTAssertEqual(store.savedFiles.last?.profiles, [])
    }

    func testDeleteSelectedUnsavedDraftDiscardsDraftWithoutWritingStore() throws {
        let existing = [
            ProviderProfile(
                id: "saved",
                displayName: "Saved",
                kind: .ollamaNative,
                baseURL: URL(string: "http://localhost:11434")!,
                model: "llama3.2",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: InMemorySecretStore())

        viewModel.createProfile(kind: .customHTTP)
        XCTAssertNotEqual(viewModel.selectedProfileID, "saved")

        XCTAssertTrue(viewModel.deleteSelectedProfile())
        XCTAssertEqual(viewModel.selectedProfileID, "saved")
        XCTAssertEqual(viewModel.draft.id, "saved")
        XCTAssertTrue(store.savedFiles.isEmpty)
    }

    func testCustomHTTPHeadersAddEditRemoveAndPersistAcrossSave() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .customHTTP)
        viewModel.draft.displayName = "Header Proxy"
        viewModel.draft.baseURL = "https://proxy.knowtype.test/complete"
        viewModel.draft.isDefault = true

        viewModel.setDraftHeader(key: " X-Tenant ", value: " knowtype ")
        viewModel.setDraftHeader(key: "X-Trace", value: "1")
        XCTAssertEqual(viewModel.draft.headers, ["X-Tenant": "knowtype", "X-Trace": "1"])

        viewModel.setDraftHeader(key: "X-Org", value: "acme", replacing: "X-Tenant")
        XCTAssertEqual(viewModel.draft.headers, ["X-Org": "acme", "X-Trace": "1"])

        viewModel.removeDraftHeader(key: "X-Trace")
        XCTAssertEqual(viewModel.draft.headers, ["X-Org": "acme"])

        XCTAssertTrue(viewModel.saveDraft())
        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.headers, ["X-Org": "acme"])
    }

    func testSetSecretFailureDoesNotWriteProfileFile() throws {
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.work.apiKey",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(setError: TestProfileStoreError(message: "set failed"))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.draft.displayName = "Updated Work"
        viewModel.draft.apiKey = "sk-new"

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "set failed")
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertEqual(viewModel.profiles, existing)
    }

    func testSetSecretFailureFromSeededDefaultsDoesNotWriteProfileFile() throws {
        let loaded = ProviderProfilesFile()
        let store = CapturingProfileStore(file: loaded)
        let secrets = RecordingSecretStore(setError: TestProfileStoreError(message: "set failed"))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.draft.apiKey = "sk-new"

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "set failed")
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertEqual(viewModel.profiles.map(\.kind), ProviderKind.allCases)
    }

    func testFailedLegacySecretDeleteKeepsCommittedStableCredential() throws {
        let oldSecretName = "knowtype.openai_chat.apiKey"
        let stableSecretName = "knowtype.provider.work.apiKey"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: oldSecretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(
            values: [oldSecretName: "sk-old"],
            deleteErrors: [oldSecretName: TestProfileStoreError(message: "delete failed")]
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.draft.apiKey = "sk-new"

        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertEqual(
            viewModel.lastErrorMessage,
            "Provider 配置已保存，但无法清理旧的未引用凭据：delete failed。"
        )
        XCTAssertEqual(store.savedFiles.count, 1)
        XCTAssertEqual(store.savedFiles.last?.profiles.first?.secretName, stableSecretName)
        XCTAssertEqual(secrets.setSecretCalls.map(\.name), [stableSecretName])
        XCTAssertEqual(secrets.deleteSecretCalls, [oldSecretName])
        XCTAssertEqual(try secrets.secret(named: stableSecretName), "sk-new")
        XCTAssertEqual(viewModel.profiles, store.savedFiles.last?.profiles)
    }

    func testBlankAPIKeyIsRejectedWhenNoExistingSecretIsAvailable() throws {
        let existing = [
            ProviderProfile(
                id: "local",
                displayName: "Local",
                kind: .ollamaNative,
                baseURL: URL(string: "http://localhost:11434")!,
                model: "llama3.2",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.changeDraftKind(.openAIResponses)

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "此 provider 需要 API Key。")
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(viewModel.profiles, existing)
    }

    func testBlankExistingSecretIsRejectedForCloudProvider() throws {
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.work.apiKey",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: ["knowtype.provider.work.apiKey": " \n\t "])
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.draft.displayName = "Updated Work"

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "此 provider 需要 API Key。")
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(viewModel.profiles, existing)
    }

    func testLocalOpenAICompatibleProfileCanSaveWithoutAPIKeyAndModel() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIChat)
        viewModel.draft.displayName = "Local OpenAI Compatible"
        viewModel.draft.baseURL = "http://127.0.0.1:8317/v1"
        viewModel.draft.model = " \n "
        viewModel.draft.apiKey = " "
        viewModel.draft.isDefault = true

        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.kind, .openAIChat)
        XCTAssertEqual(saved.baseURL.absoluteString, "http://127.0.0.1:8317/v1")
        XCTAssertEqual(saved.model, "")
        XCTAssertNil(saved.secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
    }

    func testLocalOpenAICompatibleBlankAPIKeyRetainsExistingSecretWithoutSilentDeletion() throws {
        let secretName = "knowtype.provider.work.apiKey"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: secretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "sk-existing"])
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.draft.baseURL = "http://localhost:8317/v1"
        viewModel.draft.model = " \n "
        viewModel.draft.apiKey = " \n "

        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.baseURL.absoluteString, "http://localhost:8317/v1")
        XCTAssertEqual(saved.model, "")
        XCTAssertEqual(saved.secretName, secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(try secrets.secret(named: secretName), "sk-existing")
    }

    func testLocalOpenAICompatibleBlankAPIKeyClearsMissingLocalSecretReferenceWithoutDeletingKeychain() throws {
        let secretName = "knowtype.provider.local.apiKey"
        let existing = [
            ProviderProfile(
                id: "local",
                displayName: "Local",
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: "gpt-5.2",
                secretName: secretName,
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [:])
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.draft.apiKey = " \n "

        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertNil(saved.secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
    }

    func testRemoteOpenAICompatibleProfileStillRequiresAPIKey() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIResponses)
        viewModel.draft.displayName = "Remote Responses"
        viewModel.draft.baseURL = "https://api.openai.com"
        viewModel.draft.model = "gpt-4.1-mini"
        viewModel.draft.apiKey = ""
        viewModel.draft.isDefault = true

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "此 provider 需要 API Key。")
        XCTAssertTrue(viewModel.validationErrors.isEmpty)
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
    }

    func testRemoteOpenAICompatibleProfileRequiresModelEvenWithAPIKey() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIResponses)
        viewModel.draft.displayName = "Remote Responses"
        viewModel.draft.baseURL = "https://api.openai.com"
        viewModel.draft.model = " \n "
        viewModel.draft.apiKey = "sk-remote"
        viewModel.draft.isDefault = true

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertTrue(viewModel.validationErrors.contains("模型不能为空。"))
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
    }

    func testRemoteOpenAICompatibleProfileRejectsPlaceholderModel() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIChat)
        viewModel.draft.displayName = "Remote Chat"
        viewModel.draft.baseURL = "https://api.openai.com"
        viewModel.draft.model = "<model-id>"
        viewModel.draft.apiKey = "sk-remote"
        viewModel.draft.isDefault = true

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertTrue(viewModel.validationErrors.contains("模型不能为空。"))
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
    }

    func testLocalOpenAICompatibleProfileAllowsPlaceholderModelForDiscovery() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .openAIChat)
        viewModel.draft.displayName = "Local Chat"
        viewModel.draft.baseURL = "http://127.0.0.1:8317/v1"
        viewModel.draft.model = "<model-id>"
        viewModel.draft.apiKey = ""
        viewModel.draft.isDefault = true

        XCTAssertTrue(viewModel.saveDraft())
        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.model, "<model-id>")
        XCTAssertNil(saved.secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
    }

    func testSaveDraftDoesNotPublishProfilesWhenStoreSaveFails() throws {
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.work.apiKey",
                isDefault: true
            ),
            ProviderProfile(
                id: "local",
                displayName: "Local",
                kind: .ollamaNative,
                baseURL: URL(string: "http://localhost:11434")!,
                model: "llama3.2",
                isDefault: false
            )
        ]
        let store = SavingThrowingProfileStore(
            file: ProviderProfilesFile(profiles: existing),
            error: TestProfileStoreError(message: "save failed")
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(values: ["knowtype.provider.work.apiKey": "sk-existing"])
        )

        viewModel.draft.displayName = "Unsaved Work"

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "save failed")
        XCTAssertEqual(viewModel.profiles, existing)
        XCTAssertEqual(viewModel.draft.displayName, "Unsaved Work")
        XCTAssertEqual(store.saveAttempts.last?.profiles.first?.displayName, "Unsaved Work")
    }

    func testLoadFailureBlocksPersistenceAndReloadAndResetRecoverCleanly() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-recovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileURL = directory.appendingPathComponent(FileProviderProfileStore.canonicalFilename)
        let corruptPayload = Data("{corrupt".utf8)
        try corruptPayload.write(to: fileURL, options: [.atomic])
        let store = FileProviderProfileStore(
            fileURL: fileURL,
            legacyFileURL: directory.appendingPathComponent(FileProviderProfileStore.legacyFilename),
            legacySnapshotURL: directory.appendingPathComponent(FileProviderProfileStore.legacySnapshotFilename),
            revisionSignal: NoopRevisionSignal()
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        // Initially blocked.
        XCTAssertTrue(viewModel.isPersistenceBlocked)
        XCTAssertNotNil(viewModel.lastErrorMessage)
        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertFalse(viewModel.clearAPIKey())
        XCTAssertFalse(viewModel.deleteProfile(id: "missing"))
        XCTAssertFalse(viewModel.reloadProfiles())
        XCTAssertTrue(viewModel.isPersistenceBlocked)

        // Recovery path 1: resetToDefaultProfiles() backs up corrupt file and clears persistence block.
        XCTAssertTrue(viewModel.resetToDefaultProfiles())
        XCTAssertFalse(viewModel.isPersistenceBlocked)
        XCTAssertNil(viewModel.lastErrorMessage)
        XCTAssertEqual(viewModel.profiles.map(\.kind), ProviderKind.allCases)

        let backupFiles = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ).filter {
            $0.lastPathComponent.hasPrefix("providers.v2.json.corrupt.") && $0.lastPathComponent.hasSuffix(".bak")
        }
        XCTAssertEqual(backupFiles.count, 1)
        let backupURL = try XCTUnwrap(backupFiles.first)
        XCTAssertEqual(try Data(contentsOf: backupURL), corruptPayload)

        // Recovery path 2: reloadProfiles() recovers once a corrupt file is repaired externally.
        try corruptPayload.write(to: fileURL, options: [.atomic])
        XCTAssertFalse(viewModel.reloadProfiles())
        XCTAssertTrue(viewModel.isPersistenceBlocked)

        let repairedProfile = ProviderProfile(
            id: "repaired",
            displayName: "Repaired",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        try JSONEncoder().encode(ProviderProfilesFile(revision: 9, profiles: [repairedProfile]))
            .write(to: fileURL, options: [.atomic])

        XCTAssertTrue(viewModel.reloadProfiles())
        XCTAssertFalse(viewModel.isPersistenceBlocked)
        XCTAssertNil(viewModel.lastErrorMessage)
        XCTAssertEqual(viewModel.profiles, [repairedProfile])
        XCTAssertEqual(viewModel.selectedProfileID, "repaired")
    }

    func testSaveDraftRestoresPreviousStableSecretWhenCommitFails() throws {
        let secretName = "knowtype.provider.work.apiKey"
        let existing = [
            ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: secretName,
                isDefault: true
            )
        ]

        // 1. Metadata write I/O failure restores original stable secret.
        let ioFailingStore = SavingThrowingProfileStore(
            file: ProviderProfilesFile(revision: 2, profiles: existing),
            error: TestProfileStoreError(message: "disk full")
        )
        let ioSecrets = RecordingSecretStore(values: [secretName: "sk-original"])
        let ioViewModel = ProviderProfilesViewModel(
            profileStore: ioFailingStore,
            secretStore: ioSecrets
        )

        ioViewModel.draft.baseURL = "https://gateway.example.com/v1"
        ioViewModel.draft.apiKey = "sk-replacement"

        XCTAssertFalse(ioViewModel.saveDraft())
        XCTAssertEqual(ioViewModel.lastErrorMessage, "disk full")
        XCTAssertEqual(try ioSecrets.secret(named: secretName), "sk-original")
        XCTAssertEqual(ioViewModel.profiles, existing)

        // 2. Revision conflict during transactProfiles restores original stable secret.
        let remoteProfile = ProviderProfile(
            id: "work",
            displayName: "Work Updated Remotely",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: secretName,
            isDefault: true
        )
        let conflictStore = TransactConflictProfileStore(
            initialFile: ProviderProfilesFile(revision: 2, profiles: existing),
            conflictingFile: ProviderProfilesFile(revision: 3, profiles: [remoteProfile])
        )
        let conflictSecrets = RecordingSecretStore(values: [secretName: "sk-original"])
        let conflictViewModel = ProviderProfilesViewModel(
            profileStore: conflictStore,
            secretStore: conflictSecrets
        )

        conflictViewModel.draft.baseURL = "https://gateway.example.com/v1"
        conflictViewModel.draft.apiKey = "sk-replacement"

        XCTAssertFalse(conflictViewModel.saveDraft())
        XCTAssertEqual(
            conflictViewModel.lastErrorMessage,
            ProviderProfilesViewModelError.staleBaseline.localizedDescription
        )
        XCTAssertEqual(try conflictSecrets.secret(named: secretName), "sk-original")
        XCTAssertEqual(conflictViewModel.profiles, [remoteProfile])

        // 3. New profile commit failure deletes newly written secret so no orphan remains.
        let newStore = SavingThrowingProfileStore(
            file: ProviderProfilesFile(),
            error: TestProfileStoreError(message: "disk full")
        )
        let newSecrets = RecordingSecretStore()
        let newViewModel = ProviderProfilesViewModel(
            profileStore: newStore,
            secretStore: newSecrets,
            loadDefaultsWhenEmpty: false
        )

        newViewModel.createProfile(kind: .openAIResponses)
        let newProfileID = newViewModel.draft.id
        newViewModel.draft.displayName = "New OpenAI"
        newViewModel.draft.baseURL = "https://api.openai.com"
        newViewModel.draft.model = "gpt-4.1-mini"
        newViewModel.draft.apiKey = "sk-new-orphan"
        newViewModel.draft.isDefault = true

        XCTAssertFalse(newViewModel.saveDraft())
        XCTAssertNil(try newSecrets.secret(named: "knowtype.provider.\(newProfileID).apiKey"))
        XCTAssertEqual(newSecrets.deleteSecretCalls, ["knowtype.provider.\(newProfileID).apiKey"])
    }

    func testStaleSaveDoesNotOverwriteKeychainUnderFileStoreLock() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-stale-keychain-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent(FileProviderProfileStore.canonicalFilename)
        let storeA = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let storeB = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let secretName = "knowtype.provider.work.apiKey"
        let existing = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini",
            secretName: secretName,
            isDefault: true
        )
        _ = try storeA.transactProfiles(expectedRevision: 0) { current in
            var updated = current
            updated.profiles = [existing]
            return updated
        }

        let secrets = RecordingSecretStore(values: [secretName: "sk-initial"])
        let viewModelA = ProviderProfilesViewModel(profileStore: storeA, secretStore: secrets)
        let viewModelB = ProviderProfilesViewModel(profileStore: storeB, secretStore: secrets)

        viewModelA.draft.apiKey = "sk-from-a"
        XCTAssertTrue(viewModelA.saveDraft())
        XCTAssertEqual(secrets.setSecretCalls.count, 1)

        viewModelB.draft.apiKey = "sk-from-b"
        XCTAssertFalse(viewModelB.saveDraft())
        XCTAssertEqual(
            viewModelB.lastErrorMessage,
            ProviderProfilesViewModelError.staleBaseline.localizedDescription
        )
        // Stale revision is rejected under flock(LOCK_EX) before touching Keychain.
        XCTAssertEqual(secrets.setSecretCalls.count, 1)
        XCTAssertEqual(try secrets.secret(named: secretName), "sk-from-a")
    }

    func testClearAPIKeyAndDeleteProfileDoNotDeleteConcurrentReplacementSecret() throws {
        let secretName = "knowtype.provider.work.apiKey"
        let profile = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "gpt-4.1-mini",
            secretName: secretName,
            isDefault: true
        )

        // 1. Concurrent replacement key written after clearAPIKey() commits but before cleanup runs.
        let clearSecrets = RecordingSecretStore(values: [secretName: "sk-old"])
        let clearStore = ConcurrentReplacementProfileStore(
            initialFile: ProviderProfilesFile(revision: 1, profiles: [profile]),
            onAfterCommit: { store in
                try clearSecrets.setSecret("sk-from-window-b", named: secretName)
                store.forceFile(ProviderProfilesFile(revision: 3, profiles: [profile]))
            }
        )
        let clearViewModel = ProviderProfilesViewModel(profileStore: clearStore, secretStore: clearSecrets)

        XCTAssertTrue(clearViewModel.clearAPIKey())
        XCTAssertNil(clearViewModel.lastErrorMessage)
        XCTAssertEqual(try clearSecrets.secret(named: secretName), "sk-from-window-b")
        XCTAssertTrue(clearSecrets.deleteSecretCalls.isEmpty)

        // 2. Concurrent replacement profile referencing the same secret saved before deleteProfile() cleanup runs.
        let deleteSecrets = RecordingSecretStore(values: [secretName: "sk-old"])
        let deleteStore = ConcurrentReplacementProfileStore(
            initialFile: ProviderProfilesFile(revision: 1, profiles: [profile]),
            onAfterCommit: { store in
                try deleteSecrets.setSecret("sk-recreated-by-window-b", named: secretName)
                store.forceFile(ProviderProfilesFile(revision: 3, profiles: [profile]))
            }
        )
        let deleteViewModel = ProviderProfilesViewModel(profileStore: deleteStore, secretStore: deleteSecrets)

        XCTAssertTrue(deleteViewModel.deleteProfile(id: "work"))
        XCTAssertNil(deleteViewModel.lastErrorMessage)
        XCTAssertEqual(try deleteSecrets.secret(named: secretName), "sk-recreated-by-window-b")
        XCTAssertTrue(deleteSecrets.deleteSecretCalls.isEmpty)
    }

    func testSavedProfileConnectionResolvesLatestPersistedProfileAndSecretUnderSharedLock() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-saved-conn-lock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent(FileProviderProfileStore.canonicalFilename)
        let storeA = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let storeB = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())

        let secretName = "knowtype.provider.work.apiKey"
        let oldURL = URL(string: "https://old.example.com/v1")!
        let newURL = URL(string: "https://new.example.com/v1")!
        let initial = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIChat,
            baseURL: oldURL,
            model: "gpt-4.1-mini",
            secretName: secretName,
            isDefault: true
        )
        _ = try storeA.transactProfiles(expectedRevision: 0) { current in
            var updated = current
            updated.profiles = [initial]
            return updated
        }

        let backingSecrets = InMemorySecretStore(values: [secretName: "sk-old"])
        var observedSharedLockHeld = false
        let probingSecrets = SharedLockProbingSecretStore(
            base: backingSecrets,
            lockFileURL: storeB.lockFileURL,
            onSharedLockObserved: { observedSharedLockHeld = true }
        )
        let capture = ConfigurationRecorder()
        let viewModelA = ProviderProfilesViewModel(profileStore: storeA, secretStore: backingSecrets)
        let viewModelB = ProviderProfilesViewModel(
            profileStore: storeB,
            secretStore: probingSecrets,
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        // Window A atomically updates both endpoint URL and stable Keychain API key.
        viewModelA.draft.baseURL = newURL.absoluteString
        viewModelA.draft.apiKey = "sk-new"
        XCTAssertTrue(viewModelA.saveDraft())

        // Window B tests the saved service without reloading first: must resolve the consistent
        // updated (newURL, "sk-new") pair under flock(LOCK_SH), never (oldURL, "sk-new").
        let didConnect = await viewModelB.testSavedProfileConnection()
        XCTAssertTrue(didConnect)
        XCTAssertTrue(observedSharedLockHeld)
        let configurations = await capture.configurations
        XCTAssertEqual(configurations.count, 1)
        XCTAssertEqual(configurations.first?.baseURL, newURL)
        XCTAssertEqual(configurations.first?.apiKey, "sk-new")

        // If Window A deletes the profile, Window B fails cleanly with staleBaseline and makes no HTTP request.
        XCTAssertTrue(viewModelA.deleteProfile(id: "work"))
        let didConnectAfterDelete = await viewModelB.testSavedProfileConnection()
        XCTAssertFalse(didConnectAfterDelete)
        XCTAssertEqual(
            viewModelB.savedConnectionStatus,
            .failure(ProviderProfilesViewModelError.staleBaseline.localizedDescription)
        )
        let configurationsAfterDelete = await capture.configurations
        XCTAssertEqual(configurationsAfterDelete.count, 1)
    }

    func testDraftConnectionRefusesStaleEndpointCredentialWhenReplacedConcurrently() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-draft-conn-lock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent(FileProviderProfileStore.canonicalFilename)
        let storeA = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let storeB = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())

        let workSecret = "knowtype.provider.work.apiKey"
        let otherSecret = "knowtype.provider.other.apiKey"
        let originalWorkURL = URL(string: "https://api.openai.com/v1")!
        let replacedWorkURL = URL(string: "https://replacement.example.com/v1")!
        let work = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIChat,
            baseURL: originalWorkURL,
            model: "gpt-4.1-mini",
            secretName: workSecret,
            isDefault: true
        )
        let other = ProviderProfile(
            id: "other",
            displayName: "Other",
            kind: .openAIChat,
            baseURL: URL(string: "https://other.example.com/v1")!,
            model: "gpt-4.1-mini",
            secretName: otherSecret,
            isDefault: false
        )
        _ = try storeA.transactProfiles(expectedRevision: 0) { current in
            var updated = current
            updated.profiles = [work, other]
            return updated
        }

        let backingSecrets = InMemorySecretStore(values: [
            workSecret: "sk-openai",
            otherSecret: "sk-other"
        ])
        var observedSharedLockHeld = false
        let probingSecrets = SharedLockProbingSecretStore(
            base: backingSecrets,
            lockFileURL: storeB.lockFileURL,
            onSharedLockObserved: { observedSharedLockHeld = true }
        )
        let capture = ConfigurationRecorder()
        let viewModelA = ProviderProfilesViewModel(profileStore: storeA, secretStore: backingSecrets)
        let viewModelB = ProviderProfilesViewModel(
            profileStore: storeB,
            secretStore: probingSecrets,
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        // 1. Unrelated edit to another profile in Window A MUST NOT block Window B's draft test of "work".
        viewModelA.selectProfile(id: "other")
        viewModelA.draft.baseURL = "https://other-updated.example.com/v1"
        viewModelA.draft.apiKey = "sk-other-updated"
        XCTAssertTrue(viewModelA.saveDraft())

        let unrelatedResult = await viewModelB.testDraftConnection()
        XCTAssertTrue(unrelatedResult)
        XCTAssertTrue(observedSharedLockHeld)
        let afterUnrelated = await capture.configurations
        XCTAssertEqual(afterUnrelated.count, 1)
        XCTAssertEqual(afterUnrelated.first?.baseURL, originalWorkURL)
        XCTAssertEqual(afterUnrelated.first?.apiKey, "sk-openai")

        // 2. Concurrent replacement of "work"'s endpoint origin + Keychain key in Window A:
        //    Window B (with blank draft.apiKey) MUST refuse to send "sk-replacement" to originalWorkURL.
        viewModelA.selectProfile(id: "work")
        viewModelA.draft.baseURL = replacedWorkURL.absoluteString
        viewModelA.draft.apiKey = "sk-replacement"
        XCTAssertTrue(viewModelA.saveDraft())

        let staleOriginResult = await viewModelB.testDraftConnection()
        XCTAssertFalse(staleOriginResult)
        XCTAssertEqual(
            viewModelB.draftConnectionStatus,
            .failure(ProviderProfilesViewModelError.staleBaseline.localizedDescription)
        )
        let afterStaleOrigin = await capture.configurations
        XCTAssertEqual(afterStaleOrigin.count, 1)

        // 3. Concurrent deletion of "work" in Window A also refuses to send any HTTP request.
        XCTAssertTrue(viewModelA.deleteProfile(id: "work"))
        let deletedResult = await viewModelB.testDraftConnection()
        XCTAssertFalse(deletedResult)
        XCTAssertEqual(
            viewModelB.draftConnectionStatus,
            .failure(ProviderProfilesViewModelError.staleBaseline.localizedDescription)
        )
        let afterDelete = await capture.configurations
        XCTAssertEqual(afterDelete.count, 1)
    }

    func testResetToDefaultProfilesUsesMonotonicRevisionAcrossBaselineAndCorruptFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-monotonic-reset-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileURL = directory.appendingPathComponent(FileProviderProfileStore.canonicalFilename)
        let store = FileProviderProfileStore(
            fileURL: fileURL,
            legacyFileURL: directory.appendingPathComponent(FileProviderProfileStore.legacyFilename),
            legacySnapshotURL: directory.appendingPathComponent(FileProviderProfileStore.legacySnapshotFilename),
            revisionSignal: NoopRevisionSignal()
        )
        let existing = ProviderProfile(
            id: "existing",
            displayName: "Existing",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        try JSONEncoder().encode(ProviderProfilesFile(revision: 25, profiles: [existing]))
            .write(to: fileURL, options: [.atomic])

        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        // Corrupt with totally garbage bytes and recover via resetToDefaultProfiles().
        try Data([0xFF, 0xFE, 0x00, 0x01]).write(to: fileURL, options: [.atomic])
        XCTAssertFalse(viewModel.reloadProfiles())
        XCTAssertTrue(viewModel.isPersistenceBlocked)

        XCTAssertTrue(viewModel.resetToDefaultProfiles())
        let firstResetRevision = try store.loadProfiles().revision
        XCTAssertGreaterThan(firstResetRevision, 25)

        // Repeated corruption + reset in the same second still strictly advances revision via baselineRevision.
        try Data("{broken".utf8).write(to: fileURL, options: [.atomic])
        XCTAssertFalse(viewModel.reloadProfiles())
        XCTAssertTrue(viewModel.resetToDefaultProfiles())
        let secondResetRevision = try store.loadProfiles().revision
        XCTAssertGreaterThan(secondResetRevision, firstResetRevision)

        // Fresh window opening a corrupt file with a high embedded revision advances past it.
        let highRevision = secondResetRevision + 10_000
        try Data("{\"schemaVersion\":2,\"revision\":\(highRevision),\"profiles\":[broken".utf8)
            .write(to: fileURL, options: [.atomic])
        let freshViewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )
        XCTAssertTrue(freshViewModel.isPersistenceBlocked)
        XCTAssertTrue(freshViewModel.resetToDefaultProfiles())
        XCTAssertEqual(try store.loadProfiles().revision, highRevision + 1)
    }

    func testDeleteLastProfileStaysEmptyAcrossReloadReopenConflictAndRuntimeLoader() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-empty-persist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let fileURL = directory.appendingPathComponent(FileProviderProfileStore.canonicalFilename)
        let storeA = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let storeB = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let only = ProviderProfile(
            id: "only",
            displayName: "Only",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        _ = try storeA.transactProfiles(expectedRevision: 0) { current in
            var updated = current
            updated.profiles = [only]
            return updated
        }

        let secrets = InMemorySecretStore()
        // Both windows use default loadDefaultsWhenEmpty: true.
        let viewModelA = ProviderProfilesViewModel(profileStore: storeA, secretStore: secrets)
        let viewModelB = ProviderProfilesViewModel(profileStore: storeB, secretStore: secrets)

        XCTAssertTrue(viewModelA.deleteSelectedProfile())
        XCTAssertTrue(viewModelA.profiles.isEmpty)
        XCTAssertNil(viewModelA.selectedProfileID)

        let diskAfterDelete = try storeA.loadProfiles()
        XCTAssertEqual(diskAfterDelete.revision, 2)
        XCTAssertTrue(diskAfterDelete.profiles.isEmpty)
        XCTAssertFalse(diskAfterDelete.isUninitializedEmpty)

        // Reloading stays empty (does NOT resurrect the 6 default templates).
        XCTAssertTrue(viewModelA.reloadProfiles())
        XCTAssertTrue(viewModelA.profiles.isEmpty)
        XCTAssertNil(viewModelA.selectedProfileID)

        // Reopening Settings stays empty.
        let reopened = ProviderProfilesViewModel(profileStore: storeA, secretStore: secrets)
        XCTAssertTrue(reopened.profiles.isEmpty)
        XCTAssertNil(reopened.selectedProfileID)

        // Stale save in Window B refreshes to empty rather than resurrecting defaults.
        viewModelB.draft.displayName = "Stale Edit"
        XCTAssertFalse(viewModelB.saveDraft())
        XCTAssertEqual(
            viewModelB.lastErrorMessage,
            ProviderProfilesViewModelError.staleBaseline.localizedDescription
        )
        XCTAssertTrue(viewModelB.profiles.isEmpty)

        // ProviderRuntimeLoader returns provider: nil instead of activating seeded 127.0.0.1:8317.
        let runtimeLoader = ProviderRuntimeLoader(
            profileStore: storeA,
            secretStore: secrets,
            providerBuilder: { _ in
                XCTFail("Runtime loader must not build a seeded default provider after deleting the last profile")
                return UnexpectedStubProvider()
            }
        )
        let runtime = try XCTUnwrap(runtimeLoader.loadDefaultProviderRuntime())
        XCTAssertEqual(runtime.revision, 2)
        XCTAssertNil(runtime.provider)
    }

    func testSaveRejectsRemovingOnlyDefaultProfile() throws {
        let existing = [
            ProviderProfileTemplates.defaultProfile(kind: .openAIChat, isDefault: true),
            ProviderProfileTemplates.defaultProfile(kind: .anthropicMessages)
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        viewModel.draft.isDefault = false

        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertTrue(viewModel.validationErrors.contains("至少需要保留一个默认 provider。"))
        XCTAssertTrue(store.savedFiles.isEmpty)
    }

    func testCustomHTTPRequiresTemplateAndResponsePath() {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: InMemorySecretStore()
        )

        viewModel.createProfile(kind: .customHTTP)
        viewModel.draft.customBodyTemplate = ""
        viewModel.draft.customResponsePath = " "

        let errors = viewModel.validate(viewModel.draft)

        XCTAssertTrue(errors.contains("Custom HTTP 请求体模板不能为空。"))
        XCTAssertTrue(errors.contains("Custom HTTP 响应路径不能为空。"))
    }

    func testCustomHTTPSavesWithoutAPIKey() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .customHTTP)
        viewModel.draft.displayName = "Local Proxy"
        viewModel.draft.baseURL = "http://localhost:8787/complete"
        viewModel.draft.apiKey = " \n "
        viewModel.draft.isDefault = true

        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.kind, .customHTTP)
        XCTAssertNil(saved.secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
    }

    func testCustomHTTPSavesOptionalAPIKeyToStableSecretAccount() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModel.createProfile(kind: .customHTTP)
        viewModel.draft.displayName = "Authenticated Proxy"
        viewModel.draft.baseURL = "https://proxy.knowtype.test/complete"
        viewModel.draft.apiKey = " proxy-secret\n"
        viewModel.draft.isDefault = true

        XCTAssertTrue(viewModel.saveDraft())

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.secretName, "knowtype.provider.\(saved.id).apiKey")
        XCTAssertEqual(secrets.setSecretCalls.count, 1)
        XCTAssertEqual(secrets.setSecretCalls.first?.value, "proxy-secret")
        XCTAssertEqual(secrets.setSecretCalls.first?.name, saved.secretName)
    }

    func testCustomHTTPBlankAPIKeyKeepsExistingSecret() throws {
        let secretName = "knowtype.provider.proxy.apiKey"
        let existing = [
            ProviderProfile(
                id: "proxy",
                displayName: "Proxy",
                kind: .customHTTP,
                baseURL: URL(string: "https://proxy.knowtype.test/complete")!,
                model: "",
                secretName: secretName,
                customBodyTemplate: #"{"request":{{request_json}}}"#,
                customResponsePath: "candidates",
                isDefault: true
            )
        ]
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: existing))
        let secrets = RecordingSecretStore(values: [secretName: "proxy-secret"])
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets
        )

        viewModel.draft.displayName = "Updated Proxy"
        viewModel.draft.apiKey = " \n "

        XCTAssertTrue(viewModel.saveDraft())
        let saved = try XCTUnwrap(store.savedFiles.last?.profiles.first)
        XCTAssertEqual(saved.displayName, "Updated Proxy")
        XCTAssertEqual(saved.secretName, secretName)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(try secrets.secret(named: secretName), "proxy-secret")
    }

    func testSetDefaultPersistsDefaultProviderChoice() throws {
        let profiles = ProviderProfileTemplates.defaultProfiles()
        let originalDraftID = try XCTUnwrap(profiles.first(where: \.isDefault)?.id)
        let targetID = try XCTUnwrap(profiles.first(where: { $0.kind == .ollamaNative })?.id)
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: profiles))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        try viewModel.setDefaultProfile(id: targetID)

        let saved = try XCTUnwrap(store.savedFiles.last?.profiles)
        XCTAssertEqual(saved.filter(\.isDefault).map(\.id), [targetID])
        XCTAssertEqual(viewModel.selectedProfileID, originalDraftID)
        XCTAssertEqual(viewModel.draft.id, originalDraftID)
        XCTAssertFalse(viewModel.draft.isDefault)
    }

    func testSetDefaultPreservesDraftEditsForSelectedProfile() throws {
        let profiles = ProviderProfileTemplates.defaultProfiles()
        let targetID = try XCTUnwrap(profiles.first(where: { $0.kind == .ollamaNative })?.id)
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: profiles))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )
        viewModel.selectProfile(id: targetID)
        viewModel.draft.displayName = "Unsaved Ollama Name"

        try viewModel.setDefaultProfile(id: targetID)

        XCTAssertEqual(viewModel.selectedProfileID, targetID)
        XCTAssertEqual(viewModel.draft.id, targetID)
        XCTAssertEqual(viewModel.draft.displayName, "Unsaved Ollama Name")
        XCTAssertTrue(viewModel.draft.isDefault)
    }

    func testSetDefaultRejectsRemoteServiceWithoutRequiredSecret() throws {
        let profiles = ProviderProfileEditingPolicy.profileScopedSecrets(ProviderProfileTemplates.defaultProfiles())
        let originalDefaultIDs = profiles.filter(\.isDefault).map(\.id)
        let targetID = try XCTUnwrap(profiles.first(where: { $0.kind == .openAIResponses })?.id)
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: profiles))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        XCTAssertThrowsError(try viewModel.setDefaultProfile(id: targetID)) { error in
            XCTAssertEqual(error as? ProviderProfilesViewModelError, .missingAPIKey)
        }
        XCTAssertEqual(viewModel.profiles.filter(\.isDefault).map(\.id), originalDefaultIDs)
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertEqual(viewModel.savedConnectionStatus, .failure("此 provider 需要 API Key。"))
    }

    func testSetDefaultRejectsPlaceholderCustomHTTPTemplate() throws {
        let profiles = ProviderProfileEditingPolicy.profileScopedSecrets(ProviderProfileTemplates.defaultProfiles())
        let originalDefaultIDs = profiles.filter(\.isDefault).map(\.id)
        let targetID = try XCTUnwrap(profiles.first(where: { $0.kind == .customHTTP })?.id)
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: profiles))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )
        let message = SettingsLocalization.string("settings.provider.validation.customHTTPPlaceholder")

        XCTAssertThrowsError(try viewModel.setDefaultProfile(id: targetID)) { error in
            XCTAssertEqual(error as? ProviderProfilesViewModelError, .validationFailed(message))
        }
        XCTAssertEqual(viewModel.profiles.filter(\.isDefault).map(\.id), originalDefaultIDs)
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertEqual(viewModel.savedConnectionStatus, .failure(message))
    }

    func testSetDefaultClearsMissingOptionalSecretBeforeSavingCurrentService() throws {
        let current = ProviderProfile(
            id: "current",
            displayName: "Current Local Ollama",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        let target = ProviderProfile(
            id: "local-proxy",
            displayName: "Local Proxy",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "",
            secretName: "knowtype.provider.local-proxy.apiKey"
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [current, target]))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        try viewModel.setDefaultProfile(id: target.id)

        let savedProfiles = try XCTUnwrap(store.savedFiles.last?.profiles)
        let savedTarget = try XCTUnwrap(savedProfiles.first(where: { $0.id == target.id }))
        XCTAssertTrue(savedTarget.isDefault)
        XCTAssertNil(savedTarget.secretName)
        XCTAssertEqual(savedProfiles.filter(\.isDefault).map(\.id), [target.id])
        XCTAssertNil(viewModel.profiles.first(where: { $0.id == target.id })?.secretName)
    }

    func testSetDefaultDoesNotPublishProfilesWhenStoreSaveFails() throws {
        let profiles = ProviderProfileTemplates.defaultProfiles()
        let originalDefaultIDs = profiles.filter(\.isDefault).map(\.id)
        let targetID = try XCTUnwrap(profiles.first(where: { $0.kind == .ollamaNative })?.id)
        let store = SavingThrowingProfileStore(
            file: ProviderProfilesFile(profiles: profiles),
            error: TestProfileStoreError(message: "save failed")
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore()
        )

        XCTAssertThrowsError(try viewModel.setDefaultProfile(id: targetID)) { error in
            XCTAssertEqual(error.localizedDescription, "save failed")
        }
        XCTAssertEqual(viewModel.profiles.filter(\.isDefault).map(\.id), originalDefaultIDs)
        XCTAssertEqual(store.saveAttempts.last?.profiles.filter(\.isDefault).map(\.id), [targetID])
    }

    func testConnectionTestUsesSeededLocalDefaultWithoutSavingProfile() async throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: RecordingSecretStore(),
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        let didConnect = await viewModel.testDraftConnection()
        XCTAssertTrue(didConnect)

        let configurations = await capture.configurations
        XCTAssertEqual(configurations, [
            ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: ""
            )
        ])
        XCTAssertEqual(viewModel.draftConnectionStatus, .success("已连接 openai_chat，收到 1 条候选。"))
        XCTAssertTrue(store.savedFiles.isEmpty)
    }

    func testSavedProfileConnectionUsesDefaultProfileInsteadOfUnsavedDraft() async throws {
        let defaultProfile = ProviderProfile(
            id: "default",
            displayName: "Default",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "spark",
            isDefault: true
        )
        let editingProfile = ProviderProfile(
            id: "editing",
            displayName: "Editing",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:9999/v1")!,
            model: "draft"
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [defaultProfile, editingProfile]))
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: RecordingSecretStore(),
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )
        viewModel.selectProfile(id: editingProfile.id)
        viewModel.draft.baseURL = "http://127.0.0.1:7777/v1"
        viewModel.draft.model = "unsaved-draft"

        let didConnect = await viewModel.testSavedProfileConnection()

        XCTAssertTrue(didConnect)
        let configurations = await capture.configurations
        XCTAssertEqual(configurations, [
            ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: "spark"
            )
        ])
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertEqual(viewModel.savedConnectionStatus, .success("已连接 openai_chat，收到 1 条候选。"))
        XCTAssertEqual(viewModel.draftConnectionStatus, .idle)
    }

    func testSavedProfileConnectionRequiresExplicitDefaultProfile() async throws {
        let profile = ProviderProfile(
            id: "not-default",
            displayName: "Not Default",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "spark"
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [profile]))
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: RecordingSecretStore(),
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        let didConnect = await viewModel.testSavedProfileConnection()

        XCTAssertFalse(didConnect)
        let configurations = await capture.configurations
        XCTAssertEqual(configurations, [])
        XCTAssertEqual(viewModel.savedConnectionStatus, .failure("未配置服务"))
        XCTAssertEqual(viewModel.draftConnectionStatus, .idle)
    }

    func testSavedProfileConnectionRejectsPlaceholderCustomHTTPDefault() async throws {
        let profile = ProviderProfileTemplates.defaultProfile(kind: .customHTTP, isDefault: true)
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [profile]))
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: RecordingSecretStore(),
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "custom_http", candidateCount: 1)
            }
        )
        let message = SettingsLocalization.string("settings.provider.validation.customHTTPPlaceholder")

        let didConnect = await viewModel.testSavedProfileConnection()

        XCTAssertFalse(didConnect)
        let configurations = await capture.configurations
        XCTAssertEqual(configurations, [])
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertEqual(viewModel.savedConnectionStatus, .failure(message))
    }

    func testSavedProfileConnectionIsStrictlyReadOnlyWhenOptionalSecretIsMissing() async throws {
        let profile = ProviderProfile(
            id: "local-proxy",
            displayName: "Local Proxy",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "",
            secretName: "knowtype.provider.local-proxy.apiKey",
            isDefault: true
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [profile]))
        let secrets = RecordingSecretStore()
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        let didConnect = await viewModel.testSavedProfileConnection()

        XCTAssertTrue(didConnect)
        let configurations = await capture.configurations
        XCTAssertEqual(configurations, [
            ProviderConfiguration(
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: ""
            )
        ])
        // Strictly read-only: ZERO disk writes and ZERO Keychain mutations.
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
        XCTAssertTrue(secrets.deleteSecretCalls.isEmpty)
        XCTAssertEqual(viewModel.profiles.first?.secretName, "knowtype.provider.local-proxy.apiKey")
        XCTAssertEqual(viewModel.savedConnectionStatus, .success("已连接 openai_chat，收到 1 条候选。"))
    }

    func testDraftConnectionStatusDoesNotReplaceSavedServiceStatus() async throws {
        let defaultProfile = ProviderProfile(
            id: "default",
            displayName: "Default",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "spark",
            isDefault: true
        )
        let editingProfile = ProviderProfile(
            id: "editing",
            displayName: "Editing",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:9999/v1")!,
            model: "draft"
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile(profiles: [defaultProfile, editingProfile])),
            secretStore: RecordingSecretStore(),
            connectionTester: { _ in
                ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        let savedDidConnect = await viewModel.testSavedProfileConnection()
        XCTAssertTrue(savedDidConnect)
        XCTAssertEqual(viewModel.savedConnectionStatus, .success("已连接 openai_chat，收到 1 条候选。"))

        viewModel.selectProfile(id: editingProfile.id)
        viewModel.draft.baseURL = "not a url"
        let draftDidConnect = await viewModel.testDraftConnection()
        XCTAssertFalse(draftDidConnect)

        XCTAssertEqual(viewModel.savedConnectionStatus, .success("已连接 openai_chat，收到 1 条候选。"))
        XCTAssertEqual(viewModel.draftConnectionStatus, .failure("请先修复校验错误再测试连接。"))
    }

    func testSavedProfileConnectionDoesNotMutateDraftValidationErrors() async throws {
        let validDefault = ProviderProfile(
            id: "default",
            displayName: "Default",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "spark",
            isDefault: true
        )
        let invalidSaved = ProviderProfile(
            id: "invalid-saved",
            displayName: " ",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8318/v1")!,
            model: "spark"
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile(profiles: [validDefault, invalidSaved])),
            secretStore: RecordingSecretStore(),
            connectionTester: { _ in
                ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        XCTAssertTrue(viewModel.validationErrors.isEmpty)
        let invalidSavedResult = await viewModel.testSavedProfileConnection(id: invalidSaved.id)
        XCTAssertFalse(invalidSavedResult)
        XCTAssertEqual(viewModel.savedConnectionStatus, .failure("显示名称不能为空。"))
        XCTAssertTrue(viewModel.validationErrors.isEmpty)

        viewModel.draft.baseURL = "not a url"
        let draftResult = await viewModel.testDraftConnection()
        XCTAssertFalse(draftResult)
        let expectedDraftErrors = viewModel.validationErrors
        XCTAssertFalse(expectedDraftErrors.isEmpty)

        let validSavedResult = await viewModel.testSavedProfileConnection(id: validDefault.id)
        XCTAssertTrue(validSavedResult)
        XCTAssertEqual(viewModel.validationErrors, expectedDraftErrors)
    }

    func testConnectionTestUsesTransientDraftAPIKeyWithoutPersistingIt() async throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let secrets = RecordingSecretStore()
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false,
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_responses", candidateCount: 2)
            }
        )

        viewModel.createProfile(kind: .openAIResponses)
        viewModel.draft.displayName = "Remote Responses"
        viewModel.draft.baseURL = "https://api.openai.com"
        viewModel.draft.model = "gpt-4.1-mini"
        viewModel.draft.apiKey = " sk-test\n"
        viewModel.draft.isDefault = true

        let didConnect = await viewModel.testDraftConnection()
        XCTAssertTrue(didConnect)

        let configurations = await capture.configurations
        XCTAssertEqual(configurations.first?.apiKey, "sk-test")
        XCTAssertEqual(configurations.first?.kind, .openAIResponses)
        XCTAssertEqual(viewModel.draftConnectionStatus, .success("已连接 openai_responses，收到 2 条候选。"))
        XCTAssertTrue(store.savedFiles.isEmpty)
        XCTAssertTrue(secrets.setSecretCalls.isEmpty)
    }

    func testConnectionTestUsesExistingSavedSecretWhenDraftAPIKeyIsBlank() async throws {
        let existing = [
            ProviderProfile(
                id: "remote",
                displayName: "Remote",
                kind: .openAIResponses,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.remote.apiKey",
                isDefault: true
            )
        ]
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile(profiles: existing)),
            secretStore: RecordingSecretStore(values: ["knowtype.provider.remote.apiKey": "sk-existing"]),
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "openai_responses", candidateCount: 1)
            }
        )

        let didConnect = await viewModel.testDraftConnection()
        XCTAssertTrue(didConnect)

        let configurations = await capture.configurations
        XCTAssertEqual(configurations.first?.apiKey, "sk-existing")
    }

    func testConnectionTestDoesNotReuseSecretWhenDraftProviderKindChangesToIncompatibleKind() async throws {
        let existing = [
            ProviderProfile(
                id: "remote",
                displayName: "Remote",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.remote.apiKey",
                isDefault: true
            )
        ]
        let capture = ConfigurationRecorder()
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile(profiles: existing)),
            secretStore: RecordingSecretStore(values: ["knowtype.provider.remote.apiKey": "sk-openai"]),
            connectionTester: { configuration in
                await capture.append(configuration)
                return ProviderConnectionDiagnosticResult(providerName: "anthropic_messages", candidateCount: 1)
            }
        )
        viewModel.changeDraftKind(.anthropicMessages)
        viewModel.draft.apiKey = ""

        let didConnect = await viewModel.testDraftConnection()

        XCTAssertFalse(didConnect)
        XCTAssertEqual(viewModel.draftConnectionStatus, .failure("此 provider 需要 API Key。"))
        let configurations = await capture.configurations
        XCTAssertTrue(configurations.isEmpty)
    }

    func testConnectionTestReportsMissingRequiredAPIKey() async throws {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: RecordingSecretStore(),
            loadDefaultsWhenEmpty: false,
            connectionTester: { _ in
                XCTFail("Connection tester should not run without a required API key")
                return ProviderConnectionDiagnosticResult(providerName: "unused", candidateCount: 1)
            }
        )

        viewModel.createProfile(kind: .openAIResponses)
        viewModel.draft.displayName = "Remote Responses"
        viewModel.draft.baseURL = "https://api.openai.com"
        viewModel.draft.model = "gpt-4.1-mini"
        viewModel.draft.apiKey = ""
        viewModel.draft.isDefault = true

        let didConnect = await viewModel.testDraftConnection()
        XCTAssertFalse(didConnect)
        XCTAssertEqual(viewModel.draftConnectionStatus, .failure("此 provider 需要 API Key。"))
        XCTAssertNil(viewModel.lastErrorMessage)
    }

    func testConnectionTestSurfacesCurrentValidationErrorsBeforeReturning() async throws {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: RecordingSecretStore(),
            connectionTester: { _ in
                XCTFail("Connection tester should not run for invalid draft")
                return ProviderConnectionDiagnosticResult(providerName: "unused", candidateCount: 1)
            }
        )
        viewModel.draft.displayName = " \n "

        let didConnect = await viewModel.testDraftConnection()

        XCTAssertFalse(didConnect)
        XCTAssertEqual(viewModel.draftConnectionStatus, .failure("请先修复校验错误再测试连接。"))
        XCTAssertTrue(viewModel.validationErrors.contains("显示名称不能为空。"))
        XCTAssertNil(viewModel.lastErrorMessage)
    }

    func testConnectionStatusResetsWhenDraftChangesAfterTest() async throws {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: RecordingSecretStore(),
            connectionTester: { _ in
                ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        let didConnect = await viewModel.testDraftConnection()
        XCTAssertTrue(didConnect)
        XCTAssertEqual(viewModel.draftConnectionStatus, .success("已连接 openai_chat，收到 1 条候选。"))

        viewModel.draft.baseURL = "http://localhost:8317/v1"

        XCTAssertEqual(viewModel.draftConnectionStatus, .idle)
    }

    func testConnectionFailureDoesNotUsePersistentLastErrorSlot() async throws {
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: RecordingSecretStore(),
            connectionTester: { _ in
                throw ProviderError.invalidResponse("diagnostic failed")
            }
        )

        let didConnect = await viewModel.testDraftConnection()

        XCTAssertFalse(didConnect)
        XCTAssertEqual(viewModel.draftConnectionStatus, .failure("服务响应无效：diagnostic failed"))
        XCTAssertNil(viewModel.lastErrorMessage)
    }

    func testConnectionSuccessPreservesPreviousPersistentSaveError() async throws {
        let existing = [
            ProviderProfile(
                id: "local",
                displayName: "Local",
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: "",
                isDefault: true
            )
        ]
        let viewModel = ProviderProfilesViewModel(
            profileStore: SavingThrowingProfileStore(
                file: ProviderProfilesFile(profiles: existing),
                error: TestProfileStoreError(message: "save failed")
            ),
            secretStore: RecordingSecretStore(),
            connectionTester: { _ in
                ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        viewModel.draft.displayName = "Updated Local"
        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertEqual(viewModel.lastErrorMessage, "save failed")

        let didConnect = await viewModel.testDraftConnection()

        XCTAssertTrue(didConnect)
        XCTAssertEqual(viewModel.draftConnectionStatus, .success("已连接 openai_chat，收到 1 条候选。"))
        XCTAssertEqual(viewModel.lastErrorMessage, "save failed")
    }

    func testConnectionTestPreservesSaveOnlyValidationErrors() async throws {
        let existing = [
            ProviderProfile(
                id: "local",
                displayName: "Local",
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: "",
                isDefault: true
            )
        ]
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile(profiles: existing)),
            secretStore: RecordingSecretStore(),
            connectionTester: { _ in
                ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1)
            }
        )

        viewModel.draft.isDefault = false
        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertTrue(viewModel.validationErrors.contains("至少需要保留一个默认 provider。"))

        let didConnect = await viewModel.testDraftConnection()

        XCTAssertTrue(didConnect)
        XCTAssertTrue(viewModel.validationErrors.contains("至少需要保留一个默认 provider。"))
    }

    func testSupersededConnectionTestDoesNotPublishResult() async throws {
        let tester = DelayedConnectionTester()
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: RecordingSecretStore(),
            connectionTester: { configuration in
                try await tester.test(configuration)
            }
        )

        let pendingTest = Task {
            await viewModel.testDraftConnection()
        }
        while await !tester.hasPending {
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertEqual(viewModel.draftConnectionStatus, .testing)

        viewModel.createProfile(kind: .ollamaNative)
        await tester.resume(with: ProviderConnectionDiagnosticResult(providerName: "openai_chat", candidateCount: 1))
        let didConnect = await pendingTest.value

        XCTAssertFalse(didConnect)
        XCTAssertEqual(viewModel.draftConnectionStatus, .idle)
        XCTAssertNil(viewModel.lastErrorMessage)
    }

    func testNavigationAndConnectionTestingDoNotAbortWhenAnotherWindowUpdatesDisk() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-no-baseline-abort-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("providers.v2.json")
        let storeA = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let storeB = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let first = ProviderProfile(
            id: "first",
            displayName: "First",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        let second = ProviderProfile(
            id: "second",
            displayName: "Second",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11435")!,
            model: "qwen2.5"
        )
        _ = try storeA.transactProfiles(expectedRevision: 0) { current in
            var updated = current
            updated.profiles = [first, second]
            return updated
        }
        let secrets = InMemorySecretStore()
        let viewModelA = ProviderProfilesViewModel(
            profileStore: storeA,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )
        let viewModelB = ProviderProfilesViewModel(
            profileStore: storeB,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false,
            connectionTester: { _ in
                ProviderConnectionDiagnosticResult(providerName: "ollama_native", candidateCount: 1)
            }
        )

        // Window A commits an unrelated update.
        viewModelA.draft.displayName = "First Updated by A"
        XCTAssertTrue(viewModelA.saveDraft())

        // Window B's UI navigation and read-only connection tests MUST NOT abort or discard valid results!
        viewModelB.selectProfile(id: "second")
        XCTAssertEqual(viewModelB.selectedProfileID, "second")
        let draftTested = await viewModelB.testDraftConnection()
        XCTAssertTrue(draftTested)
        XCTAssertEqual(viewModelB.draftConnectionStatus, .success("已连接 ollama_native，收到 1 条候选。"))

        let savedTested = await viewModelB.testSavedProfileConnection()
        XCTAssertTrue(savedTested)
        XCTAssertEqual(viewModelB.savedConnectionStatus, .success("已连接 ollama_native，收到 1 条候选。"))

        viewModelB.createProfile(kind: .ollamaNative)
        XCTAssertEqual(viewModelB.draft.kind, .ollamaNative)

        // Saving in Window B still enforces optimistic revision conflict and refreshes from disk.
        XCTAssertFalse(viewModelB.saveDraft())
        XCTAssertEqual(
            viewModelB.lastErrorMessage,
            ProviderProfilesViewModelError.staleBaseline.localizedDescription
        )
        XCTAssertEqual(viewModelB.profiles.first(where: { $0.id == "first" })?.displayName, "First Updated by A")
    }

    func testTwoViewModelsRejectStaleSaveWithoutLosingNewProfileAndKeepDraft() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-stale-save-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("providers.v2.json")
        let storeA = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let storeB = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let initial = ProviderProfile(
            id: "initial",
            displayName: "Initial",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        _ = try storeA.transactProfiles(expectedRevision: 0) { current in
            var updated = current
            updated.profiles = [initial]
            return updated
        }
        let secrets = InMemorySecretStore()
        let viewModelA = ProviderProfilesViewModel(
            profileStore: storeA,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )
        let viewModelB = ProviderProfilesViewModel(
            profileStore: storeB,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModelA.createProfile(kind: .ollamaNative)
        let addedID = viewModelA.draft.id
        viewModelA.draft.displayName = "Added by A"
        viewModelA.draft.isDefault = false
        XCTAssertTrue(viewModelA.saveDraft())

        viewModelB.draft.displayName = "Unsaved edit from B"
        XCTAssertFalse(viewModelB.saveDraft())

        let disk = try storeA.loadProfiles()
        XCTAssertEqual(disk.profiles.count, 2)
        XCTAssertEqual(disk.profiles.first(where: { $0.id == "initial" })?.displayName, "Initial")
        XCTAssertEqual(disk.profiles.first(where: { $0.id == addedID })?.displayName, "Added by A")
        XCTAssertEqual(viewModelB.profiles, disk.profiles)
        XCTAssertEqual(viewModelB.draft.displayName, "Unsaved edit from B")
        XCTAssertEqual(
            viewModelB.lastErrorMessage,
            "Provider 配置已在另一个 KnowType 设置窗口中更新。当前草稿已保留，磁盘配置已刷新；请核对最新内容后重试。"
        )
    }

    func testTwoViewModelsRejectStaleDefaultChangeAndRefreshProfiles() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-stale-default-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("providers.v2.json")
        let storeA = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let storeB = FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        let first = ProviderProfile(
            id: "first",
            displayName: "First",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "first-model",
            isDefault: true
        )
        let second = ProviderProfile(
            id: "second",
            displayName: "Second",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11435")!,
            model: "second-model"
        )
        _ = try storeA.transactProfiles(expectedRevision: 0) { current in
            var updated = current
            updated.profiles = [first, second]
            return updated
        }
        let secrets = InMemorySecretStore()
        let viewModelA = ProviderProfilesViewModel(
            profileStore: storeA,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )
        let viewModelB = ProviderProfilesViewModel(
            profileStore: storeB,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false
        )

        viewModelB.draft.displayName = "Unsaved B draft"
        viewModelA.draft.displayName = "First updated by A"
        XCTAssertTrue(viewModelA.saveDraft())

        XCTAssertThrowsError(try viewModelB.setDefaultProfile(id: second.id)) { error in
            XCTAssertEqual(error as? ProviderProfilesViewModelError, .staleBaseline)
        }

        let disk = try storeA.loadProfiles()
        XCTAssertEqual(disk.profiles.filter(\.isDefault).map(\.id), [first.id])
        XCTAssertEqual(viewModelB.profiles.first(where: { $0.id == first.id })?.displayName, "First updated by A")
        XCTAssertEqual(viewModelB.draft.displayName, "Unsaved B draft")
    }

    func testRetryableDefaultProviderProfileStoreRecoversOnReloadAndReset() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("provider-vm-retryable-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let fileURL = directory.appendingPathComponent("providers.v2.json")

        let failFlag = LockedBoolFlag(true)
        let store = RetryableDefaultProviderProfileStore {
            if failFlag.value {
                throw TestProfileStoreError(message: "temporary store failure")
            }
            return FileProviderProfileStore(fileURL: fileURL, revisionSignal: NoopRevisionSignal())
        }

        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: InMemorySecretStore())
        XCTAssertTrue(viewModel.isPersistenceBlocked)
        XCTAssertTrue(viewModel.profiles.isEmpty)

        failFlag.value = false

        viewModel.reloadProfiles()
        XCTAssertFalse(viewModel.isPersistenceBlocked)
        XCTAssertFalse(viewModel.profiles.isEmpty)

        XCTAssertTrue(viewModel.resetToDefaultProfiles())
        XCTAssertFalse(viewModel.isPersistenceBlocked)
    }

    func testDeletingUnpersistedSeededTemplateDoesNotPersistDefaultsAndCreateSetsDefaultWhenEmpty() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let viewModel = ProviderProfilesViewModel(profileStore: store, secretStore: InMemorySecretStore())
        let targetID = try XCTUnwrap(viewModel.profiles.last?.id)

        XCTAssertTrue(viewModel.deleteProfile(id: targetID))
        XCTAssertTrue(store.savedFiles.isEmpty)

        let emptyViewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile()),
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )
        emptyViewModel.createProfile(kind: .ollamaNative)
        XCTAssertTrue(emptyViewModel.draft.isDefault)
    }

    func testDraftHeaderValidationErrorsBlockSaveAndSyncRevisionIncrementsOnSave() throws {
        let store = CapturingProfileStore(file: ProviderProfilesFile())
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )
        viewModel.createProfile(kind: .ollamaNative)
        viewModel.draft.headers = ["X-B": "2", "X-A": "1"]
        let initialRevision = viewModel.draftSyncRevision

        viewModel.draftHeaderValidationErrors = ["duplicate"]
        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertTrue(viewModel.validationErrors.contains("duplicate"))

        viewModel.draftHeaderValidationErrors = []
        XCTAssertTrue(viewModel.saveDraft())
        XCTAssertGreaterThan(viewModel.draftSyncRevision, initialRevision)
        XCTAssertEqual(try viewModel.draft.makeProfile().headers, ["X-A": "1", "X-B": "2"])
    }

    func testChangeDraftKindRestoresSecretAcrossCompatibleOpenAIKinds() {
        let secretName = "knowtype.provider.work.apiKey"
        let existing = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIChat,
            baseURL: URL(string: "https://api.openai.com/v1")!,
            model: "gpt-4.1-mini",
            secretName: secretName,
            isDefault: true
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: CapturingProfileStore(file: ProviderProfilesFile(profiles: [existing])),
            secretStore: RecordingSecretStore(values: [secretName: "sk-work"]),
            loadDefaultsWhenEmpty: false
        )

        viewModel.changeDraftKind(.anthropicMessages)
        XCTAssertNil(viewModel.draft.secretName)
        viewModel.changeDraftKind(.openAIResponses)
        XCTAssertEqual(viewModel.draft.secretName, secretName)
    }

    func testOllamaNativeResolvesOptionalSecretWhenPresentAndClearsMissingSecretOnSetDefault() async throws {
        let ollamaWithKey = ProviderProfile(
            id: "ollama-auth",
            displayName: "Ollama Auth",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            secretName: "knowtype.provider.ollama-auth.apiKey",
            isDefault: false
        )
        let ollamaMissingKey = ProviderProfile(
            id: "ollama-missing",
            displayName: "Ollama Missing",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11435")!,
            model: "llama3.2",
            secretName: "knowtype.provider.ollama-missing.apiKey",
            isDefault: false
        )
        let other = ProviderProfile(
            id: "other",
            displayName: "Other",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11436")!,
            model: "llama3.2",
            isDefault: true
        )
        let secrets = RecordingSecretStore(values: [
            "knowtype.provider.ollama-auth.apiKey": "sk-ollama-proxy"
        ])
        let capture = ConfigurationRecorder()
        let store = CapturingProfileStore(file: ProviderProfilesFile(profiles: [other, ollamaWithKey, ollamaMissingKey]))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: secrets,
            loadDefaultsWhenEmpty: false,
            connectionTester: { config in
                await capture.append(config)
                return ProviderConnectionDiagnosticResult(providerName: "ollama_native", candidateCount: 1)
            }
        )

        // Profile with no secretName performs zero secret lookups.
        await viewModel.testDraftConnection()
        XCTAssertTrue(secrets.secretLookupCalls.isEmpty)

        // Profile with an optional secret present in Keychain resolves it for both draft and saved tests.
        viewModel.selectProfile(id: ollamaWithKey.id)
        await viewModel.testDraftConnection()
        await viewModel.testSavedProfileConnection(id: ollamaWithKey.id)
        let configs = await capture.configurations
        XCTAssertEqual(configs.map(\.apiKey), [nil, "sk-ollama-proxy", "sk-ollama-proxy"])

        // Setting a profile whose optional secret is missing in Keychain clears the stale secretName.
        try viewModel.setDefaultProfile(id: ollamaMissingKey.id)
        let savedMissing = try XCTUnwrap(store.savedFiles.last?.profiles.first(where: { $0.id == ollamaMissingKey.id }))
        XCTAssertTrue(savedMissing.isDefault)
        XCTAssertNil(savedMissing.secretName)
    }

    func testStaleBaselineOnConnectionTestRefreshesProfilesAndPreservesDraft() async throws {
        let first = ProviderProfile(
            id: "first",
            displayName: "First",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        var remaining = first
        remaining.id = "second"
        remaining.displayName = "Second Remote"
        let store = ConcurrentReplacementProfileStore(
            initialFile: ProviderProfilesFile(revision: 1, profiles: [first]),
            onAfterCommit: { _ in }
        )
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false,
            connectionTester: { _ in
                ProviderConnectionDiagnosticResult(providerName: "ollama_native", candidateCount: 1)
            }
        )
        viewModel.draft.displayName = "Unsaved Draft"
        store.forceFile(ProviderProfilesFile(revision: 2, profiles: [remaining]))

        await viewModel.testSavedProfileConnection(id: first.id)
        XCTAssertEqual(viewModel.profiles.map(\.displayName), ["Second Remote"])
        XCTAssertEqual(viewModel.draft.displayName, "Unsaved Draft")
        if case .failure = viewModel.savedConnectionStatus {
            // expected stale baseline failure
        } else {
            XCTFail("Expected savedConnectionStatus failure on stale baseline, got \(viewModel.savedConnectionStatus)")
        }
    }

    func testConflictRefreshFailureSetsPersistenceBlocked() {
        let first = ProviderProfile(
            id: "first",
            displayName: "First",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: true
        )
        let store = ConflictThenFailLoadStore(initialFile: ProviderProfilesFile(revision: 1, profiles: [first]))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )
        viewModel.draft.displayName = "Edited"
        XCTAssertFalse(viewModel.saveDraft())
        XCTAssertTrue(viewModel.isPersistenceBlocked)
        XCTAssertTrue(viewModel.profiles.isEmpty)
    }

    func testHasUnsavedChangesTracksDraftEditsNewDraftsAndAPIKeys() {
        let existing = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "spark",
            isDefault: true
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(revision: 1, profiles: [existing]))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )

        XCTAssertFalse(viewModel.isEditingNewDraft)
        XCTAssertFalse(viewModel.hasUnsavedChanges)
        XCTAssertFalse(viewModel.canSaveDraft)

        // Editing a field marks dirty and enables save.
        viewModel.draft.displayName = "Work Updated"
        XCTAssertTrue(viewModel.hasUnsavedChanges)
        XCTAssertTrue(viewModel.canSaveDraft)

        // Reverting back to original value clears dirty state and disables save.
        viewModel.draft.displayName = "Work"
        XCTAssertFalse(viewModel.hasUnsavedChanges)
        XCTAssertFalse(viewModel.canSaveDraft)

        // Whitespace-only API key does not count as an unsaved edit; real key does.
        viewModel.draft.apiKey = "   "
        XCTAssertFalse(viewModel.hasUnsavedChanges)
        viewModel.draft.apiKey = "sk-new-key"
        XCTAssertTrue(viewModel.hasUnsavedChanges)
        XCTAssertTrue(viewModel.canSaveDraft)
        viewModel.draft.apiKey = ""
        XCTAssertFalse(viewModel.hasUnsavedChanges)

        // Invalid header rows mark dirty.
        viewModel.draftHeaderValidationErrors = ["自定义请求头的名称不能为空。"]
        XCTAssertTrue(viewModel.hasUnsavedChanges)
        viewModel.draftHeaderValidationErrors = []
        XCTAssertFalse(viewModel.hasUnsavedChanges)

        // Brand-new draft is always saveable.
        viewModel.createProfile(kind: .ollamaNative)
        XCTAssertTrue(viewModel.isEditingNewDraft)
        XCTAssertTrue(viewModel.hasUnsavedChanges)
        XCTAssertTrue(viewModel.canSaveDraft)
    }

    func testReloadProfilesOnWindowReopenReloadsWhenCleanAndPreservesDirtyDraft() throws {
        let initial = ProviderProfile(
            id: "work",
            displayName: "Initial",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "v1",
            isDefault: true
        )
        let store = CapturingProfileStore(file: ProviderProfilesFile(revision: 1, profiles: [initial]))
        let viewModel = ProviderProfilesViewModel(
            profileStore: store,
            secretStore: InMemorySecretStore(),
            loadDefaultsWhenEmpty: false
        )

        // External disk update while clean -> reopen reloads both profiles and active draft.
        let external = ProviderProfile(
            id: "work",
            displayName: "Updated Externally",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "v2",
            isDefault: true
        )
        try store.saveProfiles(ProviderProfilesFile(revision: 1, profiles: [external]))
        XCTAssertTrue(viewModel.reloadProfilesOnWindowReopen())
        XCTAssertEqual(viewModel.draft.displayName, "Updated Externally")
        XCTAssertEqual(viewModel.draft.model, "v2")

        // Local unsaved edit -> reopen preserves draft while refreshing profile list from disk.
        viewModel.draft.displayName = "In-Progress Edit"
        let externalThird = ProviderProfile(
            id: "second",
            displayName: "Second External",
            kind: .ollamaNative,
            baseURL: URL(string: "http://localhost:11434")!,
            model: "llama3.2",
            isDefault: false
        )
        try store.saveProfiles(ProviderProfilesFile(revision: 2, profiles: [external, externalThird]))
        XCTAssertTrue(viewModel.reloadProfilesOnWindowReopen())
        XCTAssertEqual(viewModel.draft.displayName, "In-Progress Edit")
        XCTAssertEqual(viewModel.profiles.map(\.id), ["work", "second"])
    }
}

private actor ConfigurationRecorder {
    private(set) var configurations: [ProviderConfiguration] = []

    func append(_ configuration: ProviderConfiguration) {
        configurations.append(configuration)
    }
}

private struct NoopRevisionSignal: ProviderProfileRevisionSignaling {
    func postProviderProfilesChanged(revision: UInt64) {}
}

private actor DelayedConnectionTester {
    private var continuation: CheckedContinuation<ProviderConnectionDiagnosticResult, Error>?

    var hasPending: Bool {
        continuation != nil
    }

    func test(_ configuration: ProviderConfiguration) async throws -> ProviderConnectionDiagnosticResult {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func resume(with result: ProviderConnectionDiagnosticResult) {
        continuation?.resume(returning: result)
        continuation = nil
    }
}

private final class CapturingProfileStore: ProviderProfileStore, @unchecked Sendable {
    private var file: ProviderProfilesFile
    private(set) var savedFiles: [ProviderProfilesFile] = []
    private let lock = NSLock()

    init(file: ProviderProfilesFile) {
        self.file = file
    }

    func loadProfiles() throws -> ProviderProfilesFile {
        lock.lock()
        defer { lock.unlock() }
        return file
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        lock.lock()
        defer { lock.unlock() }
        savedFiles.append(profiles)
        file = profiles
    }
}

private final class SavingThrowingProfileStore: ProviderProfileStore, @unchecked Sendable {
    private let file: ProviderProfilesFile
    private let error: Error
    private(set) var saveAttempts: [ProviderProfilesFile] = []

    init(file: ProviderProfilesFile, error: Error) {
        self.file = file
        self.error = error
    }

    func loadProfiles() throws -> ProviderProfilesFile {
        file
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        saveAttempts.append(profiles)
        throw error
    }
}

private final class RecordingSecretStore: SecretStore, @unchecked Sendable {
    private var values: [String: String]
    private let setError: Error?
    private let deleteError: Error?
    private let deleteErrors: [String: Error]
    private(set) var secretLookupCalls: [String] = []
    private(set) var setSecretCalls: [(value: String, name: String)] = []
    private(set) var deleteSecretCalls: [String] = []
    private let lock = NSLock()

    init(
        values: [String: String] = [:],
        setError: Error? = nil,
        deleteError: Error? = nil,
        deleteErrors: [String: Error] = [:]
    ) {
        self.values = values
        self.setError = setError
        self.deleteError = deleteError
        self.deleteErrors = deleteErrors
    }

    func secret(named name: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        secretLookupCalls.append(name)
        return values[name]
    }

    func setSecret(_ value: String, named name: String) throws {
        setSecretCalls.append((value: value, name: name))
        if let setError {
            throw setError
        }
        values[name] = value
    }

    func deleteSecret(named name: String) throws {
        deleteSecretCalls.append(name)
        if let error = deleteErrors[name] {
            throw error
        }
        if let deleteError {
            throw deleteError
        }
        values.removeValue(forKey: name)
    }
}

private final class TransactConflictProfileStore: ProviderProfileStore, @unchecked Sendable {
    private let lock = NSLock()
    private var currentFile: ProviderProfilesFile
    private let conflictingFile: ProviderProfilesFile

    init(initialFile: ProviderProfilesFile, conflictingFile: ProviderProfilesFile) {
        self.currentFile = initialFile
        self.conflictingFile = conflictingFile
    }

    func loadProfiles() throws -> ProviderProfilesFile {
        lock.lock()
        defer { lock.unlock() }
        return currentFile
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        lock.lock()
        defer { lock.unlock() }
        currentFile = profiles
    }

    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile
    ) throws -> ProviderProfilesFile {
        lock.lock()
        let snapshot = currentFile
        lock.unlock()
        _ = try mutation(snapshot)
        lock.lock()
        currentFile = conflictingFile
        let actual = conflictingFile.revision
        lock.unlock()
        throw ProviderProfileStoreError.revisionConflict(expected: expectedRevision, actual: actual)
    }
}

private final class ConcurrentReplacementProfileStore: ProviderProfileStore, @unchecked Sendable {
    private let lock = NSLock()
    private var file: ProviderProfilesFile
    private var onAfterCommit: ((ConcurrentReplacementProfileStore) throws -> Void)?

    init(
        initialFile: ProviderProfilesFile,
        onAfterCommit: @escaping (ConcurrentReplacementProfileStore) throws -> Void
    ) {
        self.file = initialFile
        self.onAfterCommit = onAfterCommit
    }

    func forceFile(_ replacement: ProviderProfilesFile) {
        lock.lock()
        file = replacement
        lock.unlock()
    }

    func loadProfiles() throws -> ProviderProfilesFile {
        lock.lock()
        defer { lock.unlock() }
        return file
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        lock.lock()
        file = profiles
        let hook = onAfterCommit
        onAfterCommit = nil
        lock.unlock()
        try hook?(self)
    }
}

private final class SharedLockProbingSecretStore: SecretStore, @unchecked Sendable {
    private let base: any SecretStore
    private let lockFileURL: URL
    private let onSharedLockObserved: () -> Void

    init(
        base: any SecretStore,
        lockFileURL: URL,
        onSharedLockObserved: @escaping () -> Void
    ) {
        self.base = base
        self.lockFileURL = lockFileURL
        self.onSharedLockObserved = onSharedLockObserved
    }

    func secret(named name: String) throws -> String? {
        let fd = open(lockFileURL.path, O_RDONLY | O_CLOEXEC)
        if fd >= 0 {
            let result = flock(fd, LOCK_EX | LOCK_NB)
            if result != 0 && errno == EWOULDBLOCK {
                onSharedLockObserved()
            } else if result == 0 {
                _ = flock(fd, LOCK_UN)
            }
            _ = close(fd)
        }
        return try base.secret(named: name)
    }

    func setSecret(_ value: String, named name: String) throws {
        try base.setSecret(value, named: name)
    }

    func deleteSecret(named name: String) throws {
        try base.deleteSecret(named: name)
    }
}

private struct UnexpectedStubProvider: LLMProvider {
    let providerName = "unexpected"

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        LLMResponse(candidates: [])
    }
}

private final class ConflictThenFailLoadStore: ProviderProfileStore, @unchecked Sendable {
    private let lock = NSLock()
    private let initialFile: ProviderProfilesFile
    private var shouldFailLoad = false

    init(initialFile: ProviderProfilesFile) {
        self.initialFile = initialFile
    }

    func loadProfiles() throws -> ProviderProfilesFile {
        lock.lock()
        let fail = shouldFailLoad
        lock.unlock()
        if fail {
            throw TestProfileStoreError(message: "corrupt after conflict")
        }
        return initialFile
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {}

    func transactProfiles(
        expectedRevision: UInt64,
        _ mutation: (ProviderProfilesFile) throws -> ProviderProfilesFile
    ) throws -> ProviderProfilesFile {
        lock.lock()
        shouldFailLoad = true
        lock.unlock()
        throw ProviderProfileStoreError.revisionConflict(expected: expectedRevision, actual: expectedRevision + 1)
    }
}

private final class LockedBoolFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Bool

    init(_ initial: Bool) {
        self.storage = initial
    }

    var value: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}

private struct TestProfileStoreError: LocalizedError {
    let message: String

    var errorDescription: String? {
        message
    }
}
