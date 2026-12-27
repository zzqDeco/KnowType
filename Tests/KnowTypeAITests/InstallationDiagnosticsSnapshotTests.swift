import CryptoKit
import Foundation
import KnowTypeCore
import KnowTypeProviders
import XCTest
@testable import KnowTypeAI

final class InstallationDiagnosticsSnapshotTests: XCTestCase {
    func testCollectMatchesSingleSourceOfTruthAcrossBundleProviderLearningAndBackups() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnostics-snapshot-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("Home", isDirectory: true)
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        let aiDir = support.appendingPathComponent("AI", isDirectory: true)
        let backupsDir = support.appendingPathComponent("Backups", isDirectory: true)
        let rimeUserDir = support.appendingPathComponent("Rime", isDirectory: true)
        let bundle = root.appendingPathComponent("KnowType.app", isDirectory: true)

        try FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rimeUserDir, withIntermediateDirectories: true)
        try makeBundle(at: bundle, version: "0.3.0", build: "42")

        try Data("env".utf8).write(to: aiDir.appendingPathComponent("ENV.md"))
        try Data("correction".utf8).write(to: aiDir.appendingPathComponent("CORRECTION.md"))
        try Data("- accepted-ai-summary: terms=1\n".utf8).write(to: aiDir.appendingPathComponent("LEXICAL_PROFILE.md"))

        // Provider profile with query + userinfo must be privacy-redacted via ProviderEndpointURLPolicy.
        try Data(
            """
            {"schemaVersion":2,"revision":1,"profiles":[null,{"id":"work","displayName":"Work","kind":"openai_responses","baseURL":"https://user:pass@example.com/v1?api_key=TOPSECRET#frag","model":"gpt-test","timeoutSeconds":20,"headers":{},"isDefault":true}]}
            """.utf8
        ).write(to: support.appendingPathComponent("providers.v2.json"))

        // Accepted learning + malformed rows skipped cleanly via AIAcceptedLearningMaintenance.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let learningRecord = AIAcceptedLearningRecord(
            acceptedAt: Date(timeIntervalSince1970: 1_700_000_000),
            schemaID: "pinyin_simp",
            acceptedText: "JSON Schema 可以继续推进",
            provider: "ai-test",
            contextVersion: "v1",
            candidateSource: "ai:ai-test"
        )
        var learningJSONL = Data("null\n123\n".utf8)
        learningJSONL.append(try encoder.encode(learningRecord))
        learningJSONL.append(0x0A)
        try learningJSONL.write(to: aiDir.appendingPathComponent("accepted-ai-learning.jsonl"))

        let feedbackRecord = AIAcceptedFeedbackRecord(
            observedAt: Date(timeIntervalSince1970: 1_700_000_060),
            acceptID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            schemaID: "pinyin_simp",
            provider: "ai-test",
            contextVersion: "v1",
            acceptedTextHash: learningRecord.textHash,
            deletedRanges: [AIAcceptedFeedbackTextRange(location: 1, length: 2)],
            deletedTexts: ["冗长"],
            deletedVisibleCharacterCount: 2,
            deletedRatio: 0.5,
            strength: .strong,
            replacementText: nil,
            reason: "delete_idle"
        )
        var feedbackJSONL = Data("null\n[\"bad\"]\n".utf8)
        feedbackJSONL.append(try encoder.encode(feedbackRecord))
        feedbackJSONL.append(0x0A)
        try feedbackJSONL.write(to: aiDir.appendingPathComponent("accepted-ai-feedback.jsonl"))

        let feedbackSummary = try XCTUnwrap(
            AIAcceptedFeedbackStore.buildSummary(
                records: [feedbackRecord],
                generatedAt: Date(timeIntervalSince1970: 1_700_000_120)
            )
        )
        try encoder.encode(feedbackSummary)
            .write(to: aiDir.appendingPathComponent("accepted-ai-feedback-summary.json"))

        // Valid backup + invalid dangling-symlink backup.
        let validBackupID = "20260524T000000Z-0000-0.1.0-1"
        let validBackupDir = backupsDir.appendingPathComponent(validBackupID, isDirectory: true)
        try FileManager.default.createDirectory(at: validBackupDir, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: validBackupDir.appendingPathComponent("KnowType.app.zip"))
        try Data(
            #"{"backupID":"\#(validBackupID)","version":"0.1.0","build":"1","timestamp":"2026-05-24T00:00:00Z","source":"\#(bundle.path)","bundleIdentifier":"com.knowtype.inputmethod.KnowType","appArchive":"KnowType.app.zip"}"#.utf8
        ).write(to: validBackupDir.appendingPathComponent("manifest.json"))

        let danglingBackupID = "20260525T000000Z-0000-0.2.0-1"
        let danglingBackupDir = backupsDir.appendingPathComponent(danglingBackupID, isDirectory: true)
        try FileManager.default.createDirectory(
            at: danglingBackupDir.appendingPathComponent("KnowType.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(
            atPath: danglingBackupDir.appendingPathComponent("KnowType.app.zip").path,
            withDestinationPath: "/nonexistent/dangling-backup.zip"
        )
        try Data(#"{"backupID":"\#(danglingBackupID)"}"#.utf8)
            .write(to: danglingBackupDir.appendingPathComponent("manifest.json"))

        let snapshot = InstallationDiagnosticsSnapshot.collect(
            homeDirectoryURL: home,
            applicationSupportURL: support,
            inputMethodBundleURL: bundle,
            rimeUserDataURL: rimeUserDir
        )

        XCTAssertEqual(snapshot.schemaVersion, 1)
        XCTAssertEqual(snapshot.bundle.versionBuild, "0.3.0 (42)")
        XCTAssertTrue(snapshot.bundle.executableExists)
        XCTAssertTrue(snapshot.rime.dylibExists)
        XCTAssertTrue(snapshot.rime.dataExists)
        XCTAssertTrue(snapshot.rime.userDataExists)
        XCTAssertEqual(snapshot.ai.storageState, .canonical)
        XCTAssertEqual(snapshot.ai.defaultProfile?.baseURL, "https://example.com/v1 [query redacted]")
        XCTAssertFalse(snapshot.ai.defaultProfile?.formattedSummary.contains("TOPSECRET") ?? true)
        XCTAssertEqual(snapshot.backups.count, 1)
        XCTAssertEqual(snapshot.backups.latest?.backupID, validBackupID)
        XCTAssertEqual(snapshot.backups.latest?.versionBuild, "0.1.0 (1)")
        XCTAssertEqual(snapshot.userData.environmentDocument.path, aiDir.appendingPathComponent("ENV.md").path)
        XCTAssertTrue(snapshot.userData.environmentDocument.exists)
        XCTAssertEqual(snapshot.userData.correctionDocument.path, aiDir.appendingPathComponent("CORRECTION.md").path)
        XCTAssertTrue(snapshot.userData.correctionDocument.exists)
        XCTAssertEqual(snapshot.userData.lexicalProfileMirror.path, aiDir.appendingPathComponent("LEXICAL_PROFILE.md").path)
        XCTAssertTrue(snapshot.userData.lexicalProfileMirror.exists)
        XCTAssertEqual(snapshot.userData.acceptedLearning.history.recordCount, 1)
        XCTAssertTrue(snapshot.userData.acceptedLearning.warnings.contains("invalid_history_lines:2"))
        XCTAssertEqual(snapshot.userData.acceptedLearning.feedback.history.recordCount, 1)
        XCTAssertTrue(snapshot.userData.acceptedLearning.feedback.summary.isCurrentWithHistory)
        XCTAssertTrue(snapshot.userData.acceptedLearning.warnings.contains("invalid_feedback_history_lines:2"))
        XCTAssertTrue(snapshot.failures.isEmpty)

        let shellLines = snapshot.shellSummaryLines()
        XCTAssertTrue(shellLines.contains("provider.storageState=canonical"))
        XCTAssertTrue(shellLines.contains("acceptedLearning.invalidLines=2"))
        XCTAssertTrue(shellLines.contains("acceptedFeedback.summaryCurrent=yes"))
        XCTAssertTrue(shellLines.contains("acceptedFeedback.invalidLines=2"))
        XCTAssertTrue(shellLines.contains("acceptedLearning.historyReadable=yes"))
        XCTAssertTrue(shellLines.contains("acceptedFeedback.historyReadable=yes"))
    }

    func testCollectFlagsUnreadableAcceptedLearningAndFeedbackHistoriesInsteadOfTreatingAsEmpty() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnostics-unreadable-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("Home", isDirectory: true)
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        let aiDir = support.appendingPathComponent("AI", isDirectory: true)
        let bundle = root.appendingPathComponent("KnowType.app", isDirectory: true)
        try FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try makeBundle(at: bundle, version: "0.3.0", build: "42")

        // Create directories at the JSONL history paths so Data(contentsOf:) reliably fails with EISDIR even under root/CI.
        try FileManager.default.createDirectory(
            at: aiDir.appendingPathComponent("accepted-ai-learning.jsonl", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: aiDir.appendingPathComponent("accepted-ai-feedback.jsonl", isDirectory: true),
            withIntermediateDirectories: true
        )

        let snapshot = InstallationDiagnosticsSnapshot.collect(
            homeDirectoryURL: home,
            applicationSupportURL: support,
            inputMethodBundleURL: bundle
        )

        let learning = snapshot.userData.acceptedLearning
        XCTAssertNotNil(learning.history.readError)
        XCTAssertFalse(learning.summary.isCurrentWithHistory, "Unreadable history must never report missing summary as current")
        XCTAssertTrue(learning.warnings.contains("history_unreadable"))
        XCTAssertFalse(learning.warnings.contains("summary_stale"))

        XCTAssertNotNil(learning.feedback.history.readError)
        XCTAssertFalse(learning.feedback.summary.isCurrentWithHistory, "Unreadable feedback history must never report missing summary as current")
        XCTAssertTrue(learning.warnings.contains("feedback_history_unreadable"))
        XCTAssertFalse(learning.warnings.contains("feedback_summary_stale"))

        XCTAssertTrue(snapshot.warnings.contains("accepted_learning_history_unreadable"))
        XCTAssertTrue(snapshot.warnings.contains("accepted_feedback_history_unreadable"))

        let shellLines = snapshot.shellSummaryLines()
        XCTAssertTrue(shellLines.contains("acceptedLearning.historyReadable=no"))
        XCTAssertTrue(shellLines.contains("acceptedLearning.summaryCurrent=no"))
        XCTAssertTrue(shellLines.contains { $0.hasPrefix("acceptedLearning.historyReadError=") && $0 != "acceptedLearning.historyReadError=" })
        XCTAssertTrue(shellLines.contains("acceptedFeedback.historyReadable=no"))
        XCTAssertTrue(shellLines.contains("acceptedFeedback.summaryCurrent=no"))
        XCTAssertTrue(shellLines.contains { $0.hasPrefix("acceptedFeedback.historyReadError=") && $0 != "acceptedFeedback.historyReadError=" })
    }

    func testCollectReportsCriticalBundleFailuresSanitizesShellSummaryAndValidatesTypes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnostics-hardening-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("Home", isDirectory: true)
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        let backupsDir = support.appendingPathComponent("Backups", isDirectory: true)
        let bundle = root.appendingPathComponent("KnowType.app", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try makeBundle(at: bundle, version: "", build: "")

        // Non-executable binary, corrupt Info.plist, missing dylib, missing rime-data, missing SettingsUI bundle.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: bundle.appendingPathComponent("Contents/MacOS/KnowTypeInputMethodApp").path
        )
        try Data("not-a-plist<<<".utf8).write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        try FileManager.default.removeItem(at: bundle.appendingPathComponent("Contents/Frameworks/librime.1.dylib"))
        try FileManager.default.removeItem(at: bundle.appendingPathComponent("Contents/Resources/rime-data"))
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Contents/Resources/KnowType_KnowTypeSettingsUI.bundle")
        )

        // Numeric isDefault: 1 must NOT be treated as default; genuine true with newline in displayName gets sanitized.
        try Data(
            """
            {"schemaVersion":2,"revision":1,"profiles":[
              {"id":"num","displayName":"Numeric","kind":"openai_chat","baseURL":"https://example.com","model":"m","timeoutSeconds":20,"headers":{},"isDefault":1},
              {"id":"real","displayName":"Line1\\nprovider.exists=no\\rLine2","kind":"openai_chat","baseURL":"https://example.com","model":"m","timeoutSeconds":20,"headers":{},"isDefault":true}
            ]}
            """.utf8
        ).write(to: support.appendingPathComponent("providers.v2.json"))

        // Symlink providers.json must be ignored (not treated as legacy-diverged).
        let dummyLegacy = root.appendingPathComponent("external.json")
        try Data(#"{"schemaVersion":1,"profiles":[]}"#.utf8).write(to: dummyLegacy)
        try FileManager.default.createSymbolicLink(
            at: support.appendingPathComponent("providers.json"),
            withDestinationURL: dummyLegacy
        )

        // Valid backup with empty primary version/build/timestamp falls back to legacy keys;
        // backup with spaces in ID and backup with symlink manifest.json are rejected.
        let validID = "20260524T000000Z-0000-0.1.0-1"
        let validDir = backupsDir.appendingPathComponent(validID, isDirectory: true)
        try FileManager.default.createDirectory(at: validDir, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: validDir.appendingPathComponent("KnowType.app.zip"))
        try Data(
            #"{"backupID":"\#(validID)","version":"","sourceVersion":"0.1.0","build":"","sourceBuild":"9","timestamp":"","createdAt":"2026-05-24T00:00:00Z"}"#.utf8
        ).write(to: validDir.appendingPathComponent("manifest.json"))

        let spaceID = "20260525T000000Z-0000-bad id"
        let spaceDir = backupsDir.appendingPathComponent(spaceID, isDirectory: true)
        try FileManager.default.createDirectory(at: spaceDir, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: spaceDir.appendingPathComponent("KnowType.app.zip"))
        try Data(#"{"backupID":"\#(spaceID)"}"#.utf8).write(to: spaceDir.appendingPathComponent("manifest.json"))

        let symID = "20260526T000000Z-0000-0.2.0-1"
        let symDir = backupsDir.appendingPathComponent(symID, isDirectory: true)
        try FileManager.default.createDirectory(at: symDir, withIntermediateDirectories: true)
        try Data("zip".utf8).write(to: symDir.appendingPathComponent("KnowType.app.zip"))
        let symManifestTarget = root.appendingPathComponent("sym-manifest.json")
        try Data(#"{"backupID":"\#(symID)"}"#.utf8).write(to: symManifestTarget)
        try FileManager.default.createSymbolicLink(
            at: symDir.appendingPathComponent("manifest.json"),
            withDestinationURL: symManifestTarget
        )

        let snapshot = InstallationDiagnosticsSnapshot.collect(
            homeDirectoryURL: home,
            applicationSupportURL: support,
            inputMethodBundleURL: bundle
        )

        XCTAssertFalse(snapshot.bundle.executableExists)
        XCTAssertTrue(snapshot.failures.contains("executable_missing"))
        XCTAssertTrue(snapshot.failures.contains("info_plist_invalid"))
        XCTAssertTrue(snapshot.failures.contains("rime_dylib_missing"))
        XCTAssertTrue(snapshot.failures.contains("rime_data_missing"))
        XCTAssertTrue(snapshot.failures.contains("settings_ui_bundle_missing"))
        XCTAssertEqual(snapshot.ai.storageState, .canonical)
        XCTAssertEqual(snapshot.ai.defaultProfile?.displayName, "Line1\nprovider.exists=no\rLine2")
        XCTAssertEqual(snapshot.backups.count, 1)
        XCTAssertEqual(snapshot.backups.latest?.backupID, validID)
        XCTAssertEqual(snapshot.backups.latest?.versionBuild, "0.1.0 (9)")
        XCTAssertEqual(snapshot.backups.latest?.timestamp, "2026-05-24T00:00:00Z")

        let shellLines = snapshot.shellSummaryLines()
        for line in shellLines {
            XCTAssertFalse(line.contains("\n"), line)
            XCTAssertFalse(line.contains("\r"), line)
        }
        XCTAssertFalse(shellLines.contains("provider.exists=no"))
        XCTAssertTrue(shellLines.contains("provider.exists=yes"))

        // Empty version/build strings produce nil versionBuild, never " ()".
        var emptyBundle = snapshot.bundle
        emptyBundle.version = ""
        emptyBundle.build = ""
        XCTAssertNil(emptyBundle.versionBuild)
    }

    private func makeBundle(at url: URL, version: String, build: String) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("MacOS", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Frameworks", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/rime-data", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/KnowType_KnowTypeSettingsUI.bundle", isDirectory: true),
            withIntermediateDirectories: true
        )
        let executableURL = contents.appendingPathComponent("MacOS/KnowTypeInputMethodApp")
        try Data().write(to: executableURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executableURL.path)
        try Data().write(to: contents.appendingPathComponent("Frameworks/librime.1.dylib"))
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.knowtype.inputmethod.KnowType",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }
}
