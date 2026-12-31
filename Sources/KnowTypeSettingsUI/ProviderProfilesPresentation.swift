import Foundation
import KnowTypeCore
import KnowTypeDesignSystem
import KnowTypeProviders

enum SettingsSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case overview
    case aiProvider
    case input
    case candidates
    case privacy
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview:
            SettingsLocalization.string("settings.section.overview")
        case .aiProvider:
            SettingsLocalization.string("settings.section.ai")
        case .input:
            SettingsLocalization.string("settings.section.input")
        case .candidates:
            SettingsLocalization.string("settings.section.candidates")
        case .privacy:
            SettingsLocalization.string("settings.section.privacy")
        case .advanced:
            SettingsLocalization.string("settings.section.advanced")
        }
    }

    var systemImage: String {
        switch self {
        case .overview:
            "checkmark.seal"
        case .aiProvider:
            "sparkles"
        case .input:
            "keyboard"
        case .candidates:
            "list.bullet.rectangle"
        case .privacy:
            "lock.shield"
        case .advanced:
            "wrench.and.screwdriver"
        }
    }

    var keywords: [String] {
        switch self {
        case .overview:
            ["概览", "首页", "状态", "安装", "可用", "Overview", "status"]
        case .aiProvider:
            ["AI", "续写", "服务", "Provider", "API Key", "模型", "连接", "Custom HTTP", "Base URL", "Header", "请求头"]
        case .input:
            ["输入", "输入体验", "标点", "符号", "前缀", "辅助功能", "光标", "Input", "punctuation", "Accessibility"]
        case .candidates:
            ["候选", "候选窗", "翻页", "快捷键", "Candidates", "panel"]
        case .privacy:
            ["隐私", "云端", "本地", "保护", "学习", "摘要", "清空", "ENV.md", "CORRECTION.md", "Privacy"]
        case .advanced:
            ["高级", "诊断", "安装", "签名", "日志", "Rime", "用户数据", "词库", "目录", "JSON", "Diagnostics", "logs"]
        }
    }
}

struct SettingsSidebarPresentation: Equatable, Sendable {
    var sections: [SettingsSection]

    init(searchText: String) {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            self.sections = SettingsSection.allCases
            return
        }

        self.sections = SettingsSection.allCases.filter { section in
            ([section.title] + section.keywords).contains { candidate in
                candidate.localizedCaseInsensitiveContains(query)
            }
        }
    }
}

struct SettingsSigningBadgePresentation: Equatable, Sendable {
    var label: String
    var text: String
    var tone: SettingsSigningTrustTone
}

struct SettingsOverviewCardPresentation: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var value: String
    var systemImage: String
    var tone: DesignSemanticTone
    var badge: SettingsSigningBadgePresentation?
}

struct SettingsOverviewPresentation: Equatable, Sendable {
    var title: String
    var subtitle: String
    var statusRows: [SettingsKeyValuePresentation]
    var statusCards: [SettingsOverviewCardPresentation]
    var signingBadge: SettingsSigningBadgePresentation?
    var providerLoadErrorMessage: String?
    var checkInstallActionLabel: String
    var configureAIActionLabel: String
    var openRimeUserFolderActionLabel: String
    var openLogsActionLabel: String

