import Foundation

public enum PrefixContinuationEngine {
    public static func sanitizeContinuation(_ text: String, lockedPrefix: String) -> String? {
        sanitizeContinuationDetailed(text, lockedPrefix: lockedPrefix).text
    }

    public static func sanitizeContinuationDetailed(
        _ text: String,
        lockedPrefix: String
    ) -> ContinuationSanitizationResult {
        let trimmedText = trimLeadingBlankLinesAndTrailingWhitespace(text)
        var candidate = trimmedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = lockedPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let lockedPrefixEndsWithWhitespace = lockedPrefix.last?.isWhitespace ?? false
        var shouldPreserveLeadingSpace = !lockedPrefixEndsWithWhitespace
            && (trimmedText.first.map { $0.isWhitespace && !$0.isNewline } ?? false)

        guard !candidate.isEmpty else {
            return ContinuationSanitizationResult(text: nil, reason: .empty)
        }
        guard !prefix.isEmpty else {
            return ContinuationSanitizationResult(text: candidate, reason: .accepted)
        }
        if candidate == prefix {
            return ContinuationSanitizationResult(text: nil, reason: .sameAsPrefix)
        }

        var repaired = false
        if candidate.hasPrefix(prefix) {
            let afterPrefix = String(candidate.dropFirst(prefix.count))
            candidate = trimLeadingProtocolJoiners(afterPrefix)
            let beforeDuplicatePunctuation = candidate
            candidate = removingDuplicateBoundaryPunctuation(candidate, lockedPrefix: prefix)
            let removedDuplicatePunctuation = candidate != beforeDuplicatePunctuation
            let beforeProtocolStrip = candidate
            candidate = stripLeadingProtocolSeparatorIfPresent(candidate)
            let strippedProtocolAfterDuplicate = candidate != beforeProtocolStrip

            if removedDuplicatePunctuation {
                shouldPreserveLeadingSpace = !strippedProtocolAfterDuplicate
                    && !lockedPrefixEndsWithWhitespace
                    && (candidate.first.map { $0.isWhitespace && !$0.isNewline } ?? false)
            } else {
                let firstNonWhitespaceAfterPrefix = afterPrefix.drop { character in
                    character.isWhitespace || character.isNewline
                }.first
                let startsWithProtocolSeparator = firstNonWhitespaceAfterPrefix.map {
                    protocolSeparatorCharacters.contains($0)
                } ?? false
                shouldPreserveLeadingSpace = !startsWithProtocolSeparator
                    && !lockedPrefixEndsWithWhitespace
                    && (afterPrefix.first.map { $0.isWhitespace && !$0.isNewline } ?? false)
            }
            repaired = true
        }

        if candidate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return ContinuationSanitizationResult(text: nil, reason: .noUsableSuffix)
        }

        let beforeLeadingProtocolStrip = candidate
        candidate = stripLeadingProtocolSeparatorIfPresent(candidate)
        if candidate != beforeLeadingProtocolStrip {
            shouldPreserveLeadingSpace = false
        }

        let normalizedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedCandidate.isEmpty else {
            return ContinuationSanitizationResult(text: nil, reason: .noUsableSuffix)
        }

        let allowsShortReduplication = repaired && prefix.count <= 2
        if normalizedCandidate == prefix, !allowsShortReduplication {
            return ContinuationSanitizationResult(text: nil, reason: .sameAsPrefix)
        }

        if (!allowsShortReduplication && normalizedCandidate.hasPrefix(prefix))
            || repeatsLockedPrefixAfterBoundary(normalizedCandidate, lockedPrefix: prefix) {
            return ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        }

        let finalText = shouldPreserveLeadingSpace ? " " + normalizedCandidate : normalizedCandidate
        return ContinuationSanitizationResult(
            text: finalText,
            reason: repaired ? .repeatedPrefixRepaired : .accepted
        )
    }
}

public enum ContinuationSanitizationReason: String, Codable, Sendable, Equatable {
    case accepted
    case empty
    case sameAsPrefix = "same_as_prefix"
    case repeatedPrefixRepaired = "repeated_prefix_repaired"
    case stillRepeatsPrefix = "still_repeats_prefix"
    case noUsableSuffix = "no_usable_suffix"
}

