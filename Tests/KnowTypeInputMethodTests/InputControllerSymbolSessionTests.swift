import Foundation
import XCTest
import KnowTypeAI
@testable import KnowTypeInputMethod
import KnowTypeCore

#if canImport(InputMethodKit)
import AppKit
import InputMethodKit
#endif

final class InputControllerSymbolSessionTests: InputControllerCoordinatorTestCase {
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
}
