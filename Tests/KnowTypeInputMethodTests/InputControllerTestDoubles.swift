import Foundation
import XCTest
import KnowTypeAI
@testable import KnowTypeInputMethod
import KnowTypeCore
import KnowTypeProviders
import KnowTypeSettingsUI

#if canImport(InputMethodKit)
import AppKit
import InputMethodKit
#endif

// MARK: - Shared Coordinator Test Harness

class InputControllerCoordinatorTestCase: XCTestCase {}

extension InputControllerCoordinatorTestCase {
    func makeCoordinator(
        client: FakeInputControllerClient,
        provider: (any LLMProvider)? = nil,
        aiRecommendationProvider: (any AIRecommendationProviding)? = nil,
        aiRecommendationProviderAvailability: (any AIRecommendationProviderAvailabilitySnapshotting)? = nil,
        aiContextEventRecorder: (any AIContextEventRecording)? = nil,
        aiAcceptedLearning: (any AIAcceptedLearningRecording & AIAcceptedLearningSnapshotProviding)? = nil,
        aiAcceptedFeedback: (any AIAcceptedFeedbackRecording & AIAcceptedFeedbackSnapshotProviding)? = nil,
        aiRecommendationDispatchDebounceMilliseconds: Int = 0,
        aiDiagnosticSink: any AIRecommendationDiagnosticSink = OSLogAIRecommendationDiagnosticSink(),
        lexicalProfileStore: LexicalProfileStore = .inMemory(),
        lexicalProfileRefreshGate: LexicalProfileRefreshGate = LexicalProfileRefreshGate(),
        rimeUserDBTextProvider: (any RimeUserDBTextSnapshotProviding)? = nil,
        enablesAsyncSuggestionRefresh: Bool = false,
        inputModePreferences: InputModePreferences = .standard,
        inputModePreferenceStore: (any InputModePreferenceStore)? = nil,
        inputModeStateRuntime: (any InputModeStateRuntime)? = nil,
        runtimePreferences: InputMethodRuntimePreferences = .standard,
        runtimePreferenceStore: (any InputMethodRuntimePreferenceStore)? = nil,
        conversionEngine: (any KnowTypeConversionEngine)? = nil,
        conversionEngineFactory: (@Sendable () -> any KnowTypeConversionEngine)? = nil,
        clientCompatibilityPolicy: InputClientCompatibilityPolicy = InputClientCompatibilityPolicy(),
        screenProvider: any ScreenGeometryProviding = FixedInputControllerScreenProvider(),
        notificationCenter: NotificationCenter = .default
    ) -> (
        InputControllerCoordinator,
        FakeInputControllerHost
    ) {
        let host = FakeInputControllerHost()
        host.currentClientValue = client
        let effectiveConversionEngine = conversionEngine
            ?? (conversionEngineFactory == nil ? FixtureNativeConversionEngine() : nil)
        let coordinator = InputControllerCoordinator(
            provider: provider,
            inputModePreferenceStore: inputModePreferenceStore ?? FixedInputModePreferenceStore(preferences: inputModePreferences),
            inputModeStateRuntime: inputModeStateRuntime,
            runtimePreferenceStore: runtimePreferenceStore ?? FixedInputMethodRuntimePreferenceStore(preferences: runtimePreferences),
            initialRuntimePreferences: runtimePreferences,
            initialAppBundleID: client.bundleIdentifier,
            aiRecommendationProvider: aiRecommendationProvider,
            aiRecommendationProviderAvailability: aiRecommendationProviderAvailability,
            aiContextEventRecorder: aiContextEventRecorder,
            aiAcceptedLearning: aiAcceptedLearning,
            aiAcceptedFeedback: aiAcceptedFeedback,
            aiRecommendationDispatchDebounceMilliseconds: aiRecommendationDispatchDebounceMilliseconds,
            aiDiagnosticSink: aiDiagnosticSink,
            lexicalProfileStore: lexicalProfileStore,
            lexicalProfileRefreshGate: lexicalProfileRefreshGate,
            rimeUserDBTextProvider: rimeUserDBTextProvider,
            conversionEngine: effectiveConversionEngine,
            conversionEngineFactory: conversionEngineFactory,
            clientCompatibilityPolicy: clientCompatibilityPolicy,
            host: host,
            anchorResolver: CandidateAnchorResolver(
                screenProvider: screenProvider,
                accessibilityProvider: NoopAccessibilityAnchorProvider(),
                traceEnabled: false
            ),
            enablesAsyncSuggestionRefresh: enablesAsyncSuggestionRefresh,
            notificationCenter: notificationCenter
        )
        return (coordinator, host)
    }

