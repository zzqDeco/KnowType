import Foundation
import KnowTypeAI
import XCTest
@testable import KnowTypeCore
@testable import KnowTypeProviders
@testable import KnowTypeSettingsUI

final class ProviderProfilesPresentationTests: XCTestCase {
    func testSettingsSidebarUsesChineseNativeSectionsAndSearch() {
        let allSections = SettingsSidebarPresentation(searchText: "")

        XCTAssertEqual(
            allSections.sections.map(\.title),
            ["概览", "AI 续写", "输入体验", "候选窗", "隐私", "高级"]
        )
        XCTAssertEqual(SettingsSection.overview.systemImage, "checkmark.seal")
        XCTAssertEqual(SettingsSection.aiProvider.systemImage, "sparkles")
        XCTAssertEqual(SettingsSection.advanced.systemImage, "wrench.and.screwdriver")

        XCTAssertEqual(SettingsSidebarPresentation(searchText: "模型").sections, [.aiProvider])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Header").sections, [.aiProvider])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Rime").sections, [.advanced])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "词库").sections, [.advanced])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Base URL").sections, [.aiProvider])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Custom HTTP").sections, [.aiProvider])
        XCTAssertTrue(SettingsSidebarPresentation(searchText: "不存在").sections.isEmpty)
    }

    func testSettingsLocalizationLoadsSimplifiedChineseDirectly() throws {
        XCTAssertEqual(SettingsLocalization.string("settings.window.title"), "KnowType 设置")
        XCTAssertEqual(SettingsLocalization.string("settings.section.ai"), "AI 续写")
        XCTAssertEqual(SettingsLocalization.string("settings.action.testConnection"), "测试连接")
        XCTAssertEqual(SettingsLocalization.string("settings.input.widthShortcut"), "全半角切换快捷键")
        XCTAssertEqual(SettingsLocalization.string("settings.input.defaultWidth"), "默认字符宽度")
        XCTAssertEqual(SettingsLocalization.string("settings.input.section.accessibility"), "辅助功能（可选）")
        XCTAssertEqual(SettingsLocalization.string("settings.diagnostics.install.source.pkg"), "官方安装包 (.pkg)")
        XCTAssertEqual(SettingsLocalization.string("settings.provider.unsavedChanges"), "未保存更改")
        XCTAssertTrue(
            SettingsLocalization.string("settings.input.symbolPolicy.note")
                .contains("所有 App 中，中文模式跟随中文标点")
        )
        XCTAssertEqual(SettingsLocalization.string("settings.provider.clearAPIKey"), "清除 API Key")
        XCTAssertEqual(SettingsLocalization.string("settings.provider.delete"), "删除此配置")
        XCTAssertEqual(SettingsLocalization.string("settings.provider.recovery.reload"), "重新加载配置")
        XCTAssertEqual(SettingsLocalization.string("settings.provider.recovery.reset"), "备份并恢复默认配置")

        // Dead keys must not remain in Localizable.strings.
        XCTAssertEqual(SettingsLocalization.string("settings.input.symbol.chinese"), "settings.input.symbol.chinese")
        XCTAssertEqual(SettingsLocalization.string("settings.input.symbol.english"), "settings.input.symbol.english")

        // Unknown keys fall back to the key string itself.
        XCTAssertEqual(SettingsLocalization.string("settings.nonexistent.key"), "settings.nonexistent.key")

        // Dead en.lproj resource directory must be removed.
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let enLprojURL = rootURL.appendingPathComponent("Sources/KnowTypeSettingsUI/Resources/en.lproj")
        XCTAssertFalse(FileManager.default.fileExists(atPath: enLprojURL.path))
    }

    func testSettingsLocalizationResolvesFromProvidedBundle() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-settings-localization-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }

        let zhBundle = try makeLocalizationBundle(
            rootURL: temporaryDirectory,
            language: "zh-Hans",
            strings: #""settings.test.key" = "测试文案";"#
        )

        XCTAssertEqual(SettingsLocalization.string("settings.test.key", bundle: zhBundle), "测试文案")
        XCTAssertEqual(SettingsLocalization.string("settings.test.missing", bundle: zhBundle), "settings.test.missing")
        XCTAssertEqual(SettingsLocalization.string("settings.test.key", bundle: nil), "settings.test.key")
    }

    func testDebugInstallGuidanceContainsUserFacingStepsWithoutScriptPaths() {
        XCTAssertFalse(DebugInstallGuidance.steps.isEmpty)
        let ids = DebugInstallGuidance.steps.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for step in DebugInstallGuidance.steps {
            XCTAssertFalse(step.title.isEmpty)
            XCTAssertFalse(step.detail.isEmpty)
            XCTAssertFalse(step.detail.contains("./scripts/"))
            XCTAssertFalse(step.detail.contains("rollback-inputmethod.sh"))
            XCTAssertFalse(step.detail.contains("accepted-learning.sh"))
        }
    }

    func testOverviewPresentationUsesTypedBundleStatusAndShowsInstalledVersion() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-settings-overview-installed-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let bundle = temporaryDirectory.appendingPathComponent("Input Methods/KnowType.app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.knowtype.inputmethod.KnowType",
            "CFBundleShortVersionString": "0.3.0",
            "CFBundleVersion": "42",
            "ComponentInputModeDict": [
                "tsInputModeListKey": [
                    "com.knowtype.inputmethod.KnowType.Hans": [
                        "TISInputSourceID": "com.knowtype.inputmethod.KnowType.Hans",
                        "tsInputModeIsVisibleKey": true
                    ]
                ]
            ]
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appendingPathComponent("KnowTypeInputMethodApp")
        try Data("#!/bin/sh\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let frameworks = contents.appendingPathComponent("Frameworks", isDirectory: true)
        try FileManager.default.createDirectory(at: frameworks, withIntermediateDirectories: true)
        try Data().write(to: frameworks.appendingPathComponent("librime.1.dylib"))
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/rime-data", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/KnowType_KnowTypeSettingsUI.bundle", isDirectory: true),
            withIntermediateDirectories: true
        )

        let diagnostics = InstallationDiagnosticsStatus(
            applicationSupportURL: temporaryDirectory.appendingPathComponent("Application Support/KnowType", isDirectory: true),
            homeDirectoryURL: temporaryDirectory,
            inputMethodBundleURL: bundle,
            runningBundleURL: nil,
            systemInputMethodsURL: temporaryDirectory.appendingPathComponent("SystemInputMethods", isDirectory: true),
            codeSigningInspector: FixedOverviewCodeSigningInspector(
                section: .init(
                    signatureKind: .developerID,
                    teamIdentifier: "TEAM999",
                    authority: "Developer ID Application: KnowType (TEAM999)",
                    hardenedRuntime: true,
                    isValid: true
                )
            ),
            runtimePreferences: .standard
        )
        XCTAssertEqual(diagnostics.bundleStatus, .installed(version: "0.3.0 (42)"))

        let presentation = SettingsOverviewPresentation(
            profiles: [],
            runtimePreferences: .standard,
            diagnosticsStatus: diagnostics
        )

        XCTAssertEqual(presentation.statusRows.first { $0.id == "overview.input" }?.value, "已安装 0.3.0 (42)")
        XCTAssertEqual(
            presentation.signingBadge,
            SettingsSigningBadgePresentation(
                label: "代码签名",
                text: "官方签名版本 (Developer ID)",
                tone: .verified
            )
        )
        XCTAssertEqual(presentation.openRimeUserFolderActionLabel, "打开 Rime 用户目录")
        XCTAssertEqual(Set(presentation.statusRows.map(\.id)).count, presentation.statusRows.count)
    }

    func testOverviewPresentationShowsUserFacingStatusWithoutProviderInternals() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-settings-overview-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        let diagnostics = InstallationDiagnosticsStatus(
            applicationSupportURL: temporaryDirectory.appendingPathComponent("Application Support/KnowType", isDirectory: true),
            homeDirectoryURL: temporaryDirectory,
            inputMethodBundleURL: temporaryDirectory.appendingPathComponent("Input Methods/KnowType.app", isDirectory: true),
            runtimePreferences: .standard
        )
        let profile = ProviderProfile(
            id: "local",
            displayName: "本地代理",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "gpt-5.3-codex-spark",
            isDefault: true
        )
        let presentation = SettingsOverviewPresentation(
            profiles: [profile],
            runtimePreferences: .standard,
            diagnosticsStatus: diagnostics
        )

        XCTAssertEqual(presentation.title, "概览")
        XCTAssertNil(presentation.signingBadge)
        XCTAssertEqual(presentation.checkInstallActionLabel, "检查输入法状态")
        XCTAssertEqual(presentation.configureAIActionLabel, "配置 AI 续写")
        XCTAssertEqual(presentation.openRimeUserFolderActionLabel, "打开 Rime 用户目录")
        XCTAssertEqual(presentation.openLogsActionLabel, "打开日志")
        XCTAssertEqual(
            presentation.statusRows,
            [
                SettingsKeyValuePresentation(id: "overview.input", label: "输入法", value: "需要检查安装状态"),
                SettingsKeyValuePresentation(id: "overview.ai", label: "AI 续写", value: "已启用：本地代理"),
                SettingsKeyValuePresentation(id: "overview.privacy", label: "隐私", value: "云端续写开启，受保护输入仍只走本地")
            ]
        )
        let reflected = String(reflecting: presentation)
        XCTAssertFalse(reflected.contains("Base URL"))
        XCTAssertFalse(reflected.contains("Custom HTTP"))
        XCTAssertFalse(reflected.contains("API Key"))
    }

    func testOverviewPresentationUsesDefaultProfileForActiveAIStatus() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-settings-overview-default-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        let diagnostics = InstallationDiagnosticsStatus(
            applicationSupportURL: temporaryDirectory.appendingPathComponent("Application Support/KnowType", isDirectory: true),
            homeDirectoryURL: temporaryDirectory,
            inputMethodBundleURL: temporaryDirectory.appendingPathComponent("Input Methods/KnowType.app", isDirectory: true),
            runtimePreferences: .standard
        )
        let defaultProfile = ProviderProfile(
            id: "runtime-default",
            displayName: "当前运行服务",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "spark",
            isDefault: true
        )
        let editingProfile = ProviderProfile(
            id: "editing-only",
            displayName: "正在编辑的服务",
            kind: .customHTTP,
            baseURL: URL(string: "http://127.0.0.1:8318/complete")!,
            model: ""
        )

        let presentation = SettingsOverviewPresentation(
            profiles: [defaultProfile, editingProfile],
            runtimePreferences: .standard,
            diagnosticsStatus: diagnostics
        )

        XCTAssertEqual(
            presentation.statusRows.first { $0.id == "overview.ai" }?.value,
            "已启用：当前运行服务"
        )
    }

    func testOverviewPresentationRequiresExplicitDefaultProfileForActiveAIStatus() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-settings-overview-no-default-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        let diagnostics = InstallationDiagnosticsStatus(
            applicationSupportURL: temporaryDirectory.appendingPathComponent("Application Support/KnowType", isDirectory: true),
            homeDirectoryURL: temporaryDirectory,
            inputMethodBundleURL: temporaryDirectory.appendingPathComponent("Input Methods/KnowType.app", isDirectory: true),
            runtimePreferences: .standard
        )
        let profile = ProviderProfile(
            id: "configured-but-not-default",
            displayName: "未设默认",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "spark"
        )

        let presentation = SettingsOverviewPresentation(
            profiles: [profile],
            runtimePreferences: .standard,
            diagnosticsStatus: diagnostics
        )

        XCTAssertEqual(
            presentation.statusRows.first { $0.id == "overview.ai" }?.value,
            "已启用，尚未配置服务"
        )
    }

    func testSettingsDirectoryOpenerCreatesMissingDirectoriesBeforeOpening() throws {
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-settings-open-directory-\(UUID().uuidString)", isDirectory: true)
        let target = temporaryDirectory
            .appendingPathComponent("Library/Logs/KnowType", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let prepared = try SettingsDirectoryOpener.prepareDirectoryForOpening(target)

        XCTAssertEqual(prepared, target)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testListItemUsesSavedDisplayNameAndProviderKind() {
        let profile = ProviderProfile(
            id: "work",
            displayName: "Work OpenAI",
            kind: .openAIResponses,
            baseURL: URL(string: "https://api.openai.com")!,
            model: "gpt-4.1-mini"
        )

        let item = ProviderProfileListItemPresentation(profile: profile)

        XCTAssertEqual(item.id, "work")
        XCTAssertEqual(item.title, "Work OpenAI")
        XCTAssertEqual(item.subtitle, "OpenAI Responses")
    }

    func testProviderKindDisplayNamesCoverAllKindsWithoutRawSnakeCase() {
        XCTAssertEqual(ProviderKind.openAIChat.settingsDisplayName, "OpenAI Chat Completions")
        XCTAssertEqual(ProviderKind.openAIResponses.settingsDisplayName, "OpenAI Responses")
        XCTAssertEqual(ProviderKind.anthropicMessages.settingsDisplayName, "Anthropic Messages")
        XCTAssertEqual(ProviderKind.geminiNative.settingsDisplayName, "Google Gemini")
        XCTAssertEqual(ProviderKind.ollamaNative.settingsDisplayName, "Ollama 本地模型")
        XCTAssertEqual(ProviderKind.customHTTP.settingsDisplayName, "自定义 HTTP")
    }

    func testCandidatePageSizeNormalizationAndAdaptiveModeCap() {
        XCTAssertEqual(CandidatePageSizeOption.normalized(from: -1), .six)
        XCTAssertEqual(CandidatePageSizeOption.normalized(from: 1), .six)
        XCTAssertEqual(CandidatePageSizeOption.normalized(from: 6), .six)
        XCTAssertEqual(CandidatePageSizeOption.normalized(from: 7), .nine)
        XCTAssertEqual(CandidatePageSizeOption.normalized(from: 9), .nine)
        XCTAssertEqual(CandidatePageSizeOption.normalized(from: 99), .nine)

        XCTAssertEqual(
            CandidatePageSizeOption.effectiveSelection(storedValue: 9, layoutMode: .adaptive),
            .six
        )
        XCTAssertEqual(
            CandidatePageSizeOption.effectiveSelection(storedValue: 9, layoutMode: .verticalPreferred),
            .nine
        )
        XCTAssertEqual(
            CandidatePageSizeOption.effectiveSelection(storedValue: 7, layoutMode: .verticalPreferred),
            .nine
        )
        XCTAssertEqual(
            CandidatePageSizeOption.effectiveSelection(storedValue: 4, layoutMode: .verticalPreferred),
            .six
        )
    }

    func testProviderUserFacingErrorFormatterLocalizesErrorsWhilePreservingTechnicalDetails() {
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(for: ProviderError.httpStatus(401, "Unauthorized")),
            "服务返回 HTTP 401 错误：Unauthorized"
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(for: ProviderError.httpStatus(502, "  ")),
            "服务返回 HTTP 502 错误。"
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(for: ProviderError.invalidResponse("missing candidates")),
            "服务响应无效：missing candidates"
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(for: ProviderError.missingAPIKey),
            "此 provider 需要 API Key。"
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(for: ProviderError.invalidTemplate("bad json")),
            "自定义 HTTP 模板无效：bad json"
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(
                for: ProviderRateLimitError(statusCode: 429, retryAfterSeconds: 12.1, bodyByteCount: 0)
            ),
            "服务触发限流（HTTP 429），请在 13 秒后重试。"
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(
                for: ProviderProfileStoreError.unsupportedSchemaVersion(99)
            ),
            "不支持的配置文件格式版本（schemaVersion 99），请更新 KnowType 后重试。"
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(
                for: ProviderProfileStoreError.lockFailed(path: "/tmp/providers.v2.json.lock", code: 13)
            ),
            "无法锁定配置文件 /tmp/providers.v2.json.lock（errno 13）。"
        )
        #if canImport(Security)
        XCTAssertTrue(
            ProviderUserFacingErrorFormatter.message(for: KeychainError.osStatus(-25293))
                .contains("-25293")
        )
        XCTAssertEqual(
            ProviderUserFacingErrorFormatter.message(for: KeychainError.invalidUTF8Data),
            "钥匙串中保存的凭据数据格式无效（非有效 UTF-8）。"
        )
        #endif
        let urlError = URLError(
            .timedOut,
            userInfo: [NSURLErrorFailingURLStringErrorKey: "https://user:pass@api.example.com/v1?key=SECRET"]
        )
        let formattedURL = ProviderUserFacingErrorFormatter.message(for: urlError)
        XCTAssertTrue(formattedURL.contains("连接超时"))
        XCTAssertTrue(formattedURL.contains("https://api.example.com/v1"))
        XCTAssertFalse(formattedURL.contains("SECRET"))
        XCTAssertFalse(formattedURL.contains("user:pass"))
    }

    func testDraftPresentationShowsCustomHTTPFieldsOnlyForCustomProfiles() {
        let customProfile = ProviderProfile(
            id: "proxy",
            displayName: "Proxy",
            kind: .customHTTP,
            baseURL: URL(string: "https://proxy.example.com/complete")!,
            model: "",
            customBodyTemplate: #"{"request":{{request_json}}}"#,
            customResponsePath: "candidates"
        )
        var customDraft = ProviderProfileDraft(profile: customProfile)
        customDraft.timeoutSeconds = 37

        let customPresentation = ProviderProfileDraftPresentation(draft: customDraft)

        XCTAssertEqual(customPresentation.displayNameFieldLabel, "显示名称")
        XCTAssertEqual(customPresentation.kindPickerLabel, "Provider 类型")
        XCTAssertEqual(customPresentation.baseURLFieldLabel, "Base URL")
        XCTAssertEqual(customPresentation.modelFieldLabel, "模型")
        XCTAssertEqual(customPresentation.timeoutLabel, "超时：37 秒")
        XCTAssertEqual(customPresentation.defaultProviderLabel, "设为默认 provider")
        XCTAssertTrue(customPresentation.showsCustomHTTPFields)
        XCTAssertEqual(customPresentation.customBodyTemplateLabel, "Custom HTTP")
        XCTAssertEqual(customPresentation.customResponsePathLabel, "Response Path")

        let chatDraft = ProviderProfileDraft(
            profile: ProviderProfile(
                displayName: "Chat",
                kind: .openAIChat,
                baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
                model: ""
            )
        )

        XCTAssertFalse(ProviderProfileDraftPresentation(draft: chatDraft).showsCustomHTTPFields)
    }

    func testSecretPresentationLabelsSecretReferenceWithoutExposingTypedAPIKey() {
        var draft = ProviderProfileDraft(
            profile: ProviderProfile(
                id: "work",
                displayName: "Work",
                kind: .openAIChat,
                baseURL: URL(string: "https://api.openai.com")!,
                model: "gpt-4.1-mini",
                secretName: "knowtype.provider.work.apiKey"
            )
        )
        draft.apiKey = "sk-typed-secret"

        let presentation = ProviderProfileDraftPresentation(draft: draft)

        XCTAssertEqual(presentation.secret.sectionTitle, "API Key")
        XCTAssertEqual(presentation.secret.apiKeyFieldPrompt, "留空则保留现有 key")
        XCTAssertEqual(
            presentation.secret.reference,
            SettingsKeyValuePresentation(
                id: "provider.secretReference",
                label: "Secret 引用",
                value: "knowtype.provider.work.apiKey"
            )
        )
        XCTAssertTrue(presentation.secret.helpText.contains("钥匙串"))
        XCTAssertFalse(String(reflecting: presentation).contains("sk-typed-secret"))
    }

    func testConnectionStatusPresentationMapsProgressSuccessAndFailure() {
        let idle = ProviderConnectionStatusPresentation(status: .idle)
        XCTAssertEqual(idle.sectionTitle, "连接")
        XCTAssertEqual(idle.testButtonLabel, "测试连接")
        XCTAssertFalse(idle.showsProgress)
        XCTAssertFalse(idle.isTesting)
        XCTAssertNil(idle.message)

        let testing = ProviderConnectionStatusPresentation(status: .testing)
        XCTAssertTrue(testing.showsProgress)
        XCTAssertTrue(testing.isTesting)
        XCTAssertNil(testing.message)

        let success = ProviderConnectionStatusPresentation(status: .success("Connected to openai_chat."))
        XCTAssertFalse(success.showsProgress)
        XCTAssertEqual(
            success.message,
            ProviderStatusMessagePresentation(text: "Connected to openai_chat.", tone: .secondary)
        )

        let failure = ProviderConnectionStatusPresentation(status: .failure("Timed out."))
        XCTAssertFalse(failure.showsProgress)
        XCTAssertEqual(
            failure.message,
            ProviderStatusMessagePresentation(text: "Timed out.", tone: .error)
        )
    }

    func testValidationAndLastErrorPresentationsControlSectionVisibility() {
        let emptyValidation = ProviderValidationPresentation(errors: [])
        XCTAssertFalse(emptyValidation.isVisible)
        XCTAssertEqual(emptyValidation.title, "校验")

        let validation = ProviderValidationPresentation(errors: ["模型不能为空。"])
        XCTAssertTrue(validation.isVisible)
        XCTAssertEqual(validation.messages, ["模型不能为空。"])

        let emptyError = ProviderLastErrorPresentation(message: nil)
        XCTAssertFalse(emptyError.isVisible)
        XCTAssertNil(emptyError.message)

        let error = ProviderLastErrorPresentation(message: "save failed")
        XCTAssertTrue(error.isVisible)
        XCTAssertEqual(error.title, "最近错误")
        XCTAssertEqual(error.message, "save failed")
    }

    func testOverviewPresentationShowsCheckingStateWhenDiagnosticsStatusIsNil() {
        let presentation = SettingsOverviewPresentation(
            profiles: [],
            runtimePreferences: .standard,
            diagnosticsStatus: nil
        )

        XCTAssertEqual(
            presentation.statusRows.first { $0.id == "overview.input" }?.value,
            "正在检查..."
        )
    }

    func testUnsavedDraftListItemPresentationIncludesLocalizedUnsavedLabel() {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .openAIResponses))
        draft.displayName = "Draft Responses"

        let presentation = ProviderProfileListItemPresentation(unsavedDraft: draft)
        XCTAssertEqual(presentation.id, draft.id)
        XCTAssertEqual(presentation.title, "Draft Responses (未保存)")
        XCTAssertEqual(presentation.subtitle, "OpenAI Responses")

        draft.displayName = "   "
        let fallbackPresentation = ProviderProfileListItemPresentation(unsavedDraft: draft)
        XCTAssertEqual(fallbackPresentation.title, "OpenAI Responses (未保存)")
    }

    func testOverviewPresentationSurfacesPersistenceBlockedError() {
        let presentation = SettingsOverviewPresentation(
            profiles: [],
            runtimePreferences: .standard,
            diagnosticsStatus: nil,
            isPersistenceBlocked: true,
            providerLoadErrorMessage: "corrupt file"
        )

        XCTAssertEqual(presentation.statusRows.first { $0.id == "overview.ai" }?.value, "配置加载失败")
        XCTAssertEqual(presentation.providerLoadErrorMessage, "corrupt file")
    }

    func testDraftPresentationClampsNonFiniteAndLargeTimeoutsSafely() {
        var draft = ProviderProfileDraft(profile: ProviderProfileTemplates.defaultProfile(kind: .ollamaNative))

        draft.timeoutSeconds = .nan
        XCTAssertEqual(ProviderProfileDraftPresentation(draft: draft).timeoutLabel, "超时：0 秒")

        draft.timeoutSeconds = .infinity
        XCTAssertEqual(ProviderProfileDraftPresentation(draft: draft).timeoutLabel, "超时：0 秒")

        draft.timeoutSeconds = 1e20
        XCTAssertEqual(ProviderProfileDraftPresentation(draft: draft).timeoutLabel, "超时：120 秒")
    }

    func testPrivacyLocalizationMatchesSecretOnlyCloudFiltering() {
        let note = SettingsLocalization.string("settings.privacy.cloudFiltering.note")
        XCTAssertTrue(note.contains("高置信度密钥"))
        XCTAssertTrue(note.contains("不会拦截普通 URL"))
        XCTAssertTrue(note.contains("Terminal"))
    }
}

private struct FixedOverviewCodeSigningInspector: BundleCodeSigningInspecting {
    let section: InstallationDiagnosticsSnapshot.CodeSigningSection

    func inspect(bundleURL _: URL) -> InstallationDiagnosticsSnapshot.CodeSigningSection {
        section
    }
}

private func makeLocalizationBundle(
    rootURL: URL,
    language: String,
    strings: String
) throws -> Bundle {
    let bundleURL = rootURL.appendingPathComponent("\(language).lproj", isDirectory: true)
    try FileManager.default.createDirectory(at: bundleURL, withIntermediateDirectories: true)
    try strings.write(
        to: bundleURL.appendingPathComponent("Localizable.strings"),
        atomically: true,
        encoding: .utf8
    )
    return try XCTUnwrap(Bundle(url: bundleURL))
}
