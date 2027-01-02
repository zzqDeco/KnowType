import Foundation
import XCTest
import KnowTypeAI
@testable import KnowTypeInputMethod
import KnowTypeCore

#if canImport(InputMethodKit)
import AppKit
import InputMethodKit
#endif

final class InputControllerCoordinatorTests: InputControllerCoordinatorTestCase {
    func testAppendWritesMarkedTextWithoutTrustingStaleHostMarkedRange() {
        let client = FakeInputControllerClient()
        client.markedRangeValue = NSRange(location: 4, length: 1)
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.placementPreference, .preferVisualAbove)
    }

    func testNonSpotlightClientUsesAutomaticCandidatePanelPlacement() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.TextEdit"
        let (coordinator, host) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.placementPreference, .automatic)
    }

    func testTextOnlySpaceCommitIgnoresStaleHostMarkedRange() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))

        XCTAssertEqual(client.markedTextWrites.last?.text, "ni")
        XCTAssertEqual(coordinator.composedString() as? String, "ni")
        XCTAssertEqual(client.insertTextWrites.count, 0)
    }

    func testReturnCommitsRawInputInsteadOfSelectedChineseCandidate() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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

    @MainActor
    func testAsyncAppendPublishesMarkedTextAndImmediateIndexedCandidates() async {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true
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
    func testAsyncPendingSpaceCommitsFirstNativeCandidateWithoutBlocking() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
            client: client,
            enablesAsyncSuggestionRefresh: true,
            conversionEngine: SpaceUpdatingNativeConversionEngine()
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
        let (coordinator, host) = makeCoordinator(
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

    func testNativeDuplicateCandidateSelectionUsesStableNativeIndex() throws {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
            client: client,
            runtimePreferences: .standard,
            conversionEngine: RecordingNativeConversionEngine(
                candidates: ["你"],
                recorder: recorder
            )
        )

        XCTAssertTrue(coordinator.handleText("n", client: client))
        XCTAssertTrue(coordinator.handleText("i", client: client))
        let viewModel = try XCTUnwrap(host.panelStates.last?.windowState.viewModel)

        XCTAssertEqual(viewModel.prefixCandidates.map { $0.text }, ["你"])
    }

    func testNativeSpaceUsesRimeSpaceForDuplicateTextWithoutStableNativeIndex() {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
    func testAsyncReadyLocalPrefixCommitsAfterCandidatePublication() async {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
    }

    func testClientWindowLevelPropagatesIntoPublishedCandidatePanelState() {
        let client = FakeInputControllerClient()
        client.windowLevelValue = 250
        let (coordinator, host) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.clientWindowLevel, 250)
    }

    @MainActor
    func testAsyncPendingPunctuationCommitsFirstNativeCandidateWithoutBlocking() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
    func testAsyncRawShortcutCommitsRawInputAfterCandidatePanelPublication() async {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(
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
    func testBackspaceClearingCompositionResetsDeleteCountForNextCommit() async {
        let client = FakeInputControllerClient()
        let recorder = RecordingAIContextEventRecorder()
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(client: client)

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

    func testCancelClearsMarkedTextAndHidesCandidatePanel() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(host.panelStates.last?.windowState.anchorSource, .safeScreenFallback)
        XCTAssertTrue(host.panelStates.last?.windowState.isVisible == true)
    }

    func testTransientEmptyNativeSnapshotKeepsRawFallbackPanelVisible() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("n", client: client))
        let updatesBeforeDeactivate = host.panelStates.count

        coordinator.deactivateServer(client: nil)
        client.firstRectValue = CGRect(x: 200, y: 500, width: 0, height: 18)
        host.runScheduledOperations()

        XCTAssertEqual(client.insertTextWrites.last?.text, "n")
        XCTAssertEqual(coordinator.composedString() as? String, "")
        XCTAssertEqual(host.panelStates.count, updatesBeforeDeactivate)
        XCTAssertEqual(host.hideCandidatePanelCount, 1)

        coordinator.inputControllerWillClose()

        XCTAssertEqual(host.hideCandidatePanelCount, 2)
    }

    func testDeactivateWithoutAnyCurrentClientDoesNotCommitOrClearMarkedText() {
        let client = FakeInputControllerClient()
        client.markedRangeValue = NSRange(location: 10, length: 1)
        let (coordinator, host) = makeCoordinator(client: client)
        host.currentClientValue = nil

        XCTAssertTrue(coordinator.handleText("n", client: client))

        coordinator.deactivateServer(client: nil)

        XCTAssertEqual(client.insertTextWrites.count, 0)
        XCTAssertEqual(client.markedTextWrites.last?.text, "n")
        XCTAssertEqual(host.hideCandidatePanelCount, 1)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testIdleDeactivateHidePalettesAndCloseDoNotQueryHostCursorSnapshotOrCurrentClient() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(client: client)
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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
    #endif

    #if canImport(InputMethodKit)
    func testIMKClientAdapterTreatsUnknownMarkedRangeAsInactive() {
        let imkClient = FakeIMKTextInput()
        imkClient.markedRangeValue = NSRange(location: NSNotFound, length: NSNotFound)
        let adapter = IMKInputControllerClientAdapter(client: imkClient)

        XCTAssertNil(adapter.markedRange)
    }
    #endif

    #if canImport(InputMethodKit)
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
    #endif

    #if canImport(InputMethodKit)
    func testInputControllerWrapperAdaptsOnlyIMKTextInputClients() {
        let imkClient = FakeIMKTextInput()
        imkClient.bundleIdentifierValue = "com.example.wrapper"

        let adapted = KnowTypeInputController.inputControllerClient(from: imkClient)
        let ignored = KnowTypeInputController.inputControllerClient(from: NSObject())

        XCTAssertEqual(adapted?.bundleIdentifier, "com.example.wrapper")
        XCTAssertNil(ignored)
    }

    func testIMKClientAdapterCacheReusesAdapterAndCachesBundleIDAndShortTTLWindowLevel() throws {
        let clockLock = NSLock()
        nonisolated(unsafe) var now: TimeInterval = 100
        let cache = IMKClientAdapterCache(
            windowLevelCacheTTL: 1.0,
            monotonicNow: {
                clockLock.withLock { now }
            }
        )

        let clientA = FakeIMKTextInput()
        clientA.bundleIdentifierValue = "com.google.Chrome"
        clientA.windowLevelValue = 5

        let first = try XCTUnwrap(cache.adapter(for: clientA))
        let second = try XCTUnwrap(cache.adapter(for: clientA))
        XCTAssertTrue(first === second)
        XCTAssertNil(cache.adapter(for: NSObject()))

        XCTAssertEqual(first.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(second.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(first.bundleIdentifier, "com.google.Chrome")
        XCTAssertEqual(clientA.bundleIdentifierCallCount, 1)

        XCTAssertEqual(first.windowLevel, 5)
        clockLock.withLock { now = 100.5 }
        XCTAssertEqual(second.windowLevel, 5)
        XCTAssertEqual(clientA.windowLevelCallCount, 1)

        clientA.windowLevelValue = 20
        clockLock.withLock { now = 100.8 }
        XCTAssertEqual(first.windowLevel, 5)
        XCTAssertEqual(clientA.windowLevelCallCount, 1)

        clockLock.withLock { now = 101.1 }
        XCTAssertEqual(first.windowLevel, 20)
        XCTAssertEqual(clientA.windowLevelCallCount, 2)

        clientA.windowLevelValue = 3
        cache.invalidateWindowLevel()
        XCTAssertEqual(first.windowLevel, 3)
        XCTAssertEqual(clientA.windowLevelCallCount, 3)

        let clientB = FakeIMKTextInput()
        clientB.bundleIdentifierValue = "com.apple.TextEdit"
        let adapterB = try XCTUnwrap(cache.adapter(for: clientB))
        XCTAssertFalse(adapterB === first)
        XCTAssertEqual(adapterB.bundleIdentifier, "com.apple.TextEdit")

        cache.clear()
        let recreatedB = try XCTUnwrap(cache.adapter(for: clientB))
        XCTAssertFalse(recreatedB === adapterB)
    }
    #endif

    func testAdaptiveRuntimePreferencesCapCandidatePanelPageSizeAtSix() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let recorder = NativeSelectionRecorder()
        let (coordinator, _) = makeCoordinator(
            client: client,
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
        XCTAssertEqual(coordinator.recentSelectionHistoryForTesting, ["尼"])
    }

    @MainActor
    func testNativeNumberSelectionDoesNotCommitReadyAIRecommendation() async {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let aiProvider = RecordingAIRecommendationProvider(continuation: "AI 续写")
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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

    func testNativeSpaceCommitRecordsSelectionHistory() {
        let client = FakeInputControllerClient()
        let recorder = NativeSelectionRecorder()
        let (coordinator, _) = makeCoordinator(
            client: client,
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
        XCTAssertEqual(coordinator.recentSelectionHistoryForTesting, ["你"])
    }

    func testNativeCommitCompositionFallsBackToRawWhenUnhandled() {
        let client = FakeInputControllerClient()
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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

    func testCommitCompositionPreemptsPendingNativePrewarm() {
        let client = FakeInputControllerClient()
        let (coordinator, _) = makeCoordinator(
            client: client,
            conversionEngine: PreemptiblePrewarmStubEngine()
        )
        XCTAssertTrue(coordinator.handleText("n", client: client))
        coordinator.commitComposition(client: client)
        XCTAssertEqual(client.insertTextWrites.last?.text, "你")
    }
}

private struct PreemptiblePrewarmStubEngine: KnowTypeConversionEngine {
    var isNativeActive = false
    var canPreemptPendingNativePrewarm = true
    var raw = ""

    var snapshot: ConversionEngineSnapshot {
        ConversionEngineSnapshot(rawInput: raw, preedit: raw, engineName: "prewarm-stub")
    }

    mutating func reset() { raw = "" }

    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            raw += text
            return ConversionEngineResult(handled: true, snapshot: snapshot)
        case .commitComposition:
            raw = ""
            isNativeActive = true
            return ConversionEngineResult(handled: true, commitText: "你", snapshot: snapshot)
        default:
            return ConversionEngineResult(handled: false, snapshot: snapshot)
        }
    }
}
