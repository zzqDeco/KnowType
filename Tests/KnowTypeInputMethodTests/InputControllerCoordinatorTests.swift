import Foundation
import XCTest
import KnowTypeAI
@testable import KnowTypeInputMethod
import KnowTypeCore

#if canImport(InputMethodKit)
import AppKit
import InputMethodKit
#endif

final class InputControllerCoordinatorTests: XCTestCase {
    override func setUpWithError() throws {
        let retiredLocalConversionTests = [
            "testAsyncNoProviderRefreshPublishesLocalFallbackContinuations",
            "testAsyncPendingPunctuationAppliesRemainingSegmentBeforeCommit",
            "testAsyncPendingPunctuationDoesNotApplyPartialFallbackSegment",
            "testAsyncPendingSpaceAppliesRemainingSegmentBeforeCommit",
            "testAsyncRawIdentityVisibleSpaceDoesNotCommitHiddenAlternative",
            "testCommitCompositionPreservesResolvedSegments",
            "testDisabledAIKeepsResolvedCompositionWithoutLocalContinuations",
            "testFullyResolvedCompositionSpaceWinsBeforeNativeSpace",
            "testFullyResolvedSegmentSelectionHonorsDisabledLocalContinuationsWithoutProvider",
            "testFullyResolvedSegmentSelectionKeepsNoProviderFallbackContinuations",
            "testFullyResolvedSegmentSelectionRefreshesAIRecommendationSlot",
            "testNativeFullCandidateSelectionMapsAugmentedRowsToStableNativeIndex",
            "testNativeNoProviderSuggestionsKeepLocalFallbackContinuations",
            "testNativeSpaceHonorsSelectedContinuationBeforeRime",
            "testNumberSelectingSegmentCandidateUpdatesMarkedTextWithoutInsert",
            "testNumberTwoCommitsReadyAIRecommendationAfterSegmentResolution",
            "testPartialSegmentRefreshDoesNotAskProvider",
            "testPunctuationAfterPartialSegmentSelectionCommitsDisplayedComposition",
            "testRuntimeLexiconReloadReplaysActiveRawInputIntoReplacementConversionEngine",
            "testSegmentSpaceSelectionWinsBeforeNativeSpace",
            "testSpaceCommitsHighlightedReadyAIRecommendation",
            "testTabCommitsVisibleNoProviderFallbackContinuation",
            "testTabDoesNotCommitContinuationForPartialSegmentCandidate"
        ]
        if retiredLocalConversionTests.contains(where: name.contains) {
            throw XCTSkip("Rime-only hot path retired local conversion, segment selection, sync fallback continuations, and runtime lexicon reload behavior")
        }
    }

    func testAppendWritesMarkedTextWithoutTrustingStaleHostMarkedRange() {
        let client = FakeInputControllerClient()
        client.markedRangeValue = NSRange(location: 4, length: 1)
        let (coordinator, host, _) = makeCoordinator(client: client)

        let handled = coordinator.handle(
            stroke: InputKeyStroke(text: "n", keyCode: 45),
            client: client
        )

        XCTAssertTrue(handled)
        XCTAssertEqual(client.markedTextWrites.count, 1)
        XCTAssertFalse(client.markedTextWrites[0].text.isEmpty)
        XCTAssertEqual(
            client.markedTextWrites[0].replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertEqual(
            client.markedTextWrites[0].selectionRange.location,
            (client.markedTextWrites[0].text as NSString).length
        )
        XCTAssertEqual(host.scheduledOperations.count, 1)
        XCTAssertEqual(host.panelStates.last?.windowState.isVisible, true)
    }

    func testSpotlightClientPrefersVisualAboveCandidatePanelPlacement() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Spotlight"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.placementPreference, .preferVisualAbove)
    }