    @MainActor
    @nonobjc
    func waitUntilOnMainActor(
        timeout: TimeInterval = 3,
        condition: () -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    @MainActor
    func waitUntil(
        timeout: TimeInterval = 3,
        condition: @escaping () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return await condition()
    }

    func keyCode(forNumber number: Int) -> Int {
        switch number {
        case 0: return 29
        case 1: return 18
        case 2: return 19
        case 3: return 20
        case 4: return 21
        case 5: return 23
        case 6: return 22
        case 7: return 26
        case 8: return 28
        case 9: return 25
        default: return -1
        }
    }

    @MainActor
    func waitForAIRecommendationRequest(
        _ provider: RecordingAIRecommendationProvider,
        timeout: TimeInterval = 3
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let requests = await provider.requests
            if !requests.isEmpty {
                return true
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let requests = await provider.requests
        return !requests.isEmpty
    }

    @MainActor
    func waitForStableAIRecommendationRequestCount(
        _ provider: RecordingAIRecommendationProvider,
        timeout: TimeInterval = 3,
        quietInterval: TimeInterval = 0.15
    ) async -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        var lastCount = -1
        var lastChange = Date()
        while Date() < deadline {
            let count = (await provider.requests).count
            if count != lastCount {
                lastCount = count
                lastChange = Date()
            } else if count > 0,
                      Date().timeIntervalSince(lastChange) >= quietInterval {
                return count
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return (await provider.requests).count
    }
}

// MARK: - Shared Test Doubles

final class ModeSyncConversionRecorder: @unchecked Sendable {
    var snapshots: [InputModeSnapshot] = []
}

struct ModeSyncRecordingConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = false
    var snapshot = ConversionEngineSnapshot(engineName: "mode-sync-recording")
    let recorder: ModeSyncConversionRecorder

    mutating func synchronizeInputMode(_ snapshot: InputModeSnapshot) {
        recorder.snapshots.append(snapshot)
    }

    mutating func reset() {}

    mutating func process(_: ConversionEngineKey) -> ConversionEngineResult {
        ConversionEngineResult(handled: false, snapshot: snapshot)
    }
}

struct FixtureNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    var activeSchemaID = "pinyin_simp"
    private var rawInput = ""
    private var currentSnapshot = ConversionEngineSnapshot(engineName: "native-test")

    init(activeSchemaID: String = "pinyin_simp") {
        self.activeSchemaID = activeSchemaID
    }

    var snapshot: ConversionEngineSnapshot {
        currentSnapshot
    }

    mutating func reset() {
        rawInput = ""
        currentSnapshot = makeSnapshot()
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            if InputSymbolTransformer.isSymbolInput(text) {
                currentSnapshot = makeSnapshot()
                return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
            }
            rawInput += text
            currentSnapshot = makeSnapshot()
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .space, .commitComposition:
            let candidates = candidateTexts(for: rawInput)
            guard let commit = candidates.first else {
                currentSnapshot = makeSnapshot()
                return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
            }
            rawInput = ""
            currentSnapshot = makeSnapshot()
            return ConversionEngineResult(handled: true, commitText: commit, snapshot: currentSnapshot)
        case .selectCandidateOnCurrentPage(let index), .selectCandidate(let index):
            let candidates = candidateTexts(for: rawInput)
            guard candidates.indices.contains(index) else {
                currentSnapshot = makeSnapshot()
                return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
            }
            let commit = candidates[index]
            rawInput = ""
            currentSnapshot = makeSnapshot()
            return ConversionEngineResult(handled: true, commitText: commit, snapshot: currentSnapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            currentSnapshot = makeSnapshot()
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .highlightCandidateOnCurrentPage, .pageUp, .pageDown:
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        }
    }

    private func makeSnapshot() -> ConversionEngineSnapshot {
        let candidates = candidateTexts(for: rawInput).enumerated().map { index, text in
            ConversionEngineCandidate(
                text: text,
                index: index,
                confidence: 1 - Double(index) * 0.01,
                source: "native-test"
            )
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: candidates,
            highlightedIndex: 0,
            pageSize: candidates.count,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-test"
        )
    }

    private func candidateTexts(for rawInput: String) -> [String] {
        guard !rawInput.isEmpty else {
            return []
        }
        switch rawInput {
        case "n":
            return ["你", "呢"]
        case "ni":
            return ["你", "尼"]
        case "wsm":
            return ["为什么", "为啥"]
        case "zhegeapi":
            return ["这个 API", "这个接口"]
        case "zz":
            return ["在这", "组织"]
        case "wojuedezhegefagnan":
            return ["我觉得这个方案", "我觉得这个方法"]
        default:
            return ["候选\(rawInput)", "备选\(rawInput)"]
        }
    }
}

struct SpaceUpdatingNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var didHandleSpace = false

    init() {}

    var snapshot: ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "native-test")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [
                ConversionEngineCandidate(
                    text: didHandleSpace ? "after-space" : "before-space",
                    index: 0,
                    source: "native-test"
                )
            ],
            highlightedIndex: 0,
            pageSize: 1,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-test"
        )
    }

    mutating func reset() {
        rawInput = ""
        didHandleSpace = false
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            rawInput += text
            didHandleSpace = false
        case .space:
            didHandleSpace = true
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
        case .selectCandidateOnCurrentPage, .selectCandidate, .highlightCandidateOnCurrentPage, .pageUp, .pageDown, .commitComposition:
            break
        }
        return ConversionEngineResult(handled: true, snapshot: snapshot)
    }
}

struct BypassUntilResetConversionEngine: KnowTypeConversionEngine {
    private var rawInput = ""
    private var bypassed = false

    init() {}

    var isNativeActive: Bool {
        !bypassed
    }

    var snapshot: ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: bypassed ? "traditional-fallback" : "native-test")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [
                ConversionEngineCandidate(
                    text: bypassed ? "fallback-\(rawInput)" : "native-\(rawInput)",
                    index: 0,
                    source: bypassed ? "traditional-fallback" : "native-test"
                )
            ],
            highlightedIndex: 0,
            pageSize: 1,
            pageNumber: 0,
            isLastPage: true,
            engineName: bypassed ? "traditional-fallback" : "native-test"
        )
    }

    mutating func reset() {
        rawInput = ""
        bypassed = false
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            if text.unicodeScalars.contains(where: { !$0.isASCII }) {
                bypassed = true
            }
            rawInput += text
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
        case .space, .selectCandidateOnCurrentPage, .selectCandidate, .highlightCandidateOnCurrentPage, .pageUp, .pageDown, .commitComposition:
            break
        }
        return ConversionEngineResult(handled: true, snapshot: snapshot)
    }
}

struct NativeHandledNoCommitConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var currentSnapshot = ConversionEngineSnapshot(engineName: "native-test")

    init() {}

    var snapshot: ConversionEngineSnapshot {
        currentSnapshot
    }

    mutating func reset() {
        rawInput = ""
        currentSnapshot = ConversionEngineSnapshot(engineName: "native-test")
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            rawInput += text
            currentSnapshot = makeSnapshot()
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .space, .selectCandidateOnCurrentPage, .selectCandidate, .highlightCandidateOnCurrentPage, .commitComposition:
            currentSnapshot = makeSnapshot()
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            currentSnapshot = makeSnapshot()
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .pageUp, .pageDown:
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        }
    }

    private func makeSnapshot() -> ConversionEngineSnapshot {
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [
                ConversionEngineCandidate(text: "你", index: 0, source: "native-test"),
                ConversionEngineCandidate(text: "尼", index: 1, source: "native-test")
            ],
            highlightedIndex: 0,
            pageSize: 2,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-test"
        )
    }
}

struct CommitCompositionUnhandledNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""

    init() {}

    var snapshot: ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "native-commit-unhandled")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [ConversionEngineCandidate(text: "候选\(rawInput)", index: 0, source: "native-test")],
            highlightedIndex: 0,
            pageSize: 1,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-commit-unhandled"
        )
    }

    mutating func reset() {
        rawInput = ""
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            rawInput += text
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .commitComposition:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space,
             .selectCandidateOnCurrentPage,
             .selectCandidate,
             .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}

