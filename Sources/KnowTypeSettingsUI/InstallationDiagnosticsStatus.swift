import Combine
import Foundation
import KnowTypeAI
import KnowTypeCore
import KnowTypeProviders

@MainActor
final class InstallationDiagnosticsViewModel: ObservableObject {
    typealias Loader = @Sendable () async -> InstallationDiagnosticsStatus

    @Published private(set) var status: InstallationDiagnosticsStatus?
    @Published private(set) var isLoading: Bool = false

    private let loader: Loader
    private var loadGeneration: UInt64 = 0
    private var activeTask: Task<Void, Never>?

    init(
        loader: @escaping Loader = { InstallationDiagnosticsStatus() }
    ) {
        self.loader = loader
    }

    deinit {
        activeTask?.cancel()
    }

    func refreshIfNeeded() async {
        guard status == nil else {
            return
        }
        if let activeTask {
            await activeTask.value
            return
        }
        await refresh()
    }

    func triggerRefresh() {
        _ = startRefreshTask()
    }

    func refresh() async {
        let task = startRefreshTask()
        await task.value
    }

    private func startRefreshTask() -> Task<Void, Never> {
        loadGeneration &+= 1
        let generation = loadGeneration
        activeTask?.cancel()
        isLoading = true

        let loader = self.loader
        let task = Task { @MainActor [weak self] in
            let detachedTask = Task.detached(priority: .utility) {
                await loader()
            }
            let loadedStatus = await withTaskCancellationHandler {
                await detachedTask.value
            } onCancel: {
                detachedTask.cancel()
            }
            guard let self, generation == self.loadGeneration else {
                return
            }
            self.activeTask = nil
            self.status = loadedStatus
            self.isLoading = false
        }
        activeTask = task
        return task
    }
}

enum InstallationBundleStatus: Equatable, Sendable {
    case installed(version: String)
    case missing
}

enum SettingsSigningTrustTone: Equatable, Sendable {
    case verified
    case info
    case warning
    case error
}

struct InstallationDiagnosticsStatus: Equatable, Sendable {
    var snapshot: InstallationDiagnosticsSnapshot
    var bundleStatus: InstallationBundleStatus
    var bundleExists: Bool
    var codeSigning: InstallationDiagnosticsSnapshot.CodeSigningSection
    var signingTrustSummary: String
    var signingTrustTone: SettingsSigningTrustTone
    var accessibilityTrusted: Bool
    var duplicateBundlePaths: [String]
    var failures: [String]
    var warnings: [String]
    var installRows: [SettingsKeyValuePresentation]
    var runtimeRows: [SettingsKeyValuePresentation]
    var aiRows: [SettingsKeyValuePresentation]
    var userDataRows: [SettingsKeyValuePresentation]
    var acceptedLearningRows: [SettingsKeyValuePresentation]
    var acceptedFeedbackRows: [SettingsKeyValuePresentation]
    var backupRows: [SettingsKeyValuePresentation]

    init(
        fileManager: FileManager = .default,
        applicationSupportURL: URL? = nil,
        homeDirectoryURL: URL? = nil,
        inputMethodBundleURL: URL? = nil,
        runningBundleURL: URL? = InstallationDiagnosticsSnapshot.defaultRunningBundleURL(),
        systemInputMethodsURL: URL? = nil,
        codeSigningInspector: any BundleCodeSigningInspecting = SecurityBundleCodeSigningInspector(),
        accessibilityTrusted: Bool? = nil,
        runtimePreferences: InputMethodRuntimePreferences = UserDefaultsInputMethodRuntimePreferenceStore.defaultStore().loadPreferences()
    ) {
        let snapshot = InstallationDiagnosticsSnapshot.collect(
            fileManager: fileManager,
            homeDirectoryURL: homeDirectoryURL,
            applicationSupportURL: applicationSupportURL,
            inputMethodBundleURL: inputMethodBundleURL,
            runningBundleURL: runningBundleURL,
            systemInputMethodsURL: systemInputMethodsURL,
            codeSigningInspector: codeSigningInspector,
            accessibilityTrusted: accessibilityTrusted
        )
        self.init(snapshot: snapshot, runtimePreferences: runtimePreferences)
    }