    func testNonSpotlightClientUsesAutomaticCandidatePanelPlacement() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.TextEdit"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.placementPreference, .automatic)
    }

    func testTextOnlySpaceCommitIgnoresStaleHostMarkedRange() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        let firstCandidate = host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text
        XCTAssertNotNil(firstCandidate)
        client.markedRangeValue = NSRange(location: 7, length: 1)

        let handled = coordinator.handleText(" ", client: client)

        XCTAssertTrue(handled)
        XCTAssertEqual(client.insertTextWrites.count, 1)
        XCTAssertEqual(client.insertTextWrites[0].text, firstCandidate)
        XCTAssertEqual(
            client.insertTextWrites[0].replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdleSpaceInsertsDirectPassthroughText() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), [" "])
        XCTAssertEqual(
            client.insertTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(host.panelStates.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdleDigitsInsertDirectPassthroughTextWithoutComposition() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        for number in [1, 2, 3] {
            XCTAssertTrue(coordinator.handleText("\(number)", client: client))
        }

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["1", "2", "3"])
        XCTAssertEqual(
            client.insertTextWrites.map(\.replacementRange),
            Array(repeating: NSRange(location: NSNotFound, length: NSNotFound), count: 3)
        )
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(host.panelStates.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdleDigitKeyCodesInsertDirectPassthroughTextWithoutComposition() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        for number in [0, 1, 2] {
            XCTAssertTrue(
                coordinator.handle(
                    stroke: InputKeyStroke(text: "\(number)", keyCode: keyCode(forNumber: number)),
                    client: client
                )
            )
        }

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["0", "1", "2"])
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(host.panelStates.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdlePassthroughIgnoresStaleHostMarkedRange() {
        let client = FakeInputControllerClient()
        client.markedRangeValue = NSRange(location: 7, length: 2)
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, " ")
        XCTAssertEqual(
            client.insertTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
    }

    func testIdleDigitsIgnoreStaleHostMarkedRange() {
        let client = FakeInputControllerClient()
        client.markedRangeValue = NSRange(location: 7, length: 2)
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("1", client: client))
        XCTAssertTrue(coordinator.handleText("2", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["1", "2"])
        XCTAssertEqual(
            client.insertTextWrites.map(\.replacementRange),
            Array(repeating: NSRange(location: NSNotFound, length: NSNotFound), count: 2)
        )
    }

    func testIdleReturnDoesNotClearStaleHostMarkedRange() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 12, length: 3)
        client.markedRangeValue = NSRange(location: 7, length: 2)
        let (coordinator, _, _) = makeCoordinator(client: client)

        let handled = coordinator.handle(
            stroke: InputKeyStroke(text: "\r", keyCode: 36),
            client: client
        )

        XCTAssertFalse(handled)
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(client.markedRangeValue, NSRange(location: 7, length: 2))
    }

    func testCompositionDisplaysRawPinyinUntilCandidateIsConfirmed() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        XCTAssertEqual(client.markedTextWrites.last?.text, "ni")
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
        XCTAssertEqual(client.insertTextWrites.count, 0)
    }

    func testReturnCommitsRawInputInsteadOfSelectedChineseCandidate() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        client.markedRangeValue = NSRange(location: 99, length: 2)
        let handled = coordinator.handle(
            stroke: InputKeyStroke(text: "\r", keyCode: 36),
            client: client
        )

        XCTAssertTrue(handled)
        XCTAssertEqual(client.insertTextWrites.last?.text, "ni")
        XCTAssertEqual(
            client.insertTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testFastSpaceThenReturnDoesNotDuplicateCommitOrReopenPanel() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        let updatesAfterCommit = host.panelStates.count

        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )
        host.runScheduledOperations()

        XCTAssertEqual(client.insertTextWrites.count, 1)
        XCTAssertEqual(client.insertTextWrites.last?.text, "你")
        XCTAssertEqual(host.panelStates.count, updatesAfterCommit)
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertGreaterThanOrEqual(host.hideCandidatePanelCount, 2)
    }

    func testFastSpaceThenSpaceDoesNotDuplicateCommitOrReopenPanel() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        let updatesAfterCommit = host.panelStates.count

        XCTAssertTrue(coordinator.handleText(" ", client: client))
        host.runScheduledOperations()

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["你", " "])
        XCTAssertEqual(host.panelStates.count, updatesAfterCommit)
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    func testSingleLetterFastSpacePublishesOrderedHiddenFrameAfterVisibleFrame() throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("d", client: client))
        let visibleFrame = try XCTUnwrap(host.candidatePanelFrames.last)
        XCTAssertTrue(visibleFrame.isVisible)
        XCTAssertEqual(visibleFrame.panelModel.windowState.viewModel.rawInput, "d")

        XCTAssertTrue(coordinator.handleText(" ", client: client))
        let hiddenFrame = try XCTUnwrap(host.candidatePanelFrames.last)

        XCTAssertFalse(hiddenFrame.isVisible)
        XCTAssertEqual(hiddenFrame.visibilityReason, .reset)
        XCTAssertGreaterThan(hiddenFrame.presentationGeneration, visibleFrame.presentationGeneration)
        XCTAssertEqual(client.insertTextWrites.map(\.text), ["候选d"])
    }

    func testCommitCompositionPreservesResolvedSegments() throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )

        coordinator.commitComposition(client: client)

        XCTAssertEqual(client.insertTextWrites.last?.text, "你shishei")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testNumberSelectingSegmentCandidateUpdatesMarkedTextWithoutInsert() throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        XCTAssertEqual(client.markedTextWrites.last?.text, "你shishei")
        XCTAssertEqual(client.insertTextWrites.count, 0)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.last?.text, "nishishei")
    }

    func testTabDoesNotCommitContinuationForPartialSegmentCandidate() throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        for character in "nish" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)

        XCTAssertTrue(
            viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            }
        )

        _ = coordinator.candidates()
        coordinator.candidateSelectionChanged("你")
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "nish")
    }

    @MainActor
    func testAsyncAppendPublishesMarkedTextAndImmediateIndexedCandidates() async {
        let client = FakeInputControllerClient()
        let lexiconRuntime = InputMethodLexiconRuntime(directories: [])
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true,
            lexiconRuntime: lexiconRuntime
        )

        let start = ContinuousClock.now
        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let elapsed = start.duration(to: .now)
        let milliseconds = Int(
            Double(elapsed.components.seconds) * 1000
                + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
        )

        XCTAssertLessThan(milliseconds, 250)
        XCTAssertEqual(client.markedTextWrites.last?.text, "zhegeapi")
        XCTAssertFalse(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty ?? true,
            "indexed local candidates should be available before async AI refreshes"
        )

        let hasCandidates = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.rawInput == "zhegeapi"
                && host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == false
        }
        XCTAssertTrue(hasCandidates)
    }

    @MainActor
    func testRuntimeLexiconReloadReplaysActiveRawInputIntoReplacementConversionEngine() async throws {
        let client = FakeInputControllerClient()
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let lexiconRuntime = InputMethodLexiconRuntime(directories: [directory])
        let recorder = ConversionReplayRecorder()
        let nativeRecorder = NativeSelectionRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true,
            lexiconRuntime: lexiconRuntime,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: nativeRecorder
            ),
            conversionEngineFactory: { _ in
                ReplayRecordingConversionEngine(recorder: recorder)
            }
        )
        try? await Task.sleep(nanoseconds: 120_000_000)
        try Data("ce shi ci\t测试词\t0.995\n".utf8)
            .write(to: directory.appendingPathComponent("user.tsv"))

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        let replayedActiveInput = await waitUntilOnMainActor {
            recorder.processedTexts.contains { !$0.isEmpty }
        }
        XCTAssertTrue(replayedActiveInput)
    }

    @MainActor
    func testAsyncPendingSpaceCommitsFirstNativeCandidateWithoutBlocking() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let firstCandidate = host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text
        XCTAssertNotNil(firstCandidate)
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, firstCandidate)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testAsyncImmediateNumberSelectionCommitsCandidateWithoutAppendingDigit() throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)
        let secondCandidate = try XCTUnwrap(viewModel.prefixCandidates.dropFirst().first?.text)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, secondCandidate)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testNativeHandledSpaceWithoutCommitConsumesInsteadOfFallingBack() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: NativeHandledNoCommitConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
    }

    func testNativeHandledNumberSelectionWithoutCommitConsumesInsteadOfFallingBack() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: NativeHandledNoCommitConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(host.panelStates.last?.windowState.isVisible == true)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: keyCode(forNumber: 1)),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
    }

    @MainActor
    func testNativeHandledSpaceCancelsPendingAsyncSuggestionPublication() async {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: SpaceUpdatingNativeConversionEngine(),
            asyncSuggestionDelayNanoseconds: 200_000_000
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text, "before-space")

        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text, "after-space")

        try? await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text, "after-space")
        XCTAssertEqual(client.insertTextWrites.count, 0)
    }

    func testDeleteToEmptyResetsConversionEngineBeforeNextComposition() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: BypassUntilResetConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("\u{E9}", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{7F}", keyCode: 51),
                client: client
            )
        )
        XCTAssertEqual(coordinator.composedString() as? String, "")

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text, "native-n")
    }

    func testSegmentSpaceSelectionWinsBeforeNativeSpace() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["候一", "候二", "候三", "候四", "候五", "候六"],
                recorder: recorder,
                spaceCommit: "native-space"
            )
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        XCTAssertEqual(client.markedTextWrites.last?.text, "你shishei")

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你是谁")
        XCTAssertEqual(recorder.spaceProcessCount, 0)
    }

    func testFullyResolvedCompositionSpaceWinsBeforeNativeSpace() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["native-one", "native-two"],
                recorder: recorder,
                spaceCommit: "native-space"
            )
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        try selectCandidate(
            text: "是谁",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 7),
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "你是谁")
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你是谁")
        XCTAssertEqual(recorder.spaceProcessCount, 0)
    }

    func testNativeFullCandidateSelectionMapsAugmentedRowsToStableNativeIndex() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let nativeCandidates = ["候一", "候二", "候三", "候四", "候五", "候六"]
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: nativeCandidates,
                recorder: recorder
            )
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)
        XCTAssertTrue(
            viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            }
        )
        let shortcutNumber = try visibleShortcutNumber(
            text: "候六",
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: String(shortcutNumber), keyCode: keyCode(forNumber: shortcutNumber)),
                client: client
            )
        )

        XCTAssertEqual(recorder.selectedIndices, [5])
        XCTAssertEqual(client.insertTextWrites.last?.text, "候六")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testNativeDuplicateCandidateSelectionUsesStableNativeIndex() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["重复", "重复", "其他"],
                recorder: recorder
            )
        )

        for character in "chongfu" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)
        XCTAssertEqual(viewModel.prefixCandidates.filter { $0.text == "重复" }.count, 2)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(recorder.selectedIndices, [1])
        XCTAssertEqual(client.insertTextWrites.last?.text, "重复")
    }

    func testNativeCandidateSelectionFailureKeepsCompositionInsteadOfCommittingRaw() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["候一", "候二"],
                recorder: recorder,
                commitsSelection: false
            )
        )

        for character in "hou" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)
        XCTAssertEqual(viewModel.prefixCandidates.map(\.text), ["候一", "候二"])

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(recorder.selectedIndices, [1])
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "hou")
    }

    func testRimeOnlyNativeSuggestionDoesNotAddSynchronousLocalFallbackContinuations() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: InputMethodRuntimePreferences(
                localContinuationEnabledWhenNoProvider: true
            ),
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder
            )
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)

        XCTAssertEqual(viewModel.prefixCandidates.map { $0.text }, ["你"])
        XCTAssertTrue(viewModel.continuationCandidates.isEmpty)
    }

    func testNativeSpaceUsesRimeSpaceForDuplicateTextWithoutStableNativeIndex() {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["重复", "重复"],
                recorder: recorder,
                spaceCommit: "native-space",
                source: "traditional-fallback"
            )
        )

        for character in "chongfu" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F701}", keyCode: 125),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(1))

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(recorder.spaceProcessCount, 1)
        XCTAssertEqual(recorder.selectedIndices, [])
        XCTAssertEqual(client.insertTextWrites.last?.text, "native-space")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testNativeArrowSelectionUpdatesRimeHighlightBeforeSpace() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["候一", "候二", "候三"],
                recorder: recorder,
                spaceCommit: "native-space"
            )
        )

        for character in "hou" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(0))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F701}", keyCode: 125),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(1))

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(recorder.highlightedIndices, [1])
        XCTAssertEqual(recorder.selectedIndices, [])
        XCTAssertEqual(recorder.spaceProcessCount, 1)
        XCTAssertEqual(client.insertTextWrites.last?.text, "native-space")
    }

    @MainActor
    func testNativeNoProviderSuggestionsKeepLocalFallbackContinuations() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["我觉得这个方案"],
                recorder: recorder
            )
        )

        for character in "wojuedezhegefagnan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        let hasFallbackContinuation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.continuationCandidates.contains {
                $0.text == "还有进一步优化空间"
            } == true
        }
        XCTAssertTrue(hasFallbackContinuation)
    }

    @MainActor
    func testNativeSpaceHonorsSelectedContinuationBeforeRime() async throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["我觉得这个方案"],
                recorder: recorder,
                spaceCommit: "native-space"
            )
        )

        for character in "wojuedezhegefagnan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFallbackContinuation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.continuationCandidates.contains {
                $0.text == "还有进一步优化空间"
            } == true
        }
        XCTAssertTrue(hasFallbackContinuation)
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)
        let prefix = try XCTUnwrap(viewModel.prefixCandidates.first?.text)
        let continuation = try XCTUnwrap(viewModel.continuationCandidates.first?.text)

        for _ in 0..<20 where host.panelStates.last?.windowState.selection != .continuationCandidate(0) {
            XCTAssertTrue(
                coordinator.handle(
                    stroke: InputKeyStroke(text: "\u{F701}", keyCode: 125),
                    client: client
                )
            )
        }
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .continuationCandidate(0))
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "\(prefix)\(continuation)")
        XCTAssertEqual(recorder.spaceProcessCount, 0)
    }

    @MainActor
    func testAsyncReadyLocalPrefixCommitsAfterCandidatePublication() async {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "wsm" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasPrefix = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == false
        }
        XCTAssertTrue(hasPrefix)

        let visiblePrefix = host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text
        XCTAssertNotNil(visiblePrefix)
        XCTAssertTrue(host.panelStates.last?.windowState.isVisible == true)
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, visiblePrefix)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testAsyncProviderPathShowsLocalPrefixesWithoutFallbackContinuations() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "wsm" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasPrefix = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == false
        }
        XCTAssertTrue(hasPrefix)

        let viewModel = host.panelStates.last?.windowState.viewModel
        XCTAssertFalse(viewModel?.prefixCandidates.isEmpty ?? true)
        XCTAssertTrue(viewModel?.continuationCandidates.isEmpty == true)
    }

    @MainActor
    func testAsyncNoProviderRefreshPublishesLocalFallbackContinuations() async {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "wo jue de zhege fagnan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        let hasFallbackContinuation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.continuationCandidates.contains {
                $0.text == "还有进一步优化空间"
            } == true
        }

        XCTAssertTrue(hasFallbackContinuation)
    }

    func testLazyAIRecommendationRuntimeDoesNotSuppressNoProviderFallbackContinuations() {
        let client = FakeInputControllerClient()
        let aiProvider = UnavailableAIRecommendationProvider()
        let providerAvailability = AIRecommendationProviderAvailabilityState(.unknown)
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiRecommendationProvider: aiProvider,
            aiRecommendationProviderAvailability: providerAvailability,
            enablesAsyncSuggestionRefresh: true
        )

        let continuations = coordinator.resolvedCompositionFallbackContinuations(
            lockedPrefixText: "我觉得这个方案",
            rawInput: "wo jue de zhege fagnan",
            client: client
        )

        XCTAssertTrue(continuations.contains { $0.text == "还有进一步优化空间" })
    }

    func testLoadedLazyProviderSuppressesNoProviderFallbackContinuations() {
        let client = FakeInputControllerClient()
        let aiProvider = UnavailableAIRecommendationProvider()
        let providerAvailability = AIRecommendationProviderAvailabilityState(.available)
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiRecommendationProvider: aiProvider,
            aiRecommendationProviderAvailability: providerAvailability,
            enablesAsyncSuggestionRefresh: true
        )

        let continuations = coordinator.resolvedCompositionFallbackContinuations(
            lockedPrefixText: "我觉得这个方案",
            rawInput: "wo jue de zhege fagnan",
            client: client
        )

        XCTAssertTrue(continuations.isEmpty)
    }

    func testEagerProviderSuppressesNoProviderFallbackContinuations() {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            enablesAsyncSuggestionRefresh: true
        )

        let continuations = coordinator.resolvedCompositionFallbackContinuations(
            lockedPrefixText: "我觉得这个方案",
            rawInput: "wo jue de zhege fagnan",
            client: client
        )

        XCTAssertTrue(continuations.isEmpty)
    }

    @MainActor
    func testTabCommitsVisibleNoProviderFallbackContinuation() async throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "wo jue de zhege fagnan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        let hasFallbackContinuation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.continuationCandidates.contains {
                $0.text == "还有进一步优化空间"
            } == true
        }
        XCTAssertTrue(hasFallbackContinuation)
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)
        let prefix = try XCTUnwrap(viewModel.prefixCandidates.first?.text)
        let continuation = try XCTUnwrap(viewModel.continuationCandidates.first?.text)
        client.markedRangeValue = NSRange(location: 99, length: 2)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "\(prefix)\(continuation)")
        XCTAssertEqual(
            client.insertTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
    }

    @MainActor
    func testPendingAIRecommendationKeepsSecondSlotAndTabDoesNotCommit() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = PendingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasPendingAI = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 推荐中..."
        }
        XCTAssertTrue(hasPendingAI)
        let viewModel = host.panelStates.last?.windowState.viewModel
        let rendered = CandidatePanelRenderer(locale: .zhCN).render(viewModel!)

        XCTAssertEqual(viewModel?.aiRecommendation.displayText, "AI 推荐中...")
        XCTAssertEqual(rendered.rows.prefix(2).map(\.kind), [.prefixCandidate, .aiRecommendation])
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "zhegeapi")
    }

    @MainActor
    func testStartedAIRecommendationLeavesTransportStaleAndDropsResultOnNewInput() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let startSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: startSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && startSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let staleRequestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        XCTAssertTrue(coordinator.handleText("x", client: client))
        let hasStaleTransport = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .cancelPrevious && $0.requestID == staleRequestID
            } && diagnosticSink.events.contains {
                $0.stage == .transportLeftStale && $0.requestID == staleRequestID
            }
        }

        XCTAssertTrue(hasStaleTransport, "\(diagnosticSink.events.map(\.stage))")
        completionSignal.signal()
        let hasStaleDrop = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped && $0.requestID == staleRequestID
            }
        }
        XCTAssertTrue(hasStaleDrop, "\(diagnosticSink.events.map(\.stage))")
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == staleRequestID
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.requestID == staleRequestID
                    && ($0.stage == .transportCancellationRequested
                        || $0.stage == .transportCancelledByNewInput
                        || $0.stage == .cancelled)
            },
            "\(diagnosticSink.events)"
        )
    }

    @MainActor
    func testAIRecommendationDiagnosticsRecordReleasedCoordinatorStaleDrop() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let startSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: startSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        var coordinator: InputControllerCoordinator? = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        ).0
        weak var weakCoordinator: InputControllerCoordinator?
        weakCoordinator = coordinator

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator?.handleText(String(character), client: client) == true)
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && startSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let requestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        coordinator = nil
        XCTAssertNil(weakCoordinator)
        completionSignal.signal()
        let hasStaleDrop = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped
                    && $0.requestID == requestID
                    && $0.reason == "coordinator_released"
            }
        }

        XCTAssertTrue(hasStaleDrop, "\(diagnosticSink.events.map(\.stage))")
        XCTAssertEqual(
            diagnosticSink.events.filter {
                $0.stage == .staleResultDropped && $0.requestID == requestID
            }.count,
            1,
            "\(diagnosticSink.events)"
        )
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == requestID
            },
            "\(diagnosticSink.events)"
        )
    }

    @MainActor
    func testCompletedAIRecommendationDoesNotEmitCancelPreviousOnNextSchedule() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasApplied = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .stateApplied }
        }
        XCTAssertTrue(hasApplied)
        let cancelCountAfterCompletion = diagnosticSink.events.filter {
            $0.stage == .cancelPrevious
        }.count

        XCTAssertTrue(coordinator.handleText("x", client: client))
        let hasLaterSchedule = await waitUntilOnMainActor {
            diagnosticSink.events.filter { $0.stage == .scheduled }.count >= 2
        }
        XCTAssertTrue(hasLaterSchedule)

        XCTAssertEqual(
            diagnosticSink.events.filter { $0.stage == .cancelPrevious }.count,
            cancelCountAfterCompletion
        )
    }

    @MainActor
    func testInvalidatingCompositionLogsActiveAIRequestID() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = PendingAIRecommendationProvider()
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasScheduled = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .scheduled }
        }
        XCTAssertTrue(hasScheduled)
        let cancelledRequestID = diagnosticSink.events.last { $0.stage == .scheduled }?.requestID

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: client
            )
        )
        let hasInvalidationCancel = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .cancelPrevious
                    && $0.requestID == cancelledRequestID
                    && $0.reason == "composition_invalidated"
            }
        }

        XCTAssertTrue(hasInvalidationCancel, "\(diagnosticSink.events)")
    }

    @MainActor
    func testStartedAIRecommendationLeavesTransportStaleAndDropsResultAfterInputControllerWillClose() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let startSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: startSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && startSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let staleRequestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        coordinator.inputControllerWillClose()
        let panelUpdatesAfterClose = host.panelStates.count
        let hasStaleTransportBeforeApply = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .cancelPrevious
                    && $0.requestID == staleRequestID
                    && $0.reason == "input_controller_will_close"
            } && diagnosticSink.events.contains {
                $0.stage == .transportLeftStale
                    && $0.requestID == staleRequestID
                    && $0.reason == "input_controller_will_close"
            }
        }

        XCTAssertTrue(hasStaleTransportBeforeApply, "\(diagnosticSink.events.map(\.stage))")
        completionSignal.signal()
        let hasStaleDrop = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped && $0.requestID == staleRequestID
            }
        }
        XCTAssertTrue(hasStaleDrop, "\(diagnosticSink.events.map(\.stage))")
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == staleRequestID
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.requestID == staleRequestID
                    && ($0.stage == .transportCancellationRequested
                        || $0.stage == .transportCancelledByNewInput
                        || $0.stage == .cancelled)
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertEqual(host.panelStates.count, panelUpdatesAfterClose)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    @MainActor
    func testReturnedAIRecommendationDoesNotApplyAfterInputControllerWillClose() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let returnSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let aiProvider = SignaledAIRecommendationProvider(
            returnSignal: returnSignal,
            completionSignal: completionSignal
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasTransportStarted = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .transportStarted }
                && returnSignal.isSignaled
        }
        XCTAssertTrue(hasTransportStarted)
        guard let requestID = diagnosticSink.events.last(where: {
            $0.stage == .transportStarted
        })?.requestID else {
            XCTFail("missing transportStarted request ID")
            return
        }

        coordinator.inputControllerWillClose()
        let panelUpdatesAfterClose = host.panelStates.count
        completionSignal.signal()

        let hasTerminalEvent = await waitUntilOnMainActor {
            diagnosticSink.events.contains {
                $0.stage == .staleResultDropped
                    && $0.requestID == requestID
                    && $0.reason == "coordinator_released"
            }
        }

        XCTAssertTrue(hasTerminalEvent, "\(diagnosticSink.events)")
        XCTAssertFalse(
            diagnosticSink.events.contains {
                $0.stage == .stateApplied && $0.requestID == requestID
            },
            "\(diagnosticSink.events)"
        )
        XCTAssertEqual(
            diagnosticSink.events.filter {
                $0.stage == .staleResultDropped && $0.requestID == requestID
            }.count,
            1,
            "\(diagnosticSink.events)"
        )
        XCTAssertEqual(host.panelStates.count, panelUpdatesAfterClose)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    @MainActor
    func testAsyncRawIdentityVisibleSpaceDoesNotCommitHiddenAlternative() async {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "vxqz" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasPrefix = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == false
        }
        XCTAssertTrue(hasPrefix)

        let visiblePrefix = host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text
        XCTAssertEqual(visiblePrefix, "vxqz")
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, visiblePrefix)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testTerminalUsesGlobalChineseModeInsteadOfAppSpecificAsciiDefault() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(coordinator.currentInputModeState().textMode, .chinese)
        XCTAssertEqual(coordinator.currentInputModeState().punctuationMode, .chinese)
        XCTAssertEqual(client.markedTextWrites.last?.text, "\u{3000}")
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.preeditDisplayText, "n")
        XCTAssertEqual(coordinator.composedString() as? String, "n")
    }

    func testCodexDefaultsToChineseInlineComposition() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.openai.codex"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertEqual(client.markedTextWrites.last?.text, "n")
        XCTAssertEqual(client.markedTextWrites.last?.isAttributed, true)
        XCTAssertNil(host.panelStates.last?.windowState.viewModel.preeditDisplayText)
        XCTAssertEqual(
            client.markedTextWrites.last?.attributeKeyNames,
            Set([
                InputClientMarkedText.tsmUnderlineAttribute.rawValue,
                InputClientMarkedText.tsmMarkedClauseSegmentAttribute.rawValue
            ])
        )
        XCTAssertEqual(client.markedTextWrites.last?.selectionRange, NSRange(location: 1, length: 0))
        XCTAssertEqual(
            client.markedTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertTrue(coordinator.handleText("i", client: client))
        let windowState = host.panelStates.last?.windowState
        XCTAssertNil(windowState?.viewModel.preeditDisplayText)
        let rendered = windowState.map {
            CandidatePanelRenderer(locale: .zhCN).render(
                $0.viewModel,
                selected: $0.selection,
                paging: $0.paging
            )
        }
        XCTAssertFalse(rendered?.rows.contains(where: { $0.kind == .preedit }) ?? true)
        XCTAssertEqual(rendered?.rows.first?.shortcutLabel, "1")
        let firstCandidate = windowState?.viewModel.prefixCandidates.first?.text
        XCTAssertNotNil(firstCandidate)

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["n", "ni"])
        XCTAssertTrue(client.markedTextWrites.allSatisfy(\.isAttributed))
        XCTAssertGreaterThan(host.scheduledOperations.count, 0)
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["n", "ni"])
        XCTAssertEqual(Array(client.writeEventKinds.suffix(2)), ["markedText", "insertText"])
        XCTAssertEqual(client.insertTextWrites.last?.text, firstCandidate)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testTerminalTextModeToggleReturnsToChineseCommitOnlyComposition() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(coordinator.currentInputModeState().textMode, .ascii)
        XCTAssertEqual(coordinator.currentInputModeState().punctuationMode, .english)
        XCTAssertFalse(coordinator.handleText("a", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(coordinator.currentInputModeState().textMode, .chinese)
        XCTAssertEqual(coordinator.currentInputModeState().punctuationMode, .chinese)
        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        let windowState = host.panelStates.last?.windowState
        XCTAssertEqual(windowState?.viewModel.preeditDisplayText, "ni")
        let renderedKinds = windowState.map {
            CandidatePanelRenderer(locale: .zhCN).render(
                $0.viewModel,
                selected: $0.selection,
                paging: $0.paging
            ).rows.map(\.kind)
        }
        XCTAssertEqual(renderedKinds?.first, .preedit)
        XCTAssertFalse(renderedKinds?.contains(.modeStatus) == true)
        XCTAssertTrue(renderedKinds?.contains(.preedit) == true)
        let firstCandidate = windowState?.viewModel.prefixCandidates.first?.text
        XCTAssertNotNil(firstCandidate)

        XCTAssertEqual(Set(client.markedTextWrites.map(\.text)), ["\u{3000}"])
        XCTAssertTrue(client.markedTextWrites.allSatisfy(\.isAttributed))
        XCTAssertGreaterThan(host.scheduledOperations.count, 0)
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertEqual(client.markedTextWrites.last?.isAttributed, true)
        XCTAssertEqual(Array(client.writeEventKinds.suffix(2)), ["markedText", "insertText"])
        XCTAssertEqual(client.insertTextWrites.last?.text, firstCandidate)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testFocusedBundleChangeDoesNotResetGlobalInputMode() {
        let codeClient = FakeInputControllerClient()
        codeClient.bundleIdentifier = "com.apple.Terminal"
        let textClient = FakeInputControllerClient()
        textClient.bundleIdentifier = "com.apple.TextEdit"
        let (coordinator, _, _) = makeCoordinator(client: codeClient)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: codeClient
            )
        )
        XCTAssertFalse(coordinator.handleText("a", client: textClient))
        XCTAssertEqual(coordinator.currentInputModeState().textMode, .ascii)
        XCTAssertEqual(coordinator.currentInputModeState().punctuationMode, .english)

        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertTrue(codeClient.insertTextWrites.isEmpty)
        XCTAssertTrue(textClient.insertTextWrites.isEmpty)
    }

    func testWidthToggleUsesSameGlobalStateAcrossFocusedBundles() {
        let codeClient = FakeInputControllerClient()
        codeClient.bundleIdentifier = "com.apple.Terminal"
        let textClient = FakeInputControllerClient()
        textClient.bundleIdentifier = "com.apple.TextEdit"
        let (coordinator, host, _) = makeCoordinator(client: codeClient)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: textClient
            )
        )

        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 中文标点 · 全角")
        XCTAssertEqual(coordinator.currentInputModeState().symbolWidth, .fullWidth)

        XCTAssertTrue(coordinator.handleText("n", client: codeClient))
        XCTAssertEqual(coordinator.currentInputModeState().symbolWidth, .fullWidth)
    }

    func testTextEditInlineCompositionUsesAttributedMarkedTextCarrier() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.TextEdit"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(client.markedTextWrites.last?.text, "n")
        XCTAssertEqual(client.markedTextWrites.last?.isAttributed, true)
        XCTAssertEqual(
            client.markedTextWrites.last?.attributeKeyNames,
            Set([
                InputClientMarkedText.tsmUnderlineAttribute.rawValue,
                InputClientMarkedText.tsmMarkedClauseSegmentAttribute.rawValue
            ])
        )
        XCTAssertNil(host.panelStates.last?.windowState.viewModel.preeditDisplayText)
    }

    func testCodeAppUsesGlobalChinesePunctuationWhileAllowingChineseComposition() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.openai.codex"
        let (coordinator, _, _) = makeCoordinator(client: client)

        client.characterBeforeCaretValue = "x"
        XCTAssertTrue(coordinator.handleText(".", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "。")

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(client.markedTextWrites.last?.text, "n")
    }

    func testLegacyCodeAppPunctuationPreferenceDoesNotOverrideGlobalInitialMode() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.openai.codex"
        let preferences = InputModePreferences(
            defaultState: InputModeState(punctuationMode: .english),
            codeAppState: InputModeState(punctuationMode: .english)
        )
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            inputModePreferences: preferences
        )

        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(coordinator.currentInputModeState().punctuationMode, .chinese)
        XCTAssertEqual(client.insertTextWrites.last?.text, "。")
    }

    func testCoordinatorsShareManualPunctuationAndLinkedTextModeTransitions() {
        let runtime = ProcessInputModeStateRuntime()
        let firstClient = FakeInputControllerClient()
        firstClient.bundleIdentifier = "com.apple.TextEdit"
        let secondClient = FakeInputControllerClient()
        secondClient.bundleIdentifier = "com.openai.codex"
        secondClient.characterBeforeCaretValue = "x"
        let (firstCoordinator, _, _) = makeCoordinator(
            client: firstClient,
            inputModeStateRuntime: runtime
        )
        let (secondCoordinator, _, _) = makeCoordinator(
            client: secondClient,
            inputModeStateRuntime: runtime
        )

        XCTAssertTrue(
            firstCoordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: firstClient
            )
        )
        XCTAssertEqual(runtime.currentSnapshot().punctuationSource, .manual)
        XCTAssertTrue(secondCoordinator.handleText(".", client: secondClient))
        XCTAssertEqual(secondClient.insertTextWrites.last?.text, ".")

        XCTAssertTrue(
            firstCoordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: firstClient
            )
        )
        XCTAssertEqual(secondCoordinator.currentInputModeState().textMode, .ascii)
        XCTAssertEqual(secondCoordinator.currentInputModeState().punctuationMode, .english)
        XCTAssertEqual(runtime.currentSnapshot().punctuationSource, .linked)

        XCTAssertTrue(
            firstCoordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: firstClient
            )
        )
        XCTAssertTrue(secondCoordinator.handleText(".", client: secondClient))
        XCTAssertEqual(secondClient.insertTextWrites.last?.text, "。")
        XCTAssertEqual(runtime.currentSnapshot().generation, 3)
    }

    func testExternalModeGenerationResetsQuotePairingState() {
        let runtime = ProcessInputModeStateRuntime()
        let modeClient = FakeInputControllerClient()
        let typingClient = FakeInputControllerClient()
        let (modeCoordinator, _, _) = makeCoordinator(
            client: modeClient,
            inputModeStateRuntime: runtime
        )
        let (typingCoordinator, _, _) = makeCoordinator(
            client: typingClient,
            inputModeStateRuntime: runtime
        )

        XCTAssertTrue(typingCoordinator.handleText("\"", client: typingClient))
        XCTAssertEqual(typingClient.insertTextWrites.last?.text, "“")
        for _ in 0..<2 {
            XCTAssertTrue(
                modeCoordinator.handle(
                    stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                    client: modeClient
                )
            )
        }

        XCTAssertTrue(typingCoordinator.handleText("\"", client: typingClient))
        XCTAssertEqual(typingClient.insertTextWrites.map(\.text), ["“", "“"])
    }

    func testQuoteContextUsesWhitespaceForOpeningAndTextForClosing() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        client.characterBeforeCaretValue = " "
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("\"", client: client))
        client.selectedRangeValue = NSRange(location: 5, length: 0)
        client.characterBeforeCaretValue = "文"
        XCTAssertTrue(coordinator.handleText("\"", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["“", "”"])
        XCTAssertEqual(client.characterBeforeCaretReadCount, 2)
    }

    func testConsecutiveQuotesUsePairAlternationAfterRecordedOpeningQuote() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 0, length: 0)
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("\"", client: client))
        client.selectedRangeValue = NSRange(location: 1, length: 0)
        XCTAssertTrue(coordinator.handleText("\"", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["“", "”"])
        XCTAssertEqual(client.characterBeforeCaretReadCount, 1)
    }

    func testQuoteAlternationResetsAfterSelectionChange() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 10, length: 0)
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("\"", client: client))
        client.selectedRangeValue = NSRange(location: 3, length: 0)
        XCTAssertTrue(coordinator.handleText("\"", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["“", "“"])
    }

    func testExternalDeleteResetsQuoteAlternation() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("\"", client: client))
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{7F}", keyCode: 51),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText("\"", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["“", "“"])
    }

    func testExternalModeGenerationInvalidatesIdleSymbolCandidateSession() {
        let runtime = ProcessInputModeStateRuntime()
        let modeClient = FakeInputControllerClient()
        let symbolClient = FakeInputControllerClient()
        let (modeCoordinator, _, _) = makeCoordinator(
            client: modeClient,
            inputModeStateRuntime: runtime
        )
        let (symbolCoordinator, symbolHost, _) = makeCoordinator(
            client: symbolClient,
            inputModeStateRuntime: runtime
        )

        XCTAssertTrue(symbolCoordinator.handleText("/", client: symbolClient))
        XCTAssertFalse(symbolHost.panelStates.last?.windowState.viewModel.symbolCandidates.isEmpty ?? true)
        XCTAssertTrue(
            modeCoordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: modeClient
            )
        )

        XCTAssertFalse(
            symbolCoordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: symbolClient
            )
        )
        XCTAssertEqual(symbolHost.candidatePanelFrames.last?.isVisible, false)
    }

    func testASCIIPunctuationToggleIsNoOpButShowsCurrentStatus() {
        let runtime = ProcessInputModeStateRuntime()
        _ = runtime.transition(.toggleTextMode)
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            inputModeStateRuntime: runtime
        )
        let generationBeforeToggle = runtime.currentSnapshot().generation

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )

        XCTAssertEqual(runtime.currentSnapshot().generation, generationBeforeToggle)
        XCTAssertEqual(coordinator.currentInputModeState().punctuationMode, .english)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "英 · 英文标点 · 半角")
    }

    func testIdlePeriodAfterRecordedDigitUsesAsciiPeriodWithoutDocumentRead() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: 18),
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 5, length: 0)
        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, ".")
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testIdlePeriodAfterNonDigitUsesChinesePeriod() {
        let client = FakeInputControllerClient()
        client.characterBeforeCaretValue = "文"
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "。")
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testSelectionAndActiveCompositionDoNotUseDigitPeriodException() {
        let selectedClient = FakeInputControllerClient()
        selectedClient.selectedRangeValue = NSRange(location: 4, length: 1)
        selectedClient.characterBeforeCaretValue = "1"
        let (selectedCoordinator, _, _) = makeCoordinator(client: selectedClient)

        XCTAssertTrue(selectedCoordinator.handleText(".", client: selectedClient))
        XCTAssertEqual(selectedClient.insertTextWrites.last?.text, "。")
        XCTAssertEqual(selectedClient.characterBeforeCaretReadCount, 0)

        let composingClient = FakeInputControllerClient()
        composingClient.characterBeforeCaretValue = "1"
        let (composingCoordinator, _, _) = makeCoordinator(client: composingClient)
        XCTAssertTrue(composingCoordinator.handleText("n", client: composingClient))
        XCTAssertTrue(composingCoordinator.handleText(".", client: composingClient))
        XCTAssertTrue(composingClient.insertTextWrites.last?.text.hasSuffix("。") == true)
        XCTAssertEqual(composingClient.characterBeforeCaretReadCount, 0)
    }

    func testRecordedDigitFallbackSupportsOneAsciiPeriodThenChinesePeriod() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 10, length: 0)
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("1", client: client))
        client.selectedRangeValue = NSRange(location: 11, length: 0)
        XCTAssertTrue(coordinator.handleText(".", client: client))
        client.selectedRangeValue = NSRange(location: 12, length: 0)
        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["1", ".", "。"])
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testFullWidthModeStillUsesAsciiPeriodAfterDigit() {
        let runtime = ProcessInputModeStateRuntime(initialSymbolWidth: .fullWidth)
        var preferences = InputModePreferences.standard
        preferences.globalSymbolWidth = .fullWidth
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            inputModePreferences: preferences,
            inputModeStateRuntime: runtime
        )

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "3", keyCode: 20),
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 5, length: 0)
        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["３", "."])
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testDocumentContextIsReadOnlyForIdlePeriod() {
        let client = FakeInputControllerClient()
        client.characterBeforeCaretValue = "1"
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText(",", client: client))
        XCTAssertTrue(coordinator.handleText("1", client: client))
        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testDocumentContextReadIsLimitedToPeriodAndQuotePunctuation() {
        let client = FakeInputControllerClient()
        client.characterBeforeCaretValue = "文"
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText(",", client: client))
        XCTAssertTrue(coordinator.handleText("@", client: client))
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)

        XCTAssertTrue(coordinator.handleText(".", client: client))
        XCTAssertTrue(coordinator.handleText("\"", client: client))
        XCTAssertEqual(client.characterBeforeCaretReadCount, 1)
    }

    func testQuoteContextReadOnlyOccursForChineseHalfWidthQuotes() {
        let englishRuntime = ProcessInputModeStateRuntime()
        _ = englishRuntime.transition(.togglePunctuationMode)
        let englishClient = FakeInputControllerClient()
        englishClient.characterBeforeCaretValue = "文"
        let (englishCoordinator, _, _) = makeCoordinator(
            client: englishClient,
            inputModeStateRuntime: englishRuntime
        )

        XCTAssertTrue(englishCoordinator.handleText("\"", client: englishClient))
        XCTAssertEqual(englishClient.insertTextWrites.last?.text, "\"")
        XCTAssertEqual(englishClient.characterBeforeCaretReadCount, 0)

        let fullWidthRuntime = ProcessInputModeStateRuntime(initialSymbolWidth: .fullWidth)
        var fullWidthPreferences = InputModePreferences.standard
        fullWidthPreferences.globalSymbolWidth = .fullWidth
        let fullWidthClient = FakeInputControllerClient()
        fullWidthClient.characterBeforeCaretValue = "文"
        let (fullWidthCoordinator, _, _) = makeCoordinator(
            client: fullWidthClient,
            inputModePreferences: fullWidthPreferences,
            inputModeStateRuntime: fullWidthRuntime
        )

        XCTAssertTrue(fullWidthCoordinator.handleText("\"", client: fullWidthClient))
        XCTAssertEqual(fullWidthClient.insertTextWrites.last?.text, "＂")
        XCTAssertEqual(fullWidthClient.characterBeforeCaretReadCount, 0)
    }

    func testMissingClientPrintableInputPassesThroughWithoutComposition() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)
        host.currentClientValue = nil

        XCTAssertFalse(coordinator.handleText("a", client: nil))

        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testMissingClientCandidateSymbolPassesThroughWithoutStartingSession() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)
        host.currentClientValue = nil

        XCTAssertFalse(coordinator.handleText("/", client: nil))

        host.currentClientValue = client
        XCTAssertFalse(coordinator.handle(commandSelectorName: "moveRight:", client: client))
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertFalse(host.candidatePanelFrames.last?.isVisible ?? false)
    }

    func testIdleCandidateSymbolPassesThroughForCompatibilityOverride() {
        let suiteName = "InputControllerCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.example.AsciiPassthrough"
        defaults.set(
            InputClientWriteMode.asciiPassthrough.rawValue,
            forKey: "input.client.\(client.bundleIdentifier!).writeMode"
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            clientCompatibilityPolicy: InputClientCompatibilityPolicy(userDefaults: defaults)
        )

        XCTAssertFalse(coordinator.handleText("/", client: client))

        XCTAssertFalse(coordinator.handle(commandSelectorName: "moveRight:", client: client))
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertFalse(host.candidatePanelFrames.last?.isVisible ?? false)
    }

    func testIdleQuotePassthroughDoesNotReadDocumentOrAdvancePairingState() {
        let suiteName = "InputControllerCoordinatorTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.example.QuotePassthrough"
        let overrideKey = "input.client.\(client.bundleIdentifier!).writeMode"
        defaults.set(InputClientWriteMode.asciiPassthrough.rawValue, forKey: overrideKey)
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            clientCompatibilityPolicy: InputClientCompatibilityPolicy(userDefaults: defaults)
        )

        XCTAssertFalse(coordinator.handleText("\"", client: client))
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)

        defaults.removeObject(forKey: overrideKey)
        XCTAssertTrue(coordinator.handleText("\"", client: client))
        XCTAssertEqual(client.characterBeforeCaretReadCount, 1)
        XCTAssertEqual(client.insertTextWrites.map(\.text), ["“"])
    }

    func testFullWidthSymbolsPassThroughWhenClientIsMissing() {
        let runtime = ProcessInputModeStateRuntime(initialSymbolWidth: .fullWidth)
        var preferences = InputModePreferences.standard
        preferences.globalSymbolWidth = .fullWidth
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            inputModePreferences: preferences,
            inputModeStateRuntime: runtime
        )
        host.currentClientValue = nil

        XCTAssertFalse(coordinator.handleText("@", client: nil))
        XCTAssertFalse(coordinator.handleText(",", client: nil))

        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdleMissingSenderDoesNotUseStaleHostClient() {
        let staleClient = FakeInputControllerClient()
        staleClient.bundleIdentifier = "com.openai.codex"
        let (coordinator, host, _) = makeCoordinator(client: staleClient)
        host.currentClientValue = staleClient

        XCTAssertFalse(coordinator.handleText("a", client: nil))

        XCTAssertTrue(staleClient.markedTextWrites.isEmpty)
        XCTAssertTrue(staleClient.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testFullWidthASCIIIdleInputDoesNotUseStaleHostClient() {
        let runtime = ProcessInputModeStateRuntime(initialSymbolWidth: .fullWidth)
        _ = runtime.transition(.toggleTextMode)
        var preferences = InputModePreferences.standard
        preferences.globalSymbolWidth = .fullWidth
        let staleClient = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: staleClient,
            inputModePreferences: preferences,
            inputModeStateRuntime: runtime
        )
        host.currentClientValue = staleClient

        XCTAssertFalse(coordinator.handleText("A", client: nil))
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: 18),
                client: nil
            )
        )
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49),
                client: nil
            )
        )

        XCTAssertTrue(staleClient.markedTextWrites.isEmpty)
        XCTAssertTrue(staleClient.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testCommitOnlyCancelClearsOwnedPlaceholderAndHidesPanel() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertEqual(client.markedTextWrites.last?.text, "\u{3000}")
        XCTAssertEqual(client.markedTextWrites.last?.isAttributed, true)

        let handled = coordinator.handle(
            stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
            client: client
        )

        XCTAssertTrue(handled)
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertEqual(client.markedTextWrites.last?.isAttributed, true)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testCommitOnlyCancelUsesCallbackClientWhenCurrentHostClientIsMissing() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertEqual(client.markedTextWrites.last?.text, "\u{3000}")
        host.currentClientValue = nil

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: client
            )
        )

        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertEqual(client.markedTextWrites.last?.isAttributed, true)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testCommitOnlyCancelDoesNotDropOwnedMarkWhenCurrentHostClientIsStale() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let staleClient = FakeInputControllerClient()
        staleClient.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertEqual(client.markedTextWrites.last?.text, "\u{3000}")
        host.currentClientValue = staleClient

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: client
            )
        )

        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertTrue(staleClient.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testOptionPeriodCreatesManualPunctuationOverrideInChineseMode() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, ".")
    }

    func testShiftSpaceTogglesProcessSymbolWidth() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )

        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 中文标点 · 全角")

        XCTAssertTrue(coordinator.handleText("@", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "＠")

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )

        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 中文标点 · 半角")

        XCTAssertTrue(coordinator.handleText("@", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "@")
    }

    func testFullWidthASCIIIdleInputTransformsLettersDigitsAndSpace() {
        let runtime = ProcessInputModeStateRuntime(initialSymbolWidth: .fullWidth)
        _ = runtime.transition(.toggleTextMode)
        var preferences = InputModePreferences.standard
        preferences.globalSymbolWidth = .fullWidth
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            inputModePreferences: preferences,
            inputModeStateRuntime: runtime
        )

        XCTAssertTrue(coordinator.handleText("A", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: 18),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertTrue(coordinator.handleText("@", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["Ａ", "１", "　", "＠"])
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testFullWidthASCIIModePassesThroughUnchangedUnicodeText() {
        let runtime = ProcessInputModeStateRuntime(initialSymbolWidth: .fullWidth)
        _ = runtime.transition(.toggleTextMode)
        var preferences = InputModePreferences.standard
        preferences.globalSymbolWidth = .fullWidth
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            inputModePreferences: preferences,
            inputModeStateRuntime: runtime
        )

        XCTAssertFalse(coordinator.handleText("é", client: client))

        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testCoordinatorSynchronizesNativeModeAtCreationAndGenerationChanges() {
        let runtime = ProcessInputModeStateRuntime()
        let recorder = ModeSyncConversionRecorder()
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            inputModeStateRuntime: runtime,
            conversionEngine: ModeSyncRecordingConversionEngine(recorder: recorder)
        )

        XCTAssertEqual(recorder.snapshots.map(\.generation), [0])

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )
        XCTAssertEqual(recorder.snapshots.map(\.generation), [0, 1])
        XCTAssertEqual(recorder.snapshots.last?.state.symbolWidth, .fullWidth)

        _ = runtime.transition(.toggleTextMode)
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: -1, eventKind: .flagsChanged),
                client: client
            )
        )
        XCTAssertEqual(recorder.snapshots.map(\.generation), [0, 1, 2])
        XCTAssertEqual(recorder.snapshots.last?.state.textMode, .ascii)
        XCTAssertEqual(recorder.snapshots.last?.state.punctuationMode, .english)
    }

    func testModeTogglesPreserveOtherModeDimensions() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 英文标点 · 全角")

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "英 · 英文标点 · 全角")
    }

    func testShiftSpaceDuringCompositionDoesNotCommitText() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )

        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "n")
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 中文标点 · 全角")
    }

    func testShiftSpaceDuringSymbolCandidatesTogglesWidthWithoutCommittingSymbol() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["、", "/", "／", "÷"]
        )

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )

        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 中文标点 · 全角")
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.symbolCandidates, [])
    }

    @MainActor
    func testAsyncPendingPunctuationCommitsFirstNativeCandidateWithoutBlocking() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "ni" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let firstCandidate = host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text
        XCTAssertNotNil(firstCandidate)
        XCTAssertTrue(coordinator.handleText(",", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, firstCandidate.map { "\($0)，" })
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testAsyncPendingTabKeepsCompositionWhenAIIsNotReady() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "ni" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
    }

    @MainActor
    func testAsyncPendingSpaceAppliesRemainingSegmentBeforeCommit() async throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你是谁")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testAsyncPendingPunctuationAppliesRemainingSegmentBeforeCommit() async throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertTrue(coordinator.handleText(",", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你shishei，")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testAsyncPendingPunctuationDoesNotApplyPartialFallbackSegment() async throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishix" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertTrue(coordinator.handleText(",", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你shix，")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testAsyncRawShortcutCommitsRawInputAfterCandidatePanelPublication() async {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasPanel = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.rawInput == "zhegeapi"
                && host.panelStates.last?.windowState.isVisible == true
        }
        XCTAssertTrue(hasPanel)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.rawInput, "zhegeapi")
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "0", keyCode: keyCode(forNumber: 0)),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "zhegeapi")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testPartialSegmentRefreshDoesNotAskProvider() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)

        let requestsBeforeSegment = await provider.requests
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasSecondSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "是谁" && $0.rawRange == KnowTypeCore.TextRange(start: 2, length: 7)
            } == true
        }
        XCTAssertTrue(hasSecondSegment)
        let requestsAfterSegment = await provider.requests
        XCTAssertGreaterThanOrEqual(requestsAfterSegment.count, requestsBeforeSegment.count)
        XCTAssertFalse(requestsAfterSegment.contains { request in
            request.task == .continuation
                && (request.lockedPrefix == "你" || request.lockedPrefix == "你shishei")
        })
    }

    @MainActor
    func testFullyResolvedSegmentSelectionRefreshesAIRecommendationSlot() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        XCTAssertEqual(client.markedTextWrites.last?.text, "你shishei")

        let hasSecondSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "是谁" && $0.rawRange == KnowTypeCore.TextRange(start: 2, length: 7)
            } == true
        }
        XCTAssertTrue(hasSecondSegment)
        try selectCandidate(
            text: "是谁",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 7),
            coordinator: coordinator,
            host: host,
            client: client
        )
        XCTAssertEqual(client.markedTextWrites.last?.text, "你是谁")

        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "你是谁继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        XCTAssertTrue(requests.contains { $0.lockedPrefix == "你是谁" })

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.last?.text, "你是谁继续推进")
    }

    func testConfirmedLockedPrefixTextPreservesUserWhitespaceForAIRequest() {
        let suggestion = SuggestionResponse(
            prefixCandidates: [],
            lockedPrefix: LockedPrefix(
                text: "  我觉得这个方案 \n",
                rawInput: "wojuedezhegefangan",
                candidateID: "test"
            ),
            continuationCandidates: [],
            latencyMs: 0
        )

        XCTAssertEqual(
            InputControllerCoordinator.confirmedLockedPrefixText(for: suggestion),
            "  我觉得这个方案 \n"
        )
    }

    func testConfirmedLockedPrefixTextReturnsNilForWhitespaceOnlyPrefix() {
        let suggestion = SuggestionResponse(
            prefixCandidates: [],
            lockedPrefix: LockedPrefix(
                text: " \n\t ",
                rawInput: " ",
                candidateID: "test"
            ),
            continuationCandidates: [],
            latencyMs: 0
        )

        XCTAssertNil(InputControllerCoordinator.confirmedLockedPrefixText(for: suggestion))
    }

    @MainActor
    func testAIRecommendationRequestDropsRealtimeCandidateHints() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertNil(request.lockedPrefix)
        XCTAssertEqual(request.rawInput, "zhegeapi")
        XCTAssertEqual(request.candidateHints, [])
        XCTAssertFalse(request.lexicalContext?.markdown.contains("这个 API") == true)
        XCTAssertFalse(request.lexicalContext?.sourceSummary.contains { $0.hasPrefix("rime-candidates: ") } == true)
    }

    @MainActor
    func testAIRecommendationSchedulesForThreeCharacterRawInputWithoutHints() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "api" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertNil(request.lockedPrefix)
        XCTAssertEqual(request.rawInput, "api")
        XCTAssertEqual(request.candidateHints, [])
    }

    @MainActor
    func testAIRecommendationRequestMergesPersistentLexicalProfile() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let lexicalStore = LexicalProfileStore.inMemory()
        let persisted = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "长期高频", score: 1, source: "rime-userdb")
                ],
                persistentSourceSummary: ["rime-userdb-snapshot: abc123"]
            )
        )
        try lexicalStore.save(
            snapshot: persisted,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            lexicalProfileStore: lexicalStore,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertEqual(request.candidateHints, [])
        XCTAssertTrue(request.lexicalContext?.markdown.contains("长期高频") == true)
        XCTAssertTrue(request.lexicalContext?.sourceSummary.contains("rime-userdb: 1") == true)
    }

    @MainActor
    func testAIRecommendationIgnoresPersistentLexicalProfileFromDifferentSchema() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let lexicalStore = LexicalProfileStore.inMemory()
        let persisted = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "双拼高频", score: 1, source: "rime-userdb")
                ],
                persistentSourceSummary: ["rime-userdb-snapshot: stale"]
            )
        )
        try lexicalStore.save(
            snapshot: persisted,
            schemaID: "double_pinyin",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            lexicalProfileStore: lexicalStore,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: FixtureNativeConversionEngine(activeSchemaID: "pinyin_simp")
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requests = await aiProvider.requests
        let request = try XCTUnwrap(requests.last)

        XCTAssertFalse(request.lexicalContext?.markdown.contains("双拼高频") == true)
        XCTAssertFalse(request.lexicalContext?.sourceSummary.contains("rime-userdb: 1") == true)
    }

    @MainActor
    func testRimeUserDBSnapshotReadDoesNotRunOnPlainKeydown() async throws {
        let client = FakeInputControllerClient()
        let rimeProvider = CountingRimeUserDBTextSnapshotProvider()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            rimeUserDBTextProvider: rimeProvider
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        try await Task.sleep(nanoseconds: 650_000_000)

        let requestCount = await rimeProvider.requestCount
        XCTAssertEqual(requestCount, 0)
    }

    @MainActor
    func testLexicalProfileSnapshotReadUsesActiveConversionSchemaIDAfterCommit() async throws {
        let client = FakeInputControllerClient()
        let rimeProvider = CountingRimeUserDBTextSnapshotProvider()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            rimeUserDBTextProvider: rimeProvider,
            conversionEngine: FixtureNativeConversionEngine(activeSchemaID: "custom_schema")
        )

        for character in "ni" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        for _ in 0..<30 {
            if await rimeProvider.requestCount > 0 {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        let requestedSchemaIDs = await rimeProvider.requestedSchemaIDs
        XCTAssertEqual(requestedSchemaIDs, ["custom_schema"])
    }

    func testLexicalProfileRefreshGateRejectsStaleGenerations() {
        let gate = LexicalProfileRefreshGate()
        let first = gate.next()
        XCTAssertTrue(gate.isCurrent(first))

        let second = gate.next()

        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
    }

    func testInputMethodLexicalProfileRuntimeSharesProcessWideState() {
        XCTAssertTrue(InputMethodLexicalProfileRuntime.store === InputMethodLexicalProfileRuntime.store)
        XCTAssertTrue(InputMethodLexicalProfileRuntime.refreshGate === InputMethodLexicalProfileRuntime.refreshGate)
    }

    @MainActor
    func testProtectedAppInputCanUseAIRecommendationButDoesNotReachLaterLexicalProfile() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "secretphrase" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        var protectedRequests: [AIRecommendationRequest] = []
        for _ in 0..<60 {
            protectedRequests = await aiProvider.requests
            if !protectedRequests.isEmpty {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(protectedRequests.isEmpty)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )

        for character in "wojuedezhegefagnan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        var requestsAfterProtectedSelection: [AIRecommendationRequest] = []
        for _ in 0..<60 {
            requestsAfterProtectedSelection = await aiProvider.requests
            if requestsAfterProtectedSelection.count > protectedRequests.count {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertGreaterThan(requestsAfterProtectedSelection.count, protectedRequests.count)
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertFalse(requestsAfterProtectedSelection.isEmpty)

        client.bundleIdentifier = "com.example.host"
        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        var unprotectedRequest: AIRecommendationRequest?
        for _ in 0..<60 {
            let requests = await aiProvider.requests
            unprotectedRequest = requests.last { $0.rawInput == "zhegeapi" }
            if unprotectedRequest != nil {
                break
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        let request = try XCTUnwrap(unprotectedRequest)
        XCTAssertFalse(request.lexicalContext?.markdown.contains("secretphrase") ?? false)
        XCTAssertFalse(request.lexicalContext?.markdown.contains("我觉得这个方案") ?? false)
    }

    @MainActor
    func testDisabledAIKeepsResolvedCompositionWithoutLocalContinuations() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            runtimePreferences: InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasSecondSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "是谁" && $0.rawRange == KnowTypeCore.TextRange(start: 2, length: 7)
            } == true
        }
        XCTAssertTrue(hasSecondSegment)
        try selectCandidate(
            text: "是谁",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 7),
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertEqual(client.markedTextWrites.last?.text, "你是谁")
        let hasDisabledAIState = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 已关闭"
        }
        XCTAssertTrue(hasDisabledAIState)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText, "AI 已关闭")
        XCTAssertTrue(host.panelStates.last?.windowState.viewModel.continuationCandidates.isEmpty == true)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "你是谁")
    }

    @MainActor
    func testExternalRuntimePreferenceReloadRefreshesVisibleAIState() async throws {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasReadyAI = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasReadyAI)

        runtimeStore.preferences = InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertFalse(host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == true)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText, "AI 已关闭")
        XCTAssertTrue(host.panelStates.last?.windowState.viewModel.continuationCandidates.isEmpty == true)
    }

    @MainActor
    func testExternalRuntimePreferenceReloadUsesPreferenceCancellationReasonForActiveAIRequest() async {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: PendingAIRecommendationProvider(),
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasScheduled = await waitUntilOnMainActor {
            diagnosticSink.events.contains { $0.stage == .scheduled }
        }
        XCTAssertTrue(hasScheduled)
        let requestID = diagnosticSink.events.last { $0.stage == .scheduled }?.requestID

        runtimeStore.preferences = InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertTrue(diagnosticSink.events.contains {
            $0.stage == .cancelPrevious
                && $0.requestID == requestID
                && $0.reason == "runtime_preferences_changed"
        })
    }

    func testExternalRuntimePreferenceReloadPreservesActiveSymbolProjection() {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        XCTAssertTrue(coordinator.handleText("/", client: client))

        runtimeStore.preferences = InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["、", "/", "／", "÷"]
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(0))
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, true)
    }

    func testExternalRuntimePreferenceReloadKeepsSymbolSessionPageSize() {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(
                candidatePageSize: 2,
                candidateLayoutMode: .verticalPreferred
            )
        )
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: runtimeStore.preferences,
            runtimePreferenceStore: runtimeStore
        )

        XCTAssertTrue(coordinator.handleText("[", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 121),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.paging.currentPage, 1)

        runtimeStore.preferences = InputMethodRuntimePreferences(
            candidatePageSize: 5,
            candidateLayoutMode: .verticalPreferred
        )
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertEqual(host.panelStates.last?.windowState.paging.pageSize, 2)
        XCTAssertEqual(host.panelStates.last?.windowState.paging.currentPage, 1)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: keyCode(forNumber: 1)),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.last?.text, "〖")
    }

    @MainActor
    func testFullyResolvedSegmentSelectionHonorsDisabledLocalContinuationsWithoutProvider() async throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true,
            runtimePreferences: InputMethodRuntimePreferences(localContinuationEnabledWhenNoProvider: false)
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasSecondSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "是谁" && $0.rawRange == KnowTypeCore.TextRange(start: 2, length: 7)
            } == true
        }
        XCTAssertTrue(hasSecondSegment)
        try selectCandidate(
            text: "是谁",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 7),
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertEqual(client.markedTextWrites.last?.text, "你是谁")
        XCTAssertTrue(
            host.panelStates.last?.windowState.viewModel.continuationCandidates.isEmpty == true
        )
    }

    @MainActor
    func testFullyResolvedSegmentSelectionKeepsNoProviderFallbackContinuations() async throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasSecondSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "是谁" && $0.rawRange == KnowTypeCore.TextRange(start: 2, length: 7)
            } == true
        }
        XCTAssertTrue(hasSecondSegment)
        try selectCandidate(
            text: "是谁",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 7),
            coordinator: coordinator,
            host: host,
            client: client
        )

        let hasContinuation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.continuationCandidates.isEmpty == false
        }
        XCTAssertTrue(hasContinuation)
        let prefix = coordinator.composedString() as? String
        let continuation = try XCTUnwrap(host.panelStates.last?.windowState.viewModel.continuationCandidates.first?.text)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.last?.text, "\(prefix ?? "")\(continuation)")
    }

    @MainActor
    func testAsyncSuggestionRefreshKeepsProviderCorrectionOffKeyPath() async {
        let client = FakeInputControllerClient()
        let provider = CorrectionFallbackProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "zz" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }

        let hasLocalCandidate = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.isEmpty == false
        }
        let requests = await provider.requests

        XCTAssertTrue(hasLocalCandidate)
        XCTAssertFalse(requests.contains { $0.task == .correction })
        XCTAssertFalse(requests.contains { $0.task == .continuation })
    }

    @MainActor
    func testDisabledCloudContinuationDoesNotRecordContextMemoryEvents() async {
        let client = FakeInputControllerClient()
        let recorder = RecordingAIContextEventRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiContextEventRecorder: recorder,
            runtimePreferences: InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )
        _ = coordinator.handle(
            stroke: InputKeyStroke(text: "", keyCode: 51),
            client: client
        )
        try? await Task.sleep(nanoseconds: 50_000_000)

        let events = await recorder.events
        XCTAssertTrue(events.isEmpty)
    }

    @MainActor
    func testBackspaceClearingCompositionResetsDeleteCountForNextCommit() async {
        let client = FakeInputControllerClient()
        let recorder = RecordingAIContextEventRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiContextEventRecorder: recorder
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 51),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )
        try? await Task.sleep(nanoseconds: 50_000_000)

        let events = await recorder.events
        XCTAssertEqual(events.last?.rawInput, "ni")
        XCTAssertEqual(events.last?.deleteCountBeforeCommit, 0)
    }

    func testBackspaceClearingFinalTextCharacterClearsMarkBeforeCompositionIDChanges() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["n"])

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 51),
                client: client
            )
        )

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["n", ""])
        XCTAssertNil(client.markedRangeValue)
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    @MainActor
    func testNoProviderDoesNotRecordContextMemoryEvents() async {
        let client = FakeInputControllerClient()
        let recorder = RecordingAIContextEventRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiContextEventRecorder: recorder
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )
        try? await Task.sleep(nanoseconds: 50_000_000)

        let events = await recorder.events
        XCTAssertTrue(events.isEmpty)
    }

    @MainActor
    func testNumberTwoCommitsReadyAIRecommendationAfterSegmentResolution() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "第二推荐")
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasSecondSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "是谁" && $0.rawRange == KnowTypeCore.TextRange(start: 2, length: 7)
            } == true
        }
        XCTAssertTrue(hasSecondSegment)
        try selectCandidate(
            text: "是谁",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 7),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "你是谁第二推荐"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "你是谁第二推荐")
    }

    @MainActor
    func testSpaceCommitsHighlightedReadyAIRecommendation() async throws {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "第二推荐")
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasFirstSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "你" && $0.rawRange == KnowTypeCore.TextRange(start: 0, length: 2)
            } == true
        }
        XCTAssertTrue(hasFirstSegment)
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasSecondSegment = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.prefixCandidates.contains {
                $0.text == "是谁" && $0.rawRange == KnowTypeCore.TextRange(start: 2, length: 7)
            } == true
        }
        XCTAssertTrue(hasSecondSegment)
        try selectCandidate(
            text: "是谁",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 7),
            coordinator: coordinator,
            host: host,
            client: client
        )
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "你是谁第二推荐"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F701}", keyCode: 125),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .aiRecommendation)
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你是谁第二推荐")
    }

    func testPunctuationAfterPartialSegmentSelectionCommitsDisplayedComposition() throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        for character in "nishishei" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        try selectCandidate(
            text: "你",
            rawRange: KnowTypeCore.TextRange(start: 0, length: 2),
            coordinator: coordinator,
            host: host,
            client: client
        )
        try selectCandidate(
            text: "是",
            rawRange: KnowTypeCore.TextRange(start: 2, length: 3),
            coordinator: coordinator,
            host: host,
            client: client
        )

        XCTAssertEqual(client.markedTextWrites.last?.text, "你是shei")
        XCTAssertTrue(coordinator.handleText(",", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你是shei，")
    }

    func testCancelClearsMarkedTextAndHidesCandidatePanel() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        client.markedRangeValue = NSRange(location: 12, length: 1)

        let handled = coordinator.handle(
            stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
            client: client
        )

        XCTAssertTrue(handled)
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertEqual(client.markedTextWrites.last?.selectionRange, NSRange(location: 0, length: 0))
        XCTAssertEqual(
            client.markedTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testAnchorFailureFallsBackToSafeScreenCandidatePanelLocation() {
        let client = FakeInputControllerClient()
        client.firstRectValue = .zero
        client.lineHeightRectValue = .zero
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.anchorSource, .safeScreenFallback)
        XCTAssertTrue(host.panelStates.last?.windowState.isVisible == true)
    }

    func testTransientEmptyNativeSnapshotKeepsRawFallbackPanelVisible() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: TransientEmptySnapshotConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.rawInput, "n")
        XCTAssertTrue(host.panelStates.last?.windowState.isVisible == true)
        XCTAssertEqual(host.hideCandidatePanelCount, 0)
    }

    func testDelayedReanchorAppliesOnlyForCurrentComposition() {
        let client = FakeInputControllerClient()
        client.firstRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        let initialUpdateCount = host.panelStates.count
        client.firstRectValue = CGRect(x: 90, y: 520, width: 0, height: 18)

        host.runScheduledOperations()

        XCTAssertEqual(host.panelStates.count, initialUpdateCount + 1)
        XCTAssertEqual(host.panelStates.last?.windowState.anchorRect, client.firstRectValue)

        XCTAssertTrue(coordinator.handleText("i", client: client))
        let pendingAfterSecondAppend = host.scheduledOperations.count
        XCTAssertGreaterThan(pendingAfterSecondAppend, 0)
        let updatesBeforeCancel = host.panelStates.count

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: client
            )
        )
        client.firstRectValue = CGRect(x: 140, y: 540, width: 0, height: 18)
        host.runScheduledOperations()

        XCTAssertEqual(host.panelStates.count, updatesBeforeCancel)
    }

    func testDeactivateCommitsRawHidesPanelAndGatesPendingReanchor() {
        let client = FakeInputControllerClient()
        let persistence = FakeUserSelectionHistoryPersistence()
        let (coordinator, host, persistenceSpy) = makeCoordinator(
            client: client,
            persistence: persistence
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        let updatesBeforeDeactivate = host.panelStates.count

        coordinator.deactivateServer(client: nil)
        client.firstRectValue = CGRect(x: 200, y: 500, width: 0, height: 18)
        host.runScheduledOperations()

        XCTAssertEqual(persistenceSpy.flushCalls.count, 0)
        XCTAssertEqual(client.insertTextWrites.last?.text, "n")
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(host.panelStates.count, updatesBeforeDeactivate)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)

        coordinator.inputControllerWillClose()

        XCTAssertEqual(persistenceSpy.flushCalls.count, 0)
        XCTAssertEqual(host.hideCandidatePanelCount, 2)
    }

    func testDeactivateWithoutAnyCurrentClientDoesNotCommitOrClearMarkedText() {
        let client = FakeInputControllerClient()
        client.markedRangeValue = NSRange(location: 10, length: 1)
        let persistence = FakeUserSelectionHistoryPersistence()
        let (coordinator, host, persistenceSpy) = makeCoordinator(
            client: client,
            persistence: persistence
        )
        host.currentClientValue = nil

        XCTAssertTrue(coordinator.handleText("n", client: client))

        coordinator.deactivateServer(client: nil)

        XCTAssertEqual(persistenceSpy.flushCalls.count, 0)
        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(client.markedTextWrites.last?.text, "n")
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdleDeactivateHidePalettesAndCloseDoNotQueryHostCursorSnapshotOrCurrentClient() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)
        client.resetReadCounts()
        host.resetReadCounts()

        coordinator.hidePalettes()
        coordinator.deactivateServer(client: client)
        coordinator.deactivateServer(client: nil)
        coordinator.inputControllerWillClose()

        XCTAssertEqual(client.selectedRangeReadCount, 0)
        XCTAssertEqual(client.markedRangeReadCount, 0)
        XCTAssertEqual(client.bundleIdentifierReadCount, 0)
        XCTAssertEqual(host.currentClientReadCount, 0)
    }

    func testTextCompositionDeactivateCommitsRawWithoutQueryingSymbolHostCursorSnapshot() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        client.resetReadCounts()

        coordinator.deactivateServer(client: client)

        XCTAssertEqual(client.insertTextWrites.last?.text, "n")
        XCTAssertEqual(client.selectedRangeReadCount, 0)
        XCTAssertEqual(client.markedRangeReadCount, 0)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    func testKeyIntentForwardingIgnoresNonComposingEventsAndHandlesAppend() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "n", keyCode: 45, eventKind: .keyUp),
                client: client
            )
        )
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "v", keyCode: 9, modifiers: [.command]),
                client: client
            )
        )
        XCTAssertEqual(client.markedTextWrites.count, 0)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "n", keyCode: 45, eventKind: .keyDown),
                client: client
            )
        )

        XCTAssertEqual(client.markedTextWrites.count, 1)
    }

    #if canImport(InputMethodKit)
    func testIMKClientAdapterForwardsMarkedTextInsertAndGeometry() {
        let imkClient = FakeIMKTextInput()
        imkClient.bundleIdentifierValue = "com.example.adapter"
        imkClient.selectedRangeValue = NSRange(location: 3, length: 2)
        imkClient.markedRangeValue = NSRange(location: 5, length: 1)
        imkClient.firstRectValue = CGRect(x: 20, y: 30, width: 0, height: 18)
        imkClient.lineHeightRectValue = CGRect(x: 25, y: 35, width: 0, height: 18)
        let adapter = IMKInputControllerClientAdapter(client: imkClient)

        adapter.setMarkedText(
            .placeholder("你"),
            selectionRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 5, length: 1)
        )
        adapter.insertText("你", replacementRange: NSRange(location: 5, length: 1))

        XCTAssertEqual(adapter.bundleIdentifier, "com.example.adapter")
        XCTAssertEqual(adapter.selectedRange, NSRange(location: 3, length: 2))
        XCTAssertEqual(adapter.markedRange, NSRange(location: 5, length: 1))
        XCTAssertEqual(
            adapter.firstRect(forCharacterRange: NSRange(location: 6, length: 0)),
            imkClient.firstRectValue
        )
        XCTAssertEqual(adapter.lineHeightRect(forCharacterIndex: 0), imkClient.lineHeightRectValue)
        XCTAssertEqual(imkClient.markedTextWrites.count, 1)
        XCTAssertEqual(imkClient.markedTextWrites[0].text, "你")
        XCTAssertEqual(imkClient.markedTextWrites[0].isAttributed, true)
        XCTAssertEqual(
            imkClient.markedTextWrites[0].attributeKeyNames,
            Set([
                InputClientMarkedText.tsmUnderlineAttribute.rawValue,
                InputClientMarkedText.tsmMarkedClauseSegmentAttribute.rawValue
            ])
        )
        XCTAssertEqual(imkClient.insertTextWrites.count, 1)
        XCTAssertEqual(imkClient.insertTextWrites[0].text, "你")
    }

    func testIMKClientAdapterTreatsUnknownMarkedRangeAsInactive() {
        let imkClient = FakeIMKTextInput()
        imkClient.markedRangeValue = NSRange(location: NSNotFound, length: NSNotFound)
        let adapter = IMKInputControllerClientAdapter(client: imkClient)

        XCTAssertNil(adapter.markedRange)
    }

    func testIMKClientAdapterReadsOnlyCharacterBeforeCollapsedCaret() {
        let imkClient = FakeIMKTextInput()
        imkClient.documentText = "a7"
        imkClient.selectedRangeValue = NSRange(location: 2, length: 0)
        let adapter = IMKInputControllerClientAdapter(client: imkClient)

        XCTAssertEqual(adapter.characterBeforeCaret(), "7")
        XCTAssertEqual(imkClient.attributedSubstringRanges, [NSRange(location: 1, length: 1)])

        imkClient.selectedRangeValue = NSRange(location: 2, length: 1)
        XCTAssertNil(adapter.characterBeforeCaret())
        XCTAssertEqual(imkClient.attributedSubstringRanges.count, 1)
    }

    func testInputControllerWrapperAdaptsOnlyIMKTextInputClients() {
        let imkClient = FakeIMKTextInput()
        imkClient.bundleIdentifierValue = "com.example.wrapper"

        let adapted = KnowTypeInputController.inputControllerClient(from: imkClient)
        let ignored = KnowTypeInputController.inputControllerClient(from: NSObject())

        XCTAssertEqual(adapted?.bundleIdentifier, "com.example.wrapper")
        XCTAssertNil(ignored)
    }
    #endif

    func testAdaptiveRuntimePreferencesCapCandidatePanelPageSizeAtSix() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: InputMethodRuntimePreferences(
                candidatePageSize: 9,
                candidateLayoutMode: .adaptive
            )
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.paging.pageSize, 6)
        XCTAssertEqual(host.panelStates.last?.windowState.layoutMode, .adaptive)
    }

    func testVerticalRuntimePreferencesKeepConfiguredCandidatePanelPageSize() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: InputMethodRuntimePreferences(
                candidatePageSize: 9,
                candidateLayoutMode: .verticalPreferred
            )
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.paging.pageSize, 9)
        XCTAssertEqual(host.panelStates.last?.windowState.layoutMode, .verticalPreferred)
    }

    func testNativePageDownKeyRefreshesRimeCurrentPageSnapshot() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: PagedNativeConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("s", client: client))
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第一页一", "第一页二"]
        )

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F72D}", keyCode: 121),
                client: client
            )
        )

        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第二页一", "第二页二"]
        )
        XCTAssertTrue(client.insertTextWrites.isEmpty)
    }

    func testNativePageKeysUpdateRimeSnapshotWhenPanelIsHidden() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: PagedNativeConversionEngine(),
            screenProvider: FixedInputControllerScreenProvider(screens: [])
        )

        XCTAssertTrue(coordinator.handleText("s", client: client))
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F72D}", keyCode: 121),
                client: client
            )
        )
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "第二页一")
    }

    func testNativeRightArrowPagesRimeSnapshotAtCurrentPageBoundary() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: PagedNativeConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("s", client: client))

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F703}", keyCode: 124),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(1))
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第一页一", "第一页二"]
        )

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F703}", keyCode: 124),
                client: client
            )
        )
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第二页一", "第二页二"]
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(0))
        XCTAssertTrue(client.insertTextWrites.isEmpty)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F702}", keyCode: 123),
                client: client
            )
        )
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第一页一", "第一页二"]
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(1))
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "第一页二")
    }

    func testNativeArrowFallsBackToPanelSelectionWhenHighlightIsUnavailable() {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["候一", "候二"],
                recorder: recorder,
                spaceCommit: "native-space",
                handlesHighlight: false
            )
        )

        for character in "hou" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F703}", keyCode: 124),
                client: client
            )
        )

        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(1))
        XCTAssertEqual(recorder.highlightedIndices, [])
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(recorder.selectedIndices, [1])
        XCTAssertEqual(recorder.spaceProcessCount, 0)
        XCTAssertEqual(client.insertTextWrites.last?.text, "候二")
    }

    func testNativeNumberSelectionWorksWhenPanelIsHidden() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: PagedNativeConversionEngine(),
            screenProvider: FixedInputControllerScreenProvider(screens: [])
        )

        XCTAssertTrue(coordinator.handleText("s", client: client))
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "第一页二")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testNativeNumberSelectionRecordsSelectionHistory() {
        let client = FakeInputControllerClient()
        let persistence = FakeUserSelectionHistoryPersistence()
        let recorder = NativeSelectionRecorder()
        let (coordinator, _, persistenceSpy) = makeCoordinator(
            client: client,
            persistence: persistence,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你", "尼"],
                recorder: recorder
            )
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(recorder.selectedIndices, [1])
        XCTAssertEqual(client.insertTextWrites.last?.text, "尼")
        XCTAssertEqual(persistenceSpy.recordedSelections, ["尼"])
    }

    @MainActor
    func testNativeNumberSelectionDoesNotCommitReadyAIRecommendation() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你", "尼"],
                recorder: recorder
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        let requests = await aiProvider.requests
        XCTAssertFalse(requests.isEmpty)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(recorder.selectedIndices, [1])
        XCTAssertEqual(client.insertTextWrites.last?.text, "尼")
    }

    func testNativeCandidateOnlySnapshotKeepsNumberSelectionActive() {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: CandidateOnlyNativeConversionEngine(
                candidates: ["候一", "候二"],
                recorder: recorder
            )
        )

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "2", keyCode: keyCode(forNumber: 2)),
                client: client
            )
        )

        XCTAssertEqual(recorder.selectedIndices, [1])
        XCTAssertEqual(client.insertTextWrites.last?.text, "候二")
    }

    func testNativeOutOfRangeNumberIsConsumedWithoutAppendingDigit() {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder
            )
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "9", keyCode: keyCode(forNumber: 9)),
                client: client
            )
        )

        XCTAssertEqual(recorder.selectedIndices, [])
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "n")
    }

    @MainActor
    func testOptionOneAIRecommendationDoesNotRecordPrefixSelectionHistory() async {
        let client = FakeInputControllerClient()
        let persistence = FakeUserSelectionHistoryPersistence()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, persistenceSpy) = makeCoordinator(
            client: client,
            persistence: persistence,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 续写"
        }
        XCTAssertTrue(hasAIRecommendation)
        client.markedRangeValue = NSRange(location: 99, length: 2)
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: keyCode(forNumber: 1), modifiers: [.option]),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "AI 续写")
        XCTAssertEqual(
            client.insertTextWrites.last?.replacementRange,
            NSRange(location: NSNotFound, length: NSNotFound)
        )
        XCTAssertTrue(persistenceSpy.recordedSelections.isEmpty)
        let recorded = await waitUntilOnMainActor {
            acceptedLearning.allRecords().count == 1
        }
        XCTAssertTrue(recorded)
        XCTAssertEqual(acceptedLearning.allRecords().first?.acceptedText, "AI 续写")
    }

    @MainActor
    func testTabAcceptedAIRecommendationRecordsAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        let recorded = await waitUntilOnMainActor {
            acceptedLearning.allRecords().count == 1
                && acceptedLearning.snapshot()?.termProfile.contains { $0.text == "JSON" } == true
        }
        XCTAssertTrue(recorded)
        let record = try XCTUnwrap(acceptedLearning.allRecords().first)
        XCTAssertEqual(record.rawInput, "zhegeapi")
        XCTAssertEqual(record.acceptedText, "JSON Schema 可以继续")
        XCTAssertEqual(record.provider, "ai-test")
        XCTAssertEqual(record.commitKind, "ai")
        XCTAssertEqual(record.candidateSource, "ai:ai-test")
        XCTAssertTrue(record.extractedTerms.contains { $0.text == "JSON" })
        XCTAssertTrue(acceptedLearning.snapshot()?.termProfile.contains { $0.text == "JSON" } == true)
    }

    @MainActor
    func testAIAcceptedCommitUsesImmediatePostInsertVerificationSeam() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedFeedback = AIAcceptedFeedbackStore.inMemory()
        let diagnosticSink = RecordingDiagnosticSink()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedFeedback: acceptedFeedback,
            aiDiagnosticSink: diagnosticSink,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)
        host.runScheduledOperations()
        XCTAssertTrue(host.scheduledOperations.isEmpty)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        let acceptedText = try XCTUnwrap(client.insertTextWrites.last?.text)
        XCTAssertTrue(host.scheduledOperations.isEmpty)
        XCTAssertEqual(host.postInsertVerificationOperations.count, 1)

        client.selectedRangeValue = NSRange(
            location: 10 + (acceptedText as NSString).length,
            length: 0
        )
        host.runPostInsertVerificationOperations()
        XCTAssertTrue(host.postInsertVerificationOperations.isEmpty)

        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 51),
                client: client
            )
        )
        XCTAssertFalse(diagnosticSink.events.contains {
            $0.stage == .acceptedFeedbackTrackingCancelled
                && $0.reason == "delete_before_verified"
        })
    }

    @MainActor
    func testProtectedAppAcceptedAIRecommendationDoesNotRecordAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )

        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(client.insertTextWrites.last?.text, "JSON Schema 可以继续")
        XCTAssertTrue(acceptedLearning.allRecords().isEmpty)
        XCTAssertNil(acceptedLearning.snapshot())
    }

    @MainActor
    func testProtectedAppAcceptedAIRecommendationDoesNotRecordAcceptedFeedback() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let aiProvider = RecordingAIRecommendationProvider(continuation: "JSON Schema 可以继续")
        let acceptedFeedback = AIAcceptedFeedbackStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedFeedback: acceptedFeedback,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个API"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "JSON Schema 可以继续"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\t", keyCode: 48),
                client: client
            )
        )
        client.selectedRangeValue = NSRange(location: 10 + ("JSON Schema 可以继续" as NSString).length, length: 0)
        host.runPostInsertVerificationOperations()
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 51),
                client: client
            )
        )
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertTrue(acceptedFeedback.allRecords().isEmpty)
        XCTAssertNil(acceptedFeedback.snapshot())
    }

    @MainActor
    func testPanelClickAcceptedAIRecommendationRecordsAcceptedLearningHistory() async throws {
        let client = FakeInputControllerClient()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["这个方案"],
                recorder: NativeSelectionRecorder()
            )
        )

        for character in "zhegefangan" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 续写"
        }
        XCTAssertTrue(hasAIRecommendation)

        coordinator.commitCandidatePanelSelection(.aiRecommendation, client: client)

        let recorded = await waitUntilOnMainActor {
            acceptedLearning.allRecords().count == 1
        }
        XCTAssertTrue(recorded)
        XCTAssertEqual(client.insertTextWrites.last?.text, "AI 续写")
        XCTAssertEqual(acceptedLearning.allRecords().first?.acceptedText, "AI 续写")
        XCTAssertEqual(acceptedLearning.allRecords().first?.candidateSource, "ai:ai-test")
    }

    @MainActor
    func testNativeCommitDoesNotRecordAcceptedLearningHistory() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            aiAcceptedLearning: acceptedLearning,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder,
                spaceCommit: "你"
            )
        )

        for character in "ni" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你")
        XCTAssertTrue(acceptedLearning.allRecords().isEmpty)
    }

    @MainActor
    func testNativeCommitMatchingReadyAITextDoesNotRecordAcceptedLearningHistory() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "你")
        let acceptedLearning = AIAcceptedLearningStore.inMemory()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            aiAcceptedLearning: acceptedLearning,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder,
                spaceCommit: "你"
            )
        )

        for character in "nihao" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "你"
        }
        XCTAssertTrue(hasAIRecommendation)

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你")
        XCTAssertTrue(acceptedLearning.allRecords().isEmpty)
    }

    @MainActor
    func testNativeHighlightDoesNotRestartAIRecommendation() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["候一", "候二"],
                recorder: recorder
            )
        )

        for character in "houhou" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRequest = await waitForAIRecommendationRequest(aiProvider)
        XCTAssertTrue(hasAIRequest)
        let requestCountBeforeHighlight = await waitForStableAIRecommendationRequestCount(aiProvider)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F703}", keyCode: 124),
                client: client
            )
        )
        try? await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(host.panelStates.last?.windowState.selection, .fullCandidate(1))
        XCTAssertEqual(recorder.highlightedIndices, [1])
        let requestCountAfterHighlight = await waitForStableAIRecommendationRequestCount(aiProvider)
        XCTAssertEqual(requestCountAfterHighlight, requestCountBeforeHighlight)
    }

    func testNativeSpaceCommitRecordsSelectionHistory() {
        let client = FakeInputControllerClient()
        let persistence = FakeUserSelectionHistoryPersistence()
        let recorder = NativeSelectionRecorder()
        let (coordinator, _, persistenceSpy) = makeCoordinator(
            client: client,
            persistence: persistence,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder,
                spaceCommit: "你"
            )
        )

        for character in "ni" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "你")
        XCTAssertEqual(persistenceSpy.recordedSelections, ["你"])
    }

    @MainActor
    func testNativeSpaceCommitsExplicitSelectedAIRecommendationBeforeRime() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder,
                spaceCommit: "rime-space"
            )
        )

        for character in "zhegeapi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "AI 续写"
        }
        XCTAssertTrue(hasAIRecommendation)
        coordinator.hoverCandidatePanelSelection(.aiRecommendation)
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .aiRecommendation)

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "AI 续写")
        XCTAssertEqual(recorder.spaceProcessCount, 0)
    }

    func testNativeCommitCompositionFallsBackToRawWhenUnhandled() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: CommitCompositionUnhandledNativeConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        coordinator.commitComposition(client: client)

        XCTAssertEqual(client.insertTextWrites.last?.text, "ni")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testNativeHandledNoCommitWithEndedSnapshotFinishesComposition() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: NativeEndedNoCommitConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        let updatesBeforeCommit = host.panelStates.count

        coordinator.commitComposition(client: client)
        host.runScheduledOperations()

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertNil(client.markedRange)
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(host.panelStates.count, updatesBeforeCommit)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    func testNativePartialSpaceCommitKeepsRimePreeditAsMarkedText() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: PartialCommitNativeConversionEngine()
        )

        for character in "woxiangceshi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "我想")
        XCTAssertEqual(client.markedTextWrites.last?.text, "我想ceshi")
        XCTAssertEqual(coordinator.composedString() as? String, "我想ceshi")

        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(client.insertTextWrites.map(\.text).suffix(2), ["我想", "测试"])
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testAmbiguousSymbolFullyCommitsPartialNativeCompositionBeforeOpeningSession() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: PartialCommitNativeConversionEngine()
        )

        for character in "woxiangceshi" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        XCTAssertTrue(coordinator.handleText("/", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["我想测试"])
        XCTAssertEqual(coordinator.composedString() as? String, "、")
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["、", "/", "／", "÷"]
        )
    }

    func testNativeSymbolKeyIsOfferedToRimeBeforeChinesePunctuationFallback() {
        let client = FakeInputControllerClient()
        let recorder = ConversionReplayRecorder()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: SymbolRecordingNativeConversionEngine(recorder: recorder)
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("'", client: client))

        XCTAssertEqual(recorder.processedTexts, ["n", "'"])
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "n'")
    }

    func testRimeDefaultPagingSymbolsRefreshNativePageBeforePunctuationCommit() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: PagedNativeConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("s", client: client))

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "=", keyCode: -1),
                client: client
            )
        )

        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第二页一", "第二页二"]
        )
        XCTAssertTrue(client.insertTextWrites.isEmpty)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "-", keyCode: -1),
                client: client
            )
        )

        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第一页一", "第一页二"]
        )
        XCTAssertTrue(client.insertTextWrites.isEmpty)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: -1),
                client: client
            )
        )

        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第二页一", "第二页二"]
        )
        XCTAssertTrue(client.insertTextWrites.isEmpty)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ",", keyCode: -1),
                client: client
            )
        )

        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.prefixCandidates.map(\.text),
            ["第一页一", "第一页二"]
        )
        XCTAssertTrue(client.insertTextWrites.isEmpty)
    }

    func testPagingSymbolFallsBackToPunctuationWhenRimeHasNoTargetPage() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: PagedNativeConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("s", client: client))

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "-", keyCode: -1),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "第一页一-")
    }

    func testCommaAndPeriodFallbackToChinesePunctuationAtNativePageBoundary() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: PagedNativeConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("s", client: client))
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: ",", keyCode: -1), client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "第一页一，")

        XCTAssertTrue(coordinator.handleText("s", client: client))
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "=", keyCode: -1), client: client))
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: ".", keyCode: -1), client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "第二页一。")
    }

    func testIdleSlashShowsSymbolCandidatesAndSpaceCommitsDunhao() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))

        let viewModel = host.panelStates.last?.windowState.viewModel
        XCTAssertEqual(viewModel?.symbolCandidates.map(\.text), ["、", "/", "／", "÷"])
        XCTAssertNil(viewModel?.preeditDisplayText)
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(0))
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、"])
        XCTAssertEqual(coordinator.composedString() as? String, "、")
        XCTAssertEqual(coordinator.originalString().string, "")

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "、")
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testSymbolCandidateReturnClearsMarkedTextAndCommitsOnce() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(coordinator.handle(commandSelectorName: "moveRight:", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\r", keyCode: 36),
                client: client
            )
        )

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", "/"])
        XCTAssertEqual(client.insertTextWrites.map(\.text), ["/"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testRepeatedSlashAdvancesSymbolSelectionWithoutCommitting() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(coordinator.handleText("/", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(1))
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", "/"])
        XCTAssertEqual(coordinator.composedString() as? String, "/")
    }

    func testDelayedSymbolReanchorDoesNotRewriteCurrentMarkedText() {
        let client = FakeInputControllerClient()
        client.firstRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
        client.lineHeightRectValue = client.firstRectValue
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、"])
        XCTAssertEqual(host.panelStates.last?.windowState.anchorRect.minX, 40)

        client.firstRectValue = CGRect(x: 220, y: 500, width: 0, height: 18)
        client.lineHeightRectValue = client.firstRectValue
        host.runScheduledOperations()

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、"])
        XCTAssertEqual(host.panelStates.last?.windowState.anchorRect.minX, 220)
    }

    func testDelayedSymbolReanchorRetainsEphemeralClientAdapterUntilCallbackRuns() {
        var client: FakeInputControllerClient? = FakeInputControllerClient()
        weak let retainedClient = client
        let (coordinator, host, _) = makeCoordinator(client: client!)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        let panelStateCount = host.panelStates.count
        host.currentClientValue = nil
        client = nil

        XCTAssertNotNil(retainedClient)
        host.runScheduledOperations()

        XCTAssertEqual(host.panelStates.count, panelStateCount + 1)
        XCTAssertNil(retainedClient)
    }

    func testSymbolCandidateHoverAndMouseCommitUseSessionSelection() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        coordinator.hoverCandidatePanelSelection(.symbolCandidate(2))

        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(2))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", "／"])

        coordinator.commitCandidatePanelSelection(.symbolCandidate(2), client: client)

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["／"])
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", "／"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testSymbolMouseCommitDoesNotWriteIntoChangedHost() {
        let originatingClient = FakeInputControllerClient()
        let changedClient = FakeInputControllerClient()
        changedClient.selectedRangeValue = NSRange(location: 40, length: 0)
        let (coordinator, host, _) = makeCoordinator(client: originatingClient)

        XCTAssertTrue(coordinator.handleText("/", client: originatingClient))
        host.currentClientValue = changedClient

        coordinator.commitCandidatePanelSelection(.symbolCandidate(1), client: changedClient)

        XCTAssertTrue(originatingClient.insertTextWrites.isEmpty)
        XCTAssertTrue(changedClient.markedTextWrites.isEmpty)
        XCTAssertTrue(changedClient.insertTextWrites.isEmpty)
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testSymbolCandidatePrintableFallthroughCommitsAndReplaysOnce() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(coordinator.handleText("a", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["、"])
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", "a"])
        XCTAssertEqual(Array(client.writeEventKinds.prefix(3)), ["markedText", "insertText", "markedText"])
        XCTAssertEqual(coordinator.composedString() as? String, "a")
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.symbolCandidates, [])
    }

    func testSymbolCandidateResponderArrowsAreConsumedWithoutChangingHostSelection() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 42, length: 3)
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        let markedWriteCount = client.markedTextWrites.count
        let insertWriteCount = client.insertTextWrites.count

        XCTAssertTrue(coordinator.handle(commandSelectorName: "moveRight:", client: client))
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(1))
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 42, length: 3))
        XCTAssertEqual(client.markedTextWrites.count, markedWriteCount + 1)
        XCTAssertEqual(client.markedTextWrites.last?.text, "/")
        XCTAssertEqual(client.insertTextWrites.count, insertWriteCount)

        XCTAssertTrue(
            coordinator.handle(
                commandSelectorName: "moveLeftAndModifySelection:",
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(0))
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 42, length: 3))
        XCTAssertEqual(client.markedTextWrites.count, markedWriteCount + 2)
        XCTAssertEqual(client.markedTextWrites.last?.text, "、")
        XCTAssertEqual(client.insertTextWrites.count, insertWriteCount)
    }

    func testSymbolCandidateResponderArrowsStayConsumedAtListBoundaries() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 24, length: 0)
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))

        XCTAssertTrue(coordinator.handle(commandSelectorName: "moveLeft:", client: client))
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(0))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、"])

        for expectedIndex in 1...3 {
            XCTAssertTrue(coordinator.handle(commandSelectorName: "moveRight:", client: client))
            XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(expectedIndex))
        }

        XCTAssertTrue(coordinator.handle(commandSelectorName: "moveRight:", client: client))
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(3))
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 24, length: 0))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", "/", "／", "÷"])
        XCTAssertTrue(client.insertTextWrites.isEmpty)
    }

    func testResponderArrowMatchesKeyCodePathAndPassesThroughAfterSymbolCommit() {
        let keyClient = FakeInputControllerClient()
        let commandClient = FakeInputControllerClient()
        let (keyCoordinator, keyHost, _) = makeCoordinator(client: keyClient)
        let (commandCoordinator, commandHost, _) = makeCoordinator(client: commandClient)

        XCTAssertTrue(keyCoordinator.handleText("/", client: keyClient))
        XCTAssertTrue(commandCoordinator.handleText("/", client: commandClient))
        XCTAssertTrue(
            keyCoordinator.handle(
                stroke: InputKeyStroke(text: "\u{F703}", keyCode: 124),
                client: keyClient
            )
        )
        XCTAssertTrue(commandCoordinator.handle(commandSelectorName: "moveRight:", client: commandClient))
        XCTAssertEqual(
            commandHost.panelStates.last?.windowState.selection,
            keyHost.panelStates.last?.windowState.selection
        )

        XCTAssertTrue(commandCoordinator.handleText(" ", client: commandClient))
        XCTAssertEqual(commandClient.insertTextWrites.last?.text, "/")
        XCTAssertFalse(commandCoordinator.handle(commandSelectorName: "moveRight:", client: commandClient))

        XCTAssertTrue(commandCoordinator.handleText("/", client: commandClient))
        XCTAssertTrue(
            commandCoordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: commandClient
            )
        )
        XCTAssertFalse(commandCoordinator.handle(commandSelectorName: "moveRight:", client: commandClient))
    }

    func testIdleSlashSymbolCandidateNumberTwoCommitsAsciiSlash() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "2", keyCode: 19), client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "/")
    }

    func testCommitOnlySymbolPreviewTracksSelectionAndCommitsOnce() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["\u{3000}"])
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.preeditDisplayText, "、")

        XCTAssertTrue(coordinator.handle(commandSelectorName: "moveRight:", client: client))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["\u{3000}", "\u{3000}"])
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.preeditDisplayText, "/")

        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["\u{3000}", "\u{3000}", ""])
        XCTAssertEqual(client.insertTextWrites.map(\.text), ["/"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testSymbolCandidateDigitUsesVisiblePageShortcut() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: InputMethodRuntimePreferences(
                candidatePageSize: 2,
                candidateLayoutMode: .verticalPreferred
            )
        )

        XCTAssertTrue(coordinator.handleText("[", client: client))
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["【", "「", "〖", "〔", "［"]
        )
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "", keyCode: 121),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.paging.currentPage, 1)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "1", keyCode: keyCode(forNumber: 1)),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.last?.text, "〖")
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testSymbolCandidateInvalidDigitFallsThroughAsIdleDigit() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "9", keyCode: keyCode(forNumber: 9)),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["、", "9"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testSymbolCandidateSymbolFallbackCommitsAndReplaysOnce() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["、", "。"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testHidePalettesCommitsActiveSymbolWhenHostClientIsAvailable() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        coordinator.hidePalettes()

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["、"])
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testHidePalettesCancelsSymbolWhenCurrentClientChanged() {
        let originatingClient = FakeInputControllerClient()
        originatingClient.selectedRangeValue = NSRange(location: 4, length: 0)
        let currentClient = FakeInputControllerClient()
        currentClient.selectedRangeValue = NSRange(location: 20, length: 0)
        let (coordinator, host, _) = makeCoordinator(client: originatingClient)

        XCTAssertTrue(coordinator.handleText("/", client: originatingClient))
        host.currentClientValue = currentClient

        coordinator.hidePalettes()

        XCTAssertTrue(originatingClient.insertTextWrites.isEmpty)
        XCTAssertTrue(currentClient.insertTextWrites.isEmpty)
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testExplicitCommitAndNavigationSucceedAfterSameHostAsyncRangeDrift() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.google.Chrome"
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        // Simulate Chrome/Electron async selectedRange/markedRange drift on the same focused host.
        client.selectedRangeValue = NSRange(location: 20, length: 0)
        client.markedRangeValue = NSRange(location: 19, length: 1)

        XCTAssertTrue(coordinator.handle(commandSelectorName: "moveRight:", client: client))
        XCTAssertEqual(host.panelStates.last?.windowState.selection, .symbolCandidate(1))
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, true)

        client.selectedRangeValue = NSRange(location: 25, length: 0)
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["/"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testHidePalettesCancelsSymbolAfterExternalModeGenerationChange() {
        let runtime = ProcessInputModeStateRuntime()
        let modeClient = FakeInputControllerClient()
        let symbolClient = FakeInputControllerClient()
        let (modeCoordinator, _, _) = makeCoordinator(
            client: modeClient,
            inputModeStateRuntime: runtime
        )
        let (symbolCoordinator, symbolHost, _) = makeCoordinator(
            client: symbolClient,
            inputModeStateRuntime: runtime
        )

        XCTAssertTrue(symbolCoordinator.handleText("/", client: symbolClient))
        XCTAssertTrue(
            modeCoordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: modeClient
            )
        )

        symbolCoordinator.hidePalettes()

        XCTAssertTrue(symbolClient.insertTextWrites.isEmpty)
        XCTAssertEqual(symbolClient.markedTextWrites.map(\.text), ["、", ""])
        XCTAssertEqual(symbolHost.candidatePanelFrames.last?.isVisible, false)
    }

    func testDeactivateCancelsSymbolAfterExternalModeGenerationChange() {
        let runtime = ProcessInputModeStateRuntime()
        let modeClient = FakeInputControllerClient()
        let symbolClient = FakeInputControllerClient()
        let (modeCoordinator, _, _) = makeCoordinator(
            client: modeClient,
            inputModeStateRuntime: runtime
        )
        let (symbolCoordinator, symbolHost, _) = makeCoordinator(
            client: symbolClient,
            inputModeStateRuntime: runtime
        )

        XCTAssertTrue(symbolCoordinator.handleText("/", client: symbolClient))
        XCTAssertTrue(
            modeCoordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: modeClient
            )
        )

        symbolCoordinator.deactivateServer(client: symbolClient)

        XCTAssertTrue(symbolClient.insertTextWrites.isEmpty)
        XCTAssertEqual(symbolClient.markedTextWrites.map(\.text), ["、", ""])
        XCTAssertEqual(symbolHost.candidatePanelFrames.last?.isVisible, false)
    }

    func testHostShortcutCancelsIdleSymbolSessionBeforeFollowingSpace() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "v", keyCode: 9, modifiers: [.command]),
                client: client
            )
        )
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", ""])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)

        _ = coordinator.handleText(" ", client: client)

        XCTAssertFalse(client.insertTextWrites.contains { $0.text == "、" })
    }

    func testExplicitCancelCompositionClearsSymbolWithoutAffectingTextFallback() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(coordinator.cancelComposition(client: client))

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", ""])
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
        XCTAssertFalse(coordinator.cancelComposition(client: client))
    }

    func testInputControllerWillCloseCancelsSymbolAndClearsOwnedMarkedText() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))

        coordinator.inputControllerWillClose()

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", ""])
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
        XCTAssertFalse(coordinator.handle(commandSelectorName: "moveRight:", client: client))
    }

    func testIdleSymbolPresentationFailureDoesNotLeaveHiddenSession() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)
        host.currentClientValue = nil

        XCTAssertFalse(coordinator.handleText("/", client: nil))

        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertFalse(host.candidatePanelFrames.last?.isVisible ?? false)
        XCTAssertFalse(coordinator.handle(commandSelectorName: "moveRight:", client: nil))
    }

    func testTextToSymbolCommitsTextBeforeOpeningIndependentSymbolSession() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["、", "/", "／", "÷"]
        )
        XCTAssertEqual(coordinator.composedString() as? String, "、")
        XCTAssertEqual(client.insertTextWrites.count, 1)

        _ = coordinator.handle(
            stroke: InputKeyStroke(text: "9", keyCode: keyCode(forNumber: 9)),
            client: client
        )

        XCTAssertEqual(Array(client.insertTextWrites.map(\.text).suffix(2)), ["、", "9"])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testTextToSymbolDoesNotOpenSymbolSessionWhenCommitClientIsUnavailable() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        host.currentClientValue = nil

        XCTAssertTrue(coordinator.handleText("/", client: nil))

        XCTAssertEqual(coordinator.composedString() as? String, "ni")
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.symbolCandidates, [])
    }

    func testTextToSymbolCreatesCommitOnlyPlaceholderWithSymbolPanelPreedit() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText("/", client: client))

        let viewModel = host.panelStates.last?.windowState.viewModel
        XCTAssertEqual(viewModel?.preeditDisplayText, "、")
        XCTAssertEqual(viewModel?.symbolCandidates.map(\.text), ["、", "/", "／", "÷"])
        XCTAssertEqual(
            client.markedTextWrites.map(\.text),
            ["\u{3000}", "\u{3000}", "", "\u{3000}"]
        )
        XCTAssertEqual(coordinator.composedString() as? String, "、")
    }

    @MainActor
    func testTextToSymbolDoesNotRestorePriorAIRecommendationAfterCancel() async {
        let client = FakeInputControllerClient()
        let provider = RecordingContinuationProvider()
        let aiProvider = RecordingAIRecommendationProvider()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: provider,
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true
        )

        for character in "api" {
            XCTAssertTrue(coordinator.handleText(String(character), client: client))
        }
        let hasAIRecommendation = await waitUntilOnMainActor {
            host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText == "继续推进"
        }
        XCTAssertTrue(hasAIRecommendation)
        let requestCountBeforeSymbol = await aiProvider.requests.count

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["、", "/", "／", "÷"]
        )
        XCTAssertNil(host.panelStates.last?.windowState.viewModel.aiRecommendation.displayText)

        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53), client: client))

        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
        let requestCountAfterCancel = await aiProvider.requests.count
        XCTAssertEqual(requestCountAfterCancel, requestCountBeforeSymbol)
    }

    @MainActor
    func testSymbolSessionDoesNotReachRimeAIOrPrefixLearning() async {
        let client = FakeInputControllerClient()
        let conversionRecorder = ConversionReplayRecorder()
        let aiProvider = RecordingAIRecommendationProvider()
        let persistence = FakeUserSelectionHistoryPersistence()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            persistence: persistence,
            provider: RecordingContinuationProvider(),
            aiRecommendationProvider: aiProvider,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: SymbolRecordingNativeConversionEngine(recorder: conversionRecorder)
        )

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F703}", keyCode: 124),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        try? await Task.sleep(nanoseconds: 20_000_000)

        let aiRequests = await aiProvider.requests
        XCTAssertEqual(client.insertTextWrites.map(\.text), ["/"])
        XCTAssertTrue(conversionRecorder.processedTexts.isEmpty)
        XCTAssertTrue(aiRequests.isEmpty)
        XCTAssertTrue(persistence.recordedSelections.isEmpty)
    }

    func testSymbolCandidateEscapeCancelsWithoutCommitting() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53), client: client))

        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", ""])
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testSymbolCandidateBackspaceClearsOnlySymbolMarkedText() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 12, length: 0)
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{7F}", keyCode: 51),
                client: client
            )
        )

        XCTAssertEqual(client.markedTextWrites.map(\.text), ["、", ""])
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 12, length: 0))
        XCTAssertNil(client.markedRangeValue)
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
    }

    func testOptionPeriodShowsTransientModeStatusRow() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )

        let windowState = host.panelStates.last?.windowState
        XCTAssertEqual(windowState?.viewModel.modeStatusText, "中 · 英文标点 · 半角")
        XCTAssertEqual(windowState?.viewModel.symbolCandidates, [])
        XCTAssertEqual(windowState?.isVisible, true)
    }

    func testIdleEscapeClearsTransientModeStatusOverlay() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, true)

        XCTAssertFalse(coordinator.handle(stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53), client: client))

        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    func testIdleDirectPunctuationCommitClearsTransientModeStatusOverlay() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, true)

        XCTAssertTrue(coordinator.handleText(",", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "，")
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, false)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
    }

    func testCandidateNavigationClearsTransientModeStatusFromPublishedPanel() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 英文标点 · 半角")

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F701}", keyCode: 125),
                client: client
            )
        )

        XCTAssertNil(host.panelStates.last?.windowState.viewModel.modeStatusText)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.rawInput, "n")
        XCTAssertEqual(host.panelStates.last?.windowState.isVisible, true)
    }

    func testNoOpOptionNumberClearsTransientModeStatusFromActivePanel() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.modeStatusText, "中 · 英文标点 · 半角")

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "9", keyCode: 25, modifiers: [.option]),
                client: client
            )
        )

        XCTAssertNil(host.panelStates.last?.windowState.viewModel.modeStatusText)
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.rawInput, "n")
        XCTAssertEqual(host.panelStates.last?.windowState.isVisible, true)
    }

    func testIdlePassthroughWithoutVisibleOverlayDoesNotHideCandidatePanel() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let inputModeStateRuntime = ProcessInputModeStateRuntime()
        _ = inputModeStateRuntime.transition(.toggleTextMode)
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            inputModeStateRuntime: inputModeStateRuntime
        )

        XCTAssertFalse(coordinator.handleText("a", client: client))

        XCTAssertEqual(host.hideCandidatePanelCount, 0)
        XCTAssertTrue(host.candidatePanelFrames.isEmpty)
    }

    @MainActor
    func testModeStatusClearKeepsActiveCompositionAnchoredToCurrentClient() async {
        let statusClient = FakeInputControllerClient()
        statusClient.firstRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
        statusClient.lineHeightRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
        let typingClient = FakeInputControllerClient()
        typingClient.firstRectValue = CGRect(x: 220, y: 500, width: 0, height: 18)
        typingClient.lineHeightRectValue = CGRect(x: 220, y: 500, width: 0, height: 18)
        let (coordinator, host, _) = makeCoordinator(client: statusClient)
        host.currentClientValue = statusClient

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: statusClient
            )
        )
        XCTAssertEqual(host.panelStates.last?.windowState.anchorRect.minX, 40)

        host.currentClientValue = typingClient
        XCTAssertTrue(coordinator.handleText("n", client: typingClient))
        XCTAssertNil(host.panelStates.last?.windowState.viewModel.modeStatusText)
        XCTAssertEqual(host.panelStates.last?.windowState.anchorRect.minX, 220)

        let didClearStatus = await waitUntilOnMainActor(timeout: 2) {
            host.panelStates.last?.windowState.viewModel.modeStatusText == nil
        }

        XCTAssertTrue(didClearStatus)
        XCTAssertEqual(coordinator.composedString() as? String, "n")
        XCTAssertEqual(host.panelStates.last?.windowState.anchorRect.minX, 220)
    }

    @MainActor
    func testImmediateSymbolInputClearsModeStatusBeforePublishingCandidates() async {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertNil(host.panelStates.last?.windowState.viewModel.modeStatusText)
        XCTAssertEqual(
            host.panelStates.last?.windowState.viewModel.symbolCandidates.map(\.text),
            ["、", "/", "／", "÷"]
        )
        XCTAssertEqual(host.panelStates.last?.windowState.isVisible, true)
    }

    private func makeCoordinator(
        client: FakeInputControllerClient,
        persistence: FakeUserSelectionHistoryPersistence = FakeUserSelectionHistoryPersistence(),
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
        lexiconRuntime: InputMethodLexiconRuntime = InputMethodLexiconRuntime(directories: []),
        inputModePreferences: InputModePreferences = .standard,
        inputModeStateRuntime: (any InputModeStateRuntime)? = nil,
        runtimePreferences: InputMethodRuntimePreferences = .standard,
        runtimePreferenceStore: (any InputMethodRuntimePreferenceStore)? = nil,
        conversionEngine: (any KnowTypeConversionEngine)? = nil,
        conversionEngineFactory: (@Sendable (TraditionalInputEngine?) -> any KnowTypeConversionEngine)? = nil,
        clientCompatibilityPolicy: InputClientCompatibilityPolicy = InputClientCompatibilityPolicy(),
        screenProvider: any ScreenGeometryProviding = FixedInputControllerScreenProvider(),
        asyncSuggestionDelayNanoseconds: UInt64 = 0
    ) -> (
        InputControllerCoordinator,
        FakeInputControllerHost,
        FakeUserSelectionHistoryPersistence
    ) {
        let host = FakeInputControllerHost()
        host.currentClientValue = client
        let effectiveConversionEngine = conversionEngine
            ?? (conversionEngineFactory == nil ? FixtureNativeConversionEngine() : nil)
        let coordinator = InputControllerCoordinator(
            provider: provider,
            traditionalInputEngine: lexiconRuntime.makeEngine(),
            lexiconRuntimeSnapshot: lexiconRuntime.snapshot(),
            lexiconRuntime: lexiconRuntime,
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: inputModePreferences),
            inputModeStateRuntime: inputModeStateRuntime,
            runtimePreferenceStore: runtimePreferenceStore ?? FixedInputMethodRuntimePreferenceStore(preferences: runtimePreferences),
            initialRuntimePreferences: runtimePreferences,
            initialAppBundleID: client.bundleIdentifier,
            userSelectionHistoryPersistence: persistence,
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
            asyncSuggestionDelayNanoseconds: asyncSuggestionDelayNanoseconds
        )
        return (coordinator, host, persistence)
    }

    private func selectCandidate(
        text: String,
        rawRange: KnowTypeCore.TextRange,
        coordinator: InputControllerCoordinator,
        host: FakeInputControllerHost,
        client: FakeInputControllerClient
    ) throws {
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)
        let index = try XCTUnwrap(
            viewModel.prefixCandidates.firstIndex {
                $0.text == text && $0.rawRange == rawRange
            }
        )
        _ = index
        let shortcutNumber = try visibleShortcutNumber(
            text: text,
            coordinator: coordinator,
            host: host,
            client: client
        )
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(
                    text: String(shortcutNumber),
                    keyCode: keyCode(forNumber: shortcutNumber)
                ),
                client: client
            )
        )
    }

    private func visibleShortcutNumber(
        text: String,
        coordinator: InputControllerCoordinator,
        host: FakeInputControllerHost,
        client: FakeInputControllerClient
    ) throws -> Int {
        for _ in 0..<20 {
            let windowState = try XCTUnwrap(host.panelStates.last?.windowState)
            let rendered = CandidatePanelRenderer(locale: .zhCN).render(
                windowState.viewModel,
                selected: windowState.selection,
                paging: windowState.paging
            )
            if let shortcut = rendered.rows.first(where: { $0.text == text })?.shortcutLabel,
               let number = Int(shortcut) {
                return number
            }
            XCTAssertTrue(
                coordinator.handle(
                    stroke: InputKeyStroke(text: "", keyCode: 121),
                    client: client
                )
            )
        }
        return try XCTUnwrap(nil as Int?)
    }

    @MainActor
    private func waitUntilOnMainActor(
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

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeInputControllerCoordinatorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func keyCode(forNumber number: Int) -> Int {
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
    private func waitForAIRecommendationRequest(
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
    private func waitForStableAIRecommendationRequestCount(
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

private final class ModeSyncConversionRecorder: @unchecked Sendable {
    var snapshots: [InputModeSnapshot] = []
}

private struct ModeSyncRecordingConversionEngine: KnowTypeConversionEngine {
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

private struct FixtureNativeConversionEngine: KnowTypeConversionEngine {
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

private struct SpaceUpdatingNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var didHandleSpace = false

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

private struct BypassUntilResetConversionEngine: KnowTypeConversionEngine {
    private var rawInput = ""
    private var bypassed = false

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

private struct NativeHandledNoCommitConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var currentSnapshot = ConversionEngineSnapshot(engineName: "native-test")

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

private struct CommitCompositionUnhandledNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""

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

private struct NativeEndedNoCommitConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var currentSnapshot = ConversionEngineSnapshot(engineName: "native-ended-no-commit")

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

private struct TransientEmptySnapshotConversionEngine: KnowTypeConversionEngine {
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

private final class NativeSelectionRecorder: @unchecked Sendable {
    var selectedIndices: [Int] = []
    var highlightedIndices: [Int] = []
    var spaceProcessCount = 0
}

private final class ConversionReplayRecorder: @unchecked Sendable {
    var processedTexts: [String] = []
}

private struct ReplayRecordingConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    let recorder: ConversionReplayRecorder
    private var rawInput = ""

    init(recorder: ConversionReplayRecorder) {
        self.recorder = recorder
    }

    var snapshot: ConversionEngineSnapshot {
        ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: rawInput.isEmpty
                ? []
                : [ConversionEngineCandidate(text: "replayed", index: 0, source: "native-test")],
            highlightedIndex: 0,
            pageSize: 1,
            pageNumber: 0,
            isLastPage: true,
            engineName: "native-test"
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
        case .space,
             .deleteBackward,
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

private struct RecordingNativeConversionEngine: KnowTypeConversionEngine {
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

private struct CandidateOnlyNativeConversionEngine: KnowTypeConversionEngine {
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

private struct PagedNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var currentPage = 0
    private var highlightedIndex = 0
    private let pages = [
        ["第一页一", "第一页二"],
        ["第二页一", "第二页二"]
    ]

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

private struct PartialCommitNativeConversionEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    private var rawInput = ""
    private var stage = 0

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

private struct SymbolRecordingNativeConversionEngine: KnowTypeConversionEngine {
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

private struct FixedInputModePreferenceStore: InputModePreferenceStore {
    var preferences = InputModePreferences.standard

    func loadPreferences() -> InputModePreferences {
        preferences
    }

    func savePreferences(_ preferences: InputModePreferences) throws {}
}

private struct FixedInputMethodRuntimePreferenceStore: InputMethodRuntimePreferenceStore {
    var preferences = InputMethodRuntimePreferences.standard

    func loadPreferences() -> InputMethodRuntimePreferences {
        preferences
    }

    func savePreferences(_ preferences: InputMethodRuntimePreferences) throws {}
}

private final class MutableInputMethodRuntimePreferenceStore: InputMethodRuntimePreferenceStore, @unchecked Sendable {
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

private actor RecordingContinuationProvider: LLMProvider {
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

private actor CorrectionFallbackProvider: LLMProvider {
    nonisolated let providerName = "cloud-correction"
    private var recordedRequests: [LLMRequest] = []

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        recordedRequests.append(request)
        guard request.task == .correction else {
            return LLMResponse(candidates: [])
        }
        return LLMResponse(candidates: [
            LLMCandidate(text: "云端纠错", confidence: 0.95)
        ])
    }

    var requests: [LLMRequest] {
        recordedRequests
    }
}

private actor RecordingAIRecommendationProvider: AIRecommendationProviding {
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

private final class RecommendationReturnSignal: @unchecked Sendable {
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

private actor SignaledAIRecommendationProvider: AIRecommendationProviding {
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

private actor PendingAIRecommendationProvider: AIRecommendationProviding {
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

private actor UnavailableAIRecommendationProvider: AIRecommendationProviding {
    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        .unavailable(reason: "AI 未配置")
    }
}

private actor DelayedAIRecommendationProvider: AIRecommendationProviding {
    private let delayNanoseconds: UInt64

    init(delayNanoseconds: UInt64) {
        self.delayNanoseconds = delayNanoseconds
    }

    func recommendation(for request: AIRecommendationRequest) async -> AIRecommendationState {
        try? await Task.sleep(nanoseconds: delayNanoseconds)
        return .unavailable(reason: "delayed")
    }
}

private final class RecordingDiagnosticSink: AIRecommendationDiagnosticSink, @unchecked Sendable {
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

final class InputControllerCoordinatorRefactorRegressionTests: XCTestCase {
    func testInlineHostCompositionKeepsMarkedPanelCommitAndResetOrder() throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.TextEdit"
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        let windowState = try XCTUnwrap(host.panelStates.last?.windowState)
        let firstCandidate = try XCTUnwrap(windowState.viewModel.prefixCandidates.first?.text)
        XCTAssertEqual(windowState.viewModel.rawInput, "ni")
        XCTAssertNil(windowState.viewModel.preeditDisplayText)
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["n", "ni"])
        XCTAssertTrue(client.markedTextWrites.allSatisfy(\.isAttributed))
        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(coordinator.composedString() as? String, "ni")

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(Array(client.writeEventKinds.suffix(2)), ["markedText", "insertText"])
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["n", "ni"])
        XCTAssertEqual(client.insertTextWrites.last?.text, firstCandidate)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testTerminalHostKeepsIdlePassthroughAndActivePlaceholderCommitPath() throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let inputModeStateRuntime = ProcessInputModeStateRuntime()
        _ = inputModeStateRuntime.transition(.toggleTextMode)
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            inputModeStateRuntime: inputModeStateRuntime
        )

        XCTAssertFalse(coordinator.handleText("a", client: client))
        XCTAssertFalse(coordinator.handleText("1", client: client))
        XCTAssertFalse(coordinator.handleText(" ", client: client))
        XCTAssertFalse(coordinator.handleText(".", client: client))
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertTrue(host.panelStates.isEmpty)

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        let windowState = try XCTUnwrap(host.panelStates.last?.windowState)
        let firstCandidate = try XCTUnwrap(windowState.viewModel.prefixCandidates.first?.text)
        XCTAssertEqual(windowState.viewModel.preeditDisplayText, "ni")
        XCTAssertEqual(Set(client.markedTextWrites.map(\.text)), ["\u{3000}"])
        XCTAssertTrue(client.markedTextWrites.allSatisfy(\.isAttributed))

        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(Array(client.writeEventKinds.suffix(2)), ["markedText", "insertText"])
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertEqual(client.insertTextWrites.last?.text, firstCandidate)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    @MainActor
    func testDeactivateLifecycleCommitsRawUsingPreResetSnapshotAndResetsNativeState() async {
        let client = FakeInputControllerClient()
        let contextRecorder = RecordingAIContextEventRecorder()
        let conversionRecorder = RefactorRegressionConversionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            provider: RecordingContinuationProvider(),
            aiContextEventRecorder: contextRecorder,
            conversionEngine: ResetRecordingNativeConversionEngine(recorder: conversionRecorder)
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))

        coordinator.deactivateServer(client: client)

        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(client.markedTextWrites.map(\.text), ["n"])
        XCTAssertEqual(client.insertTextWrites.last?.text, "n")
        XCTAssertEqual(conversionRecorder.resetCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")

        let recorded = await waitUntil {
            await contextRecorder.events.contains {
                $0.rawInput == "n"
                    && $0.committedText == "n"
                    && $0.commitKind == .raw
                    && $0.deleteCountBeforeCommit == 0
            }
        }
        XCTAssertTrue(recorded)
    }

    func testCloseLifecycleClearsOwnedMarkedTextWithoutCommittingRawText() {
        let client = FakeInputControllerClient()
        let conversionRecorder = RefactorRegressionConversionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: ResetRecordingNativeConversionEngine(recorder: conversionRecorder)
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))

        coordinator.inputControllerWillClose()

        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(conversionRecorder.resetCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testNativeEndedLifecycleClearsOwnedMarkedTextWithoutPanelRevival() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: NativeEndedNoCommitConversionEngine()
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        let panelUpdateCountBeforeCommit = host.panelStates.count

        coordinator.commitComposition(client: client)
        host.runScheduledOperations()

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(host.panelStates.count, panelUpdateCountBeforeCommit)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testDelayedReanchorDoesNotRevivePanelAfterCompositionCommit() throws {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertFalse(host.scheduledOperations.isEmpty)
        let firstCandidate = try XCTUnwrap(host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text)

        XCTAssertTrue(coordinator.handleText(" ", client: client))
        let panelUpdateCountAfterCommit = host.panelStates.count
        let hideCountAfterCommit = host.hideCandidatePanelCount

        host.runScheduledOperations()

        XCTAssertEqual(client.insertTextWrites.last?.text, firstCandidate)
        XCTAssertEqual(host.panelStates.count, panelUpdateCountAfterCommit)
        XCTAssertEqual(host.hideCandidatePanelCount, hideCountAfterCommit)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testAppKitSimulatedBufferPairsDoubleQuotesAfterCommitAndMidCompositionWithoutClientRead() {
        let client = FakeInputControllerClient()
        client.simulatesAppKitTextBuffer = true
        client.selectedRangeValue = NSRange(location: 0, length: 0)
        client.characterBeforeCaretValue = nil // Simulates Chrome/Electron/Terminal where attributedSubstring is nil
        let (coordinator, _, _) = makeCoordinator(client: client)

        // Opening quote at document start.
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\"", keyCode: 39, modifiers: [.shift]), client: client))
        XCTAssertEqual(client.simulatedDocumentText, "“")

        // Compose and commit "你", then type closing quote while idle.
        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\"", keyCode: 39, modifiers: [.shift]), client: client))
        XCTAssertEqual(client.simulatedDocumentText, "“你”")

        // Second pair where closing quote is typed mid-composition.
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\"", keyCode: 39, modifiers: [.shift]), client: client))
        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\"", keyCode: 39, modifiers: [.shift]), client: client))
        XCTAssertEqual(client.simulatedDocumentText, "“你”“你”")
    }

    @MainActor
    func testAppKitSimulatedBufferRecordsAIReplacementFeedbackWithActiveMarkedRange() async throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.TextEdit"
        client.simulatesAppKitTextBuffer = true
        client.selectedRangeValue = NSRange(location: 0, length: 0)
        let host = FakeInputControllerHost()
        host.currentClientValue = client
        let feedbackStore = AIAcceptedFeedbackStore.inMemory()
        let runtimePrefs = InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        let coordinator = InputControllerCoordinator(
            provider: nil,
            traditionalInputEngine: nil,
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: .standard),
            runtimePreferenceStore: FixedInputMethodRuntimePreferenceStore(preferences: runtimePrefs),
            initialRuntimePreferences: runtimePrefs,
            initialAppBundleID: client.bundleIdentifier,
            userSelectionHistoryPersistence: FakeUserSelectionHistoryPersistence(),
            aiRecommendationProvider: RecordingAIRecommendationProvider(continuation: "继续推进"),
            aiAcceptedFeedback: feedbackStore,
            aiRecommendationDispatchDebounceMilliseconds: 0,
            conversionEngine: FixtureNativeConversionEngine(),
            host: host,
            anchorResolver: CandidateAnchorResolver(
                screenProvider: FixedInputControllerScreenProvider(),
                accessibilityProvider: NoopAccessibilityAnchorProvider(),
                traceEnabled: false
            ),
            enablesAsyncSuggestionRefresh: false
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText("h", client: client))
        let aiReady = await waitUntil {
            if case .ready = host.panelStates.last?.windowState.viewModel.aiRecommendation {
                return true
            }
            return false
        }
        XCTAssertTrue(aiReady)

        // Accept AI recommendation via Tab (lockedPrefix is nil while composing, so displayText is "继续推进").
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\t", keyCode: 48), client: client))
        host.runPostInsertVerificationOperations()
        XCTAssertEqual(client.simulatedDocumentText, "继续推进")
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 4, length: 0))

        // Idle delete backward inside accepted span, then host removes character.
        XCTAssertFalse(coordinator.handle(stroke: InputKeyStroke(text: "", keyCode: 51), client: client))
        client.simulateHostDeleteBackward()
        XCTAssertEqual(client.simulatedDocumentText, "继续推")
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 3, length: 0))

        // Start replacement composition (markedRange sits at {3, 2}, selectedRange at {5, 0}) and commit.
        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertEqual(client.markedRangeValue, NSRange(location: 3, length: 2))
        XCTAssertEqual(client.selectedRangeValue, NSRange(location: 5, length: 0))
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        let recorded = await waitUntil {
            feedbackStore.allRecords().count == 1
        }
        XCTAssertTrue(recorded)
        let record = try XCTUnwrap(feedbackStore.allRecords().first)
        XCTAssertEqual(record.deletedTexts, ["进"])
        XCTAssertEqual(record.replacementText, "你")
    }

    func testNativeNineCandidatePageStaysSinglePageUnderAdaptiveAndSupportsWYSIWYGDigitSelection() throws {
        let client = FakeInputControllerClient()
        let nineCandidates = ["一", "二", "三", "四", "五", "六", "七", "八", "九"]
        let engine = Batch3ScriptedNativeEngine(candidates: nineCandidates)
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            runtimePreferences: InputMethodRuntimePreferences(
                candidatePageSize: 6,
                candidateLayoutMode: .adaptive
            ),
            conversionEngine: engine
        )

        XCTAssertTrue(coordinator.handleText("y", client: client))
        let windowState = try XCTUnwrap(host.panelStates.last?.windowState)
        XCTAssertEqual(windowState.paging.pageSize, 9)
        XCTAssertEqual(windowState.viewModel.prefixCandidates.count, 9)

        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "9", keyCode: 25), client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "九")

        // Out-of-range digit on a 2-candidate native page is silently consumed without committing or appending.
        let shortEngine = Batch3ScriptedNativeEngine(candidates: ["一", "二"])
        let (shortCoordinator, _, _) = makeCoordinator(client: client, conversionEngine: shortEngine)
        let insertsBefore = client.insertTextWrites.count
        XCTAssertTrue(shortCoordinator.handleText("y", client: client))
        XCTAssertTrue(shortCoordinator.handle(stroke: InputKeyStroke(text: "9", keyCode: 25), client: client))
        XCTAssertEqual(client.insertTextWrites.count, insertsBefore)
        XCTAssertEqual(shortCoordinator.composedString() as? String, "y")
    }

    func testAppendCompositionHandlesNativeAutoCommitAndRawBufferSync() {
        let client = FakeInputControllerClient()
        let engine = Batch3ScriptedNativeEngine(
            candidates: ["自"],
            autoCommitOnText: ["z": "自动提交"],
            normalizedRawOnText: ["a": "normalized_a"]
        )
        let (coordinator, _, _) = makeCoordinator(client: client, conversionEngine: engine)

        XCTAssertTrue(coordinator.handleText("a", client: client))
        XCTAssertEqual(coordinator.composedString() as? String, "normalized_a")

        XCTAssertTrue(coordinator.handleText("z", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "自动提交")
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testDeleteBackwardPrioritizesNativeRimeAndHandlesPartialUndoAndNativeEnded() {
        let client = FakeInputControllerClient()
        let engine = Batch3ScriptedNativeEngine(
            candidates: ["你好"],
            deleteBackwardBehaviors: [.keepRawSameUpdateCandidates(["你"]), .endComposition]
        )
        let (coordinator, host, _) = makeCoordinator(client: client, conversionEngine: engine)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        // First Backspace: native keeps rawInput identical but updates candidates (partial segment undo).
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "", keyCode: 51), client: client))
        XCTAssertEqual(host.panelStates.last?.windowState.viewModel.prefixCandidates.first?.text, "你")
        XCTAssertEqual(coordinator.composedString() as? String, "ni")

        // Second Backspace: native clears composition -> coordinator finishes cleanly via .nativeEnded.
        XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "", keyCode: 51), client: client))
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertGreaterThanOrEqual(host.hideCandidatePanelCount, 1)
    }

    func testCommitSymbolConcatenatesIncrementalNativePartialCommitsIncludingRepeatedText() {
        // Case 1: selecting non-default candidate index 1 triggers .selectNativeCandidateForCommit
        // producing incremental partial commit ("我") followed by .commitComposition ("们").
        let client = FakeInputControllerClient()
        let engine = Batch3ScriptedNativeEngine(
            candidates: ["备选", "我"],
            partialSelectResult: (commitText: "我", remainingRaw: "men", remainingCandidates: ["们"]),
            commitCompositionSequence: [
                (commitText: "们", remainingRaw: "", remainingCandidates: [])
            ]
        )
        let (coordinator, host, _) = makeCoordinator(client: client, conversionEngine: engine)
        withExtendedLifetime(host) {
            XCTAssertTrue(coordinator.handleText("w", client: client))
            XCTAssertTrue(coordinator.handleText("o", client: client))
            _ = coordinator.candidates()
            coordinator.candidateSelectionChanged("我")
            XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: ",", keyCode: 43), client: client))

            XCTAssertEqual(client.insertTextWrites.map(\.text), ["我们，"])
        }

        // Case 2: repeated text across incremental native commits ("哈" + "哈") must not be deduplicated.
        let repeatClient = FakeInputControllerClient()
        let repeatEngine = Batch3ScriptedNativeEngine(
            candidates: ["备选", "哈"],
            partialSelectResult: (commitText: "哈", remainingRaw: "ha", remainingCandidates: ["哈"]),
            commitCompositionSequence: [
                (commitText: "哈", remainingRaw: "", remainingCandidates: [])
            ]
        )
        let (repeatCoordinator, repeatHost, _) = makeCoordinator(client: repeatClient, conversionEngine: repeatEngine)
        withExtendedLifetime(repeatHost) {
            XCTAssertTrue(repeatCoordinator.handleText("h", client: repeatClient))
            XCTAssertTrue(repeatCoordinator.handleText("a", client: repeatClient))
            _ = repeatCoordinator.candidates()
            repeatCoordinator.candidateSelectionChanged("哈")
            XCTAssertTrue(repeatCoordinator.handle(stroke: InputKeyStroke(text: ",", keyCode: 43), client: repeatClient))

            XCTAssertEqual(repeatClient.insertTextWrites.map(\.text), ["哈哈，"])
        }
    }

    @MainActor
    func testHoverOnAlreadyHighlightedNativeCandidatePreservesPendingReadyAIPublication() async {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.TextEdit"
        let host = FakeInputControllerHost()
        host.currentClientValue = client
        let returnSignal = RecommendationReturnSignal()
        let completionSignal = RecommendationReturnSignal()
        let runtimePrefs = InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        let coordinator = InputControllerCoordinator(
            provider: nil,
            traditionalInputEngine: nil,
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: .standard),
            runtimePreferenceStore: FixedInputMethodRuntimePreferenceStore(preferences: runtimePrefs),
            initialRuntimePreferences: runtimePrefs,
            initialAppBundleID: client.bundleIdentifier,
            userSelectionHistoryPersistence: FakeUserSelectionHistoryPersistence(),
            aiRecommendationProvider: SignaledAIRecommendationProvider(
                returnSignal: returnSignal,
                completionSignal: completionSignal
            ),
            aiRecommendationDispatchDebounceMilliseconds: 0,
            conversionEngine: FixtureNativeConversionEngine(),
            host: host,
            anchorResolver: CandidateAnchorResolver(
                screenProvider: FixedInputControllerScreenProvider(),
                accessibilityProvider: NoopAccessibilityAnchorProvider(),
                traceEnabled: false
            ),
            enablesAsyncSuggestionRefresh: true
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText("h", client: client))

        // Wait asynchronously (without blocking MainActor) until provider is in-flight and panel shows pending spinner.
        let enteredProvider = await waitUntil { returnSignal.isSignaled }
        XCTAssertTrue(enteredProvider)
        let pendingVisible = await waitUntil {
            if case .pending = host.panelStates.last?.windowState.viewModel.aiRecommendation {
                return true
            }
            return false
        }
        XCTAssertTrue(pendingVisible)
        let currentSelection = try! XCTUnwrap(host.panelStates.last?.windowState.selection)

        // Release AI completion and hover the already-highlighted candidate while async panel publication is pending.
        completionSignal.signal()
        coordinator.hoverCandidatePanelSelection(currentSelection)

        let readyVisible = await waitUntil {
            if case .ready = host.panelStates.last?.windowState.viewModel.aiRecommendation {
                return true
            }
            return false
        }
        XCTAssertTrue(readyVisible)
        XCTAssertEqual(host.panelStates.last?.windowState.selection, currentSelection)
    }

    func testDoubleQuoteBypassesRimeWhileSingleQuoteSyncsRimeCurlyParity() {
        let client = FakeInputControllerClient()
        client.simulatesAppKitTextBuffer = true
        client.selectedRangeValue = NSRange(location: 0, length: 0)
        client.characterBeforeCaretValue = nil
        let recorder = Batch3NativeCallRecorder()
        let engine = Batch3ScriptedNativeEngine(
            candidates: ["你"],
            autoCommitOnText: ["'": "‘"],
            declineSecondSingleQuote: true,
            recorder: recorder
        )
        let (coordinator, host, _) = makeCoordinator(client: client, conversionEngine: engine)
        withExtendedLifetime(host) {
            // Active composition + double quote: must NEVER forward "\"" to Rime.
            // Because active composition supplies preceding text ("你"), the quote closes as "”".
            XCTAssertTrue(coordinator.handleText("n", client: client))
            XCTAssertTrue(coordinator.handleText("i", client: client))
            XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "\"", keyCode: 39, modifiers: [.shift]), client: client))
            XCTAssertFalse(recorder.textInputs.contains("\""))
            XCTAssertEqual(client.simulatedDocumentText, "你”")

            // Single quote emitted as opening "‘" by Rime must update punctuator parity so the next "'" closes as "’".
            XCTAssertTrue(coordinator.handleText("n", client: client))
            XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "'", keyCode: 39), client: client))
            XCTAssertTrue(recorder.textInputs.contains("'"))
            XCTAssertTrue(client.simulatedDocumentText.hasSuffix("‘"))

            XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "'", keyCode: 39), client: client))
            XCTAssertTrue(client.simulatedDocumentText.hasSuffix("‘’"))
        }
    }

    func testCancelCompositionCancelsActiveTextComposition() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        XCTAssertTrue(coordinator.cancelComposition(client: client))
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(client.markedTextWrites.last?.text, "")
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertGreaterThanOrEqual(host.hideCandidatePanelCount, 1)
    }

    func testOptionSlashCommitsRawCompositionBeforeSwitchingToASCII() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "/", keyCode: 44, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(client.insertTextWrites.last?.text, "ni")
        XCTAssertEqual(coordinator.composedString() as? String, "")
        // Now in ASCII mode: plain letter passes through.
        XCTAssertFalse(coordinator.handleText("a", client: client))
    }

    func testHostShortcutCommitsRawWhileIgnoredKeyDownAndKeyUpPreserveComposition() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        // .keyUp is a pure no-op and must not cancel composition.
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "i", keyCode: 34, eventKind: .keyUp),
                client: client
            )
        )
        XCTAssertEqual(coordinator.composedString() as? String, "ni")

        // .ignored (.keyDown, e.g. Option+R, Shift+Tab, F1) preserves active text composition and passes through.
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "r", keyCode: 15, modifiers: [.option]),
                client: client
            )
        )
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{19}", keyCode: 48, modifiers: [.shift]),
                client: client
            )
        )
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F704}", keyCode: 122),
                client: client
            )
        )
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
        XCTAssertTrue(client.insertTextWrites.isEmpty)

        // .hostShortcut (.keyDown, e.g. Cmd+C / Cmd+Space / Ctrl+Space) commits raw text instead of silently discarding it, and passes through.
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "c", keyCode: 8, modifiers: [.command]),
                client: client
            )
        )
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(client.insertTextWrites.map(\.text), ["ni"])
        XCTAssertGreaterThanOrEqual(host.hideCandidatePanelCount, 1)

        // .ignored (.keyDown) during active symbol composition also preserves the symbol panel.
        XCTAssertTrue(coordinator.handleText("/", client: client))
        XCTAssertFalse(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{F704}", keyCode: 122),
                client: client
            )
        )
        XCTAssertEqual(coordinator.composedString() as? String, "、")
        XCTAssertEqual(host.candidatePanelFrames.last?.isVisible, true)
    }

    func testIMKCandidateCallbacksHandleActiveSymbolCompositionCleanly() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)
        withExtendedLifetime(host) {
            // "/" opens multi-candidate symbol composition in Chinese mode.
            XCTAssertTrue(coordinator.handle(stroke: InputKeyStroke(text: "/", keyCode: 44), client: client))
            let candidates = coordinator.candidates().compactMap { $0 as? String }
            XCTAssertTrue(candidates.contains("、"))
            XCTAssertTrue(candidates.contains("/"))

            coordinator.candidateSelectionChanged("/")
            coordinator.candidateSelected("/", client: client)

            XCTAssertEqual(client.insertTextWrites.last?.text, "/")
            XCTAssertTrue(coordinator.candidates().isEmpty)
        }
    }

    func testIdleChineseFullWidthDigitTransformsAppendIntent() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        // Toggle full-width via Shift+Space.
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: " ", keyCode: 49, modifiers: [.shift]),
                client: client
            )
        )
        XCTAssertTrue(coordinator.handleText("3", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "３")
    }

    func testHidePalettesCancelsModeStatusClearWithoutIPC() {
        let client = FakeInputControllerClient()
        let (coordinator, host, _) = makeCoordinator(client: client)

        // Toggle mode to trigger transient mode status overlay + scheduled .modeStatusClear.
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: ".", keyCode: 47, modifiers: [.option]),
                client: client
            )
        )
        client.resetReadCounts()
        host.resetReadCounts()

        coordinator.hidePalettes()

        XCTAssertEqual(client.selectedRangeReadCount, 0)
        XCTAssertEqual(client.markedRangeReadCount, 0)
        XCTAssertEqual(client.bundleIdentifierReadCount, 0)
        XCTAssertEqual(host.currentClientReadCount, 0)
    }

    func testColdStartPrewarmRaceRoutesSpaceToNativeConversionInsteadOfCommittingRawPinyin() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(
            client: client,
            conversionEngine: PrewarmingNativeConversionEngine(spaceCommitText: "你")
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        XCTAssertTrue(coordinator.handleText(" ", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["你"])
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdleDigitAndSpaceDirectPassthroughAvoidConversionResetAndOrderOut() {
        let client = FakeInputControllerClient()
        let conversionRecorder = RefactorRegressionConversionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: ResetRecordingNativeConversionEngine(recorder: conversionRecorder)
        )

        XCTAssertTrue(coordinator.handleText(" ", client: client))
        XCTAssertTrue(coordinator.handleText("5", client: client))
        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "7", keyCode: 26),
                client: client
            )
        )

        XCTAssertEqual(client.insertTextWrites.map(\.text), [" ", "5", "7"])
        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertEqual(conversionRecorder.resetCount, 0)
        XCTAssertEqual(host.hideCandidatePanelCount, 0)
        XCTAssertTrue(host.candidatePanelFrames.isEmpty)
    }

    func testEscapeCancelsNativeOnlyCompositionWithoutRedundantRefresh() {
        let client = FakeInputControllerClient()
        let conversionRecorder = RefactorRegressionConversionRecorder()
        let (coordinator, host, _) = makeCoordinator(
            client: client,
            conversionEngine: NativeOnlySnapshotConversionEngine(recorder: conversionRecorder)
        )

        XCTAssertTrue(
            coordinator.handle(
                stroke: InputKeyStroke(text: "\u{1B}", keyCode: 53),
                client: client
            )
        )

        XCTAssertEqual(conversionRecorder.resetCount, 1)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertTrue(client.markedTextWrites.isEmpty)
    }

    func testExternalPreferenceReloadPublishesCandidatePanelOnlyOnce() {
        let client = FakeInputControllerClient()
        let runtimeStore = MutableInputMethodRuntimePreferenceStore(
            preferences: InputMethodRuntimePreferences(cloudContinuationEnabled: true)
        )
        let host = FakeInputControllerHost()
        host.currentClientValue = client
        let coordinator = InputControllerCoordinator(
            provider: nil,
            traditionalInputEngine: nil,
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: .standard),
            runtimePreferenceStore: runtimeStore,
            initialRuntimePreferences: runtimeStore.preferences,
            initialAppBundleID: client.bundleIdentifier,
            userSelectionHistoryPersistence: nil,
            conversionEngine: FixtureNativeConversionEngine(),
            host: host,
            anchorResolver: CandidateAnchorResolver(
                screenProvider: FixedInputControllerScreenProvider(),
                accessibilityProvider: NoopAccessibilityAnchorProvider(),
                traceEnabled: false
            ),
            enablesAsyncSuggestionRefresh: true
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        let frameCountBeforeReload = host.candidatePanelFrames.count

        runtimeStore.preferences = InputMethodRuntimePreferences(cloudContinuationEnabled: false)
        coordinator.reloadRuntimePreferencesForExternalChange()

        XCTAssertEqual(host.candidatePanelFrames.count, frameCountBeforeReload + 1)
    }

    func testDelayedSymbolReanchorSucceedsAfterSameHostRangeDrift() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.microsoft.VSCode"
        client.selectedRangeValue = NSRange(location: 10, length: 0)
        let (coordinator, host, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("/", client: client))
        let framesBeforeReanchor = host.candidatePanelFrames.count

        // Same host client reports async selectedRange/markedRange update before delayed reanchor fires.
        client.selectedRangeValue = NSRange(location: 11, length: 0)
        client.markedRangeValue = NSRange(location: 10, length: 1)
        client.firstRectValue = CGRect(x: 180, y: 420, width: 0, height: 18)
        host.runScheduledOperations()

        XCTAssertEqual(host.candidatePanelFrames.count, framesBeforeReanchor + 1)
        XCTAssertEqual(host.candidatePanelFrames.last?.panelModel.windowState.anchorRect, CGRect(x: 180, y: 420, width: 0, height: 18))
    }

    func testHostFocusShortcutsCommitRawTextWithoutDiscarding() {
        let client = FakeInputControllerClient()
        let (coordinator, _, _) = makeCoordinator(client: client)

        for (shortcutText, keyCode, modifiers) in [
            (" ", 49, Set<InputModifier>([.command])),
            (" ", 49, Set<InputModifier>([.control]))
        ] {
            XCTAssertTrue(coordinator.handleText("w", client: client))
            XCTAssertTrue(coordinator.handleText("o", client: client))
            XCTAssertFalse(
                coordinator.handle(
                    stroke: InputKeyStroke(text: shortcutText, keyCode: keyCode, modifiers: modifiers),
                    client: client
                )
            )
            XCTAssertEqual(coordinator.composedString() as? String, "")
        }

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["wo", "wo"])
    }

    #if canImport(InputMethodKit)
    func testIMKClientAdapterHandlesBMPAndSurrogatePairsAndRejectsInvalidMarkedRange() {
        let rawClient = FakeIMKTextInput()
        let adapter = IMKInputControllerClientAdapter(client: rawClient)

        // BMP single-call path.
        rawClient.documentText = "你"
        rawClient.selectedRangeValue = NSRange(location: 1, length: 0)
        XCTAssertEqual(adapter.characterBeforeCaret(), "你")
        XCTAssertEqual(rawClient.attributedSubstringRanges, [NSRange(location: 0, length: 1)])

        // Non-BMP emoji surrogate pair triggers 2-unit read.
        rawClient.attributedSubstringRanges.removeAll()
        rawClient.documentText = "a😀"
        rawClient.selectedRangeValue = NSRange(location: 3, length: 0)
        XCTAssertEqual(adapter.characterBeforeCaret(), "😀")
        XCTAssertEqual(
            rawClient.attributedSubstringRanges,
            [NSRange(location: 2, length: 1), NSRange(location: 1, length: 2)]
        )

        // Non-BMP CJK Extension B surrogate pair.
        rawClient.attributedSubstringRanges.removeAll()
        rawClient.documentText = "𠀀"
        rawClient.selectedRangeValue = NSRange(location: 2, length: 0)
        XCTAssertEqual(adapter.characterBeforeCaret(), "𠀀")

        // Lone lead surrogate is rejected safely.
        rawClient.attributedSubstringRanges.removeAll()
        var leadUnit: unichar = 0xD83D
        rawClient.documentText = NSString(characters: &leadUnit, length: 1) as String
        rawClient.selectedRangeValue = NSRange(location: 1, length: 0)
        XCTAssertNil(adapter.characterBeforeCaret())

        // Overflowing markedRange returns nil instead of overflowing.
        rawClient.markedRangeValue = NSRange(location: Int.max - 1, length: 4)
        XCTAssertNil(adapter.markedRange)
    }

    @MainActor
    func testFlagsChangedEventMappingDoesNotAccessCharactersAndPreferencesWindowIsShared() throws {
        let flagsEvent = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .flagsChanged,
                location: .zero,
                modifierFlags: [.option],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false,
                keyCode: 58
            )
        )
        let stroke = KnowTypeInputController.inputKeyStroke(from: flagsEvent)
        XCTAssertEqual(
            stroke,
            InputKeyStroke(text: "", keyCode: 58, modifiers: [.option], eventKind: .flagsChanged)
        )

        let first = KnowTypePreferencesWindowController.shared
        let second = KnowTypePreferencesWindowController.shared
        XCTAssertTrue(first === second)
    }
    #endif

    private func makeCoordinator(
        client: FakeInputControllerClient,
        provider: (any LLMProvider)? = nil,
        aiContextEventRecorder: (any AIContextEventRecording)? = nil,
        inputModePreferences: InputModePreferences = .standard,
        inputModeStateRuntime: (any InputModeStateRuntime)? = nil,
        runtimePreferences: InputMethodRuntimePreferences = .standard,
        conversionEngine: (any KnowTypeConversionEngine)? = nil,
        enablesAsyncSuggestionRefresh: Bool = false
    ) -> (
        InputControllerCoordinator,
        FakeInputControllerHost,
        FakeUserSelectionHistoryPersistence
    ) {
        let host = FakeInputControllerHost()
        host.currentClientValue = client
        let persistence = FakeUserSelectionHistoryPersistence()
        let coordinator = InputControllerCoordinator(
            provider: provider,
            traditionalInputEngine: nil,
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: inputModePreferences),
            inputModeStateRuntime: inputModeStateRuntime,
            runtimePreferenceStore: FixedInputMethodRuntimePreferenceStore(preferences: runtimePreferences),
            initialRuntimePreferences: runtimePreferences,
            initialAppBundleID: client.bundleIdentifier,
            userSelectionHistoryPersistence: persistence,
            aiContextEventRecorder: aiContextEventRecorder,
            conversionEngine: conversionEngine ?? FixtureNativeConversionEngine(),
            host: host,
            anchorResolver: CandidateAnchorResolver(
                screenProvider: FixedInputControllerScreenProvider(),
                accessibilityProvider: NoopAccessibilityAnchorProvider(),
                traceEnabled: false
            ),
            enablesAsyncSuggestionRefresh: enablesAsyncSuggestionRefresh
        )
        return (coordinator, host, persistence)
    }

    @MainActor
    private func waitUntil(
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
}

