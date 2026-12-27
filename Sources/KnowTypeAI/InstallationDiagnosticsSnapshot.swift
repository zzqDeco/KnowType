import Foundation
import KnowTypeCore
import KnowTypeProviders
#if canImport(ApplicationServices)
import ApplicationServices
#endif
#if canImport(CoreFoundation)
import CoreFoundation
#endif
#if canImport(Security)
import Security
#endif

public protocol BundleCodeSigningInspecting: Sendable {
    func inspect(bundleURL: URL) -> InstallationDiagnosticsSnapshot.CodeSigningSection
}

public struct SecurityBundleCodeSigningInspector: BundleCodeSigningInspecting {
    public init() {}

    public func inspect(bundleURL: URL) -> InstallationDiagnosticsSnapshot.CodeSigningSection {
        #if canImport(Security) && os(macOS)
        let fileManager = FileManager.default
        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: bundleURL.path, isDirectory: &isDir), isDir.boolValue else {
            return .init(signatureKind: .unsigned, isValid: false)
        }

        let hasCodeSignatureDir = fileManager.fileExists(
            atPath: bundleURL.appendingPathComponent("Contents/_CodeSignature", isDirectory: true).path
        )

        var staticCodeRef: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(bundleURL as CFURL, SecCSFlags(), &staticCodeRef)
        guard createStatus == errSecSuccess, let staticCode = staticCodeRef else {
            if createStatus == errSecCSUnsigned || !hasCodeSignatureDir {
                return .init(signatureKind: .unsigned, isValid: false)
            }
            return .init(signatureKind: .invalid, isValid: false)
        }

        var infoRef: CFDictionary?
        let infoStatus = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: UInt32(kSecCSSigningInformation)),
            &infoRef
        )
        let info = infoRef as? [String: Any]
        let hasSigningIdentifier = (info?[kSecCodeInfoIdentifier as String] as? String)?.isEmpty == false

        var validityError: Unmanaged<CFError>?
        let validityFlags = SecCSFlags(
            rawValue: UInt32(kSecCSStrictValidate) | UInt32(kSecCSCheckNestedCode)
        )
        let validityStatus = SecStaticCodeCheckValidityWithErrors(
            staticCode,
            validityFlags,
            nil,
            &validityError
        )
        validityError?.release()

        let flags = (info?[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        let hardenedRuntime = (flags & SecCodeSignatureFlags.runtime.rawValue) != 0
        let teamIdentifier = Self.nonEmpty(info?[kSecCodeInfoTeamIdentifier as String] as? String)
        let authority = Self.extractLeafAuthority(from: info)

        if validityStatus != errSecSuccess,
           !hasSigningIdentifier,
           !hasCodeSignatureDir,
           (validityStatus == errSecCSUnsigned
            || validityStatus == errSecCSBadObjectFormat
            || validityStatus == errSecCSBadBundleFormat
            || validityStatus == errSecCSStaticCodeNotFound) {
            return .init(
                signatureKind: .unsigned,
                teamIdentifier: nil,
                authority: nil,
                hardenedRuntime: false,
                isValid: false
            )
        }

        guard validityStatus == errSecSuccess else {
            return .init(
                signatureKind: .invalid,
                teamIdentifier: teamIdentifier,
                authority: authority,
                hardenedRuntime: hardenedRuntime,
                isValid: false
            )
        }

        guard infoStatus == errSecSuccess, hasSigningIdentifier else {
            return .init(
                signatureKind: .unsigned,
                teamIdentifier: nil,
                authority: nil,
                hardenedRuntime: false,
                isValid: false
            )
        }

        let signatureKind = Self.classifyValidSignature(flags: flags, authority: authority)
        return .init(
            signatureKind: signatureKind,
            teamIdentifier: teamIdentifier,
            authority: authority,
            hardenedRuntime: hardenedRuntime,
            isValid: true
        )
        #else
        return .init(signatureKind: .unsigned, isValid: false)
        #endif
    }

    static func classifyValidSignature(
        flags: UInt32,
        authority: String?
    ) -> InstallationDiagnosticsSnapshot.SignatureKind {
        #if canImport(Security) && os(macOS)
        let adHocFlag = SecCodeSignatureFlags.adhoc.rawValue
        #else
        let adHocFlag: UInt32 = 0x0002
        #endif
        if (flags & adHocFlag) != 0 {
            return .adHoc
        }
        if let authority, authority.hasPrefix("Developer ID Application:") {
            return .developerID
        }
        if let authority, authority.hasPrefix("Apple Development:") {
            return .appleDevelopment
        }
        return .adHoc
    }

    #if canImport(Security) && os(macOS)
    private static func extractLeafAuthority(from info: [String: Any]?) -> String? {
        guard let certificates = info?[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certificates.first else {
            return nil
        }
        var commonName: CFString?
        guard SecCertificateCopyCommonName(leaf, &commonName) == errSecSuccess,
              let name = commonName as String?,
              !name.isEmpty else {
            return nil
        }
        return name
    }
    #endif

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else {
            return nil
        }
        return value
    }
}

