import Foundation

enum InputPunctuationContextSource: String, Sendable, Equatable {
    case client
    case recordedInsertion
    case unavailable
    case activeComposition
}

struct InputPreviousCharacterContext: Sendable, Equatable {
    var kind: InputPreviousCharacterKind
    var source: InputPunctuationContextSource

    var quoteContext: InputQuoteContext {
        switch kind {
        case .whitespace, .openingPunctuation:
            return .opening
        case .asciiDigit, .closingPunctuation, .text:
            return .closing
        case .quotePunctuation, .unknown:
            return .unknown
        }
    }
}

struct InputPunctuationContextResolution: Sendable, Equatable {
    var previousCharacter: InputPreviousCharacterContext
    var didSelectionOrFocusChange: Bool
}

struct InputPunctuationContextResolver: Sendable {
    private struct RecordedInsertion: Sendable {
        var clientID: ObjectIdentifier
        var expectedCaretLocation: Int
        var characterKind: InputPreviousCharacterKind
    }

    private var recordedInsertion: RecordedInsertion?
    private var observedClientID: ObjectIdentifier?
    private var expectedCaretLocation: Int?

    mutating func resolve(
        client: InputControllerClient?,
        hasActiveComposition: Bool,
        readsCharacterBeforeCaret: Bool = true
    ) -> InputPunctuationContextResolution {
        var cachedSelectedRange: NSRange?
        let didSelectionOrFocusChange = contextDidChange(
            client: client,
            hasActiveComposition: hasActiveComposition,
            cachedSelectedRange: &cachedSelectedRange
        )
        guard !hasActiveComposition else {
            return InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(kind: .text, source: .activeComposition),
                didSelectionOrFocusChange: didSelectionOrFocusChange
            )
        }
        guard let client else {
            return unavailableResolution(didSelectionOrFocusChange: didSelectionOrFocusChange)
        }
        let selectedRange = cachedSelectedRange ?? client.selectedRange
        guard selectedRange.isValidCollapsedRange else {
            return unavailableResolution(didSelectionOrFocusChange: didSelectionOrFocusChange)
        }
        observedClientID = client.feedbackTrackingID
        expectedCaretLocation = selectedRange.location
        if selectedRange.location == 0 {
            return InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(
                    kind: .openingPunctuation,
                    source: .client
                ),
                didSelectionOrFocusChange: didSelectionOrFocusChange
            )
        }
        if readsCharacterBeforeCaret,
           let character = client.characterBeforeCaret(at: selectedRange) {
            return InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(
                    kind: Self.characterKind(character),
                    source: .client
                ),
                didSelectionOrFocusChange: didSelectionOrFocusChange
            )
        }
        if let recordedInsertion,
           recordedInsertion.clientID == client.feedbackTrackingID,
           recordedInsertion.expectedCaretLocation == selectedRange.location {
            return InputPunctuationContextResolution(
                previousCharacter: InputPreviousCharacterContext(
                    kind: recordedInsertion.characterKind,
                    source: .recordedInsertion
                ),
                didSelectionOrFocusChange: didSelectionOrFocusChange
            )
        }
        return unavailableResolution(didSelectionOrFocusChange: didSelectionOrFocusChange)
    }

    mutating func recordInsertion(
        _ text: String,
        client: InputControllerClient?,
        selectedRangeBeforeInsertion: NSRange?,
        markedRangeBeforeInsertion: NSRange? = nil
    ) {
        guard let client,
              let selectedRangeBeforeInsertion,
              let insertionStartLocation = NSRange.safeInsertionStartLocation(
                  selectedRange: selectedRangeBeforeInsertion,
                  markedRange: markedRangeBeforeInsertion
              ),
              let expectedEndLocation = NSRange.safeOffsetEndLocation(
                  from: insertionStartLocation,
                  byUTF16Length: (text as NSString).length
              ),
              let character = text.last else {
            invalidate()
            return
        }
        recordedInsertion = RecordedInsertion(
            clientID: client.feedbackTrackingID,
            expectedCaretLocation: expectedEndLocation,
            characterKind: Self.characterKind(character)
        )
        observedClientID = client.feedbackTrackingID
        expectedCaretLocation = expectedEndLocation
    }

    mutating func invalidate() {
        recordedInsertion = nil
        observedClientID = nil
        expectedCaretLocation = nil
    }

    private mutating func contextDidChange(
        client: InputControllerClient?,
        hasActiveComposition: Bool,
        cachedSelectedRange: inout NSRange?
    ) -> Bool {
        guard observedClientID != nil || expectedCaretLocation != nil else {
            return false
        }
        guard let client,
              observedClientID == client.feedbackTrackingID,
              let expectedCaretLocation else {
            invalidate()
            return true
        }
        let selectedRange = client.selectedRange
        cachedSelectedRange = selectedRange
        let currentLocation: Int?
        if hasActiveComposition {
            currentLocation = NSRange.safeInsertionStartLocation(
                selectedRange: selectedRange,
                markedRange: client.markedRange
            )
        } else if selectedRange.isValidCollapsedRange {
            currentLocation = selectedRange.location
        } else {
            currentLocation = nil
        }
        guard currentLocation == expectedCaretLocation else {
            invalidate()
            return true
        }
        return false
    }

    private func unavailableResolution(
        didSelectionOrFocusChange: Bool
    ) -> InputPunctuationContextResolution {
        InputPunctuationContextResolution(
            previousCharacter: InputPreviousCharacterContext(kind: .unknown, source: .unavailable),
            didSelectionOrFocusChange: didSelectionOrFocusChange
        )
    }

    private static func characterKind(_ character: Character) -> InputPreviousCharacterKind {
        if character.isWhitespace {
            return .whitespace
        }
        guard let scalar = character.unicodeScalars.last else {
            return .unknown
        }
        if (48...57).contains(scalar.value) || (0xFF10...0xFF19).contains(scalar.value) {
            return .asciiDigit
        }
        switch character {
        case "“", "”", "‘", "’":
            return .quotePunctuation
        default:
            break
        }
        switch scalar.properties.generalCategory {
        case .openPunctuation, .initialPunctuation:
            return .openingPunctuation
        case .closePunctuation, .finalPunctuation:
            return .closingPunctuation
        case .otherPunctuation, .dashPunctuation:
            return .unknown
        default:
            return .text
        }
    }
}