private final class RefactorRegressionConversionRecorder: @unchecked Sendable {
    var resetCount = 0
}

private struct ResetRecordingNativeConversionEngine: KnowTypeConversionEngine {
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

private actor RecordingAIContextEventRecorder: AIContextEventRecording {
    private var recordedEvents: [AITypingEvent] = []

    func record(_ event: AITypingEvent) async {
        recordedEvents.append(event)
    }

    var events: [AITypingEvent] {
        recordedEvents
    }
}

private struct FixedInputControllerScreenProvider: ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen] = [
        CandidateAnchorScreen(
            identifier: "main",
            frame: CGRect(x: 0, y: 0, width: 800, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 800, height: 760)
        )
    ]
}

private final class FakeInputControllerHost: InputControllerHost {
    var currentClientValue: InputControllerClient?
    private(set) var currentClientReadCount = 0
    private(set) var updateCompositionCount = 0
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

    func updateComposition() {
        updateCompositionCount += 1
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

private struct PrewarmingNativeConversionEngine: KnowTypeConversionEngine {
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

private struct NativeOnlySnapshotConversionEngine: KnowTypeConversionEngine {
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

private final class FakeInputControllerClient: InputControllerClient, @unchecked Sendable {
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
    var characterBeforeCaretValue: Character?
    var simulatesAppKitTextBuffer = false
    var simulatedDocumentText = ""
    var firstRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
    var lineHeightRectValue = CGRect(x: 40, y: 500, width: 0, height: 18)
    private(set) var bundleIdentifierReadCount = 0
    private(set) var selectedRangeReadCount = 0
    private(set) var markedRangeReadCount = 0
    private(set) var characterBeforeCaretReadCount = 0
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

    func resetReadCounts() {
        bundleIdentifierReadCount = 0
        selectedRangeReadCount = 0
        markedRangeReadCount = 0
        characterBeforeCaretReadCount = 0
    }

    func characterBeforeCaret() -> Character? {
        characterBeforeCaretReadCount += 1
        return characterBeforeCaretValue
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

private final class Batch3NativeCallRecorder: @unchecked Sendable {
    var textInputs: [String] = []
}

private struct Batch3ScriptedNativeEngine: KnowTypeConversionEngine {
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

private final class FakeUserSelectionHistoryPersistence: InputControllerUserSelectionHistoryPersisting, @unchecked Sendable {
    private(set) var flushCalls: [[String]] = []
    private(set) var recordedSelections: [String] = []

    func loadHistory(maxEntries: Int) -> [String] {
        []
    }

    func recordSelection(
        _ text: String,
        currentHistory: [String],
        maxEntries: Int
    ) -> [String] {
        recordedSelections.append(text)
        return Array((currentHistory + [text]).suffix(maxEntries))
    }

    func flushHistory(_ currentHistory: [String], maxEntries: Int) {
        flushCalls.append(Array(currentHistory.suffix(maxEntries)))
    }
}

private actor CountingRimeUserDBTextSnapshotProvider: RimeUserDBTextSnapshotProviding {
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
private final class FakeIMKTextInput: NSObject, IMKTextInput {
    var bundleIdentifierValue = "com.example.host"
    var documentText = ""
    var selectedRangeValue = NSRange(location: 0, length: 0)
    var markedRangeValue = NSRange(location: NSNotFound, length: NSNotFound)
    var firstRectValue = CGRect(x: 0, y: 0, width: 0, height: 18)
    var lineHeightRectValue = CGRect(x: 0, y: 0, width: 0, height: 18)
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
        bundleIdentifierValue
    }

    func windowLevel() -> CGWindowLevel {
        0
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