public struct InstallationDiagnosticsSnapshot: Codable, Equatable, Sendable {
    public static let expectedBundleIdentifier = "com.knowtype.inputmethod.KnowType"
    public static let expectedInputModeIdentifier = "com.knowtype.inputmethod.KnowType.Hans"
    public static let defaultSystemInputMethodsDirectoryURL = URL(
        fileURLWithPath: "/Library/Input Methods",
        isDirectory: true
    )

    public enum SignatureKind: String, Codable, Equatable, Sendable {
        case developerID = "developer-id"
        case appleDevelopment = "apple-development"
        case adHoc = "ad-hoc"
        case unsigned
        case invalid
    }

    public struct CodeSigningSection: Codable, Equatable, Sendable {
        public var signatureKind: SignatureKind
        public var teamIdentifier: String?
        public var authority: String?
        public var hardenedRuntime: Bool
        public var isValid: Bool

        public init(
            signatureKind: SignatureKind,
            teamIdentifier: String? = nil,
            authority: String? = nil,
            hardenedRuntime: Bool = false,
            isValid: Bool = false
        ) {
            self.signatureKind = signatureKind
            self.teamIdentifier = teamIdentifier
            self.authority = authority
            self.hardenedRuntime = hardenedRuntime
            self.isValid = isValid
        }
    }
    public struct InstallStateRecord: Codable, Equatable, Sendable {
        public var schemaVersion: Int?
        public var installedAt: String?
        public var source: String?
        public var version: String?
        public var build: String?
        public var gitCommit: String?
        public var gitTag: String?
        public var bundlePath: String?
        public var previousBackupID: String?
        public var releaseManifestDigest: String?
    }

    public struct InstallSection: Codable, Equatable, Sendable {
        public var statePath: String
        public var state: InstallStateRecord?
    }

    public struct BundleSection: Codable, Equatable, Sendable {
        public var path: String
        public var exists: Bool
        public var version: String?
        public var build: String?
        public var bundleIdentifier: String?
        public var executableExists: Bool
        public var plistError: String?
        public var hasVisibleInputMode: Bool
        public var duplicateBundlePaths: [String]

        public var versionBuild: String? {
            let resolvedVersion = version?.isEmpty == false ? version : nil
            let resolvedBuild = build?.isEmpty == false ? build : nil
            guard let resolvedVersion, let resolvedBuild else {
                return resolvedVersion ?? resolvedBuild
            }
            return "\(resolvedVersion) (\(resolvedBuild))"
        }
    }

    public struct RimeSection: Codable, Equatable, Sendable {
        public var dylibPath: String
        public var dylibExists: Bool
        public var dataPath: String
        public var dataExists: Bool
        public var userDataPath: String
        public var userDataExists: Bool
    }

    public struct DefaultProviderSummary: Codable, Equatable, Sendable {
        public var displayName: String?
        public var kind: String?
        public var model: String?
        public var baseURL: String

        public var formattedSummary: String {
            let name = displayName?.isEmpty == false ? displayName! : "<unnamed>"
            let resolvedKind = kind?.isEmpty == false ? kind! : "<kind>"
            let resolvedModel = model?.isEmpty == false ? model! : "<model>"
            return "\(name) · \(resolvedKind) · \(resolvedModel) · \(baseURL)"
        }
    }