struct NativeEndedNoCommitConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var currentSnapshot = ConversionEngineSnapshot(engineName: "native-ended-no-commit")

    init() {}

    var snapshot: ConversionEngineSnapshot {
        currentSnapshot
    }

    mutating func reset() {
        rawInput = ""
        currentSnapshot = ConversionEngineSnapshot(engineName: "native-ended-no-commit")
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            rawInput += text
            currentSnapshot = ConversionEngineSnapshot(
                rawInput: rawInput,
                preedit: rawInput,
                candidates: [ConversionEngineCandidate(text: "候选\(rawInput)", index: 0, source: "native-test")],
                highlightedIndex: 0,
                pageSize: 1,
                pageNumber: 0,
                isLastPage: true,
                engineName: "native-ended-no-commit"
            )
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .commitComposition, .space:
            rawInput = ""
            currentSnapshot = ConversionEngineSnapshot(engineName: "native-ended-no-commit")
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            currentSnapshot = rawInput.isEmpty
                ? ConversionEngineSnapshot(engineName: "native-ended-no-commit")
                : ConversionEngineSnapshot(
                    rawInput: rawInput,
                    preedit: rawInput,
                    candidates: [ConversionEngineCandidate(text: "候选\(rawInput)", index: 0, source: "native-test")],
                    highlightedIndex: 0,
                    pageSize: 1,
                    pageNumber: 0,
                    isLastPage: true,
                    engineName: "native-ended-no-commit"
                )
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .selectCandidateOnCurrentPage,
             .selectCandidate,
             .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown:
            return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
        }
    }
}

struct TransientEmptySnapshotConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    var snapshot = ConversionEngineSnapshot(engineName: "native-transient-empty")

    mutating func reset() {
        snapshot = ConversionEngineSnapshot(engineName: "native-transient-empty")
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text, .deleteBackward:
            snapshot = ConversionEngineSnapshot(engineName: "native-transient-empty")
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space,
             .selectCandidateOnCurrentPage,
             .selectCandidate,
             .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown,
             .commitComposition:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}

final class NativeSelectionRecorder: @unchecked Sendable {
    var selectedIndices: [Int] = []
    var highlightedIndices: [Int] = []
    var spaceProcessCount = 0
}

struct RecordingNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    let candidates: [String]
    let recorder: NativeSelectionRecorder
    let spaceCommit: String?
    let source: String
    let commitsSelection: Bool
    let handlesHighlight: Bool
    private var rawInput = ""
    private var highlightedIndex = 0
    private var currentSnapshot: ConversionEngineSnapshot

    init(
        candidates: [String],
        recorder: NativeSelectionRecorder,
        spaceCommit: String? = nil,
        source: String = "native-test",
        commitsSelection: Bool = true,
        handlesHighlight: Bool = true
    ) {
        self.candidates = candidates
        self.recorder = recorder
        self.spaceCommit = spaceCommit
        self.source = source
        self.commitsSelection = commitsSelection
        self.handlesHighlight = handlesHighlight
        currentSnapshot = Self.makeSnapshot(rawInput: "", candidates: candidates, source: source)
    }

    var snapshot: ConversionEngineSnapshot {
        currentSnapshot
    }

    mutating func reset() {
        rawInput = ""
        currentSnapshot = Self.makeSnapshot(rawInput: rawInput, candidates: candidates, source: source)
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            rawInput += text
            highlightedIndex = 0
            currentSnapshot = Self.makeSnapshot(
                rawInput: rawInput,
                candidates: candidates,
                source: source,
                highlightedIndex: highlightedIndex
            )
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .space, .commitComposition:
            recorder.spaceProcessCount += 1
            currentSnapshot = Self.makeSnapshot(
                rawInput: rawInput,
                candidates: candidates,
                source: source,
                highlightedIndex: highlightedIndex
            )
            guard let spaceCommit else {
                return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
            }
            rawInput = ""
            highlightedIndex = 0
            currentSnapshot = Self.makeSnapshot(
                rawInput: rawInput,
                candidates: candidates,
                source: source,
                highlightedIndex: highlightedIndex
            )
            return ConversionEngineResult(handled: true, commitText: spaceCommit, snapshot: currentSnapshot)
        case .selectCandidateOnCurrentPage(let index), .selectCandidate(let index):
            recorder.selectedIndices.append(index)
            currentSnapshot = Self.makeSnapshot(
                rawInput: rawInput,
                candidates: candidates,
                source: source,
                highlightedIndex: highlightedIndex
            )
            guard commitsSelection,
                  candidates.indices.contains(index) else {
                return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
            }
            let commit = candidates[index]
            rawInput = ""
            highlightedIndex = 0
            currentSnapshot = Self.makeSnapshot(
                rawInput: rawInput,
                candidates: candidates,
                source: source,
                highlightedIndex: highlightedIndex
            )
            return ConversionEngineResult(handled: true, commitText: commit, snapshot: currentSnapshot)
        case .highlightCandidateOnCurrentPage(let index):
            guard handlesHighlight,
                  candidates.indices.contains(index) else {
                return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
            }
            recorder.highlightedIndices.append(index)
            highlightedIndex = index
            currentSnapshot = Self.makeSnapshot(
                rawInput: rawInput,
                candidates: candidates,
                source: source,
                highlightedIndex: highlightedIndex
            )
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            highlightedIndex = 0
            currentSnapshot = Self.makeSnapshot(
                rawInput: rawInput,
                candidates: candidates,
                source: source,
                highlightedIndex: highlightedIndex
            )
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .pageUp, .pageDown:
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        }
    }

    private static func makeSnapshot(
        rawInput: String,
        candidates: [String],
        source: String,
        highlightedIndex: Int = 0
    ) -> ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "native-test")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: candidates.enumerated().map { index, text in
                ConversionEngineCandidate(text: text, index: index, source: source)
            },
            highlightedIndex: highlightedIndex,
            pageSize: max(candidates.count, 1),
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-test"
        )
    }
}

