import Foundation
import KnowTypeCore

enum StructuredResponseNormalizer {
    static func normalizeText(
        _ text: String,
        task: LLMTask,
        diagnostics: [String] = []
    ) throws -> LLMResponse {
        let unwrapped = unwrapMarkdownCodeFence(text)
        guard !unwrapped.isEmpty else {
            throw structuredDecodeError("empty text content")
        }
        guard let data = unwrapped.data(using: .utf8) else {
            throw structuredDecodeError("text content is not UTF-8")
        }
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw structuredDecodeError("invalid JSON object")
        }
        return try normalizeValue(raw, task: task, diagnostics: diagnostics)
    }

    static func unwrapMarkdownCodeFence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```"), trimmed.count >= 6, trimmed.hasSuffix("```") else {
            return trimmed
        }
        let afterOpening = trimmed.index(trimmed.startIndex, offsetBy: 3)
        let beforeClosing = trimmed.index(trimmed.endIndex, offsetBy: -3)
        guard afterOpening < beforeClosing else {
            return ""
        }
        let inner = trimmed[afterOpening..<beforeClosing]
        if let newlineIndex = inner.firstIndex(where: { $0 == "\n" || $0 == "\r" }) {
            let infoString = inner[..<newlineIndex].trimmingCharacters(in: .whitespaces)
            if isFenceInfoString(infoString) {
                let afterNewline = inner.index(after: newlineIndex)
                return String(inner[afterNewline...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        let innerTrimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        if innerTrimmed.hasPrefix("{") || innerTrimmed.hasPrefix("[") {
            return innerTrimmed
        }
        if let whitespaceIndex = innerTrimmed.firstIndex(where: \.isWhitespace) {
            let infoString = innerTrimmed[..<whitespaceIndex]
            if isFenceInfoString(infoString) {
                let rest = innerTrimmed[whitespaceIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
                if rest.hasPrefix("{") || rest.hasPrefix("[") {
                    return rest
                }
            }
        }
        return trimmed
    }

    private static func isFenceInfoString<S: StringProtocol>(_ value: S) -> Bool {
        value.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || character == "-" || character == "_")
        }
    }

    static func normalizeValue(
        _ raw: Any,
        task: LLMTask,
        diagnostics: [String] = [],
        allowCandidateArrayRoot: Bool = false
    ) throws -> LLMResponse {
        if allowCandidateArrayRoot,
           task != .contextDigest,
           let rawCandidates = raw as? [Any] {
            let candidates = try rawCandidates.map(candidate(from:))
            return LLMResponse(candidates: candidates, diagnostics: diagnostics)
        }
        guard let object = raw as? [String: Any] else {
            throw structuredDecodeError("top-level value is not an object")
        }

        switch task {
        case .contextDigest:
            guard let markdown = object["markdown"] as? String else {
                throw structuredDecodeError("missing markdown")
            }
            return LLMResponse(
                candidates: [LLMCandidate(text: markdown)],
                diagnostics: diagnostics
            )
        case .correction, .continuation:
            guard let rawCandidates = object["candidates"] as? [Any] else {
                throw structuredDecodeError("missing candidates")
            }
            let candidates = try rawCandidates.map(candidate(from:))
            return LLMResponse(candidates: candidates, diagnostics: diagnostics)
        }
    }

    private static func candidate(from raw: Any) throws -> LLMCandidate {
        guard let object = raw as? [String: Any] else {
            throw structuredDecodeError("candidate is not an object")
        }
        guard let text = object["text"] as? String else {
            throw structuredDecodeError("candidate text is missing or not a string")
        }

        let confidence: Double?
        if let rawConfidence = object["confidence"], !(rawConfidence is NSNull) {
            guard let numericConfidence = JSONValueTyping.finiteDouble(rawConfidence) else {
                throw structuredDecodeError("candidate confidence is not a number")
            }
            confidence = numericConfidence
        } else {
            confidence = nil
        }

        let reason: String?
        if let rawReason = object["reason"], !(rawReason is NSNull) {
            guard let stringReason = rawReason as? String else {
                throw structuredDecodeError("candidate reason is not a string")
            }
            reason = stringReason
        } else {
            reason = nil
        }

        return LLMCandidate(text: text, confidence: confidence, reason: reason)
    }

    private static func structuredDecodeError(_ message: String) -> ProviderError {
        ProviderError.invalidResponse("structured_decode_error: \(message)")
    }
}