    public enum ProviderStorageState: String, Codable, Equatable, Sendable {
        case canonical
        case legacyDiverged = "legacy-diverged"
        case legacyUnmigrated = "legacy-unmigrated"
        case missing
    }

    public struct ProviderProfilesSection: Codable, Equatable, Sendable {
        public var path: String
        public var canonicalPath: String
        public var legacyPath: String
        public var exists: Bool
        public var storageState: ProviderStorageState
        public var defaultProfile: DefaultProviderSummary?
    }

    public struct FileStatus: Codable, Equatable, Sendable {
        public var path: String
        public var exists: Bool
        public var mtime: Double?
        public var mtimeISO8601: String?
    }

    public struct UserDataSection: Codable, Equatable, Sendable {
        public var appSupport: String
        public var providerProfiles: ProviderProfilesSection
        public var selectionHistoryExists: Bool
        public var lexicalProfile: FileStatus
        public var environmentDocument: FileStatus
        public var correctionDocument: FileStatus
        public var lexicalProfileMirror: FileStatus
        public var acceptedLearning: AIAcceptedLearningMaintenanceStatus
    }

    public struct BackupRecord: Codable, Equatable, Sendable {
        public var backupID: String
        public var timestamp: String?
        public var version: String?
        public var build: String?
        public var source: String?
        public var appArchive: String?

        public var versionBuild: String? {
            let resolvedVersion = version?.isEmpty == false ? version : nil
            let resolvedBuild = build?.isEmpty == false ? build : nil
            guard let resolvedVersion, let resolvedBuild else {
                return resolvedVersion ?? resolvedBuild
            }
            return "\(resolvedVersion) (\(resolvedBuild))"
        }
    }

    public struct BackupsSection: Codable, Equatable, Sendable {
        public var root: String
        public var count: Int
        public var latest: BackupRecord?
    }

    public var schemaVersion: Int
    public var install: InstallSection
    public var bundle: BundleSection
    public var codeSigning: CodeSigningSection
    public var accessibilityTrusted: Bool
    public var rime: RimeSection
    public var ai: ProviderProfilesSection
    public var userData: UserDataSection
    public var backups: BackupsSection
    public var warnings: [String]
    public var failures: [String]

    private static let maximumMetadataFileByteCount = 256 * 1_024

    public static func defaultRunningBundleURL() -> URL? {
        guard Bundle.main.bundleIdentifier == expectedBundleIdentifier else {
            return nil
        }
        return Bundle.main.bundleURL
    }

    public static func defaultAccessibilityTrusted() -> Bool {
        #if canImport(ApplicationServices) && os(macOS)
        return AXIsProcessTrusted()
        #else
        return false
        #endif
    }