struct CandidateOnlyNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    let candidates: [String]
    let recorder: NativeSelectionRecorder
    private var currentSnapshot: ConversionEngineSnapshot

    init(candidates: [String], recorder: NativeSelectionRecorder) {
        self.candidates = candidates
        self.recorder = recorder
        currentSnapshot = Self.makeSnapshot(candidates: candidates)
    }

    var snapshot: ConversionEngineSnapshot {
        currentSnapshot
    }

    mutating func reset() {
        currentSnapshot = Self.makeSnapshot(candidates: candidates)
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .selectCandidateOnCurrentPage(let index), .selectCandidate(let index):
            recorder.selectedIndices.append(index)
            guard candidates.indices.contains(index) else {
                return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
            }
            let commit = candidates[index]
            currentSnapshot = ConversionEngineSnapshot(engineName: "candidate-only-test")
            return ConversionEngineResult(handled: true, commitText: commit, snapshot: currentSnapshot)
        default:
            return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
        }
    }

    private static func makeSnapshot(candidates: [String]) -> ConversionEngineSnapshot {
        ConversionEngineSnapshot(
            rawInput: "",
            preedit: "",
            candidates: candidates.enumerated().map { index, text in
                ConversionEngineCandidate(text: text, index: index, source: "candidate-only-test")
            },
            highlightedIndex: 0,
            pageSize: max(candidates.count, 1),
            pageNumber: 0,
            isLastPage: true,
            engineName: "candidate-only-test"
        )
    }
}

struct PagedNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var currentPage = 0
    private var highlightedIndex = 0
    private let pages = [
        ["第一页一", "第一页二"],
        ["第二页一", "第二页二"]
    ]

    init() {}

    var snapshot: ConversionEngineSnapshot {
        makeSnapshot()
    }

    mutating func reset() {
        rawInput = ""
        currentPage = 0
        highlightedIndex = 0
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            if InputSymbolTransformer.isSymbolInput(text) {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            rawInput += text
            currentPage = 0
            highlightedIndex = 0
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .pageDown:
            guard currentPage < pages.count - 1 else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            currentPage += 1
            highlightedIndex = 0
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .pageUp:
            guard currentPage > 0 else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            currentPage -= 1
            highlightedIndex = 0
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .highlightCandidateOnCurrentPage(let index):
            guard pages[currentPage].indices.contains(index) else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            highlightedIndex = index
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space, .commitComposition:
            guard pages[currentPage].indices.contains(highlightedIndex) else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            let candidate = pages[currentPage][highlightedIndex]
            reset()
            return ConversionEngineResult(handled: true, commitText: candidate, snapshot: snapshot)
        case .selectCandidateOnCurrentPage(let index), .selectCandidate(let index):
            guard pages[currentPage].indices.contains(index) else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            let candidate = pages[currentPage][index]
            reset()
            return ConversionEngineResult(handled: true, commitText: candidate, snapshot: snapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            if rawInput.isEmpty {
                currentPage = 0
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        }
    }

    private func makeSnapshot() -> ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "native-test")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: pages[currentPage].enumerated().map { index, text in
                ConversionEngineCandidate(text: text, index: index, source: "native-test")
            },
            highlightedIndex: highlightedIndex,
            pageSize: pages[currentPage].count,
            pageNumber: currentPage,
            isLastPage: currentPage == pages.count - 1,
            engineName: "native-test"
        )
    }
}

struct PartialCommitNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var stage = 0

    init() {}

    var snapshot: ConversionEngineSnapshot {
        makeSnapshot()
    }

    mutating func reset() {
        rawInput = ""
        stage = 0
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            if InputSymbolTransformer.isSymbolInput(text) {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            rawInput += text
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space:
            if stage == 0 {
                stage = 1
                rawInput = "ceshi"
                return ConversionEngineResult(
                    handled: true,
                    commitText: "我想",
                    snapshot: snapshot
                )
            }
            reset()
            return ConversionEngineResult(
                handled: true,
                commitText: "测试",
                snapshot: snapshot
            )
        case .commitComposition:
            reset()
            return ConversionEngineResult(
                handled: true,
                commitText: "我想测试",
                snapshot: snapshot
            )
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .selectCandidateOnCurrentPage, .selectCandidate, .highlightCandidateOnCurrentPage, .pageUp, .pageDown:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }

    private func makeSnapshot() -> ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "native-partial")
        }
        let preedit = stage == 1 ? "我想\(rawInput)" : rawInput
        let candidates = stage == 1
            ? [ConversionEngineCandidate(text: "测试", index: 0, source: "native-partial")]
            : [ConversionEngineCandidate(text: "我想测试", index: 0, source: "native-partial")]
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: preedit,
            candidates: candidates,
            highlightedIndex: 0,
            pageSize: candidates.count,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-partial"
        )
    }
}

final class ConversionReplayRecorder: @unchecked Sendable {
    var processedTexts: [String] = []
}

struct SymbolRecordingNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    let recorder: ConversionReplayRecorder
    private var rawInput = ""

    init(recorder: ConversionReplayRecorder) {
        self.recorder = recorder
    }

    var snapshot: ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "native-symbol")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [ConversionEngineCandidate(text: "候选\(rawInput)", index: 0, source: "native-symbol")],
            highlightedIndex: 0,
            pageSize: 1,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-symbol"
        )
    }

    mutating func reset() {
        rawInput = ""
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            recorder.processedTexts.append(text)
            rawInput += text
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space,
             .selectCandidateOnCurrentPage,
             .selectCandidate,
             .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown,
             .commitComposition:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}

struct FixedInputModePreferenceStore: InputModePreferenceStore {
    var preferences = InputModePreferences.standard

    func loadPreferences() -> InputModePreferences {
        preferences
    }

    func savePreferences(_ preferences: InputModePreferences) throws {}
}

struct FixedInputMethodRuntimePreferenceStore: InputMethodRuntimePreferenceStore {
    var preferences = InputMethodRuntimePreferences.standard

    func loadPreferences() -> InputMethodRuntimePreferences {
        preferences
    }

    func savePreferences(_ preferences: InputMethodRuntimePreferences) throws {}
}

final class MutableInputMethodRuntimePreferenceStore: InputMethodRuntimePreferenceStore, @unchecked Sendable {
    var preferences: InputMethodRuntimePreferences

    init(preferences: InputMethodRuntimePreferences) {
        self.preferences = preferences
    }

    func loadPreferences() -> InputMethodRuntimePreferences {
        preferences
    }

    func savePreferences(_ preferences: InputMethodRuntimePreferences) throws {
        self.preferences = preferences
    }
}

actor RecordingContinuationProvider: LLMProvider {
    nonisolated let providerName = "recording-continuation"
    private var recordedRequests: [LLMRequest] = []

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        recordedRequests.append(request)
        guard request.task == .continuation else {
            return LLMResponse(candidates: [])
        }
        return LLMResponse(candidates: [
            LLMCandidate(text: "继续推进", confidence: 0.9),
            LLMCandidate(text: "第二延续", confidence: 0.8)
        ])
    }

    var requests: [LLMRequest] {
        recordedRequests
    }
}

