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
        let lockedPrefix = LockedPrefix(
            text: "我觉得这个方案",
            rawInput: "wojuedezhegefangan",
            candidateID: "rime:0"
        )
        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: lockedPrefix.rawInput,
                lockedPrefix: lockedPrefix.text,
                locale: .zhCN,
                compositionID: 1
            )
        )
        guard case .ready(let candidate) = state,
              let suffix = candidate.continuationText else {
            return XCTFail("Expected ready continuation candidate, got \(state)")
        }
        let continuations = [
            ContinuationCandidate(
                text: suffix,
                lengthLevel: .medium,
                confidence: candidate.confidence,
                provider: candidate.provider
            )
        ]
        let controller = InputCompositionController()
        let prefixCandidate = CorrectionCandidate(
            text: lockedPrefix.text,
            source: "rime:0",
            confidence: 1.0,
            correctionLevel: .contextual
        )

        let spaceResult = controller.handle(
            action: .space,
            prefixCandidates: [prefixCandidate],
            continuationCandidates: continuations,
            originalText: lockedPrefix.rawInput
        )
        let tabResult = controller.handle(
            action: .tab,
            prefixCandidates: [prefixCandidate],
            continuationCandidates: continuations,
            originalText: lockedPrefix.rawInput
        )

        XCTAssertEqual(spaceResult, .commit("我觉得这个方案"))
        XCTAssertEqual(tabResult, .commit("我觉得这个方案还有进一步优化空间"))
    }

    func testMixedInputPreservesTechnicalTokensWithoutRewritingLockedPrefix() async throws {
        let (runtime, cleanup) = try makeRuntime(
            provider: StubMVPProvider(responseText: "这个 API latency 有点高需要进一步排查接口链路耗时")
        )
        defer { cleanup() }
        let lockedPrefix = LockedPrefix(
            text: "这个 API latency 有点高",
            rawInput: "zhege api latency youdian gao",
            candidateID: "rime:0"
        )
        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: lockedPrefix.rawInput,
                lockedPrefix: lockedPrefix.text,
                locale: .mixed,
                compositionID: 2
            )
        )
        guard case .ready(let candidate) = state,
              let suffix = candidate.continuationText else {
            return XCTFail("Expected ready continuation candidate, got \(state)")
        }
        let continuations = [
            ContinuationCandidate(
                text: suffix,
                lengthLevel: .medium,
                confidence: candidate.confidence,
                provider: candidate.provider
            )
        ]
        let controller = InputCompositionController()
        let prefixCandidate = CorrectionCandidate(
            text: lockedPrefix.text,
            source: "rime:0",
            confidence: 1.0,
            correctionLevel: .contextual
        )

        let result = controller.handle(
            action: .tab,
            prefixCandidates: [prefixCandidate],
            continuationCandidates: continuations,
            originalText: lockedPrefix.rawInput
        )

        XCTAssertEqual(result, .commit("这个 API latency 有点高需要进一步排查接口链路耗时"))
    }

    func testEnglishPrefixLockedContinuationFlow() async throws {
        let (runtime, cleanup) = try makeRuntime(
            provider: StubMVPProvider(responseText: "I think this approach still needs more validation")
        )
        defer { cleanup() }
        let lockedPrefix = LockedPrefix(
            text: "I think this approach",
            rawInput: "I think this approach",
            candidateID: "local"
        )
        let state = await runtime.recommendation(
            for: AIRecommendationRequest(
                rawInput: lockedPrefix.rawInput,
                lockedPrefix: lockedPrefix.text,
                locale: .enUS,
                compositionID: 3
            )
        )
        guard case .ready(let candidate) = state,
              let suffix = candidate.continuationText else {
            return XCTFail("Expected ready continuation candidate, got \(state)")
        }
        let continuations = [
            ContinuationCandidate(
                text: suffix,
                lengthLevel: .medium,
                confidence: candidate.confidence,
                provider: candidate.provider
            )
        ]
        let controller = InputCompositionController()
        let prefixCandidate = CorrectionCandidate(
            text: lockedPrefix.text,
            source: "local",
            confidence: 1.0,
            correctionLevel: .none
        )

        let result = controller.handle(
            action: .tab,
            prefixCandidates: [prefixCandidate],
            continuationCandidates: continuations,
            originalText: lockedPrefix.rawInput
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
        let controller = InputCompositionController()
        let prefixCandidate = CorrectionCandidate(
            text: path,
            source: "local-protection",
            confidence: 1.0,
            correctionLevel: .none,
            protectedRanges: TextProtection.detectProtectedRanges(in: path)
        )

        XCTAssertTrue(TextProtection.requiresNoCorrection(path))
        let result = controller.handle(
            action: .space,
            prefixCandidates: [prefixCandidate],
            continuationCandidates: [],
            originalText: path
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
