import Foundation
import XCTest

final class AIDebugLogSummaryScriptTests: XCTestCase {
    func testSummarizesCancellationFixtureWithoutLeakingUserText() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let output = try runSummary(
            rootURL: rootURL,
            fixture: rootURL.appendingPathComponent("Tests/Fixtures/ai-debug-cancellation.log")
        )

        XCTAssertTrue(output.contains("transport_started=2"), output)
        XCTAssertTrue(output.contains("transport_cancellation_requested=2"), output)
        XCTAssertTrue(output.contains("transport_cancelled_by_new_input=1"), output)
        XCTAssertTrue(output.contains("provider_error=1 timeout=1 unavailable=0"), output)
        XCTAssertTrue(output.contains("handleKeyTotalMs: count=4 min=5.00 p50=10.00 p90=40.00 p95=40.00 max=40.00"), output)

        for sensitive in ["woxiang", "SECRET_PROMPT", "sk-test", "候选", "输出"] {
            XCTAssertFalse(output.contains(sensitive), "summary leaked \(sensitive): \(output)")
        }
    }

    func testEmptyLogSucceedsWithZeroEvents() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let emptyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-empty-ai-log-\(UUID().uuidString).log")
        try Data().write(to: emptyURL)
        defer { try? FileManager.default.removeItem(at: emptyURL) }

        let output = try runSummary(rootURL: rootURL, fixture: emptyURL)

        XCTAssertTrue(output.contains("aiEvents=0"), output)
        XCTAssertTrue(output.contains("handleKeyTotalMs: count=0"), output)
        XCTAssertTrue(output.contains("transportSamples:\n  none"), output)
    }

    func testMissingLogFileFailsClearly() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-missing-ai-log-\(UUID().uuidString).log")

        let result = try runSummaryProcess(rootURL: rootURL, fixture: missingURL)

        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("log file does not exist"), result.stderr)
    }

    func testCooldownActiveCountsAsUnavailableHealthSignal() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let logURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-cooldown-ai-log-\(UUID().uuidString).log")
        try """
        KnowType debug: category=ai stage=cooldown_active requestID=REQ-COOLDOWN compositionID=7 rawLength=8 rawRevision=21 provider=openai_chat elapsedMs=0 reason=AI_暂不可用

        """.write(to: logURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: logURL) }

        let output = try runSummary(rootURL: rootURL, fixture: logURL)

        XCTAssertTrue(output.contains("cooldown_active=1"), output)
        XCTAssertTrue(output.contains("provider_error=0 timeout=0 unavailable=1"), output)
    }

    func testSampleLimitZeroOutputsNoTransportSamples() throws {
        let rootURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let result = try runSummaryProcess(
            rootURL: rootURL,
            fixture: rootURL.appendingPathComponent("Tests/Fixtures/ai-debug-cancellation.log"),
            extraArguments: ["--sample-limit", "0"]
        )

        XCTAssertEqual(result.status, 0, result.stderr)
        XCTAssertTrue(result.stdout.contains("transport_started=2"), result.stdout)
        XCTAssertTrue(result.stdout.contains("transportSamples:\n  none\n"), result.stdout)
        XCTAssertFalse(result.stdout.contains("  stage="), result.stdout)
    }

    private func runSummary(rootURL: URL, fixture: URL) throws -> String {
        let result = try runSummaryProcess(rootURL: rootURL, fixture: fixture)
        XCTAssertEqual(result.status, 0, result.stderr)
        return result.stdout
    }

    private func runSummaryProcess(
        rootURL: URL,
        fixture: URL,
        extraArguments: [String] = []
    ) throws -> (
        status: Int32,
        stdout: String,
        stderr: String
    ) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [
            "-B",
            rootURL.appendingPathComponent("scripts/summarize-ai-debug-log.py").path
        ] + extraArguments + [
            fixture.path
        ]
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"
        ]

        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        try process.run()

        // Drain stdout and stderr concurrently before waitUntilExit to avoid pipe buffer deadlocks.
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outputBox = DataBox()
        let errorBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outputBox.data = output.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errorBox.data = error.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.wait()
        process.waitUntilExit()

        let stdout = String(data: outputBox.data, encoding: .utf8) ?? ""
        let stderr = String(data: errorBox.data, encoding: .utf8) ?? ""
        return (process.terminationStatus, stdout, stderr)
    }
}