#if canImport(AppKit)
final class InMemoryTestProviderProfileStore: ProviderProfileStore, @unchecked Sendable {
    private let lock = NSLock()
    private var file: ProviderProfilesFile

    init(file: ProviderProfilesFile = ProviderProfilesFile()) {
        self.file = file
    }

    func loadProfiles() throws -> ProviderProfilesFile {
        lock.lock()
        defer { lock.unlock() }
        return file
    }

    func saveProfiles(_ profiles: ProviderProfilesFile) throws {
        lock.lock()
        defer { lock.unlock() }
        file = profiles
    }
}

@MainActor
func makeInMemorySettingsRootView() -> KnowTypeSettingsRootView {
    let notificationCenter = NotificationCenter()
    let viewModel = ProviderProfilesViewModel(
        profileStore: InMemoryTestProviderProfileStore(),
        secretStore: InMemorySecretStore(),
        loadDefaultsWhenEmpty: false
    )
    let runtimePreferencesViewModel = RuntimePreferencesViewModel(
        store: FixedInputMethodRuntimePreferenceStore(preferences: .standard),
        notificationCenter: notificationCenter
    )
    let inputModeViewModel = InputModePreferencesViewModel(
        store: FixedInputModePreferenceStore(preferences: .standard),
        notificationCenter: notificationCenter
    )
    return KnowTypeSettingsRootView(
        viewModel: viewModel,
        runtimePreferencesViewModel: runtimePreferencesViewModel,
        inputModeViewModel: inputModeViewModel
    )
}
#endif

actor RecordingAIRecommendationProvider: AIRecommendationProviding {
    private let continuation: String
    private var recordedRequests: [AIRecommendationRequest] = []

    init(continuation: String = "继续推进") {
        self.continuation = continuation
    }

    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        recordedRequests.append(request)
        let displayText = request.lockedPrefix.map { $0 + continuation } ?? continuation
        let candidate = AIRecommendationCandidate(
            prefixText: request.lockedPrefix ?? "",
            continuationText: request.lockedPrefix == nil ? nil : continuation,
            displayText: displayText,
            confidence: 0.91,
            provider: "ai-test",
            contextVersion: "test"
        )
        return .ready(candidate)
    }

    var requests: [AIRecommendationRequest] {
        recordedRequests
    }
}

final class RecommendationReturnSignal: @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var didSignal = false

    func signal() {
        lock.lock()
        didSignal = true
        lock.unlock()
        semaphore.signal()
    }

    func wait(timeout: DispatchTime) -> Bool {
        semaphore.wait(timeout: timeout) == .success
    }

    var isSignaled: Bool {
        lock.lock()
        let value = didSignal
        lock.unlock()
        return value
    }
}

actor SignaledAIRecommendationProvider: AIRecommendationProviding {
    private let returnSignal: RecommendationReturnSignal
    private let completionSignal: RecommendationReturnSignal?
    private var requestCount = 0

    init(
        returnSignal: RecommendationReturnSignal,
        completionSignal: RecommendationReturnSignal? = nil
    ) {
        self.returnSignal = returnSignal
        self.completionSignal = completionSignal
    }

    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        requestCount += 1
        let displayText = request.lockedPrefix.map { $0 + "继续推进" } ?? "继续推进"
        let candidate = AIRecommendationCandidate(
            prefixText: request.lockedPrefix ?? "",
            continuationText: request.lockedPrefix == nil ? nil : "继续推进",
            displayText: displayText,
            confidence: 0.91,
            provider: "ai-test",
            contextVersion: "test"
        )
        returnSignal.signal()
        if requestCount == 1, let completionSignal {
            _ = completionSignal.wait(timeout: .distantFuture)
        } else if completionSignal == nil {
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
        return .ready(candidate)
    }
}

actor PendingAIRecommendationProvider: AIRecommendationProviding {
    private var recordedRequests: [AIRecommendationRequest] = []

    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        recordedRequests.append(request)
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        return .unavailable(reason: "timeout")
    }

    var requests: [AIRecommendationRequest] {
        recordedRequests
    }
}

final class RecordingDiagnosticSink: AIRecommendationDiagnosticSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedEvents: [AIRecommendationDiagnosticEvent] = []

    func record(_ event: AIRecommendationDiagnosticEvent) {
        lock.lock()
        recordedEvents.append(event)
        lock.unlock()
    }

    var events: [AIRecommendationDiagnosticEvent] {
        lock.lock()
        let events = recordedEvents
        lock.unlock()
        return events
    }
}

final class RefactorRegressionConversionRecorder: @unchecked Sendable {
    var resetCount = 0
}

struct ResetRecordingNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    let recorder: RefactorRegressionConversionRecorder
    private var rawInput = ""

    var activeSchemaID = "pinyin_simp"

    init(recorder: RefactorRegressionConversionRecorder) {
        self.recorder = recorder
    }

    var snapshot: ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "native-reset-recording")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [ConversionEngineCandidate(text: "候选\(rawInput)", index: 0, source: "native-reset-recording")],
            highlightedIndex: 0,
            pageSize: 1,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-reset-recording"
        )
    }

    mutating func reset() {
        recorder.resetCount += 1
        rawInput = ""
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            rawInput += text
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .deleteBackward:
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space,
             .selectCandidateOnCurrentPage,
             .selectCandidate,
             .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown,
             .commitComposition:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}

actor RecordingAIContextEventRecorder: AIContextEventRecording {
    private var recordedEvents: [AITypingEvent] = []

    func record(_ event: AITypingEvent) async {
        recordedEvents.append(event)
    }

    var events: [AITypingEvent] {
        recordedEvents
    }
}

struct FixedInputControllerScreenProvider: ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen] = [
        CandidateAnchorScreen(
            identifier: "main",
            frame: CGRect(x: 0, y: 0, width: 800, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 760)
        )
    ]
}

final class FakeInputControllerHost: InputControllerHost {
    var currentClientValue: InputControllerClient?
    private(set) var currentClientReadCount = 0
    private(set) var panelStates: [CandidatePanelState] = []
    private(set) var candidatePanelFrames: [CandidatePanelFrame] = []
    private(set) var hideCandidatePanelCount = 0
    private(set) var scheduledOperations: [@Sendable () -> Void] = []
    private(set) var postInsertVerificationOperations: [@Sendable () -> Void] = []

    var currentClient: InputControllerClient? {
        currentClientReadCount += 1
        return currentClientValue
    }

    func resetReadCounts() {
        currentClientReadCount = 0
    }