    init(
        snapshot: InstallationDiagnosticsSnapshot,
        runtimePreferences: InputMethodRuntimePreferences
    ) {
        self.snapshot = snapshot
        self.bundleExists = snapshot.bundle.exists
        self.codeSigning = snapshot.codeSigning
        self.accessibilityTrusted = snapshot.accessibilityTrusted
        self.duplicateBundlePaths = snapshot.bundle.duplicateBundlePaths

        let signingDisplay = Self.signingTrustDisplay(snapshot.codeSigning)
        self.signingTrustSummary = signingDisplay.text
        self.signingTrustTone = signingDisplay.tone

        if snapshot.bundle.exists,
           snapshot.bundle.executableExists,
           snapshot.failures.isEmpty,
           let versionBuild = snapshot.bundle.versionBuild {
            bundleStatus = .installed(version: versionBuild)
        } else {
            bundleStatus = .missing
        }
        failures = snapshot.failures.map(Self.localizedFailureMessage(for:))
        warnings = snapshot.warnings.map(Self.localizedWarningMessage(for:))

        let installState = snapshot.install.state
        var resolvedInstallRows = [
            Self.row("settings.diagnostics.install.version", snapshot.bundle.versionBuild ?? Self.missing()),
            Self.row("settings.diagnostics.install.signing", signingDisplay.text)
        ]
        if let teamIdentifier = snapshot.codeSigning.teamIdentifier, !teamIdentifier.isEmpty {
            resolvedInstallRows.append(
                Self.row("settings.diagnostics.install.teamIdentifier", teamIdentifier)
            )
        }
        resolvedInstallRows.append(contentsOf: [
            Self.row("settings.diagnostics.install.source", Self.installSourceDisplay(installState?.source)),
            Self.row("settings.diagnostics.install.commit", installState?.gitCommit ?? Self.missing()),
            Self.row("settings.diagnostics.install.tag", installState?.gitTag ?? Self.missing()),
            Self.row("settings.diagnostics.install.manifest", installState?.releaseManifestDigest ?? Self.missing()),
            Self.row("settings.diagnostics.install.installedAt", installState?.installedAt ?? Self.missing()),
            Self.row("settings.diagnostics.install.path", snapshot.bundle.path)
        ])
        if !snapshot.bundle.duplicateBundlePaths.isEmpty {
            resolvedInstallRows.append(
                Self.row(
                    "settings.diagnostics.install.duplicatePaths",
                    snapshot.bundle.duplicateBundlePaths.joined(separator: " / ")
                )
            )
        }
        installRows = resolvedInstallRows

        runtimeRows = [
            Self.row("settings.diagnostics.runtime.bundle", Self.exists(snapshot.bundle.exists)),
            Self.row("settings.diagnostics.runtime.executable", Self.exists(snapshot.bundle.executableExists)),
            Self.row("settings.diagnostics.runtime.rimeDylib", Self.exists(snapshot.rime.dylibExists)),
            Self.row("settings.diagnostics.runtime.rimeData", Self.exists(snapshot.rime.dataExists)),
            Self.row("settings.diagnostics.runtime.rimeUserData", snapshot.rime.userDataPath),
            Self.row(
                "settings.diagnostics.runtime.accessibility",
                SettingsLocalization.string(
                    snapshot.accessibilityTrusted
                        ? "settings.input.accessibility.trusted"
                        : "settings.input.accessibility.notTrusted"
                )
            )
        ]

        aiRows = [
            Self.row("settings.diagnostics.ai.cloud", runtimePreferences.cloudContinuationEnabled ? Self.enabled() : Self.disabled()),
            Self.row("settings.diagnostics.ai.provider", snapshot.ai.defaultProfile?.formattedSummary ?? Self.missing()),
            Self.row("settings.diagnostics.ai.storage", Self.providerStorageDisplay(snapshot.ai.storageState))
        ]

        userDataRows = [
            Self.fileRow("settings.diagnostics.userData.lexicalJSON", snapshot.userData.lexicalProfile),
            Self.fileRow("settings.diagnostics.userData.env", snapshot.userData.environmentDocument),
            Self.fileRow("settings.diagnostics.userData.correction", snapshot.userData.correctionDocument),
            Self.fileRow("settings.diagnostics.userData.lexicalMarkdown", snapshot.userData.lexicalProfileMirror)
        ]

        let learning = snapshot.userData.acceptedLearning
        let learningSummaryState = Self.summaryStateDisplay(
            recordCount: learning.history.recordCount,
            historyReadError: learning.history.readError,
            summaryExists: learning.summary.exists,
            isCurrent: learning.summary.isCurrentWithHistory
        )
        acceptedLearningRows = [
            Self.row(
                "settings.diagnostics.acceptedLearning.records",
                learning.history.readError == nil ? "\(learning.history.recordCount)" : Self.unreadable()
            ),
            Self.row("settings.diagnostics.acceptedLearning.summary", learningSummaryState),
            Self.row("settings.diagnostics.acceptedLearning.generatedAt", learning.summary.generatedAt ?? Self.missing()),
            Self.row("settings.diagnostics.acceptedLearning.terms", "\(learning.summary.termCount)"),
            Self.row("settings.diagnostics.acceptedLearning.recentCommits", "\(learning.summary.recentCommitCount)"),
            Self.row(
                "settings.diagnostics.acceptedLearning.lexicalInjected",
                SettingsLocalization.string(learning.lexicalProfile.containsAcceptedAISummary ? "settings.diagnostics.status.yes" : "settings.diagnostics.status.no")
            )
        ]

        let feedback = learning.feedback
        let feedbackSummaryState = Self.summaryStateDisplay(
            recordCount: feedback.history.recordCount,
            historyReadError: feedback.history.readError,
            summaryExists: feedback.summary.exists,
            isCurrent: feedback.summary.isCurrentWithHistory
        )
        acceptedFeedbackRows = [
            Self.row(
                "settings.diagnostics.acceptedFeedback.records",
                feedback.history.readError == nil ? "\(feedback.history.recordCount)" : Self.unreadable()
            ),
            Self.row("settings.diagnostics.acceptedFeedback.summary", feedbackSummaryState),
            Self.row("settings.diagnostics.acceptedFeedback.generatedAt", feedback.summary.generatedAt ?? Self.missing()),
            Self.row("settings.diagnostics.acceptedFeedback.strong", "\(feedback.summary.strongCount)"),
            Self.row("settings.diagnostics.acceptedFeedback.avoidTerms", "\(feedback.summary.avoidTermCount)"),
            Self.row("settings.diagnostics.acceptedFeedback.mirror", Self.exists(feedback.mirror.exists))
        ]

        backupRows = [
            Self.row("settings.diagnostics.backup.count", "\(snapshot.backups.count)"),
            Self.row("settings.diagnostics.backup.latest", snapshot.backups.latest?.backupID ?? Self.missing()),
            Self.row("settings.diagnostics.backup.version", snapshot.backups.latest?.versionBuild ?? Self.missing()),
            Self.row("settings.diagnostics.backup.path", snapshot.backups.root)
        ]
    }

