import Foundation

/// Tracks contiguous committed text immediately preceding the active composition caret.
///
/// Combines a single composition-start read from the host client (`attributedSubstring`)
/// with an in-process rolling buffer for hosts (such as Chromium/Electron/QQ) whose
/// `IMKTextInput` bridge does not expose reliable surrounding text.
struct InputPrecedingContextTracker: Sendable {
    static let maxUTF16Lookback = 160
    static let maxCharacters = 160
    static let maxUTF8Bytes = 512

    private var observedClientID: ObjectIdentifier?
    private var rollingBuffer = ""
    private var activeCompositionPrecedingContext: String?
    private var clientVerifiedNonEmptyHostRead = false

    var currentPrecedingContext: String? {
        activeCompositionPrecedingContext ?? Self.normalizeContextWindow(rollingBuffer)
    }

    mutating func beginComposition(
        client: InputControllerClient?,
        queriesHostClient: Bool
    ) {
        let clientID = client?.feedbackTrackingID
        if let observedClientID, observedClientID != clientID {
            rollingBuffer = ""
            clientVerifiedNonEmptyHostRead = false
        }
        observedClientID = clientID

        if queriesHostClient,
           let client,
           let hostText = client.precedingTextBeforeCaret(maxUTF16Length: Self.maxUTF16Lookback) {
            if !hostText.isEmpty {
                clientVerifiedNonEmptyHostRead = true
                rollingBuffer = Self.trimRollingSuffix(hostText)
            } else if clientVerifiedNonEmptyHostRead {
                rollingBuffer = ""
            }
        }
        activeCompositionPrecedingContext = Self.normalizeContextWindow(rollingBuffer)
    }

    mutating func recordCommittedText(
        _ text: String,
        client: InputControllerClient?,
        updatesActiveComposition: Bool = false
    ) {
        guard !text.isEmpty else {
            return
        }
        syncClientIdentity(client)
        appendToRollingBuffer(text)
        if updatesActiveComposition {
            activeCompositionPrecedingContext = Self.normalizeContextWindow(rollingBuffer)
        } else {
            activeCompositionPrecedingContext = nil
        }
    }

    mutating func recordIdlePassthrough(
        _ text: String,
        client: InputControllerClient?
    ) {
        recordCommittedText(text, client: client, updatesActiveComposition: false)
    }

    mutating func recordIdleDeleteBackward(client: InputControllerClient?) {
        let clientID = client?.feedbackTrackingID
        if let observedClientID, observedClientID != clientID {
            reset()
            return
        }
        observedClientID = clientID
        if !rollingBuffer.isEmpty {
            rollingBuffer.removeLast()
        }
        activeCompositionPrecedingContext = nil
    }

    mutating func endCompositionWithoutCommit() {
        activeCompositionPrecedingContext = nil
    }

    mutating func reset() {
        observedClientID = nil
        rollingBuffer = ""
        activeCompositionPrecedingContext = nil
        clientVerifiedNonEmptyHostRead = false
    }

    private mutating func syncClientIdentity(_ client: InputControllerClient?) {
        let clientID = client?.feedbackTrackingID
        if let observedClientID, observedClientID != clientID {
            rollingBuffer = ""
            clientVerifiedNonEmptyHostRead = false
        }
        observedClientID = clientID
    }

    private mutating func appendToRollingBuffer(_ text: String) {
        if let lastLineBreak = text.lastIndex(where: Self.isParagraphBreak) {
            let afterBreak = String(text[text.index(after: lastLineBreak)...])
            rollingBuffer = Self.trimRollingSuffix(afterBreak)
        } else {
            rollingBuffer = Self.trimRollingSuffix(rollingBuffer + text)
        }
    }

    static func normalizeContextWindow(_ raw: String) -> String? {
        guard !raw.isEmpty else {
            return nil
        }
        let paragraphTail: Substring
        if let lastBreak = raw.lastIndex(where: isParagraphBreak) {
            paragraphTail = raw[raw.index(after: lastBreak)...]
        } else {
            paragraphTail = raw[...]
        }
        let withoutLeadingWhitespace = paragraphTail.drop { character in
            character.isWhitespace || character.isNewline
        }
        guard !withoutLeadingWhitespace.isEmpty else {
            return nil
        }
        let trailingSpace = withoutLeadingWhitespace.last.map { $0.isWhitespace && !$0.isNewline } ?? false
        let core = String(withoutLeadingWhitespace).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !core.isEmpty else {
            return nil
        }
        let candidate = trailingSpace ? core + " " : core
        let bounded = trimRollingSuffix(candidate)
        return bounded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : bounded
    }

    private static func trimRollingSuffix(_ text: String) -> String {
        let paragraphTail: String
        if let lastBreak = text.lastIndex(where: isParagraphBreak) {
            paragraphTail = String(text[text.index(after: lastBreak)...])
        } else {
            paragraphTail = text
        }
        guard paragraphTail.count > maxCharacters || paragraphTail.utf8.count > maxUTF8Bytes else {
            return paragraphTail
        }
        var kept: [Character] = []
        kept.reserveCapacity(min(paragraphTail.count, maxCharacters))
        var usedBytes = 0
        for character in paragraphTail.reversed() {
            let charBytes = character.utf8.count
            guard kept.count < maxCharacters, usedBytes + charBytes <= maxUTF8Bytes else {
                break
            }
            kept.append(character)
            usedBytes += charBytes
        }
        return String(kept.reversed())
    }

    private static func isParagraphBreak(_ character: Character) -> Bool {
        character.isNewline
            || character == "\u{2028}"
            || character == "\u{2029}"
            || character == "\u{0085}"
    }
}