    func applyCandidatePanelFrame(_ frame: CandidatePanelFrame, locale _: KnowTypeLocale) {
        candidatePanelFrames.append(frame)
        if frame.isVisible || frame.visibilityReason == .layoutImpossible {
            panelStates.append(frame.panelModel)
        }
        if !frame.isVisible {
            hideCandidatePanelCount += 1
        }
    }

    func scheduleDelayedReanchor(_ operation: @escaping @Sendable () -> Void) {
        scheduledOperations.append(operation)
    }

    func schedulePostInsertCaretVerification(_ operation: @escaping @Sendable () -> Void) {
        postInsertVerificationOperations.append(operation)
    }

    func runScheduledOperations() {
        let operations = scheduledOperations
        scheduledOperations.removeAll()
        operations.forEach { $0() }
    }

    func runPostInsertVerificationOperations() {
        let operations = postInsertVerificationOperations
        postInsertVerificationOperations.removeAll()
        operations.forEach { $0() }
    }
}

struct PrewarmingNativeConversionEngine: KnowTypeConversionEngine {
    var spaceCommitText: String
    private var didActivateNative = false
    private var buffer = ""

    init(spaceCommitText: String) {
        self.spaceCommitText = spaceCommitText
    }

    var isNativeActive: Bool {
        didActivateNative
    }

    var canPreemptPendingNativePrewarm: Bool {
        !didActivateNative
    }

    var snapshot: ConversionEngineSnapshot {
        ConversionEngineSnapshot(
            rawInput: buffer,
            preedit: buffer,
            candidates: [],
            engineName: didActivateNative ? "rime-native" : "rime-unavailable"
        )
    }

    mutating func reset() {
        buffer = ""
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            buffer += text
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .space:
            didActivateNative = true
            let committed = buffer.isEmpty ? nil : spaceCommitText
            buffer = ""
            return ConversionEngineResult(handled: committed != nil, commitText: committed, snapshot: snapshot)
        default:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}

struct NativeOnlySnapshotConversionEngine: KnowTypeConversionEngine {
    let recorder: RefactorRegressionConversionRecorder
    private var hasActiveSnapshot = true

    init(recorder: RefactorRegressionConversionRecorder) {
        self.recorder = recorder
    }

    var isNativeActive: Bool { true }

    var snapshot: ConversionEngineSnapshot {
        guard hasActiveSnapshot else {
            return ConversionEngineSnapshot(engineName: "rime-native")
        }
        return ConversionEngineSnapshot(
            rawInput: "",
            preedit: "ni",
            candidates: [ConversionEngineCandidate(text: "你", index: 0, source: "rime-native")],
            engineName: "rime-native"
        )
    }

    mutating func reset() {
        hasActiveSnapshot = false
        recorder.resetCount += 1
    }

    mutating func process(_: ConversionEngineKey) -> ConversionEngineResult {
        ConversionEngineResult(handled: false, snapshot: snapshot)
    }
}

final class FakeInputControllerClient: InputControllerClient, @unchecked Sendable {
    struct MarkedTextWrite: Equatable {
        var text: String
        var isAttributed: Bool
        var attributeKeyNames: Set<String>
        var selectionRange: NSRange
        var replacementRange: NSRange
    }

    struct InsertTextWrite: Equatable {
        var text: String
        var replacementRange: NSRange
    }

    var bundleIdentifierValue: String? = "com.example.host"
    var bundleIdentifier: String? {
        get {
            bundleIdentifierReadCount += 1
            return bundleIdentifierValue
        }
        set {
            bundleIdentifierValue = newValue
        }
    }
    var selectedRangeValue = NSRange(location: 10, length: 0)
    var markedRangeValue: NSRange?
    var windowLevelValue = 0
    var characterBeforeCaretValue: Character?
    var precedingTextBeforeCaretOverride: String??
    var simulatesAppKitTextBuffer = false
    var simulatedDocumentText = ""
    var firstRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
    var lineHeightRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
    private(set) var bundleIdentifierReadCount = 0
    private(set) var selectedRangeReadCount = 0
    private(set) var markedRangeReadCount = 0
    private(set) var characterBeforeCaretReadCount = 0
    private(set) var precedingTextReadCount = 0
    private(set) var markedTextWrites: [MarkedTextWrite] = []
    private(set) var insertTextWrites: [InsertTextWrite] = []
    private(set) var writeEventKinds: [String] = []

    var selectedRange: NSRange {
        selectedRangeReadCount += 1
        return selectedRangeValue
    }

    var markedRange: NSRange? {
        markedRangeReadCount += 1
        return markedRangeValue
    }

    var windowLevel: Int {
        windowLevelValue
    }

    func resetReadCounts() {
        bundleIdentifierReadCount = 0
        selectedRangeReadCount = 0
        markedRangeReadCount = 0
        characterBeforeCaretReadCount = 0
        precedingTextReadCount = 0
    }

    func characterBeforeCaret() -> Character? {
        characterBeforeCaretReadCount += 1
        return characterBeforeCaretValue
    }

    func precedingTextBeforeCaret(maxUTF16Length: Int) -> String? {
        guard maxUTF16Length > 0 else {
            return nil
        }
        if let override = precedingTextBeforeCaretOverride {
            precedingTextReadCount += 1
            return override
        }
        guard simulatesAppKitTextBuffer else {
            return nil
        }
        precedingTextReadCount += 1
        let location = selectedRangeValue.location
        guard selectedRangeValue.length == 0, location != NSNotFound else {
            return nil
        }
        if location == 0 {
            return ""
        }
        let cfDoc = simulatedDocumentText as CFString
        let docLength = CFStringGetLength(cfDoc)
        let clampedEnd = min(location, docLength)
        let fetchLength = min(clampedEnd, maxUTF16Length)
        guard let rawSlice = CFStringCreateWithSubstring(
            kCFAllocatorDefault,
            cfDoc,
            CFRange(location: clampedEnd - fetchLength, length: fetchLength)
        ) else {
            return ""
        }
        return IMKInputControllerClientAdapter.strippingOrphanSurrogates(rawSlice)
    }

    func firstRect(forCharacterRange range: NSRange) -> CGRect {
        firstRectValue
    }

    func lineHeightRect(forCharacterIndex index: Int) -> CGRect {
        lineHeightRectValue
    }