    init(
        profiles: [ProviderProfile],
        runtimePreferences: InputMethodRuntimePreferences,
        diagnosticsStatus: InstallationDiagnosticsStatus?,
        isPersistenceBlocked: Bool = false,
        providerLoadErrorMessage: String? = nil
    ) {
        self.title = SettingsLocalization.string("settings.overview.title")
        self.subtitle = SettingsLocalization.string("settings.overview.subtitle")
        self.checkInstallActionLabel = SettingsLocalization.string("settings.overview.action.checkInstall")
        self.configureAIActionLabel = SettingsLocalization.string("settings.overview.action.configureAI")
        self.openRimeUserFolderActionLabel = SettingsLocalization.string("settings.overview.action.openRimeUserFolder")
        self.openLogsActionLabel = SettingsLocalization.string("settings.overview.action.openLogs")

        let inputStatus: String
        let inputTone: DesignSemanticTone
        let resolvedSigningBadge: SettingsSigningBadgePresentation?
        if let diagnosticsStatus {
            switch diagnosticsStatus.bundleStatus {
            case .installed(let version):
                inputStatus = String(
                    format: SettingsLocalization.string("settings.overview.input.installed"),
                    version
                )
                inputTone = diagnosticsStatus.signingTrustTone == .error ? .danger : .verified
            case .missing:
                inputStatus = SettingsLocalization.string("settings.overview.input.needsCheck")
                inputTone = .warning
            }
            if diagnosticsStatus.bundleExists || diagnosticsStatus.codeSigning.signatureKind == .invalid {
                resolvedSigningBadge = SettingsSigningBadgePresentation(
                    label: SettingsLocalization.string("settings.diagnostics.install.signing"),
                    text: diagnosticsStatus.signingTrustSummary,
                    tone: diagnosticsStatus.signingTrustTone
                )
            } else {
                resolvedSigningBadge = nil
            }
        } else {
            inputStatus = SettingsLocalization.string("settings.overview.input.checking")
            inputTone = .neutral
            resolvedSigningBadge = nil
        }
        self.signingBadge = resolvedSigningBadge

        self.providerLoadErrorMessage = isPersistenceBlocked ? providerLoadErrorMessage : nil

        let activeProfile = profiles.first(where: \.isDefault)
        let aiStatus: String
        let aiTone: DesignSemanticTone
        if isPersistenceBlocked {
            aiStatus = SettingsLocalization.string("settings.overview.ai.loadFailed")
            aiTone = .danger
        } else if runtimePreferences.cloudContinuationEnabled {
            if let activeProfile {
                aiStatus = String(
                    format: SettingsLocalization.string("settings.overview.ai.enabled"),
                    activeProfile.displayName
                )
                aiTone = .aiAccent
            } else {
                aiStatus = SettingsLocalization.string("settings.overview.ai.needsService")
                aiTone = .warning
            }
        } else {
            aiStatus = SettingsLocalization.string("settings.overview.ai.disabled")
            aiTone = .neutral
        }

        let privacyStatus = runtimePreferences.cloudContinuationEnabled
            ? SettingsLocalization.string("settings.overview.privacy.cloudEnabled")
            : SettingsLocalization.string("settings.overview.privacy.localOnly")
        let privacyTone: DesignSemanticTone = runtimePreferences.cloudContinuationEnabled ? .info : .verified

        let inputLabel = SettingsLocalization.string("settings.overview.input")
        let aiLabel = SettingsLocalization.string("settings.overview.ai")
        let privacyLabel = SettingsLocalization.string("settings.overview.privacy")

        self.statusRows = [
            SettingsKeyValuePresentation(
                id: "overview.input",
                label: inputLabel,
                value: inputStatus
            ),
            SettingsKeyValuePresentation(
                id: "overview.ai",
                label: aiLabel,
                value: aiStatus
            ),
            SettingsKeyValuePresentation(
                id: "overview.privacy",
                label: privacyLabel,
                value: privacyStatus
            )
        ]

        self.statusCards = [
            SettingsOverviewCardPresentation(
                id: "overview.input",
                title: inputLabel,
                value: inputStatus,
                systemImage: "keyboard",
                tone: inputTone,
                badge: resolvedSigningBadge
            ),
            SettingsOverviewCardPresentation(
                id: "overview.ai",
                title: aiLabel,
                value: aiStatus,
                systemImage: "sparkles",
                tone: aiTone,
                badge: nil
            ),
            SettingsOverviewCardPresentation(
                id: "overview.privacy",
                title: privacyLabel,
                value: privacyStatus,
                systemImage: "lock.shield",
                tone: privacyTone,
                badge: nil
            )
        ]
    }
}

struct SettingsKeyValuePresentation: Equatable, Identifiable, Sendable {
    var id: String
    var label: String
    var value: String

    init(id: String? = nil, label: String, value: String) {
        self.id = id ?? label
        self.label = label
        self.value = value
    }
}

enum SettingsDirectoryOpener {
    static func prepareDirectoryForOpening(_ url: URL, fileManager: FileManager = .default) throws -> URL {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

extension ProviderKind {
    var settingsDisplayName: String {
        switch self {
        case .openAIChat:
            return SettingsLocalization.string("settings.provider.kind.openAIChat")
        case .openAIResponses:
            return SettingsLocalization.string("settings.provider.kind.openAIResponses")
        case .anthropicMessages:
            return SettingsLocalization.string("settings.provider.kind.anthropicMessages")
        case .geminiNative:
            return SettingsLocalization.string("settings.provider.kind.geminiNative")
        case .ollamaNative:
            return SettingsLocalization.string("settings.provider.kind.ollamaNative")
        case .customHTTP:
            return SettingsLocalization.string("settings.provider.kind.customHTTP")
        }
    }
}

enum CandidatePageSizeOption: Int, CaseIterable, Identifiable, Equatable, Sendable {
    case six = 6
    case nine = 9

    var id: Int { rawValue }

    static func normalized(from storedValue: Int) -> CandidatePageSizeOption {
        let clamped = InputMethodRuntimePreferences.clampedCandidatePageSize(storedValue)
        return clamped > InputMethodRuntimePreferences.adaptiveCandidatePageSize ? .nine : .six
    }

    static func effectiveSelection(
        storedValue: Int,
        layoutMode: CandidatePanelLayoutMode
    ) -> CandidatePageSizeOption {
        switch layoutMode {
        case .adaptive:
            return .six
        case .verticalPreferred:
            return normalized(from: storedValue)
        }
    }
}

struct ProviderProfileListItemPresentation: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var subtitle: String

    init(profile: ProviderProfile) {
        self.id = profile.id
        self.title = profile.displayName
        self.subtitle = profile.kind.settingsDisplayName
    }

    init(unsavedDraft draft: ProviderProfileDraft) {
        self.id = draft.id
        let trimmedName = draft.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseTitle = trimmedName.isEmpty ? draft.kind.settingsDisplayName : trimmedName
        let unsavedLabel = SettingsLocalization.string("settings.provider.unsavedDraft")
        self.title = "\(baseTitle) (\(unsavedLabel))"
        self.subtitle = draft.kind.settingsDisplayName
    }
}

struct ProviderProfileDraftPresentation: Equatable, Sendable {
    var displayNameFieldLabel: String
    var kindPickerLabel: String
    var baseURLFieldLabel: String
    var modelFieldLabel: String
    var timeoutLabel: String
    var defaultProviderLabel: String
    var showsCustomHTTPFields: Bool
    var customBodyTemplateLabel: String
    var customResponsePathLabel: String
    var secret: ProviderSecretPresentation