    private static func row(_ key: String, _ value: String) -> SettingsKeyValuePresentation {
        SettingsKeyValuePresentation(
            id: key,
            label: SettingsLocalization.string(key),
            value: value
        )
    }

    private static func fileRow(
        _ key: String,
        _ status: InstallationDiagnosticsSnapshot.FileStatus
    ) -> SettingsKeyValuePresentation {
        guard status.exists else {
            return Self.row(key, Self.missing())
        }
        return Self.row(key, status.mtimeISO8601 ?? Self.exists(true))
    }

    private static func summaryStateDisplay(
        recordCount: Int,
        historyReadError: String?,
        summaryExists: Bool,
        isCurrent: Bool
    ) -> String {
        if historyReadError != nil {
            return Self.unreadable()
        }
        if isCurrent {
            return SettingsLocalization.string("settings.diagnostics.acceptedLearning.summary.current")
        }
        if !summaryExists, recordCount > 0 {
            return Self.missing()
        }
        return SettingsLocalization.string("settings.diagnostics.acceptedLearning.summary.stale")
    }

    private static func providerStorageDisplay(
        _ state: InstallationDiagnosticsSnapshot.ProviderStorageState
    ) -> String {
        let key: String
        switch state {
        case .canonical:
            key = "settings.diagnostics.ai.storage.canonical"
        case .legacyDiverged:
            key = "settings.diagnostics.ai.storage.legacyDiverged"
        case .legacyUnmigrated:
            key = "settings.diagnostics.ai.storage.legacyUnmigrated"
        case .missing:
            key = "settings.diagnostics.ai.storage.missing"
        }
        return SettingsLocalization.string(key)
    }

    private static func exists(_ value: Bool) -> String {
        SettingsLocalization.string(value ? "settings.diagnostics.status.exists" : "settings.diagnostics.status.missing")
    }

    private static func enabled() -> String {
        SettingsLocalization.string("settings.diagnostics.status.enabled")
    }