    func simulateHostDeleteBackward() {
        guard simulatesAppKitTextBuffer,
              markedRangeValue == nil,
              selectedRangeValue.length == 0,
              selectedRangeValue.location > 0 else {
            return
        }
        let mutable = NSMutableString(string: simulatedDocumentText)
        guard selectedRangeValue.location <= mutable.length else {
            return
        }
        let deleteRange = mutable.rangeOfComposedCharacterSequence(at: selectedRangeValue.location - 1)
        mutable.deleteCharacters(in: deleteRange)
        simulatedDocumentText = mutable as String
        selectedRangeValue = NSRange(location: deleteRange.location, length: 0)
    }

    func setMarkedText(
        _ text: InputClientMarkedText,
        selectionRange: NSRange,
        replacementRange: NSRange
    ) {
        writeEventKinds.append("markedText")
        markedTextWrites.append(
            MarkedTextWrite(
                text: text.string,
                isAttributed: text.isAttributed,
                attributeKeyNames: text.attributeKeyNames,
                selectionRange: selectionRange,
                replacementRange: replacementRange
            )
        )
        if simulatesAppKitTextBuffer {
            let mutable = NSMutableString(string: simulatedDocumentText)
            let targetRange: NSRange
            if replacementRange.location != NSNotFound {
                targetRange = replacementRange
            } else if let currentMarked = markedRangeValue {
                targetRange = currentMarked
            } else {
                targetRange = selectedRangeValue
            }
            let clampedLocation = max(0, min(targetRange.location, mutable.length))
            let clampedLength = max(0, min(targetRange.length, mutable.length - clampedLocation))
            mutable.replaceCharacters(
                in: NSRange(location: clampedLocation, length: clampedLength),
                with: text.string
            )
            simulatedDocumentText = mutable as String
            let insertedUTF16Length = (text.string as NSString).length
            if insertedUTF16Length == 0 {
                markedRangeValue = nil
                selectedRangeValue = NSRange(location: clampedLocation, length: 0)
            } else {
                markedRangeValue = NSRange(location: clampedLocation, length: insertedUTF16Length)
                let selLoc = selectionRange.location == NSNotFound
                    ? insertedUTF16Length
                    : max(0, min(selectionRange.location, insertedUTF16Length))
                let selLen = max(0, min(selectionRange.length, insertedUTF16Length - selLoc))
                selectedRangeValue = NSRange(location: clampedLocation + selLoc, length: selLen)
            }
            return
        }
        if text.string.isEmpty {
            markedRangeValue = nil
        } else {
            let location = replacementRange.location == NSNotFound
                ? selectedRangeValue.location
                : replacementRange.location
            markedRangeValue = NSRange(location: location, length: (text.string as NSString).length)
        }
    }

    func insertText(_ text: String, replacementRange: NSRange) {
        writeEventKinds.append("insertText")
        insertTextWrites.append(
            InsertTextWrite(
                text: text,
                replacementRange: replacementRange
            )
        )
        if simulatesAppKitTextBuffer {
            let mutable = NSMutableString(string: simulatedDocumentText)
            let targetRange: NSRange
            if replacementRange.location != NSNotFound {
                targetRange = replacementRange
            } else if let currentMarked = markedRangeValue {
                targetRange = currentMarked
            } else {
                targetRange = selectedRangeValue
            }
            let clampedLocation = max(0, min(targetRange.location, mutable.length))
            let clampedLength = max(0, min(targetRange.length, mutable.length - clampedLocation))
            mutable.replaceCharacters(
                in: NSRange(location: clampedLocation, length: clampedLength),
                with: text
            )
            simulatedDocumentText = mutable as String
            markedRangeValue = nil
            selectedRangeValue = NSRange(
                location: clampedLocation + (text as NSString).length,
                length: 0
            )
        }
    }
}

final class Batch3NativeCallRecorder: @unchecked Sendable {
    var textInputs: [String] = []
}

struct Batch3ScriptedNativeEngine: KnowTypeConversionEngine {
    enum DeleteBehavior {
        case keepRawSameUpdateCandidates([String])
        case endComposition
    }

    var isNativeActive = true
    var activeSchemaID = "pinyin_simp"
    private var rawInput = ""
    private var candidates: [String]
    private var autoCommitOnText: [String: String]
    private var normalizedRawOnText: [String: String]
    private var deleteBackwardBehaviors: [DeleteBehavior]
    private var partialSelectResult: (commitText: String, remainingRaw: String, remainingCandidates: [String])?
    private var commitCompositionSequence: [(commitText: String, remainingRaw: String, remainingCandidates: [String])]
    private var declineSecondSingleQuote: Bool
    private var singleQuoteCount = 0
    private let recorder: Batch3NativeCallRecorder?

    init(
        candidates: [String],
        autoCommitOnText: [String: String] = [:],
        normalizedRawOnText: [String: String] = [:],
        deleteBackwardBehaviors: [DeleteBehavior] = [],
        partialSelectResult: (commitText: String, remainingRaw: String, remainingCandidates: [String])? = nil,
        commitCompositionSequence: [(commitText: String, remainingRaw: String, remainingCandidates: [String])] = [],
        declineSecondSingleQuote: Bool = false,
        recorder: Batch3NativeCallRecorder? = nil
    ) {
        self.candidates = candidates
        self.autoCommitOnText = autoCommitOnText
        self.normalizedRawOnText = normalizedRawOnText
        self.deleteBackwardBehaviors = deleteBackwardBehaviors
        self.partialSelectResult = partialSelectResult
        self.commitCompositionSequence = commitCompositionSequence
        self.declineSecondSingleQuote = declineSecondSingleQuote
        self.recorder = recorder
    }

    var snapshot: ConversionEngineSnapshot {
        guard !rawInput.isEmpty else {
            return ConversionEngineSnapshot(engineName: "batch3-scripted-native")
        }
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: candidates.enumerated().map { index, text in
                ConversionEngineCandidate(
                    text: text,
                    index: index,
                    source: ConversionCandidateSource.encode("batch3-scripted-native", nativeIndex: index)
                )
            },
            highlightedIndex: 0,
            pageSize: max(candidates.count, 1),
            pageNumber: 0,
            isLastPage: true,
            engineName: "batch3-scripted-native"
        )
    }

