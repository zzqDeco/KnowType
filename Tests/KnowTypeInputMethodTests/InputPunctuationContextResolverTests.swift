import CoreGraphics
import Foundation
import XCTest
@testable import KnowTypeInputMethod

final class InputPunctuationContextResolverTests: XCTestCase {
    func testUsesClientCharacterWhenAvailable() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        client.characterBeforeCaretValue = "9"

        XCTAssertEqual(
            resolver.resolve(client: client, hasActiveComposition: false),
            InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(kind: .asciiDigit, source: .client),
                didSelectionOrFocusChange: false
            )
        )
    }

    func testUsesRecordedInsertionOnlyAtExpectedCaret() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()
        client.selectedRangeValue = NSRange(location: 10, length: 0)
        resolver.recordInsertion(
            "1",
            client: client,
            selectedRangeBeforeInsertion: client.selectedRangeValue
        )

        client.selectedRangeValue = NSRange(location: 11, length: 0)
        XCTAssertEqual(
            resolver.resolve(client: client, hasActiveComposition: false),
            InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(kind: .asciiDigit, source: .recordedInsertion),
                didSelectionOrFocusChange: false
            )
        )

        client.selectedRangeValue = NSRange(location: 12, length: 0)
        XCTAssertEqual(
            resolver.resolve(client: client, hasActiveComposition: false),
            InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(kind: .unknown, source: .unavailable),
                didSelectionOrFocusChange: true
            )
        )
    }

    func testRecordedDigitCanResolveWithoutReadingClientCharacter() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()
        client.selectedRangeValue = NSRange(location: 4, length: 0)
        resolver.recordInsertion(
            "３",
            client: client,
            selectedRangeBeforeInsertion: client.selectedRangeValue
        )
        client.selectedRangeValue = NSRange(location: 5, length: 0)
        client.characterBeforeCaretValue = "文"

        let resolution = resolver.resolve(
            client: client,
            hasActiveComposition: false,
            readsCharacterBeforeCaret: false
        )

        XCTAssertEqual(resolution.previousCharacter.kind, .asciiDigit)
        XCTAssertEqual(resolution.previousCharacter.source, .recordedInsertion)
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testSelectionAndActiveCompositionDisableContext() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()
        client.characterBeforeCaretValue = "7"
        client.selectedRangeValue = NSRange(location: 3, length: 1)

        XCTAssertEqual(
            resolver.resolve(client: client, hasActiveComposition: false),
            InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(kind: .unknown, source: .unavailable),
                didSelectionOrFocusChange: false
            )
        )

        client.selectedRangeValue = NSRange(location: 3, length: 0)
        XCTAssertEqual(
            resolver.resolve(client: client, hasActiveComposition: true),
            InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(kind: .text, source: .activeComposition),
                didSelectionOrFocusChange: false
            )
        )
    }

    func testQuoteContextClassifiesWhitespaceOpeningTextAndClosingPunctuation() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()
        client.selectedRangeValue = NSRange(location: 2, length: 0)

        for (character, expectedKind, expectedQuoteContext) in [
            (Character(" "), InputPreviousCharacterKind.whitespace, InputQuoteContext.opening),
            (Character("（"), .openingPunctuation, .opening),
            (Character("“"), .quotePunctuation, .unknown),
            (Character("”"), .quotePunctuation, .unknown),
            (Character("文"), .text, .closing),
            (Character("）"), .closingPunctuation, .closing)
        ] {
            client.characterBeforeCaretValue = character
            let resolution = resolver.resolve(client: client, hasActiveComposition: false)
            XCTAssertEqual(resolution.previousCharacter.kind, expectedKind)
            XCTAssertEqual(resolution.previousCharacter.quoteContext, expectedQuoteContext)
        }
    }

    func testKnownDocumentStartOpensQuoteWithoutReadingCharacter() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()

        let resolution = resolver.resolve(client: client, hasActiveComposition: false)

        XCTAssertEqual(resolution.previousCharacter.kind, .openingPunctuation)
        XCTAssertEqual(resolution.previousCharacter.quoteContext, .opening)
        XCTAssertEqual(client.characterBeforeCaretReadCount, 0)
    }

    func testSelectionAndFocusChangesAreReportedAgainstRecordedInsertion() {
        var resolver = InputPunctuationContextResolver()
        let firstClient = PunctuationContextClient()
        firstClient.selectedRangeValue = NSRange(location: 4, length: 0)
        resolver.recordInsertion(
            "“",
            client: firstClient,
            selectedRangeBeforeInsertion: firstClient.selectedRangeValue
        )

        firstClient.selectedRangeValue = NSRange(location: 2, length: 0)
        XCTAssertTrue(
            resolver.resolve(client: firstClient, hasActiveComposition: false)
                .didSelectionOrFocusChange
        )

        resolver.recordInsertion(
            "“",
            client: firstClient,
            selectedRangeBeforeInsertion: firstClient.selectedRangeValue
        )
        let secondClient = PunctuationContextClient()
        secondClient.selectedRangeValue = NSRange(location: 3, length: 0)
        XCTAssertTrue(
            resolver.resolve(client: secondClient, hasActiveComposition: false)
                .didSelectionOrFocusChange
        )
    }

    func testRecordInsertionUsesMarkedRangeStartAndContextDidChangeTracksActiveCompositionStart() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()
        // Host reports caret at end of 4-UTF16-unit marked text starting at offset 10.
        client.selectedRangeValue = NSRange(location: 14, length: 0)
        client.markedRangeValue = NSRange(location: 10, length: 4)
        resolver.recordInsertion(
            "你好",
            client: client,
            selectedRangeBeforeInsertion: client.selectedRangeValue,
            markedRangeBeforeInsertion: client.markedRangeValue
        )

        // After replacing marked text "niha" (4) with "你好" (2), caret lands at 12.
        client.markedRangeValue = nil
        client.selectedRangeValue = NSRange(location: 12, length: 0)
        let idleResolution = resolver.resolve(client: client, hasActiveComposition: false)
        XCTAssertFalse(idleResolution.didSelectionOrFocusChange)
        XCTAssertEqual(idleResolution.previousCharacter.kind, .text)
        XCTAssertEqual(idleResolution.previousCharacter.source, .recordedInsertion)

        // Starting a new composition at offset 12 moves caret to 15 while markedRange stays {12, 3}.
        client.markedRangeValue = NSRange(location: 12, length: 3)
        client.selectedRangeValue = NSRange(location: 15, length: 0)
        let composingResolution = resolver.resolve(client: client, hasActiveComposition: true)
        XCTAssertFalse(composingResolution.didSelectionOrFocusChange)

        // Moving caret elsewhere (markedRange {20, 3}) reports focus/selection change.
        client.markedRangeValue = NSRange(location: 20, length: 3)
        client.selectedRangeValue = NSRange(location: 23, length: 0)
        XCTAssertTrue(resolver.resolve(client: client, hasActiveComposition: true).didSelectionOrFocusChange)
    }

    func testNegativeAndOverflowingRangesDoNotCrashOrMatchRecordedInsertion() {
        var resolver = InputPunctuationContextResolver()
        let client = PunctuationContextClient()
        client.selectedRangeValue = NSRange(location: Int.max - 1, length: 0)
        resolver.recordInsertion(
            "你好",
            client: client,
            selectedRangeBeforeInsertion: client.selectedRangeValue,
            markedRangeBeforeInsertion: NSRange(location: -1, length: 3)
        )
        client.selectedRangeValue = NSRange(location: -5, length: 0)
        let resolution = resolver.resolve(client: client, hasActiveComposition: false)
        XCTAssertEqual(resolution.previousCharacter.source, .unavailable)
    }

    func testOtherAndDashPunctuationClassifyAsUnknownAndSelectedRangeIsReadOnce() {
        for character in ["：", "，", "。", "；", "、", "！", "？", "—", "…"] as [Character] {
            var resolver = InputPunctuationContextResolver()
            let client = PunctuationContextClient()
            client.selectedRangeValue = NSRange(location: 3, length: 0)
            client.characterBeforeCaretValue = character

            let resolution = resolver.resolve(client: client, hasActiveComposition: false)
            XCTAssertEqual(resolution.previousCharacter.kind, .unknown, "Expected \(character) to be .unknown")
            XCTAssertEqual(client.selectedRangeReadCount, 1)
        }
    }
}

private final class PunctuationContextClient: InputControllerClient, @unchecked Sendable {
    var bundleIdentifier: String? = "com.example.punctuation-context"
    var selectedRangeValue = NSRange(location: 0, length: 0)
    var markedRangeValue: NSRange?
    var characterBeforeCaretValue: Character?
    private(set) var characterBeforeCaretReadCount = 0
    private(set) var selectedRangeReadCount = 0

    var selectedRange: NSRange {
        selectedRangeReadCount += 1
        return selectedRangeValue
    }
    var markedRange: NSRange? { markedRangeValue }

    func characterBeforeCaret() -> Character? {
        characterBeforeCaretReadCount += 1
        return characterBeforeCaretValue
    }
    func firstRect(forCharacterRange _: NSRange) -> CGRect { .zero }
    func lineHeightRect(forCharacterIndex _: Int) -> CGRect { .zero }
    func setMarkedText(_: InputClientMarkedText, selectionRange _: NSRange, replacementRange _: NSRange) {}
    func insertText(_: String, replacementRange _: NSRange) {}
}
