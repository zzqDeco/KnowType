import Foundation
import KnowTypeCore
import KnowTypeInputMethod

struct DemoOptions {
    var rawInput: String = ""
    var locale: KnowTypeLocale = .mixed
    var action: InputAction = .tab
}

@main
struct KnowTypeDemo {
    static func main() async {
        do {
            let options = try parseOptions(CommandLine.arguments.dropFirst())
            guard !options.rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                fputs("knowtype-demo: input must not be empty\n", stderr)
                printUsage(to: stderr)
                Foundation.exit(2)
            }

            let startedAt = ContinuousClock.now
            let isLevelZeroProtected = TextProtection.requiresNoCorrection(options.rawInput)
            let (prefixCandidates, conversionMode) = buildPrefixCandidates(
                rawInput: options.rawInput,
                locale: options.locale,
                isLevelZeroProtected: isLevelZeroProtected
            )

            let lockedPrefixText = prefixCandidates.first?.text ?? options.rawInput
            let continuationCandidates: [ContinuationCandidate]
            if isLevelZeroProtected {
                continuationCandidates = []
            } else {
                let lockedPrefix = LockedPrefix(
                    text: lockedPrefixText,
                    rawInput: options.rawInput,
                    candidateID: prefixCandidates.first?.source ?? "demo"
                )
                continuationCandidates = await PrefixContinuationEngine().continuations(
                    for: lockedPrefix,
                    context: InputContext(rawInput: options.rawInput, locale: options.locale),
                    lengthLevel: .medium,
                    maxCandidates: 3
                )
            }

            let elapsed = startedAt.duration(to: .now)
            let latencyMs = Int(
                Double(elapsed.components.seconds) * 1_000
                    + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
            )
            let panel = CandidatePanelViewModel(
                rawInput: options.rawInput,
                prefixCandidates: prefixCandidates,
                continuationCandidates: continuationCandidates
            )
            let rendered = CandidatePanelRenderer(locale: options.locale).render(panel)
            let commit = InputCompositionController().handle(
                action: options.action,
                prefixCandidates: prefixCandidates,
                continuationCandidates: continuationCandidates,
                originalText: options.rawInput
            )

            print("KnowType Demo")
            print("Input: \(options.rawInput)")
            print("Engine: \(conversionMode)")
            if isLevelZeroProtected {
                print("Protection: Level 0 (local passthrough)")
            }
            print("Latency: \(latencyMs)ms")
            print("")
            printRows(rendered.rows)
            print("")
            print("Action: \(describe(options.action))")
            print("Result: \(describe(commit))")
        } catch {
            fputs("knowtype-demo: \(error)\n", stderr)
            printUsage(to: stderr)
            Foundation.exit(2)
        }
    }

    private static func buildPrefixCandidates(
        rawInput: String,
        locale: KnowTypeLocale,
        isLevelZeroProtected: Bool
    ) -> ([CorrectionCandidate], String) {
        if isLevelZeroProtected {
            let protectedRanges = TextProtection.detectProtectedRanges(in: rawInput)
            return (
                [
                    CorrectionCandidate(
                        text: rawInput,
                        source: "local-protection",
                        confidence: 1.0,
                        correctionLevel: .none,
                        protectedRanges: protectedRanges,
                        rawRange: TextRange(start: 0, length: rawInput.count)
                    )
                ],
                "level-0-protection"
            )
        }

        if locale == .enUS {
            return (
                [
                    CorrectionCandidate(
                        text: rawInput,
                        source: "local-passthrough",
                        confidence: 1.0,
                        correctionLevel: .none,
                        rawRange: TextRange(start: 0, length: rawInput.count)
                    )
                ],
                "local-passthrough"
            )
        }

        let environment = ProcessInfo.processInfo.environment
        if var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) {
            let needsUserSandbox = (environment["KNOWTYPE_RIME_USER_DATA_DIR"] ?? "").isEmpty
            let needsLogSandbox = (environment["KNOWTYPE_RIME_LOG_DIR"] ?? "").isEmpty
            var sandboxURL: URL?
            if needsUserSandbox || needsLogSandbox {
                let sandbox = FileManager.default.temporaryDirectory
                    .appendingPathComponent("knowtype-demo-rime-\(UUID().uuidString)", isDirectory: true)
                if needsUserSandbox {
                    configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
                }
                if needsLogSandbox {
                    configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)
                }
                sandboxURL = sandbox
            }
            defer {
                if let sandboxURL {
                    try? FileManager.default.removeItem(at: sandboxURL)
                }
            }

            var rimeResult: ([CorrectionCandidate], String)?
            do {
                var rime = RimeConversionEngine(configuration: configuration)
                var committedPrefix = ""
                var usedNative = false

                func flushActiveComposition() {
                    guard rime.snapshot.hasComposition else {
                        return
                    }
                    let flushed = rime.process(.commitComposition)
                    if let flushedCommit = flushed.commitText, !flushedCommit.isEmpty {
                        committedPrefix += flushedCommit
                    } else {
                        let remainder = !rime.snapshot.preedit.isEmpty
                            ? rime.snapshot.preedit
                            : rime.snapshot.rawInput
                        committedPrefix += remainder
                        rime.reset()
                    }
                }

                for character in rawInput {
                    let text = String(character)
                    if !character.isASCII {
                        if rime.isNativeActive {
                            usedNative = true
                            flushActiveComposition()
                        }
                        committedPrefix += text
                        continue
                    }
                    let key: ConversionEngineKey = (character == " " && rime.snapshot.hasComposition)
                        ? .space
                        : .text(text)
                    let result = rime.process(key)
                    if rime.isNativeActive {
                        usedNative = true
                    }
                    if let commitText = result.commitText, !commitText.isEmpty {
                        committedPrefix += commitText
                    }
                    if rime.isNativeActive, !result.handled {
                        flushActiveComposition()
                        committedPrefix += text
                    }
                }
                if rime.isNativeActive || usedNative {
                    let candidates = rime.snapshot.candidates.map { candidate in
                        CorrectionCandidate(
                            text: committedPrefix + candidate.text,
                            source: candidate.source,
                            confidence: candidate.confidence,
                            correctionLevel: .contextual,
                            rawRange: TextRange(start: 0, length: rawInput.count)
                        )
                    }
                    if !candidates.isEmpty {
                        rimeResult = (candidates, "rime")
                    } else {
                        let trailingComposition = !rime.snapshot.preedit.isEmpty
                            ? rime.snapshot.preedit
                            : rime.snapshot.rawInput
                        let combined = committedPrefix + trailingComposition
                        if !combined.isEmpty {
                            rimeResult = (
                                [
                                    CorrectionCandidate(
                                        text: combined,
                                        source: rime.snapshot.engineName,
                                        confidence: 1.0,
                                        correctionLevel: .contextual,
                                        rawRange: TextRange(start: 0, length: rawInput.count)
                                    )
                                ],
                                "rime"
                            )
                        }
                    }
                }
            }
            if let rimeResult {
                return rimeResult
            }
        }

        return (
            [
                CorrectionCandidate(
                    text: rawInput,
                    source: "local-passthrough",
                    confidence: 1.0,
                    correctionLevel: .none,
                    rawRange: TextRange(start: 0, length: rawInput.count)
                )
            ],
            "local-passthrough"
        )
    }

    private static func parseOptions(_ arguments: ArraySlice<String>) throws -> DemoOptions {
        var options = DemoOptions()
        var iterator = arguments.makeIterator()
        var rawParts: [String] = []
        var stopFlagParsing = false

        while let argument = iterator.next() {
            if stopFlagParsing {
                rawParts.append(argument)
                continue
            }
            switch argument {
            case "--":
                stopFlagParsing = true
            case "--locale":
                guard let value = iterator.next(), let locale = KnowTypeLocale(rawValue: value) else {
                    throw DemoError.invalidArgument("--locale expects zh-CN, en-US, or mixed")
                }
                options.locale = locale
            case "--action":
                guard let value = iterator.next(), let action = parseAction(value) else {
                    throw DemoError.invalidArgument("--action expects space, tab, or optionN")
                }
                options.action = action
            case "--help", "-h":
                printUsage()
                Foundation.exit(0)
            default:
                if argument.hasPrefix("-") && argument.count > 1 {
                    throw DemoError.invalidArgument("unknown option: \(argument)")
                }
                rawParts.append(argument)
            }
        }

        options.rawInput = rawParts.joined(separator: " ")
        return options
    }

    private static func parseAction(_ value: String) -> InputAction? {
        switch value.lowercased() {
        case "space":
            return .space
        case "tab":
            return .tab
        default:
            if value.lowercased().hasPrefix("option"),
               let number = Int(value.dropFirst("option".count)),
               number > 0 {
                return .optionNumber(number)
            }
            return nil
        }
    }

    private static func printRows(_ rows: [CandidatePanelRenderRow]) {
        for row in rows {
            let shortcut = row.shortcutLabel.map { "\($0) " } ?? ""
            print("  \(shortcut)\(row.text)")
        }
    }

    private static func describe(_ action: InputAction) -> String {
        switch action {
        case .space:
            return "Space"
        case .tab:
            return "Tab"
        case .optionNumber(let number):
            return "Option+\(number)"
        case .toggleSymbolMode:
            return "Option+."
        case .toggleTextMode:
            return "Option+/"
        case .toggleSymbolWidth:
            return "Shift+Space"
        case .commitRaw:
            return "Return"
        }
    }

    private static func describe(_ result: InputCommitResult) -> String {
        switch result {
        case .commit(let text):
            return "commit \"\(text)\""
        case .noAction:
            return "no action"
        }
    }

    private static func printUsage(to stream: UnsafeMutablePointer<FILE> = stdout) {
        fputs(
            """
            Usage:
              knowtype-demo [--locale zh-CN|en-US|mixed] [--action space|tab|optionN] [--] <raw input>

            Examples:
              swift run knowtype-demo --locale zh-CN --action tab woxiangceshi
              swift run knowtype-demo --locale mixed --action space nihao
              swift run knowtype-demo --locale en-US --action tab "I think this approach"

            """,
            stream
        )
    }
}

enum DemoError: Error, CustomStringConvertible {
    case invalidArgument(String)

    var description: String {
        switch self {
        case .invalidArgument(let message):
            return message
        }
    }
}
