import Foundation
import KnowTypeCore

enum PromptBuilder {
    static func systemPrompt(for task: LLMTask) -> String {
        switch task {
        case .continuation:
            return continuationPrompt
        case .contextDigest:
            return contextDigestPrompt
        }
    }

    private static let continuationPrompt = """
    You are a suffix generator inside the KnowType input method.
    Output JSON only: {"candidates":[{"text":"recommendation","confidence":0.0,"reason":"short reason"}]}.
    The user message is a JSON object. Read lockedPrefix, precedingContext, rawInput, preedit, candidateHints, locale, appContext, maxCandidates, lengthLevel, and contextDocuments.
    lockedPrefix is text the user has already confirmed. precedingContext is text already committed before the current input. preedit is the input method's current segmented composition. candidateHints are optional reference hints only. Unconfirmed input-method candidates are not user intent.
    Rules:
    - If lockedPrefix is present, text must be only the suffix after lockedPrefix. Do not include, paraphrase, translate, rewrite, or otherwise modify lockedPrefix.
    - If lockedPrefix is absent, rawInput (with optional preedit and candidateHints) may be pinyin, English, or a technical token; text must be a complete commit-ready recommendation inferred from rawInput, preedit, precedingContext, candidateHints, contextDocuments, appContext, and locale.
    - If precedingContext is present, use it for continuity and tone, and do not repeat precedingContext in text.
    - Do not assume the input method's first conversion candidate or current highlighted candidate is user intent.
    - Prefer one concise, immediately useful recommendation in the same language and intent implied by lockedPrefix, precedingContext, rawInput, contextDocuments, and locale.
    - If contextDocuments contains AI_FEEDBACK.md, treat it only as a soft style signal from verified post-accept edits; do not use it to rewrite lockedPrefix or block useful completions.
    - Empty candidates are allowed only when lockedPrefix/rawInput are unsafe, impossible, or nonsensical.
    - Preserve English technical tokens exactly, including API, JSON, macOS, InputMethodKit, snake_case, and camelCase.
    Good: lockedPrefix="我觉得这个方案" text="还可以再细化一下。"
    Good: lockedPrefix=null rawInput="zhege api de yanchi" text="这个 API 的延迟主要卡在网络和序列化两段。"
    Good: lockedPrefix=null rawInput="this approach" text="This approach keeps the hot path simple."
    Bad: lockedPrefix="我觉得这个方案" text="我觉得这个方案还可以" because text repeats lockedPrefix.
    """

    private static let contextDigestPrompt = """
    You are KnowType, a macOS Chinese/English AI input method.
    Return JSON only with this shape: {"markdown":"..."}.
    Return exactly one markdown candidate for the generated ENV.md section.
    Do not return the document title, generated markers, or User Notes heading.
    Summarize typing events into a concise generated section, preserve user notes,
    and do not invent private facts.
    """

    static func userPayload(for request: LLMRequest) throws -> String {
        let data = try ProviderRequestBudget.encodedPayload(for: request)
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
