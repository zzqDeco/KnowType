import Foundation
import XCTest
import KnowTypeAI
@testable import KnowTypeInputMethod
import KnowTypeCore

#if canImport(InputMethodKit)
import AppKit
import InputMethodKit
#endif

final class InputControllerCoordinatorRefactorRegressionTests: InputControllerCoordinatorTestCase {
    func testInlineHostCompositionKeepsMarkedPanelCommitAndResetOrder() throws {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.TextEdit"
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: .standard),
            runtimePreferenceStore: FixedInputMethodRuntimePreferenceStore(preferences: runtimePrefs),
            initialRuntimePreferences: runtimePrefs,
            initialAppBundleID: client.bundleIdentifier,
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
        let (coordinator, host) = makeCoordinator(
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
        let (shortCoordinator, _) = makeCoordinator(client: client, conversionEngine: shortEngine)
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
        let (coordinator, _) = makeCoordinator(client: client, conversionEngine: engine)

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
        let (coordinator, host) = makeCoordinator(client: client, conversionEngine: engine)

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
        let (coordinator, host) = makeCoordinator(client: client, conversionEngine: engine)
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
        let (repeatCoordinator, repeatHost) = makeCoordinator(client: repeatClient, conversionEngine: repeatEngine)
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
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: .standard),
            runtimePreferenceStore: FixedInputMethodRuntimePreferenceStore(preferences: runtimePrefs),
            initialRuntimePreferences: runtimePrefs,
            initialAppBundleID: client.bundleIdentifier,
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
        let (coordinator, host) = makeCoordinator(client: client, conversionEngine: engine)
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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)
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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
            inputModePreferenceStore: FixedInputModePreferenceStore(preferences: .standard),
            runtimePreferenceStore: runtimeStore,
            initialRuntimePreferences: runtimeStore.preferences,
            initialAppBundleID: client.bundleIdentifier,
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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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

        KnowTypePreferencesWindowController.resetSharedInstanceForTesting()
        defer { KnowTypePreferencesWindowController.resetSharedInstanceForTesting() }

        let rootView = makeInMemorySettingsRootView()
        let first = KnowTypePreferencesWindowController.shared {
            KnowTypePreferencesWindowController(rootView: rootView)
        }
        let second = KnowTypePreferencesWindowController.shared
        XCTAssertTrue(first === second)
    }
    #endif

}