    public static func collect(
        fileManager: FileManager = .default,
        homeDirectoryURL: URL? = nil,
        applicationSupportURL: URL? = nil,
        inputMethodBundleURL: URL? = nil,
        installStateURL: URL? = nil,
        backupRootURL: URL? = nil,
        rimeUserDataURL: URL? = nil,
        runningBundleURL: URL? = InstallationDiagnosticsSnapshot.defaultRunningBundleURL(),
        systemInputMethodsURL: URL? = nil,
        codeSigningInspector: any BundleCodeSigningInspecting = SecurityBundleCodeSigningInspector(),
        accessibilityTrusted: Bool? = nil
    ) -> InstallationDiagnosticsSnapshot {
        let homeURL = homeDirectoryURL ?? fileManager.homeDirectoryForCurrentUser
        let supportURL: URL
        if let applicationSupportURL {
            supportURL = applicationSupportURL
        } else if let homeDirectoryURL {
            supportURL = homeDirectoryURL
                .appendingPathComponent("Library/Application Support/KnowType", isDirectory: true)
        } else {
            supportURL = KnowTypeApplicationSupport.directoryURL(fileManager: fileManager, create: false)
        }
        let resolvedSystemInputMethodsURL = systemInputMethodsURL ?? defaultSystemInputMethodsDirectoryURL
        let systemBundleURL = resolvedSystemInputMethodsURL
            .appendingPathComponent("KnowType.app", isDirectory: true)
        let userBundleURL = homeURL
            .appendingPathComponent("Library/Input Methods/KnowType.app", isDirectory: true)

        let systemBundleExists = isDirectory(at: systemBundleURL, fileManager: fileManager)
        let userBundleExists = isDirectory(at: userBundleURL, fileManager: fileManager)
        let duplicateBundlePaths: [String]
        if systemBundleExists,
           userBundleExists,
           systemBundleURL.standardizedFileURL.path != userBundleURL.standardizedFileURL.path {
            duplicateBundlePaths = [systemBundleURL.path, userBundleURL.path]
        } else {
            duplicateBundlePaths = []
        }

        let bundleURL: URL
        if let inputMethodBundleURL {
            bundleURL = inputMethodBundleURL
        } else if let runningBundleURL {
            bundleURL = runningBundleURL
        } else if systemBundleExists {
            bundleURL = systemBundleURL
        } else {
            bundleURL = userBundleURL
        }

        let resolvedInstallStateURL = installStateURL ?? supportURL
            .appendingPathComponent("install-state.json", isDirectory: false)
        let resolvedBackupRootURL = backupRootURL ?? supportURL
            .appendingPathComponent("Backups", isDirectory: true)
        let resolvedRimeUserDataURL = rimeUserDataURL ?? supportURL
            .appendingPathComponent("Rime", isDirectory: true)

        let bundle = collectBundle(
            at: bundleURL,
            duplicateBundlePaths: duplicateBundlePaths,
            fileManager: fileManager
        )
        let codeSigning = bundle.exists
            ? codeSigningInspector.inspect(bundleURL: bundleURL)
            : CodeSigningSection(signatureKind: .unsigned, isValid: false)
        let resolvedAccessibilityTrusted = accessibilityTrusted ?? defaultAccessibilityTrusted()
        let installState = loadInstallState(at: resolvedInstallStateURL)
        let providerProfiles = collectProviderProfiles(supportURL: supportURL, fileManager: fileManager)
        let backups = collectBackups(rootURL: resolvedBackupRootURL, fileManager: fileManager)

        let aiDirectory = AIUserDirectory.forApplicationSupportDirectory(supportURL)
        let lexicalJSONURL = aiDirectory.rootURL.appendingPathComponent("lexical-profile.json", isDirectory: false)
        let envURL = aiDirectory.environmentURL
        let correctionURL = aiDirectory.correctionInstructionURL
        let lexicalMarkdownURL = aiDirectory.lexicalProfileURL

        let acceptedLearning = AIAcceptedLearningMaintenance(
            applicationSupportDirectory: supportURL,
            fileManager: fileManager
        ).status()

        let rimeDylibURL = bundleURL.appendingPathComponent("Contents/Frameworks/librime.1.dylib", isDirectory: false)
        let rimeDataURL = bundleURL.appendingPathComponent("Contents/Resources/rime-data", isDirectory: true)
        let rime = RimeSection(
            dylibPath: rimeDylibURL.path,
            dylibExists: isRegularFile(at: rimeDylibURL, fileManager: fileManager),
            dataPath: rimeDataURL.path,
            dataExists: isDirectory(at: rimeDataURL, fileManager: fileManager),
            userDataPath: resolvedRimeUserDataURL.path,
            userDataExists: isDirectory(at: resolvedRimeUserDataURL, fileManager: fileManager)
        )

        var warnings: [String] = []
        var failures: [String] = []
        if !bundle.exists {
            failures.append("bundle_missing")
        }
        if !bundle.executableExists {
            failures.append("executable_missing")
        }
        let infoPlistURL = bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        if !isRegularFile(at: infoPlistURL, fileManager: fileManager) {
            failures.append("info_plist_missing")
        } else if bundle.plistError != nil {
            failures.append("info_plist_invalid")
        } else {
            if bundle.bundleIdentifier != expectedBundleIdentifier {
                failures.append("bundle_identifier_mismatch")
            }
            if !bundle.hasVisibleInputMode {
                failures.append("input_mode_missing")
            }
        }
        if !rime.dylibExists {
            failures.append("rime_dylib_missing")
        }
        if !rime.dataExists {
            failures.append("rime_data_missing")
        }
        let settingsUIBundleURL = bundleURL.appendingPathComponent(
            "Contents/Resources/KnowType_KnowTypeSettingsUI.bundle",
            isDirectory: true
        )
        if !isDirectory(at: settingsUIBundleURL, fileManager: fileManager) {
            failures.append("settings_ui_bundle_missing")
        }
        if codeSigning.signatureKind == .invalid {
            failures.append("codesign_invalid")
        }

        if !duplicateBundlePaths.isEmpty {
            warnings.append("duplicate_input_method_bundles")
        }

        let normalizedBundlePath = bundleURL.standardizedFileURL.path
        let isSystemInstallBundle = bundle.exists && (
            normalizedBundlePath == systemBundleURL.standardizedFileURL.path
                || normalizedBundlePath == defaultSystemInputMethodsDirectoryURL
                    .appendingPathComponent("KnowType.app", isDirectory: true)
                    .standardizedFileURL
                    .path
        )
        let isDeveloperIDBundle = codeSigning.signatureKind == .developerID
        if installState == nil {
            if !isSystemInstallBundle && !isDeveloperIDBundle {
                warnings.append("install_state_missing")
            }
        } else if let bundleVersion = bundle.version,
                  let stateVersion = installState?.version,
                  !bundleVersion.isEmpty,
                  !stateVersion.isEmpty,
                  bundleVersion != stateVersion {
            warnings.append("install_state_version_mismatch")
        }

        switch providerProfiles.storageState {
        case .legacyDiverged:
            warnings.append("provider_storage_legacy_diverged")
        case .legacyUnmigrated:
            warnings.append("provider_storage_legacy_unmigrated")
        case .canonical, .missing:
            break
        }

        if acceptedLearning.history.readError != nil {
            warnings.append("accepted_learning_history_unreadable")
        }
        if acceptedLearning.feedback.history.readError != nil {
            warnings.append("accepted_feedback_history_unreadable")
        }

        let userData = UserDataSection(
            appSupport: supportURL.path,
            providerProfiles: providerProfiles,
            selectionHistoryExists: isRegularFile(
                at: supportURL.appendingPathComponent("user-selection-history.json", isDirectory: false),
                fileManager: fileManager
            ),
            lexicalProfile: fileStatus(at: lexicalJSONURL, fileManager: fileManager),
            environmentDocument: fileStatus(at: envURL, fileManager: fileManager),
            correctionDocument: fileStatus(at: correctionURL, fileManager: fileManager),
            lexicalProfileMirror: fileStatus(at: lexicalMarkdownURL, fileManager: fileManager),
            acceptedLearning: acceptedLearning
        )

        return InstallationDiagnosticsSnapshot(
            schemaVersion: 1,
            install: InstallSection(
                statePath: resolvedInstallStateURL.path,
                state: installState
            ),
            bundle: bundle,
            codeSigning: codeSigning,
            accessibilityTrusted: resolvedAccessibilityTrusted,
            rime: rime,
            ai: providerProfiles,
            userData: userData,
            backups: backups,
            warnings: warnings,
            failures: failures
        )
    }

