import XCTest
import KnowTypeCore
@testable import KnowTypeInputMethod

final class MVPAcceptanceTests: XCTestCase {
    func testPrefixLockedChineseContinuationCommitsWithoutRewritingLockedPrefix() async {
        let engine = PrefixContinuationEngine()
        let lockedPrefix = LockedPrefix(
            text: "我觉得这个方案",
            rawInput: "wojuedezhegefangan",
            candidateID: "rime:0"
        )
        let continuations = await engine.continuations(
            for: lockedPrefix,
            context: InputContext(rawInput: lockedPrefix.rawInput, locale: .zhCN),
            lengthLevel: .medium,
            maxCandidates: 3
        )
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

    func testMixedInputPreservesTechnicalTokensAndLatencySignal() async {
        let engine = PrefixContinuationEngine()
        let lockedPrefix = LockedPrefix(
            text: "这个 API latency 有点高",
            rawInput: "zhege api latency youdian gao",
            candidateID: "rime:0"
        )
        let continuations = await engine.continuations(
            for: lockedPrefix,
            context: InputContext(rawInput: lockedPrefix.rawInput, locale: .mixed),
            lengthLevel: .medium,
            maxCandidates: 3
        )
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

    func testLatencyFallbackRequiresTechnicalTokenBoundary() {
        XCTAssertTrue(PrefixContinuationEngine.hasTechnicalLatencySignal("这个 API latency 有点高"))
        XCTAssertTrue(PrefixContinuationEngine.hasTechnicalLatencySignal("接口延迟有点高"))
        XCTAssertFalse(PrefixContinuationEngine.hasTechnicalLatencySignal("这个 rapid prototype"))
        XCTAssertFalse(PrefixContinuationEngine.hasTechnicalLatencySignal("这个 capital 开销"))
    }

    func testEnglishPrefixLockedFallbackContinuationFlow() async {
        let engine = PrefixContinuationEngine()
        let lockedPrefix = LockedPrefix(
            text: "I think this approach",
            rawInput: "I think this approach",
            candidateID: "local"
        )
        let continuations = await engine.continuations(
            for: lockedPrefix,
            context: InputContext(rawInput: lockedPrefix.rawInput, locale: .enUS),
            lengthLevel: .medium,
            maxCandidates: 3
        )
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

    func testLevelZeroSecretInputDoesNotCallCloudProvider() async {
        let secret = "Authorization: Bearer sk-test-secret-1234567890"
        let provider = RecordingMVPProvider()
        let engine = PrefixContinuationEngine(provider: provider)
        let lockedPrefix = LockedPrefix(text: secret, rawInput: secret, candidateID: "local")

        let continuations = await engine.continuations(
            for: lockedPrefix,
            context: InputContext(rawInput: secret, locale: .mixed),
            lengthLevel: .medium,
            maxCandidates: 3
        )

        XCTAssertTrue(TextProtection.containsSecretLikeContent(secret))
        XCTAssertTrue(TextProtection.requiresNoCorrection(secret))
        XCTAssertTrue(continuations.isEmpty)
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
