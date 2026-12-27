import Foundation
import XCTest
import KnowTypeAI
import KnowTypeCore
@testable import KnowTypeInputMethod

final class MVPAcceptanceTests: XCTestCase {
    func testPrefixLockedChineseContinuationCommitsWithoutRewritingLockedPrefix() async throws {
        let (runtime, cleanup) = try makeRuntime(
            provider: StubMVPProvider(responseText: "我觉得这个方案还有进一步优化空间")
        )
        defer { cleanup() }
        let lockedPrefix = "我觉得这个方案"
        let rawInput = "wojuedezhegefangan"
        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: rawInput,
                lockedPrefix: lockedPrefix,
                locale: .zhCN,
                compositionID: 1
            )
        )
        guard case .ready(let candidate) = state else {
            return XCTFail("Expected ready continuation candidate, got \(state)")
        }
        XCTAssertEqual(candidate.prefixText, lockedPrefix)
        XCTAssertEqual(candidate.continuationText, "还有进一步优化空间")
        XCTAssertEqual(candidate.displayText, "我觉得这个方案还有进一步优化空间")

        let suggestion = SuggestionResponse(
            prefixCandidates: [
                CorrectionCandidate(
                    text: lockedPrefix,
                    source: "rime:0",
                    confidence: 1.0,
                    correctionLevel: .contextual
                )
            ]
        )
        let spaceResult = InputSessionCommitPolicy.result(
            for: .space,
            rawInput: rawInput,
            suggestion: suggestion,
            suggestionRawInput: rawInput
        )
        let tabResult = InputCommitResultPolicy.aiShortcutResult(
            for: .tab,
            aiRecommendationState: state
        )

        XCTAssertEqual(spaceResult, .commit("我觉得这个方案"))
        XCTAssertEqual(tabResult, .commit("我觉得这个方案还有进一步优化空间"))
    }

    func testMixedInputPreservesTechnicalTokensWithoutRewritingLockedPrefix() async throws {
        let (runtime, cleanup) = try makeRuntime(
            provider: StubMVPProvider(responseText: "这个 API latency 有点高需要进一步排查接口链路耗时")
        )
        defer { cleanup() }
        let lockedPrefix = "这个 API latency 有点高"
        let rawInput = "zhege api latency youdian gao"
        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: rawInput,
                lockedPrefix: lockedPrefix,
                locale: .mixed,
                compositionID: 2
            )
        )
        guard case .ready(let candidate) = state else {
            return XCTFail("Expected ready continuation candidate, got \(state)")
        }
        XCTAssertEqual(candidate.prefixText, lockedPrefix)
        XCTAssertEqual(candidate.continuationText, "需要进一步排查接口链路耗时")

        let result = InputCommitResultPolicy.aiShortcutResult(
            for: .tab,
            aiRecommendationState: state
        )

        XCTAssertEqual(result, .commit("这个 API latency 有点高需要进一步排查接口链路耗时"))
    }

    func testEnglishPrefixLockedContinuationFlow() async throws {
        let (runtime, cleanup) = try makeRuntime(
            provider: StubMVPProvider(responseText: "I think this approach still needs more validation")
        )
        defer { cleanup() }
        let lockedPrefix = "I think this approach"
        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: lockedPrefix,
                lockedPrefix: lockedPrefix,
                locale: .enUS,
                compositionID: 3
            )
        )
        guard case .ready(let candidate) = state else {
            return XCTFail("Expected ready continuation candidate, got \(state)")
        }
        XCTAssertEqual(candidate.prefixText, lockedPrefix)
        XCTAssertEqual(candidate.continuationText, " still needs more validation")

        let result = InputCommitResultPolicy.aiShortcutResult(
            for: .tab,
            aiRecommendationState: state
        )

        XCTAssertEqual(result, .commit("I think this approach still needs more validation"))
    }

    func testLevelZeroSecretInputDoesNotCallCloudProvider() async throws {
        let secret = "Authorization: Bearer sk-test-secret-1234567890"
        let provider = RecordingMVPProvider()
        let (runtime, cleanup) = try makeRuntime(provider: provider)
        defer { cleanup() }

        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: secret,
                lockedPrefix: secret,
                locale: .mixed,
                compositionID: 4
            )
        )

        XCTAssertTrue(TextProtection.containsSecretLikeContent(secret))
        XCTAssertTrue(TextProtection.requiresNoCorrection(secret))
        if case .ready = state {
            XCTFail("Secret input must not produce a ready AI continuation")
        }
        let tasks = await provider.currentTasks()
        XCTAssertTrue(tasks.isEmpty)
    }

    func testLevelZeroFilePathStaysProtectedAndCommitsUnchanged() {
        let path = "/Users/zq/project/KnowType"
        let suggestion = SuggestionResponse(
            prefixCandidates: [
                CorrectionCandidate(
                    text: path,
                    source: "local-protection",
                    confidence: 1.0,
                    correctionLevel: .none,
                    protectedRanges: TextProtection.detectProtectedRanges(in: path)
                )
            ]
        )

        XCTAssertTrue(TextProtection.requiresNoCorrection(path))
        let result = InputSessionCommitPolicy.result(
            for: .space,
            rawInput: path,
            suggestion: suggestion,
            suggestionRawInput: path
        )
        XCTAssertEqual(result, .commit(path))
    }

    private func makeRuntime(
        provider: any LLMProvider
    ) throws -> (AIRecommendationRuntime, () -> Void) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-mvp-acceptance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let runtime = AIRecommendationRuntime(
            provider: provider,
            environmentStore: EnvironmentDocumentStore(fileURL: root.appendingPathComponent("ENV.md")),
            correctionStore: CorrectionInstructionStore(fileURL: root.appendingPathComponent("CORRECTION.md")),
            debounceMilliseconds: 0
        )
        return (runtime, { try? FileManager.default.removeItem(at: root) })
    }
}

private struct StubMVPProvider: LLMProvider {
    let providerName = "stub-mvp"
    let responseText: String

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        LLMResponse(candidates: [
            LLMCandidate(text: responseText, confidence: 0.9)
        ])
    }
}

private actor RecordingMVPProvider: LLMProvider {
    nonisolated let providerName = "recording-mvp"
    private var tasks: [LLMTask] = []

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        tasks.append(request.task)
        return LLMResponse(candidates: [
            LLMCandidate(text: "provider continuation")
        ])
    }

    func currentTasks() -> [LLMTask] {
        tasks
    }
}