    public func shellSummaryLines() -> [String] {
        let learning = userData.acceptedLearning
        let feedback = learning.feedback
        let learningHistoryHash = learning.history.historyHash.map { String($0.prefix(8)) } ?? "none"
        let feedbackHistoryHash = feedback.history.historyHash.map { String($0.prefix(8)) } ?? "none"
        let invalidLearningLines = warningCount(prefix: "invalid_history_lines:", in: learning.warnings)
        let invalidFeedbackLines = warningCount(prefix: "invalid_feedback_history_lines:", in: learning.warnings)

        func summaryLine(_ key: String, _ value: String) -> String {
            "\(key)=\(Self.sanitizeShellSummaryValue(value))"
        }

        return [
            summaryLine("bundle.path", bundle.path),
            summaryLine("bundle.duplicateCount", "\(bundle.duplicateBundlePaths.count)"),
            summaryLine("codeSigning.signatureKind", codeSigning.signatureKind.rawValue),
            summaryLine("codeSigning.isValid", codeSigning.isValid ? "yes" : "no"),
            summaryLine("codeSigning.hardenedRuntime", codeSigning.hardenedRuntime ? "yes" : "no"),
            summaryLine("codeSigning.teamIdentifier", codeSigning.teamIdentifier ?? ""),
            summaryLine("accessibility.trusted", accessibilityTrusted ? "yes" : "no"),
            summaryLine("provider.storageState", ai.storageState.rawValue),
            summaryLine("provider.path", ai.path),
            summaryLine("provider.exists", ai.exists ? "yes" : "no"),
            summaryLine("provider.defaultSummary", ai.defaultProfile?.formattedSummary ?? ""),
            summaryLine("rime.dylibExists", rime.dylibExists ? "yes" : "no"),
            summaryLine("rime.dataExists", rime.dataExists ? "yes" : "no"),
            summaryLine("rime.userDataPath", rime.userDataPath),
            summaryLine("rime.userDataExists", rime.userDataExists ? "yes" : "no"),
            summaryLine("backups.count", "\(backups.count)"),
            summaryLine("backups.latestID", backups.latest?.backupID ?? ""),
            summaryLine("backups.latestVersion", backups.latest?.version ?? ""),
            summaryLine("backups.latestBuild", backups.latest?.build ?? ""),
            summaryLine("acceptedLearning.records", "\(learning.history.recordCount)"),
            summaryLine("acceptedLearning.historyReadable", learning.history.readError == nil ? "yes" : "no"),
            summaryLine("acceptedLearning.historyReadError", learning.history.readError ?? ""),
            summaryLine("acceptedLearning.historyHash", learningHistoryHash),
            summaryLine("acceptedLearning.summaryExists", learning.summary.exists ? "yes" : "no"),
            summaryLine("acceptedLearning.summaryCurrent", learning.summary.isCurrentWithHistory ? "yes" : "no"),
            summaryLine("acceptedLearning.termCount", "\(learning.summary.termCount)"),
            summaryLine("acceptedLearning.recentCommitCount", "\(learning.summary.recentCommitCount)"),
            summaryLine("acceptedLearning.lexicalInjected", learning.lexicalProfile.containsAcceptedAISummary ? "yes" : "no"),
            summaryLine("acceptedLearning.mirrorExists", learning.mirror.exists ? "yes" : "no"),
            summaryLine("acceptedLearning.invalidLines", "\(invalidLearningLines)"),
            summaryLine("acceptedFeedback.records", "\(feedback.history.recordCount)"),
            summaryLine("acceptedFeedback.historyReadable", feedback.history.readError == nil ? "yes" : "no"),
            summaryLine("acceptedFeedback.historyReadError", feedback.history.readError ?? ""),
            summaryLine("acceptedFeedback.historyHash", feedbackHistoryHash),
            summaryLine("acceptedFeedback.summaryExists", feedback.summary.exists ? "yes" : "no"),
            summaryLine("acceptedFeedback.summaryCurrent", feedback.summary.isCurrentWithHistory ? "yes" : "no"),
            summaryLine("acceptedFeedback.strongCount", "\(feedback.summary.strongCount)"),
            summaryLine("acceptedFeedback.avoidTermCount", "\(feedback.summary.avoidTermCount)"),
            summaryLine("acceptedFeedback.mirrorExists", feedback.mirror.exists ? "yes" : "no"),
            summaryLine("acceptedFeedback.invalidLines", "\(invalidFeedbackLines)")
        ]
    }

