import Foundation
import XCTest
@testable import KnowTypeCore
@testable import KnowTypeProviders
@testable import KnowTypeSettingsUI

final class ProviderProfilesPresentationTests: XCTestCase {
    func testSettingsSidebarUsesChineseNativeSectionsAndSearch() {
        let allSections = SettingsSidebarPresentation(searchText: "")

        XCTAssertEqual(
            allSections.sections.map(\.title),
            ["概览", "AI 续写", "输入体验", "候选窗", "词库", "隐私", "高级"]
        )
        XCTAssertEqual(SettingsSection.overview.systemImage, "checkmark.seal")
        XCTAssertEqual(SettingsSection.aiProvider.systemImage, "sparkles")
        XCTAssertEqual(SettingsSection.advanced.systemImage, "wrench.and.screwdriver")

        XCTAssertEqual(SettingsSidebarPresentation(searchText: "模型").sections, [.aiProvider])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Header").sections, [.aiProvider])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Rime").sections, [.lexicons])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Base URL").sections, [.aiProvider])
        XCTAssertEqual(SettingsSidebarPresentation(searchText: "Custom HTTP").sections, [.aiProvider])
        XCTAssertTrue(SettingsSidebarPresentation(searchText: "不存在").sections.isEmpty)
    }

    func testSettingsLocalizationLoadsSimplifiedChineseDirectly() throws {
        XCTAssertEqual(SettingsLocalization.string("settings.window.title"), "KnowType 设置")
        XCTAssertEqual(SettingsLocalization.string("settings.section.ai"), "AI 续写")
        XCTAssertEqual(SettingsLocalization.string("settings.action.testConnection"), "测试连接")
        XCTAssertEqual(SettingsLocalization.string("settings.input.symbol.chinese"), "中文标点")
        XCTAssertEqual(SettingsLocalization.string("settings.input.symbol.english"), "英文标点")
        XCTAssertEqual(SettingsLocalization.string("settings.input.widthShortcut"), "全半角切换快捷键")
        XCTAssertEqual(SettingsLocalization.string("settings.input.defaultWidth"), "默认字符宽度")
        XCTAssertTrue(
            SettingsLocalization.string("settings.input.symbolPolicy.note")
                .contains("所有 App 中，中文模式跟随中文标点")
        )
        XCTAssertEqual(SettingsLocalization.string("settings.provider.clearAPIKey"), "清除 API Key")
        XCTAssertEqual(SettingsLocalization.string("settings.provider.delete"), "删除此配置")
        XCTAssertEqual(SettingsLocalization.string("settings.provider.recovery.reload"), "重新加载配置")
        XCTAssertEqual(SettingsLocalization.string("settings.provider.recovery.reset"), "备份并恢复默认配置")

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

    func testSettingsViewsAreSplitAndFollowSwiftUIHygiene() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let settingsUIDir = rootURL.appendingPathComponent("Sources/KnowTypeSettingsUI")

        let rootViewSource = try String(contentsOf: settingsUIDir.appendingPathComponent("KnowTypeSettingsRootView.swift"), encoding: .utf8)
        let profilesViewSource = try String(contentsOf: settingsUIDir.appendingPathComponent("ProviderProfilesView.swift"), encoding: .utf8)
        let overviewSource = try String(contentsOf: settingsUIDir.appendingPathComponent("OverviewSettingsView.swift"), encoding: .utf8)
        let aiSource = try String(contentsOf: settingsUIDir.appendingPathComponent("AISettingsView.swift"), encoding: .utf8)
        let inputSource = try String(contentsOf: settingsUIDir.appendingPathComponent("InputExperienceSettingsView.swift"), encoding: .utf8)
        let lexiconSource = try String(contentsOf: settingsUIDir.appendingPathComponent("LexiconSettingsView.swift"), encoding: .utf8)
        let diagnosticsSource = try String(contentsOf: settingsUIDir.appendingPathComponent("AdvancedDiagnosticsSettingsView.swift"), encoding: .utf8)

        let allViewSources = [
            rootViewSource,
            profilesViewSource,
            overviewSource,
            aiSource,
            inputSource,
            lexiconSource,
            diagnosticsSource
        ].joined(separator: "\n")

        // No @StateObject(wrappedValue:) mixing with injected view models.
        XCTAssertFalse(rootViewSource.contains("StateObject(wrappedValue:"))
        XCTAssertFalse(profilesViewSource.contains("StateObject(wrappedValue:"))
        XCTAssertTrue(profilesViewSource.contains("@ObservedObject private var viewModel: ProviderProfilesViewModel"))
        XCTAssertTrue(profilesViewSource.contains("@ObservedObject private var lexiconViewModel: LexiconSettingsViewModel"))
        XCTAssertTrue(profilesViewSource.contains("@ObservedObject private var inputModeViewModel: InputModePreferencesViewModel"))
        XCTAssertTrue(profilesViewSource.contains("@ObservedObject private var runtimePreferencesViewModel: RuntimePreferencesViewModel"))

        // No ForEach(..., id: \.label) anti-pattern anywhere in Settings UI views.
        XCTAssertFalse(allViewSources.contains(#"id: \.label"#))

        // No developer ./scripts/ commands rendered in Settings UI views.
        XCTAssertFalse(allViewSources.contains("./scripts/"))
        XCTAssertFalse(allViewSources.contains("acceptedLearningCommands"))
        XCTAssertFalse(allViewSources.contains("rollbackCommand"))
        XCTAssertFalse(allViewSources.contains("DebugInstallGuidance.commands"))

        // Detail views do not clobber window title and default section is overview.
        XCTAssertFalse(allViewSources.contains(".navigationTitle(selectedSection.title)"))
        XCTAssertTrue(profilesViewSource.contains("@State private var selectedSection: SettingsSection = .overview"))
        XCTAssertTrue(inputSource.contains("SettingsForm(title: SettingsSection.input.title)"))

        // Core AI configuration is promoted out of collapsed advancedServiceConfig drawer.
        XCTAssertFalse(aiSource.contains("settings.provider.advancedServiceConfig"))
        XCTAssertTrue(aiSource.contains("DisclosureGroup(settingsString(\"settings.provider.advancedParams\"))"))
        XCTAssertTrue(aiSource.contains("ProviderHeadersEditor("))
        XCTAssertTrue(aiSource.contains("viewModel.deleteSelectedProfile()"))
        XCTAssertTrue(aiSource.contains("viewModel.clearAPIKey()"))
        XCTAssertTrue(aiSource.contains("viewModel.reloadProfiles()"))
        XCTAssertTrue(aiSource.contains("viewModel.resetToDefaultProfiles()"))

        // Saved service and draft connection tests stay separated.
        XCTAssertTrue(aiSource.contains("await viewModel.testSavedProfileConnection()"))
        XCTAssertTrue(aiSource.contains("await viewModel.testDraftConnection()"))
        XCTAssertTrue(aiSource.contains("ProviderConnectionStatusPresentation(status: viewModel.savedConnectionStatus)"))
        XCTAssertTrue(aiSource.contains("ProviderConnectionStatusPresentation(status: viewModel.draftConnectionStatus)"))
        XCTAssertFalse(aiSource.contains("viewModel.connectionStatus"))

        // Async lexicon loading is triggered via .task, not synchronous init.
        XCTAssertTrue(lexiconSource.contains("await viewModel.refreshIfNeeded()"))
        XCTAssertTrue(overviewSource.contains("lexiconViewModel.refreshIfNeeded()"))
        XCTAssertTrue(overviewSource.contains("diagnosticsViewModel.refreshIfNeeded()"))
        XCTAssertTrue(diagnosticsSource.contains("SettingsForm(title: SettingsSection.advanced.title"))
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
            "CFBundleVersion": "42"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))

        let diagnostics = InstallationDiagnosticsStatus(
            applicationSupportURL: temporaryDirectory.appendingPathComponent("Application Support/KnowType", isDirectory: true),
            homeDirectoryURL: temporaryDirectory,
            inputMethodBundleURL: bundle,
            preferencePaneURL: temporaryDirectory.appendingPathComponent("PreferencePanes/KnowType.prefPane", isDirectory: true),
            runtimePreferences: .standard
        )
        XCTAssertEqual(diagnostics.bundleStatus, .installed(version: "0.3.0 (42)"))

        let presentation = SettingsOverviewPresentation(
            profiles: [],
            selectedProfileID: nil,
            runtimePreferences: .standard,
            totalLoadedEntryCount: 0,
            isLoadingLexicons: true,
            diagnosticsStatus: diagnostics
        )

        XCTAssertEqual(presentation.statusRows.first { $0.id == "overview.input" }?.value, "已安装 0.3.0 (42)")
        XCTAssertEqual(presentation.statusRows.first { $0.id == "overview.lexicon" }?.value, "正在载入词库...")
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
            preferencePaneURL: temporaryDirectory.appendingPathComponent("PreferencePanes/KnowType.prefPane", isDirectory: true),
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
            selectedProfileID: profile.id,
            runtimePreferences: .standard,
            totalLoadedEntryCount: 123,
            diagnosticsStatus: diagnostics
        )

        XCTAssertEqual(presentation.title, "概览")
        XCTAssertEqual(presentation.checkInstallActionLabel, "检查输入法状态")
        XCTAssertEqual(presentation.configureAIActionLabel, "配置 AI 续写")
        XCTAssertEqual(presentation.manageLexiconActionLabel, "管理词库")
        XCTAssertEqual(presentation.openLogsActionLabel, "打开日志")
        XCTAssertEqual(
            presentation.statusRows,
            [
                SettingsKeyValuePresentation(id: "overview.input", label: "输入法", value: "需要检查安装状态"),
                SettingsKeyValuePresentation(id: "overview.ai", label: "AI 续写", value: "已启用：本地代理"),
                SettingsKeyValuePresentation(id: "overview.lexicon", label: "词库", value: "已载入 123 条词条"),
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
            preferencePaneURL: temporaryDirectory.appendingPathComponent("PreferencePanes/KnowType.prefPane", isDirectory: true),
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
            selectedProfileID: editingProfile.id,
            runtimePreferences: .standard,
            totalLoadedEntryCount: 0,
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
            preferencePaneURL: temporaryDirectory.appendingPathComponent("PreferencePanes/KnowType.prefPane", isDirectory: true),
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
            selectedProfileID: profile.id,
            runtimePreferences: .standard,
            totalLoadedEntryCount: 0,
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
        XCTAssertEqual(item.subtitle, "openai_responses")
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
            selectedProfileID: nil,
            runtimePreferences: .standard,
            totalLoadedEntryCount: 0,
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
        XCTAssertEqual(presentation.subtitle, "openai_responses")

        draft.displayName = "   "
        let fallbackPresentation = ProviderProfileListItemPresentation(unsavedDraft: draft)
        XCTAssertEqual(fallbackPresentation.title, "openai_responses (未保存)")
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
