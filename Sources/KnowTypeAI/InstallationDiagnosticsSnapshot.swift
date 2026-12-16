import Foundation
import KnowTypeCore
import KnowTypeProviders

public struct InstallationDiagnosticsSnapshot: Codable, Equatable, Sendable {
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

        public var versionBuild: String? {
            guard let version, let build else {
                return version ?? build
            }
            return "\(version) (\(build))"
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
            guard let version, let build else {
                return version ?? build
            }
            return "\(version) (\(build))"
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
    public var rime: RimeSection
    public var ai: ProviderProfilesSection
    public var userData: UserDataSection
    public var backups: BackupsSection
    public var warnings: [String]
    public var failures: [String]

    public static func collect(
        fileManager: FileManager = .default,
        homeDirectoryURL: URL? = nil,
        applicationSupportURL: URL? = nil,
        inputMethodBundleURL: URL? = nil,
        installStateURL: URL? = nil,
        backupRootURL: URL? = nil,
        rimeUserDataURL: URL? = nil
    ) -> InstallationDiagnosticsSnapshot {
        let homeURL = homeDirectoryURL ?? fileManager.homeDirectoryForCurrentUser
        let supportURL = applicationSupportURL ?? homeURL
            .appendingPathComponent("Library/Application Support/KnowType", isDirectory: true)
        let bundleURL = inputMethodBundleURL ?? homeURL
            .appendingPathComponent("Library/Input Methods/KnowType.app", isDirectory: true)
        let resolvedInstallStateURL = installStateURL ?? supportURL
            .appendingPathComponent("install-state.json", isDirectory: false)
        let resolvedBackupRootURL = backupRootURL ?? supportURL
            .appendingPathComponent("Backups", isDirectory: true)
        let resolvedRimeUserDataURL = rimeUserDataURL ?? supportURL
            .appendingPathComponent("Rime", isDirectory: true)

        let bundle = collectBundle(at: bundleURL, fileManager: fileManager)
        let installState = loadInstallState(at: resolvedInstallStateURL)
        let providerProfiles = collectProviderProfiles(supportURL: supportURL, fileManager: fileManager)
        let backups = collectBackups(rootURL: resolvedBackupRootURL, fileManager: fileManager)

        let aiDirectoryURL = supportURL.appendingPathComponent("AI", isDirectory: true)
        let dotKnowTypeURL = homeURL.appendingPathComponent(".knowtype", isDirectory: true)
        let lexicalJSONURL = aiDirectoryURL.appendingPathComponent("lexical-profile.json", isDirectory: false)
        let envURL = dotKnowTypeURL.appendingPathComponent("ENV.md", isDirectory: false)
        let correctionURL = dotKnowTypeURL.appendingPathComponent("CORRECTION.md", isDirectory: false)
        let lexicalMarkdownURL = dotKnowTypeURL.appendingPathComponent("LEXICAL_PROFILE.md", isDirectory: false)

        let acceptedLearning = AIAcceptedLearningMaintenance(
            historyURL: aiDirectoryURL.appendingPathComponent("accepted-ai-learning.jsonl", isDirectory: false),
            summaryURL: aiDirectoryURL.appendingPathComponent("accepted-ai-summary.json", isDirectory: false),
            mirrorURL: dotKnowTypeURL.appendingPathComponent("ACCEPTED_AI_LEARNING.md", isDirectory: false),
            feedbackHistoryURL: aiDirectoryURL.appendingPathComponent("accepted-ai-feedback.jsonl", isDirectory: false),
            feedbackSummaryURL: aiDirectoryURL.appendingPathComponent("accepted-ai-feedback-summary.json", isDirectory: false),
            feedbackMirrorURL: dotKnowTypeURL.appendingPathComponent("ACCEPTED_AI_FEEDBACK.md", isDirectory: false),
            lexicalJSONURL: lexicalJSONURL,
            lexicalMarkdownURL: lexicalMarkdownURL,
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
        if installState == nil {
            warnings.append("install_state_missing")
        } else if let bundleVersion = bundle.version,
                  let stateVersion = installState?.version,
                  !bundleVersion.isEmpty,
                  !stateVersion.isEmpty,
                  bundleVersion != stateVersion {
            warnings.append("install_state_version_mismatch")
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

        return [
            "provider.storageState=\(ai.storageState.rawValue)",
            "provider.path=\(ai.path)",
            "provider.exists=\(ai.exists ? "yes" : "no")",
            "provider.defaultSummary=\(ai.defaultProfile?.formattedSummary ?? "")",
            "rime.dylibExists=\(rime.dylibExists ? "yes" : "no")",
            "rime.dataExists=\(rime.dataExists ? "yes" : "no")",
            "rime.userDataPath=\(rime.userDataPath)",
            "rime.userDataExists=\(rime.userDataExists ? "yes" : "no")",
            "backups.count=\(backups.count)",
            "backups.latestID=\(backups.latest?.backupID ?? "")",
            "backups.latestVersion=\(backups.latest?.version ?? "")",
            "backups.latestBuild=\(backups.latest?.build ?? "")",
            "acceptedLearning.records=\(learning.history.recordCount)",
            "acceptedLearning.historyReadable=\(learning.history.readError == nil ? "yes" : "no")",
            "acceptedLearning.historyReadError=\(learning.history.readError ?? "")",
            "acceptedLearning.historyHash=\(learningHistoryHash)",
            "acceptedLearning.summaryExists=\(learning.summary.exists ? "yes" : "no")",
            "acceptedLearning.summaryCurrent=\(learning.summary.isCurrentWithHistory ? "yes" : "no")",
            "acceptedLearning.termCount=\(learning.summary.termCount)",
            "acceptedLearning.recentCommitCount=\(learning.summary.recentCommitCount)",
            "acceptedLearning.lexicalInjected=\(learning.lexicalProfile.containsAcceptedAISummary ? "yes" : "no")",
            "acceptedLearning.mirrorExists=\(learning.mirror.exists ? "yes" : "no")",
            "acceptedLearning.invalidLines=\(invalidLearningLines)",
            "acceptedFeedback.records=\(feedback.history.recordCount)",
            "acceptedFeedback.historyReadable=\(feedback.history.readError == nil ? "yes" : "no")",
            "acceptedFeedback.historyReadError=\(feedback.history.readError ?? "")",
            "acceptedFeedback.historyHash=\(feedbackHistoryHash)",
            "acceptedFeedback.summaryExists=\(feedback.summary.exists ? "yes" : "no")",
            "acceptedFeedback.summaryCurrent=\(feedback.summary.isCurrentWithHistory ? "yes" : "no")",
            "acceptedFeedback.strongCount=\(feedback.summary.strongCount)",
            "acceptedFeedback.avoidTermCount=\(feedback.summary.avoidTermCount)",
            "acceptedFeedback.mirrorExists=\(feedback.mirror.exists ? "yes" : "no")",
            "acceptedFeedback.invalidLines=\(invalidFeedbackLines)"
        ]
    }

    // MARK: - Collection Helpers

    private static func collectBundle(at bundleURL: URL, fileManager: FileManager) -> BundleSection {
        let infoURL = bundleURL.appendingPathComponent("Contents/Info.plist", isDirectory: false)
        let executableURL = bundleURL.appendingPathComponent("Contents/MacOS/KnowTypeInputMethodApp", isDirectory: false)
        var version: String?
        var build: String?
        var bundleIdentifier: String?
        var plistError: String?

        if isRegularFile(at: infoURL, fileManager: fileManager) {
            do {
                let data = try Data(contentsOf: infoURL)
                let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                if let plist = object as? [String: Any] {
                    version = plist["CFBundleShortVersionString"] as? String
                    build = plist["CFBundleVersion"] as? String
                    bundleIdentifier = plist["CFBundleIdentifier"] as? String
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
            executableExists: isRegularFile(at: executableURL, fileManager: fileManager),
            plistError: plistError
        )
    }

    private static func loadInstallState(at url: URL) -> InstallStateRecord? {
        guard let data = try? Data(contentsOf: url),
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

        let legacyObject: [String: Any]? = (try? Data(contentsOf: legacyURL)).flatMap {
            try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
        }
        let legacyIsTombstone = legacyObject?["schemaVersion"] as? String
            == FileProviderProfileStore.legacyTombstoneSchemaVersion
            && legacyObject?["canonicalFile"] as? String
            == FileProviderProfileStore.canonicalFilename
        let legacyExists = isRegularFile(at: legacyURL, fileManager: fileManager)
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
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = object["profiles"] as? [Any] else {
            return nil
        }
        for item in profiles {
            guard let profile = item as? [String: Any],
                  let isDefault = profile["isDefault"] as? Bool,
                  isDefault else {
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
                  dir.lastPathComponent.range(of: #"^\d{8}T\d{6}Z-\d{4}-"#, options: .regularExpression) != nil,
                  hasValidBackupAppArtifact(in: dir, fileManager: fileManager) else {
                continue
            }
            let manifestURL = dir.appendingPathComponent("manifest.json", isDirectory: false)
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  manifest["backupID"] as? String == dir.lastPathComponent else {
                continue
            }
            records.append(
                BackupRecord(
                    backupID: dir.lastPathComponent,
                    timestamp: (manifest["timestamp"] as? String) ?? (manifest["createdAt"] as? String),
                    version: (manifest["version"] as? String) ?? (manifest["sourceVersion"] as? String),
                    build: (manifest["build"] as? String) ?? (manifest["sourceBuild"] as? String),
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
        guard isRegularFile(at: url, fileManager: fileManager) else {
            return FileStatus(path: url.path, exists: false, mtime: nil, mtimeISO8601: nil)
        }
        let date = (try? fileManager.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return FileStatus(
            path: url.path,
            exists: true,
            mtime: date?.timeIntervalSince1970,
            mtimeISO8601: date.map { ISO8601DateFormatter().string(from: $0) }
        )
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