    // MARK: - Collection Helpers

    private static func collectBundle(
        at bundleURL: URL,
        duplicateBundlePaths: [String],
        fileManager: FileManager
    ) -> BundleSection {
        let infoURL = bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        let executableURL = bundleURL.appendingPathComponent("Contents/MacOS/KnowTypeInputMethodApp", isDirectory: false)
        var version: String?
        var build: String?
        var bundleIdentifier: String?
        var plistError: String?
        var hasVisibleInputMode = false

        if isRegularFile(at: infoURL, fileManager: fileManager) {
            do {
                let data = try readBoundedData(at: infoURL, limit: maximumMetadataFileByteCount)
                let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                if let plist = object as? [String: Any] {
                    version = plist["CFBundleShortVersionString"] as? String
                    build = plist["CFBundleVersion"] as? String
                    bundleIdentifier = plist["CFBundleIdentifier"] as? String
                    if let componentDict = plist["ComponentInputModeDict"] as? [String: Any],
                       let modeList = componentDict["tsInputModeListKey"] as? [String: Any],
                       modeList[expectedInputModeIdentifier] is [String: Any] {
                        hasVisibleInputMode = true
                    }
                } else {
                    plistError = "NonDictionaryRoot"
                }
            } catch {
                plistError = String(describing: type(of: error))
            }
        }

        return BundleSection(
            path: bundleURL.path,
            exists: isDirectory(at: bundleURL, fileManager: fileManager),
            version: version,
            build: build,
            bundleIdentifier: bundleIdentifier,
            executableExists: isRegularFile(at: executableURL, fileManager: fileManager)
                && fileManager.isExecutableFile(atPath: executableURL.path),
            plistError: plistError,
            hasVisibleInputMode: hasVisibleInputMode,
            duplicateBundlePaths: duplicateBundlePaths
        )
    }