    mutating func reset() {
        rawInput = ""
    }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            recorder?.textInputs.append(text)
            if text == "'" {
                singleQuoteCount += 1
                if declineSecondSingleQuote && singleQuoteCount >= 2 {
                    return ConversionEngineResult(handled: false, snapshot: snapshot)
                }
            }
            if let commit = autoCommitOnText[text] {
                rawInput = ""
                return ConversionEngineResult(handled: true, commitText: commit, snapshot: snapshot)
            }
            if let normalized = normalizedRawOnText[text] {
                rawInput = normalized
            } else {
                rawInput += text
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .deleteBackward:
            if !deleteBackwardBehaviors.isEmpty {
                switch deleteBackwardBehaviors.removeFirst() {
                case .keepRawSameUpdateCandidates(let updated):
                    candidates = updated
                    return ConversionEngineResult(handled: true, snapshot: snapshot)
                case .endComposition:
                    rawInput = ""
                    return ConversionEngineResult(handled: true, snapshot: snapshot)
                }
            }
            if !rawInput.isEmpty {
                rawInput.removeLast()
            }
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .selectCandidateOnCurrentPage(let index), .selectCandidate(let index):
            guard candidates.indices.contains(index) else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            if let partial = partialSelectResult {
                partialSelectResult = nil
                rawInput = partial.remainingRaw
                candidates = partial.remainingCandidates
                return ConversionEngineResult(handled: true, commitText: partial.commitText, snapshot: snapshot)
            }
            let selected = candidates[index]
            rawInput = ""
            return ConversionEngineResult(handled: true, commitText: selected, snapshot: snapshot)
        case .commitComposition:
            if !commitCompositionSequence.isEmpty {
                let step = commitCompositionSequence.removeFirst()
                rawInput = step.remainingRaw
                candidates = step.remainingCandidates
                return ConversionEngineResult(handled: true, commitText: step.commitText, snapshot: snapshot)
            }
            guard !rawInput.isEmpty, let first = candidates.first else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            rawInput = ""
            return ConversionEngineResult(handled: true, commitText: first, snapshot: snapshot)
        case .space:
            guard !rawInput.isEmpty, let first = candidates.first else {
                return ConversionEngineResult(handled: false, snapshot: snapshot)
            }
            rawInput = ""
            return ConversionEngineResult(handled: true, commitText: first, snapshot: snapshot)
        case .highlightCandidateOnCurrentPage, .pageUp, .pageDown:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}


actor CountingRimeUserDBTextSnapshotProvider: RimeUserDBTextSnapshotProviding {
    private var count = 0
    private var schemaIDs: [String] = []

    func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        count += 1
        schemaIDs.append(schemaID)
        return RimeUserDBTextSnapshot(
            schemaID: schemaID,
            fileURL: URL(fileURLWithPath: "/tmp/\(schemaID).userdb.txt"),
            content: "长期高频\tchang qi gao pin\t5\n"
        )
    }

    var requestCount: Int {
        count
    }

    var requestedSchemaIDs: [String] {
        schemaIDs
    }
}

#if canImport(InputMethodKit)
final class FakeIMKTextInput: NSObject, IMKTextInput {
    var bundleIdentifierValue = "com.example.host"
    var windowLevelValue: CGWindowLevel = 0
    var documentText = ""
    var selectedRangeValue = NSRange(location: 0, length: 0)
    var markedRangeValue = NSRange(location: NSNotFound, length: NSNotFound)
    var firstRectValue = CGRect(x: 0, y: 0, width: 0, height: 18)
    var lineHeightRectValue = CGRect(x: 0, y: 0, width: 0, height: 18)
    private(set) var bundleIdentifierCallCount = 0
    private(set) var windowLevelCallCount = 0
    private(set) var markedTextWrites: [FakeInputControllerClient.MarkedTextWrite] = []
    private(set) var insertTextWrites: [FakeInputControllerClient.InsertTextWrite] = []
    var attributedSubstringRanges: [NSRange] = []

    func insertText(_ string: Any!, replacementRange: NSRange) {
        insertTextWrites.append(
            FakeInputControllerClient.InsertTextWrite(
                text: string as? String ?? "",
                replacementRange: replacementRange
            )
        )
    }

    func setMarkedText(
        _ string: Any!,
        selectionRange: NSRange,
        replacementRange: NSRange
    ) {
        let attributed = string as? NSAttributedString
        let plain = string as? String
        markedTextWrites.append(
            FakeInputControllerClient.MarkedTextWrite(
                text: attributed?.string ?? plain ?? "",
                isAttributed: attributed != nil,
                attributeKeyNames: Self.attributeKeyNames(in: attributed),
                selectionRange: selectionRange,
                replacementRange: replacementRange
            )
        )
    }

    private static func attributeKeyNames(in text: NSAttributedString?) -> Set<String> {
        guard let text,
              text.length > 0 else {
            return []
        }
        var names: Set<String> = []
        text.enumerateAttributes(
            in: NSRange(location: 0, length: text.length),
            options: []
        ) { attributes, _, _ in
            attributes.keys.forEach { names.insert($0.rawValue) }
        }
        return names
    }

    func selectedRange() -> NSRange {
        selectedRangeValue
    }

    func markedRange() -> NSRange {
        markedRangeValue
    }

    func attributedSubstring(from range: NSRange) -> NSAttributedString! {
        attributedSubstringRanges.append(range)
        let text = documentText as NSString
        guard range.location != NSNotFound,
              range.length != NSNotFound,
              range.location >= 0,
              range.length >= 0,
              NSMaxRange(range) <= text.length else {
            return nil
        }
        return NSAttributedString(string: text.substring(with: range))
    }

    func length() -> Int {
        (documentText as NSString).length
    }

    func characterIndex(
        for point: NSPoint,
        tracking mappingMode: IMKLocationToOffsetMappingMode,
        inMarkedRange: UnsafeMutablePointer<ObjCBool>!
    ) -> Int {
        NSNotFound
    }

    func attributes(
        forCharacterIndex index: Int,
        lineHeightRectangle lineRect: NSRectPointer!
    ) -> [AnyHashable: Any]! {
        lineRect?.pointee = lineHeightRectValue
        return [:]
    }

    func validAttributesForMarkedText() -> [Any]! {
        []
    }

    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}

    func selectMode(_ modeIdentifier: String!) {}

    func supportsUnicode() -> Bool {
        true
    }

    func bundleIdentifier() -> String! {
        bundleIdentifierCallCount += 1
        return bundleIdentifierValue
    }

    func windowLevel() -> CGWindowLevel {
        windowLevelCallCount += 1
        return windowLevelValue
    }

    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool {
        false
    }

    func uniqueClientIdentifierString() -> String! {
        "fake-imk-client"
    }

    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! {
        ""
    }

    func firstRect(
        forCharacterRange aRange: NSRange,
        actualRange: NSRangePointer!
    ) -> NSRect {
        firstRectValue
    }
}
#endif
