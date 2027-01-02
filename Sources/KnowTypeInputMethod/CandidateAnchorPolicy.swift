import Foundation

public struct CandidateAnchorGeometryProbeBudget: Sendable, Equatable {
    public var maxFirstRectProbes: Int
    public var maxLineHeightProbes: Int

    public init(maxFirstRectProbes: Int, maxLineHeightProbes: Int) {
        self.maxFirstRectProbes = max(0, maxFirstRectProbes)
        self.maxLineHeightProbes = max(0, maxLineHeightProbes)
    }

    public static let standard = CandidateAnchorGeometryProbeBudget(
        maxFirstRectProbes: CandidateAnchorPolicy.maximumFirstRectProbes,
        maxLineHeightProbes: CandidateAnchorPolicy.maximumLineHeightProbes
    )
    public static let reduced = CandidateAnchorGeometryProbeBudget(
        maxFirstRectProbes: 1,
        maxLineHeightProbes: 0
    )
    public static let exhausted = CandidateAnchorGeometryProbeBudget(
        maxFirstRectProbes: 0,
        maxLineHeightProbes: 0
    )
}

public enum CandidateAnchorPolicy {
    public static let maximumFirstRectProbes = 4
    public static let maximumLineHeightProbes = 4

    public static func geometryProbeBudget(
        bundleIdentifier: String?,
        consecutiveIMKFailures: Int
    ) -> CandidateAnchorGeometryProbeBudget {
        if consecutiveIMKFailures >= 2 {
            return .exhausted
        }
        if consecutiveIMKFailures == 1
            || HostCompatibilityProfile.usesReducedGeometryProbes(bundleIdentifier: bundleIdentifier) {
            return .reduced
        }
        return .standard
    }

    public static func characterRange(for selectedRange: NSRange) -> NSRange? {
        guard let endLocation = selectedRange.safeEndLocation else {
            return nil
        }
        return NSRange(location: endLocation, length: 0)
    }

    public static func characterRange(selectedRange: NSRange, markedRange: NSRange?) -> NSRange {
        characterRanges(selectedRange: selectedRange, markedRange: markedRange).first
            ?? NSRange(location: 0, length: 0)
    }

    public static func characterRanges(selectedRange: NSRange, markedRange: NSRange?) -> [NSRange] {
        characterRangeRequests(selectedRange: selectedRange, markedRange: markedRange).map(\.range)
    }

    public static func characterRangeRequests(
        selectedRange: NSRange,
        markedRange: NSRange?
    ) -> [CandidateAnchorCharacterRange] {
        var ranges: [NSRange] = []
        if let selectedEnd = selectedRange.safeEndLocation {
            appendUnique(
                NSRange(location: selectedEnd, length: 0),
                to: &ranges
            )
        }
        if let markedRange, let markedEnd = markedRange.safeEndLocation {
            let markedEndRange = NSRange(location: markedEnd, length: 0)
            insertUnique(markedEndRange, at: 0, in: &ranges)
            appendUnique(NSRange(location: markedRange.location, length: 0), to: &ranges)
        }
        if selectedRange.safeEndLocation != nil {
            appendUnique(NSRange(location: selectedRange.location, length: 0), to: &ranges)
        }
        if ranges.isEmpty {
            ranges.append(NSRange(location: 0, length: 0))
        }
        return ranges.prefix(maximumFirstRectProbes).map { range in
            CandidateAnchorCharacterRange(
                range: range,
                source: source(for: range, selectedRange: selectedRange, markedRange: markedRange)
            )
        }
    }

    public static func lineHeightCharacterIndexes(
        selectedRange: NSRange,
        markedRange: NSRange?
    ) -> [Int] {
        var indexes: [Int] = []
        guard let markedRange, markedRange.safeEndLocation != nil else {
            return [0]
        }

        appendUnique(lastInlineCharacterIndex(for: markedRange), to: &indexes)
        if let selectedEnd = selectedRange.safeEndLocation {
            appendInlineIndex(
                selectedEnd,
                markedRange: markedRange,
                to: &indexes
            )
        }
        // Marked-start and document-start both map to inline index zero.
        appendUnique(0, to: &indexes)
        return Array(indexes.prefix(maximumLineHeightProbes))
    }

    private static func source(
        for range: NSRange,
        selectedRange: NSRange,
        markedRange: NSRange?
    ) -> CandidateAnchorSource {
        if let markedRange,
           let markedEnd = markedRange.safeEndLocation,
           range.location == markedEnd {
            return .firstRectMarkedEnd
        }
        if let selectedEnd = selectedRange.safeEndLocation,
           range.location == selectedEnd {
            return .firstRectSelectedEnd
        }
        if let markedRange,
           markedRange.safeEndLocation != nil,
           range.location == markedRange.location {
            return .firstRectMarkedStart
        }
        return .firstRectSelectedStart
    }

    private static func appendUnique(_ range: NSRange, to ranges: inout [NSRange]) {
        if !ranges.contains(range) {
            ranges.append(range)
        }
    }

    private static func insertUnique(_ range: NSRange, at index: Int, in ranges: inout [NSRange]) {
        if !ranges.contains(range) {
            ranges.insert(range, at: index)
        }
    }

    private static func appendUnique(_ index: Int, to indexes: inout [Int]) {
        if !indexes.contains(index) {
            indexes.append(index)
        }
    }

    private static func appendInlineIndex(
        _ documentIndex: Int,
        markedRange: NSRange,
        to indexes: inout [Int]
    ) {
        guard let markedEnd = markedRange.safeEndLocation,
              documentIndex >= markedRange.location,
              documentIndex <= markedEnd else {
            return
        }
        let inlineIndex = min(
            documentIndex - markedRange.location,
            lastInlineCharacterIndex(for: markedRange)
        )
        appendUnique(inlineIndex, to: &indexes)
    }

    private static func lastInlineCharacterIndex(for markedRange: NSRange) -> Int {
        max(0, markedRange.length - 1)
    }
}