    private static func loadInstallState(at url: URL) -> InstallStateRecord? {
        guard let data = try? readBoundedData(at: url, limit: maximumMetadataFileByteCount),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return InstallStateRecord(
            schemaVersion: object["schemaVersion"] as? Int,
            installedAt: object["installedAt"] as? String,
            source: object["source"] as? String,
            version: object["version"] as? String,
            build: object["build"] as? String,
            gitCommit: object["gitCommit"] as? String,
            gitTag: object["gitTag"] as? String,
            bundlePath: object["bundlePath"] as? String,
            previousBackupID: object["previousBackupID"] as? String,
            releaseManifestDigest: object["releaseManifestDigest"] as? String
        )
    }

    private static func collectProviderProfiles(
        supportURL: URL,
        fileManager: FileManager
    ) -> ProviderProfilesSection {
        let canonicalURL = supportURL.appendingPathComponent(FileProviderProfileStore.canonicalFilename, isDirectory: false)
        let legacyURL = supportURL.appendingPathComponent(FileProviderProfileStore.legacyFilename, isDirectory: false)

        let legacyExists = entryKind(at: legacyURL, fileManager: fileManager) == .regularFile
        let legacyObject: [String: Any]? = legacyExists
            ? (try? readBoundedData(at: legacyURL, limit: maximumMetadataFileByteCount)).flatMap {
                try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
            }
            : nil
        let legacyIsTombstone = legacyObject?["schemaVersion"] as? String
            == FileProviderProfileStore.legacyTombstoneSchemaVersion
            && legacyObject?["canonicalFile"] as? String
            == FileProviderProfileStore.canonicalFilename
        let legacyIsConfiguration = legacyExists && !legacyIsTombstone
        let canonicalExists = isRegularFile(at: canonicalURL, fileManager: fileManager)

        let activeURL: URL
        let storageState: ProviderStorageState
        if canonicalExists {
            activeURL = canonicalURL
            storageState = legacyIsConfiguration ? .legacyDiverged : .canonical
        } else if legacyIsConfiguration {
            activeURL = legacyURL
            storageState = .legacyUnmigrated
        } else {
            activeURL = canonicalURL
            storageState = .missing
        }

        return ProviderProfilesSection(
            path: activeURL.path,
            canonicalPath: canonicalURL.path,
            legacyPath: legacyURL.path,
            exists: isRegularFile(at: activeURL, fileManager: fileManager),
            storageState: storageState,
            defaultProfile: loadDefaultProviderSummary(at: activeURL)
        )
    }

    private static func loadDefaultProviderSummary(at url: URL) -> DefaultProviderSummary? {
        guard let data = try? readBoundedData(at: url, limit: maximumMetadataFileByteCount),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = object["profiles"] as? [Any] else {
            return nil
        }
        for item in profiles {
            guard let profile = item as? [String: Any],
                  let rawDefault = profile["isDefault"],
                  jsonBooleanValue(rawDefault) == true else {
                continue
            }
            return DefaultProviderSummary(
                displayName: profile["displayName"] as? String,
                kind: profile["kind"] as? String,
                model: profile["model"] as? String,
                baseURL: ProviderEndpointURLPolicy.privacySafeSummary(rawValue: profile["baseURL"] as? String)
            )
        }
        return nil
    }