    private static func disabled() -> String {
        SettingsLocalization.string("settings.diagnostics.status.disabled")
    }

    private static func missing() -> String {
        SettingsLocalization.string("settings.diagnostics.status.missing")
    }

    private static func unreadable() -> String {
        SettingsLocalization.string("settings.diagnostics.status.unreadable")
    }

    func formattedDiagnosticsJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(snapshot)
        return String(decoding: data, as: UTF8.self)
    }

    static func signingTrustDisplay(
        _ codeSigning: InstallationDiagnosticsSnapshot.CodeSigningSection
    ) -> (text: String, tone: SettingsSigningTrustTone) {
        switch codeSigning.signatureKind {
        case .invalid:
            return (SettingsLocalization.string("settings.diagnostics.signing.invalid"), .error)
        case .developerID:
            guard codeSigning.isValid else {
                return (SettingsLocalization.string("settings.diagnostics.signing.invalid"), .error)
            }
            if codeSigning.hardenedRuntime {
                return (SettingsLocalization.string("settings.diagnostics.signing.developerID"), .verified)
            }
            return (SettingsLocalization.string("settings.diagnostics.signing.developerIDNoHardenedRuntime"), .warning)
        case .appleDevelopment:
            guard codeSigning.isValid else {
                return (SettingsLocalization.string("settings.diagnostics.signing.invalid"), .error)
            }
            return (SettingsLocalization.string("settings.diagnostics.signing.appleDevelopment"), .info)
        case .adHoc, .unsigned:
            return (SettingsLocalization.string("settings.diagnostics.signing.unsignedOrAdHoc"), .warning)
        }
    }

    static func localizedFailureMessage(for code: String) -> String {
        let key: String
        switch code {
        case "bundle_missing":
            key = "settings.diagnostics.failure.bundleMissing"
        case "executable_missing":
            key = "settings.diagnostics.failure.executableMissing"
        case "info_plist_missing":
            key = "settings.diagnostics.failure.infoPlistMissing"
        case "info_plist_invalid":
            key = "settings.diagnostics.failure.infoPlistInvalid"
        case "bundle_identifier_mismatch":
            key = "settings.diagnostics.failure.bundleIdentifierMismatch"
        case "input_mode_missing":
            key = "settings.diagnostics.failure.inputModeMissing"
        case "rime_dylib_missing":
            key = "settings.diagnostics.failure.rimeDylibMissing"
        case "rime_data_missing":
            key = "settings.diagnostics.failure.rimeDataMissing"
        case "settings_ui_bundle_missing":
            key = "settings.diagnostics.failure.settingsUIBundleMissing"
        case "codesign_invalid":
            key = "settings.diagnostics.failure.codesignInvalid"
        default:
            return code
        }
        return SettingsLocalization.string(key)
    }

    static func localizedWarningMessage(for code: String) -> String {
        let key: String
        switch code {
        case "duplicate_input_method_bundles":
            key = "settings.diagnostics.warning.duplicateInputMethodBundles"
        case "install_state_missing":
            key = "settings.diagnostics.warning.installStateMissing"
        case "install_state_version_mismatch":
            key = "settings.diagnostics.warning.installStateVersionMismatch"
        case "provider_storage_legacy_diverged":
            key = "settings.diagnostics.warning.providerStorageLegacyDiverged"
        case "provider_storage_legacy_unmigrated":
            key = "settings.diagnostics.warning.providerStorageLegacyUnmigrated"
        case "accepted_learning_history_unreadable":
            key = "settings.diagnostics.warning.acceptedLearningHistoryUnreadable"
        case "accepted_feedback_history_unreadable":
            key = "settings.diagnostics.warning.acceptedFeedbackHistoryUnreadable"
        default:
            return code
        }
        return SettingsLocalization.string(key)
    }

    static func installSourceDisplay(_ source: String?) -> String {
        guard let source, !source.isEmpty else {
            return Self.missing()
        }
        let key: String
        switch source {
        case "pkg":
            key = "settings.diagnostics.install.source.pkg"
        case "dmg-dev-preview":
            key = "settings.diagnostics.install.source.dmgDevPreview"
        case "release-zip":
            key = "settings.diagnostics.install.source.releaseZip"
        case "local-build":
            key = "settings.diagnostics.install.source.localBuild"
        case "bundle":
            key = "settings.diagnostics.install.source.bundle"
        default:
            return source
        }
        return SettingsLocalization.string(key)
    }
}
