import Foundation
import XCTest
import KnowTypeAI
@testable import KnowTypeInputMethod
import KnowTypeCore

#if canImport(InputMethodKit)
import AppKit
import InputMethodKit
#endif

final class InputControllerModeAndPunctuationTests: InputControllerCoordinatorTestCase {
    func testTerminalUsesGlobalChineseModeInsteadOfAppSpecificAsciiDefault() {
        let client = FakeInputControllerClient()
        client.bundleIdentifier = "com.apple.Terminal"
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: codeClient)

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
        let (coordinator, host) = makeCoordinator(client: codeClient)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(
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
        let (firstCoordinator, _) = makeCoordinator(
            client: firstClient,
            inputModeStateRuntime: runtime
        )
        let (secondCoordinator, _) = makeCoordinator(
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
        let (modeCoordinator, _) = makeCoordinator(
            client: modeClient,
            inputModeStateRuntime: runtime
        )
        let (typingCoordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("\"", client: client))
        client.selectedRangeValue = NSRange(location: 1, length: 0)
        XCTAssertTrue(coordinator.handleText("\"", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["“", "”"])
        XCTAssertEqual(client.characterBeforeCaretReadCount, 1)
    }

    func testQuoteAlternationResetsAfterSelectionChange() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 10, length: 0)
        let (coordinator, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("\"", client: client))
        client.selectedRangeValue = NSRange(location: 3, length: 0)
        XCTAssertTrue(coordinator.handleText("\"", client: client))

        XCTAssertEqual(client.insertTextWrites.map(\.text), ["“", "“"])
    }

    func testExternalDeleteResetsQuoteAlternation() {
        let client = FakeInputControllerClient()
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (modeCoordinator, _) = makeCoordinator(
            client: modeClient,
            inputModeStateRuntime: runtime
        )
        let (symbolCoordinator, symbolHost) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText(".", client: client))

        XCTAssertEqual(client.insertTextWrites.last?.text, "。")
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testSelectionAndActiveCompositionDoNotUseDigitPeriodException() {
        let selectedClient = FakeInputControllerClient()
        selectedClient.selectedRangeValue = NSRange(location: 4, length: 1)
        selectedClient.characterBeforeCaretValue = "1"
        let (selectedCoordinator, _) = makeCoordinator(client: selectedClient)

        XCTAssertTrue(selectedCoordinator.handleText(".", client: selectedClient))
        XCTAssertEqual(selectedClient.insertTextWrites.last?.text, "。")
        XCTAssertEqual(selectedClient.characterBeforeCaretReadCount, 0)

        let composingClient = FakeInputControllerClient()
        composingClient.characterBeforeCaretValue = "1"
        let (composingCoordinator, _) = makeCoordinator(client: composingClient)
        XCTAssertTrue(composingCoordinator.handleText("n", client: composingClient))
        XCTAssertTrue(composingCoordinator.handleText(".", client: composingClient))
        XCTAssertTrue(composingClient.insertTextWrites.last?.text.hasSuffix("。") == true)
        XCTAssertEqual(composingClient.characterBeforeCaretReadCount, 0)
    }

    func testRecordedDigitFallbackSupportsOneAsciiPeriodThenChinesePeriod() {
        let client = FakeInputControllerClient()
        client.selectedRangeValue = NSRange(location: 10, length: 0)
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText(",", client: client))
        XCTAssertTrue(coordinator.handleText("1", client: client))
        XCTAssertTrue(coordinator.handleText("n", client: client))

        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testDocumentContextReadIsLimitedToPeriodAndQuotePunctuation() {
        let client = FakeInputControllerClient()
        client.characterBeforeCaretValue = "文"
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (englishCoordinator, _) = makeCoordinator(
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
        let (fullWidthCoordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(client: client)
        host.currentClientValue = nil

        XCTAssertFalse(coordinator.handleText("a", client: nil))

        XCTAssertTrue(client.markedTextWrites.isEmpty)
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testMissingClientCandidateSymbolPassesThroughWithoutStartingSession() {
        let client = FakeInputControllerClient()
        let (coordinator, host) = makeCoordinator(client: client)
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(client: staleClient)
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
        let (coordinator, host) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, _) = makeCoordinator(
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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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
        let (coordinator, host) = makeCoordinator(client: client)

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

    func testIdleASCIIPassthroughOverridesCommitOnlyBundleOverride() throws {
        let suiteName = "KnowTypeASCIIOverride-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(
            InputClientWriteMode.commitOnlyComposition.rawValue,
            forKey: "input.client.com.example.OverrideHost.writeMode"
        )
        let client = FakeInputControllerClient()
        client.bundleIdentifierValue = "com.example.OverrideHost"
        let modeRuntime = ProcessInputModeStateRuntime()
        _ = modeRuntime.transition(.toggleTextMode)
        let (coordinator, _) = makeCoordinator(
            client: client,
            inputModeStateRuntime: modeRuntime,
            clientCompatibilityPolicy: InputClientCompatibilityPolicy(userDefaults: defaults)
        )

        XCTAssertFalse(coordinator.handleText("a", client: client))
        XCTAssertTrue(client.insertTextWrites.isEmpty)
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testUnhandledNativeAppendDoesNotTrapCharacterWhenIdle() {
        let client = FakeInputControllerClient()
        let (coordinator, _) = makeCoordinator(
            client: client,
            conversionEngine: UnhandledNativeAppendEngine()
        )
        XCTAssertFalse(coordinator.handleText("a", client: client))
        XCTAssertEqual(coordinator.composedString() as? String, "")
    }

    func testDoubleQuoteAfterChineseColonOpensAndAfterPeriodCloses() {
        let client = FakeInputControllerClient()
        client.characterBeforeCaretValue = "："
        client.selectedRangeValue = NSRange(location: 3, length: 0)
        let (coordinator, _) = makeCoordinator(client: client)

        XCTAssertTrue(coordinator.handleText("\"", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "“")

        client.selectedRangeValue = NSRange(location: 4, length: 0)
        client.characterBeforeCaretValue = "“"
        XCTAssertTrue(coordinator.handleText(".", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "。")

        client.selectedRangeValue = NSRange(location: 5, length: 0)
        client.characterBeforeCaretValue = "。"
        XCTAssertTrue(coordinator.handleText("\"", client: client))
        XCTAssertEqual(client.insertTextWrites.last?.text, "”")
    }
}

private struct UnhandledNativeAppendEngine: KnowTypeConversionEngine {
    var isNativeActive = true
    var snapshot = ConversionEngineSnapshot(engineName: "unhandled-stub")
    mutating func reset() {}
    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        ConversionEngineResult(handled: false, snapshot: snapshot)
    }
}