    private static func collectBackups(rootURL: URL, fileManager: FileManager) -> BackupsSection {
        guard isDirectory(at: rootURL, fileManager: fileManager),
              let contents = try? fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: nil
              ) else {
            return BackupsSection(root: rootURL.path, count: 0, latest: nil)
        }

        let sortedDirs = contents.sorted { $0.lastPathComponent > $1.lastPathComponent }
        var records: [BackupRecord] = []
        for dir in sortedDirs {
            guard entryKind(at: dir, fileManager: fileManager) == .directory,
                  dir.lastPathComponent.range(of: #"^\d{8}T\d{6}Z-\d{4}-[A-Za-z0-9._+-]+\z"#, options: .regularExpression) != nil,
                  hasValidBackupAppArtifact(in: dir, fileManager: fileManager) else {
                continue
            }
            let manifestURL = dir.appendingPathComponent("manifest.json", isDirectory: false)
            guard entryKind(at: manifestURL, fileManager: fileManager) == .regularFile,
                  let data = try? readBoundedData(at: manifestURL, limit: maximumMetadataFileByteCount),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  manifest["backupID"] as? String == dir.lastPathComponent else {
                continue
            }
            records.append(
                BackupRecord(
                    backupID: dir.lastPathComponent,
                    timestamp: nonEmpty(manifest["timestamp"] as? String) ?? nonEmpty(manifest["createdAt"] as? String),
                    version: nonEmpty(manifest["version"] as? String) ?? nonEmpty(manifest["sourceVersion"] as? String),
                    build: nonEmpty(manifest["build"] as? String) ?? nonEmpty(manifest["sourceBuild"] as? String),
                    source: manifest["source"] as? String,
                    appArchive: manifest["appArchive"] as? String
                )
            )
        }

        return BackupsSection(
            root: rootURL.path,
            count: records.count,
            latest: records.first
        )
    }

    private enum EntryKind {
        case missing
        case regularFile
        case directory
        case other
    }

    private static func entryKind(at url: URL, fileManager: FileManager) -> EntryKind {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let type = attributes[.type] as? FileAttributeType else {
            return .missing
        }
        switch type {
        case .typeRegular:
            return .regularFile
        case .typeDirectory:
            return .directory
        default:
            return .other
        }
    }

    private static func hasValidBackupAppArtifact(in directoryURL: URL, fileManager: FileManager) -> Bool {
        let archiveKind = entryKind(
            at: directoryURL.appendingPathComponent("KnowType.app.zip", isDirectory: false),
            fileManager: fileManager
        )
        let legacyKind = entryKind(
            at: directoryURL.appendingPathComponent("KnowType.app", isDirectory: true),
            fileManager: fileManager
        )
        switch (archiveKind, legacyKind) {
        case (.regularFile, .missing), (.missing, .directory):
            return true
        default:
            return false
        }
    }

    private static func fileStatus(at url: URL, fileManager: FileManager) -> FileStatus {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              (attributes[.type] as? FileAttributeType) == .typeRegular else {
            return FileStatus(path: url.path, exists: false, mtime: nil, mtimeISO8601: nil)
        }
        let date = attributes[.modificationDate] as? Date
        return FileStatus(
            path: url.path,
            exists: true,
            mtime: date?.timeIntervalSince1970,
            mtimeISO8601: date.map { ISO8601DateFormatter().string(from: $0) }
        )
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else {
            return nil
        }
        return value
    }

    private static func sanitizeShellSummaryValue(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func jsonBooleanValue(_ value: Any) -> Bool? {
        if let bool = value as? Bool, type(of: value) == Bool.self {
            return bool
        }
        if let number = value as? NSNumber {
            #if canImport(CoreFoundation)
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue
            }
            #endif
        }
        return nil
    }

    private static func isRegularFile(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }

    private static func isDirectory(at url: URL, fileManager: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func warningCount(prefix: String, in warnings: [String]) -> Int {
        for warning in warnings where warning.hasPrefix(prefix) {
            if let count = Int(warning.dropFirst(prefix.count)) {
                return count
            }
        }
        return 0
    }
}
