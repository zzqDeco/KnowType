import Foundation

public final class PrefixContinuationEngine: Sendable {
    private let provider: (any LLMProvider)?

    public init(provider: (any LLMProvider)? = nil) {
        self.provider = provider
    }

    public func continuations(
        for lockedPrefix: LockedPrefix,
        context: InputContext? = nil,
        lengthLevel: ContinuationLengthLevel = .medium,
        maxCandidates: Int = 3
    ) async -> [ContinuationCandidate] {
        guard maxCandidates > 0 else {
            return []
        }
        if let provider {
            if TextProtection.containsSecretLikeContent(lockedPrefix.text) {
                return []
            }
            if let context,
               TextProtection.containsSecretLikeContent(context.rawInput) {
                return []
            }
            let request = LLMRequest(
                task: .continuation,
                lockedPrefix: lockedPrefix.text,
                rawInput: context?.rawInput,
                locale: context?.locale ?? .mixed,
                appContext: context?.appBundleID,
                maxCandidates: maxCandidates,
                lengthLevel: lengthLevel
            )
            do {
                let response = try await provider.complete(request)
                let sanitized = response.candidates.compactMap { candidate in
                    PrefixContinuationEngine.sanitizeContinuation(candidate.text, lockedPrefix: lockedPrefix.text).map { text in
                        ContinuationCandidate(
                            text: text,
                            lengthLevel: lengthLevel,
                            confidence: candidate.confidence ?? 0.7,
                            provider: provider.providerName,
                            reason: candidate.reason
                        )
                    }
                }
                if !sanitized.isEmpty {
                    return Array(unique(sanitized).prefix(maxCandidates))
                }
                return []
            } catch {
                return []
            }
        }

        if TextProtection.requiresNoCorrection(lockedPrefix.text, appBundleID: context?.appBundleID) {
            return []
        }

        if let context,
           TextProtection.requiresNoCorrection(context.rawInput, appBundleID: context.appBundleID) {
            return []
        }

        return fallbackContinuations(for: lockedPrefix.text, lengthLevel: lengthLevel, maxCandidates: maxCandidates)
    }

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

    public static func hasTechnicalLatencySignal(_ text: String) -> Bool {
        if text.contains("延迟") {
            return true
        }

        let patterns = [
            #"(?i)(^|[^A-Za-z0-9_])API([^A-Za-z0-9_]|$)"#,
            #"(?i)(^|[^A-Za-z0-9_])latency([^A-Za-z0-9_]|$)"#
        ]
        return patterns.contains { pattern in
            text.range(of: pattern, options: .regularExpression) != nil
        }
    }

    public func fallbackContinuations(
        for prefix: String,
        lengthLevel: ContinuationLengthLevel,
        maxCandidates: Int
    ) -> [ContinuationCandidate] {
        guard maxCandidates > 0 else {
            return []
        }
        let zh = prefix.range(of: #"\p{Han}"#, options: .regularExpression) != nil
        let texts: [String]

        if zh {
            if Self.hasTechnicalLatencySignal(prefix) {
                let technicalTexts: [String]
                switch lengthLevel {
                case .short:
                    technicalTexts = ["需要排查", "可能偏慢", "先看链路", "看 P95", "查缓存", "查数据库"]
                case .medium:
                    technicalTexts = [
                        "需要进一步排查接口链路耗时",
                        "可能和数据库查询耗时有关",
                        "建议先看一下 P95 和 P99 延迟",
                        "可以先确认缓存命中率是否异常",
                        "需要把网关和服务端耗时拆开看",
                        "可能还要检查下游服务的响应时间"
                    ]
                case .long:
                    technicalTexts = [
                        "需要进一步排查接口链路耗时，并结合 P95 和 P99 延迟确认瓶颈。",
                        "可以先把网关、服务端和数据库耗时拆开，再判断主要瓶颈在哪里。",
                        "建议先确认缓存命中率和慢查询，再看是否存在下游服务阻塞。"
                    ]
                }
                return technicalTexts.prefix(maxCandidates).map {
                    ContinuationCandidate(
                        text: $0,
                        lengthLevel: lengthLevel,
                        confidence: 0.5,
                        provider: "local-fallback"
                    )
                }
            }
            switch lengthLevel {
            case .short:
                texts = ["可行", "需要优化", "还有问题", "可以推进", "需要评估", "先验证"]
            case .medium:
                texts = [
                    "还有进一步优化空间",
                    "在落地成本上可能偏高",
                    "需要先验证核心假设",
                    "可以先做一个小范围验证",
                    "需要进一步明确边界条件",
                    "整体方向可以继续推进"
                ]
            case .long:
                texts = [
                    "整体方向是可行的，但需要进一步明确具体的落地路径。",
                    "可以先做一个小范围验证，再根据反馈决定是否继续投入。",
                    "当前判断还需要更多数据支撑，否则后续实现风险会偏高。"
                ]
            }
        } else {
            switch lengthLevel {
            case .short:
                texts = ["works", "is feasible", "needs review", "looks reasonable", "needs cleanup", "can ship"]
            case .medium:
                texts = [
                    "still needs more validation",
                    "could be simplified further",
                    "may introduce extra complexity",
                    "needs a clearer rollout plan",
                    "should be tested against edge cases",
                    "looks reasonable for the MVP"
                ]
            case .long:
                texts = [
                    "is feasible, but we should validate the edge cases before moving forward.",
                    "could work for the MVP, but we should keep the rollout path narrow.",
                    "needs a bit more validation before we treat it as the default approach."
                ]
            }
        }

        return texts.prefix(maxCandidates).map {
            ContinuationCandidate(
                text: $0,
                lengthLevel: lengthLevel,
                confidence: 0.45,
                provider: "local-fallback"
            )
        }
    }

    private func unique(_ candidates: [ContinuationCandidate]) -> [ContinuationCandidate] {
        var seen = Set<String>()
        return candidates.filter {
            if seen.contains($0.text) {
                return false
            }
            seen.insert($0.text)
            return true
        }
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