    init(draft: ProviderProfileDraft) {
        self.displayNameFieldLabel = SettingsLocalization.string("settings.provider.displayName")
        self.kindPickerLabel = SettingsLocalization.string("settings.provider.kind")
        self.baseURLFieldLabel = SettingsLocalization.string("settings.provider.baseURL")
        self.modelFieldLabel = SettingsLocalization.string("settings.provider.model")
        let clampedTimeoutSeconds: Int
        if draft.timeoutSeconds.isFinite {
            clampedTimeoutSeconds = Int(min(max(draft.timeoutSeconds, 0), 120))
        } else {
            clampedTimeoutSeconds = 0
        }
        self.timeoutLabel = String(
            format: SettingsLocalization.string("settings.provider.timeout"),
            Int64(clampedTimeoutSeconds)
        )
        self.defaultProviderLabel = SettingsLocalization.string("settings.provider.default")
        self.showsCustomHTTPFields = draft.kind == .customHTTP
        self.customBodyTemplateLabel = SettingsLocalization.string("settings.provider.customHTTP")
        self.customResponsePathLabel = SettingsLocalization.string("settings.provider.responsePath")
        self.secret = ProviderSecretPresentation(secretName: draft.secretName)
    }
}

struct ProviderSecretPresentation: Equatable, Sendable {
    var sectionTitle: String
    var apiKeyFieldPrompt: String
    var reference: SettingsKeyValuePresentation?
    var helpText: String

    init(secretName: String?) {
        self.sectionTitle = SettingsLocalization.string("settings.provider.apiKey")
        self.apiKeyFieldPrompt = SettingsLocalization.string("settings.provider.secretPrompt")
        self.reference = secretName.map {
            SettingsKeyValuePresentation(
                id: "provider.secretReference",
                label: SettingsLocalization.string("settings.provider.secretReference"),
                value: $0
            )
        }
        self.helpText = SettingsLocalization.string("settings.provider.secretHelp")
    }
}

struct ProviderConnectionStatusPresentation: Equatable, Sendable {
    var sectionTitle: String
    var testButtonLabel: String
    var showsProgress: Bool
    var message: ProviderStatusMessagePresentation?

    var isTesting: Bool {
        showsProgress
    }

    init(status: ProviderConnectionStatus) {
        self.sectionTitle = SettingsLocalization.string("settings.provider.connection")
        self.testButtonLabel = SettingsLocalization.string("settings.action.testConnection")
        switch status {
        case .idle:
            self.showsProgress = false
            self.message = nil
        case .testing:
            self.showsProgress = true
            self.message = nil
        case .success(let message):
            self.showsProgress = false
            self.message = ProviderStatusMessagePresentation(text: message, tone: .secondary)
        case .failure(let message):
            self.showsProgress = false
            self.message = ProviderStatusMessagePresentation(text: message, tone: .error)
        }
    }
}

struct ProviderStatusMessagePresentation: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        case secondary
        case error
    }

    var text: String
    var tone: Tone
}

struct ProviderValidationPresentation: Equatable, Sendable {
    var title: String
    var messages: [String]

    var isVisible: Bool {
        !messages.isEmpty
    }

    init(errors: [String]) {
        self.title = SettingsLocalization.string("settings.provider.validation")
        self.messages = errors
    }
}

struct ProviderLastErrorPresentation: Equatable, Sendable {
    var title: String
    var message: String?

    var isVisible: Bool {
        message != nil
    }

    init(message: String?) {
        self.title = SettingsLocalization.string("settings.provider.lastError")
        self.message = message
    }
}
