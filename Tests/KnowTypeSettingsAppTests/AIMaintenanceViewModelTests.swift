import Foundation
import KnowTypeAI
import XCTest
@testable import KnowTypeSettingsUI

@MainActor
final class AIMaintenanceViewModelTests: XCTestCase {
    func testRebuildAndClearRunOffMainThreadPreserveUserDocumentsAndRefreshDiagnostics() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-ai-maintenance-vm-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        let aiDir = support.appendingPathComponent("AI", isDirectory: true)
        let rimeDir = support.appendingPathComponent("Rime", isDirectory: true)
        try FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: rimeDir, withIntermediateDirectories: true)

        let envURL = aiDir.appendingPathComponent("ENV.md")
        let correctionURL = aiDir.appendingPathComponent("CORRECTION.md")
        let providersURL = support.appendingPathComponent("providers.v2.json")
        let rimeFileURL = rimeDir.appendingPathComponent("custom.yaml")
        try Data("# Custom ENV\n".utf8).write(to: envURL)
        try Data("# Custom Correction\n".utf8).write(to: correctionURL)
        try Data("{}".utf8).write(to: providersURL)
        try Data("patch: {}".utf8).write(to: rimeFileURL)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let record = AIAcceptedLearningRecord(
            acceptedAt: Date(timeIntervalSince1970: 1_700_000_000),
            schemaID: "pinyin_simp",
            acceptedText: "JSON Schema 可以继续推进",
            provider: "ai-test",
            contextVersion: "v1",
            candidateSource: "ai:ai-test"
        )
        var jsonl = try encoder.encode(record)
        jsonl.append(0x0A)
        try jsonl.write(to: aiDir.appendingPathComponent("accepted-ai-learning.jsonl"))

        let threadRecorder = OffMainThreadRecorder()
        var refreshCount = 0

        let viewModel = AIMaintenanceViewModel(
            applicationSupportURL: support,
            rebuildAction: {
                threadRecorder.record(isOffMain: !Thread.isMainThread)
                return try AIAcceptedLearningMaintenance(applicationSupportDirectory: support).rebuild()
            },
            clearAction: {
                threadRecorder.record(isOffMain: !Thread.isMainThread)
                return try AIAcceptedLearningMaintenance(applicationSupportDirectory: support).clear(confirm: true)
            },
            onDiagnosticsShouldRefresh: {
                refreshCount += 1
            }
        )

        let rebuilt = await viewModel.rebuildLearningSummary()
        XCTAssertTrue(rebuilt)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.statusMessage, "已重建学习摘要（采纳记录 1 条，反馈记录 0 条）。")
        XCTAssertEqual(refreshCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: aiDir.appendingPathComponent("accepted-ai-summary.json").path))

        let cleared = await viewModel.clearAcceptedLearningAndFeedback()
        XCTAssertTrue(cleared)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(
            viewModel.statusMessage,
            "已清空已采纳学习与反馈记录，Rime 词库、Provider 配置、ENV.md 与 CORRECTION.md 未受影响。"
        )
        XCTAssertEqual(refreshCount, 2)
        XCTAssertEqual(threadRecorder.values, [true, true])

        // Learning history cleared, user documents / Rime / providers untouched.
        XCTAssertFalse(FileManager.default.fileExists(atPath: aiDir.appendingPathComponent("accepted-ai-learning.jsonl").path))
        XCTAssertEqual(try String(contentsOf: envURL, encoding: .utf8), "# Custom ENV\n")
        XCTAssertEqual(try String(contentsOf: correctionURL, encoding: .utf8), "# Custom Correction\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: providersURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rimeFileURL.path))
    }

    func testOpenDocumentActionsCreateStarterDocumentsAndInvokeURLOpener() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-ai-doc-open-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        var openedURLs: [URL] = []

        let viewModel = AIMaintenanceViewModel(
            applicationSupportURL: support,
            openURL: { url in
                openedURLs.append(url)
                return true
            }
        )

        XCTAssertTrue(viewModel.openAIContextDirectory())
        XCTAssertTrue(viewModel.openEnvironmentDocument())
        XCTAssertTrue(viewModel.openCorrectionDocument())

        let aiDir = support.appendingPathComponent("AI", isDirectory: true)
        let envURL = aiDir.appendingPathComponent("ENV.md")
        let correctionURL = aiDir.appendingPathComponent("CORRECTION.md")

        XCTAssertEqual(openedURLs.map(\.standardizedFileURL.path), [
            aiDir.standardizedFileURL.path,
            envURL.standardizedFileURL.path,
            correctionURL.standardizedFileURL.path
        ])
        XCTAssertTrue(FileManager.default.fileExists(atPath: envURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: correctionURL.path))
        XCTAssertNil(viewModel.errorMessage)
    }
}

private final class OffMainThreadRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Bool] = []

    func record(isOffMain: Bool) {
        lock.lock()
        recorded.append(isOffMain)
        lock.unlock()
    }

    var values: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }
}
