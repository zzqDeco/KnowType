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
        let dotKnowType = home.appendingPathComponent(".knowtype", isDirectory: true)
        let bundle = root.appendingPathComponent("KnowType.app", isDirectory: true)

        try FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rimeUserDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dotKnowType, withIntermediateDirectories: true)
        try makeBundle(at: bundle, version: "0.3.0", build: "42")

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
        try Data().write(to: contents.appendingPathComponent("MacOS/KnowTypeInputMethodApp"))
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