public struct ContinuationSanitizationResult: Codable, Sendable, Equatable {
    public var text: String?
    public var reason: ContinuationSanitizationReason

    public init(text: String?, reason: ContinuationSanitizationReason) {
        self.text = text
        self.reason = reason
    }
}

private let protocolSeparatorCharacters: Set<Character> = ["|", "｜"]
private let suffixBoundaryPunctuation: Set<Character> = [
    "，", ",", "。", ".", "；", ";", "：", ":", "！", "!", "？", "?", "、"
]
private let continuationHanRegex = try! NSRegularExpression(pattern: #"\p{Han}"#, options: [])

private func containsHanCharacters(_ value: String) -> Bool {
    let range = NSRange(value.startIndex..<value.endIndex, in: value)
    return continuationHanRegex.firstMatch(in: value, options: [], range: range) != nil
}

private func meetsRepeatedPrefixEchoThreshold(_ lockedPrefix: String) -> Bool {
    if containsHanCharacters(lockedPrefix) {
        let visibleCount = lockedPrefix.reduce(into: 0) { count, character in
            if !character.isWhitespace && !character.isNewline {
                count += 1
            }
        }
        return visibleCount >= 4
    }
    return lockedPrefix.count >= 8
}

private func trimLeadingBlankLinesAndTrailingWhitespace(_ value: String) -> String {
    let withoutTrailing = trimTrailingWhitespaceAndNewlines(value)
    var index = withoutTrailing.startIndex
    while index < withoutTrailing.endIndex {
        var scan = index
        while scan < withoutTrailing.endIndex {
            let character = withoutTrailing[scan]
            if character.isNewline {
                index = withoutTrailing.index(after: scan)
                break
            }
            if character.isWhitespace {
                scan = withoutTrailing.index(after: scan)
                continue
            }
            return String(withoutTrailing[index...])
        }
        if scan == withoutTrailing.endIndex {
            return ""
        }
    }
    return String(withoutTrailing[index...])
}

private func trimTrailingWhitespaceAndNewlines(_ value: String) -> String {
    var end = value.endIndex
    while end > value.startIndex {
        let previous = value.index(before: end)
        let character = value[previous]
        guard character.isWhitespace || character.isNewline else {
            break
        }
        end = previous
    }
    return String(value[..<end])
}

private func trimLeadingProtocolJoiners(_ value: String) -> String {
    let withoutLeading = value.drop { character in
        character.isWhitespace
            || character.isNewline
            || protocolSeparatorCharacters.contains(character)
    }
    return trimTrailingWhitespaceAndNewlines(String(withoutLeading))
}

private func stripLeadingProtocolSeparatorIfPresent(_ value: String) -> String {
    let afterWhitespace = value.drop { character in
        character.isWhitespace || character.isNewline
    }
    guard let firstNonWhitespace = afterWhitespace.first,
          protocolSeparatorCharacters.contains(firstNonWhitespace) else {
        return value
    }
    return trimLeadingProtocolJoiners(String(afterWhitespace))
}

private func removingDuplicateBoundaryPunctuation(_ value: String, lockedPrefix: String) -> String {
    guard let prefixLast = lockedPrefix.last,
          let suffixFirst = value.first,
          prefixLast == suffixFirst,
          suffixBoundaryPunctuation.contains(suffixFirst) else {
        return value
    }
    return String(value.dropFirst())
}

private func repeatsLockedPrefixAfterBoundary(_ value: String, lockedPrefix: String) -> Bool {
    guard meetsRepeatedPrefixEchoThreshold(lockedPrefix) else {
        return false
    }
    let suffixWithoutBoundary = value.drop(while: { character in
        character.isWhitespace
            || protocolSeparatorCharacters.contains(character)
            || suffixBoundaryPunctuation.contains(character)
    })
    return suffixWithoutBoundary.hasPrefix(lockedPrefix)
}
