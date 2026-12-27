import Foundation
import KnowTypeAI

private enum ExitCode: Int32 {
    case ok = 0
    case failure = 1
    case usage = 2
}

private enum ToolError: LocalizedError {
    case jsonEncodingUTF8Failed

    var errorDescription: String? {
        switch self {
        case .jsonEncodingUTF8Failed:
            return "failed to encode maintenance status as UTF-8 JSON"
        }
    }
}

@main
struct KnowTypeAcceptedLearningTool {
    static func main() {
        do {
            let result = try run(arguments: Array(CommandLine.arguments.dropFirst()))
            if !result.stdout.isEmpty {
                fputs(result.stdout, stdout)
            }
            if !result.stderr.isEmpty {
                fputs(result.stderr, stderr)
            }
            if result.exitCode != .ok {
                Foundation.exit(result.exitCode.rawValue)
            }
        } catch {
            fputs("error: \(error.localizedDescription)\n", stderr)
            Foundation.exit(ExitCode.failure.rawValue)
        }
    }

    private static func run(arguments: [String]) throws -> CommandResult {
        if arguments.isEmpty {
            return CommandResult(stdout: usage() + "\n", exitCode: .ok)
        }

        var values = arguments
        let command = values.removeFirst()
        if command == "--help" || command == "-h" {
            return CommandResult(stdout: usage() + "\n", exitCode: .ok)
        }

        var json = false
        var yes = false
        var appSupportPath: String?
        var index = 0
        while index < values.count {
            let arg = values[index]
            switch arg {
            case "--json":
                json = true
                index += 1
            case "--yes":
                yes = true
                index += 1
            case "--app-support-dir":
                let valueIndex = index + 1
                guard valueIndex < values.count else {
                    return CommandResult(
                        stderr: "error: --app-support-dir requires a value\n\(usage())\n",
                        exitCode: .usage
                    )
                }
                let rawValue = values[valueIndex].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawValue.isEmpty else {
                    return CommandResult(
                        stderr: "error: --app-support-dir must not be empty\n\(usage())\n",
                        exitCode: .usage
                    )
                }
                appSupportPath = rawValue
                index += 2
            case "--help", "-h":
                return CommandResult(stdout: usage() + "\n", exitCode: .ok)
            default:
                return CommandResult(
                    stderr: "error: unknown argument: \(arg)\n\(usage())\n",
                    exitCode: .usage
                )
            }
        }

        switch command {
        case "clear":
            break
        case "status", "rebuild":
            if yes {
                return CommandResult(
                    stderr: "error: --yes is only valid for clear\n\(usage())\n",
                    exitCode: .usage
                )
            }
        default:
            return CommandResult(
                stderr: "error: unknown command: \(command)\n\(usage())\n",
                exitCode: .usage
            )
        }

        let supportURL = AIUserDirectory.applicationSupportDirectory(explicitPath: appSupportPath)
        let maintenance = AIAcceptedLearningMaintenance(applicationSupportDirectory: supportURL)
        switch command {
        case "status":
            let status = maintenance.status()
            return CommandResult(stdout: try render(status, json: json), exitCode: .ok)
        case "rebuild":
            let status = try maintenance.rebuild()
            return CommandResult(stdout: try render(status, json: json), exitCode: .ok)
        case "clear":
            guard yes else {
                let message = "error: clear requires --yes; accepted AI learning history was not deleted\n"
                let status = maintenance.status()
                if json {
                    return CommandResult(
                        stdout: try renderJSON(status),
                        stderr: message,
                        exitCode: .usage
                    )
                }
                return CommandResult(
                    stderr: message + renderPlain(status) + "\n",
                    exitCode: .usage
                )
            }
            let status = try maintenance.clear(confirm: true)
            return CommandResult(stdout: try render(status, json: json), exitCode: .ok)
        default:
            return CommandResult(
                stderr: "error: unknown command: \(command)\n\(usage())\n",
                exitCode: .usage
            )
        }
    }

    private static func render(_ status: AIAcceptedLearningMaintenanceStatus, json: Bool) throws -> String {
        json ? try renderJSON(status) : renderPlain(status) + "\n"
    }

    private static func renderJSON(_ status: AIAcceptedLearningMaintenanceStatus) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(status)
        guard let text = String(data: data, encoding: .utf8) else {
            throw ToolError.jsonEncodingUTF8Failed
        }
        return text + "\n"
    }

    private static func renderPlain(_ status: AIAcceptedLearningMaintenanceStatus) -> String {
        let action = status.action.map { "Action: \($0)\n\n" } ?? ""
        let historyHash = status.history.historyHash.map(shortHash(_:)) ?? "none"
        let summaryHash = status.summary.historyHash.map(shortHash(_:)) ?? "none"
        let feedbackHash = status.feedback.history.historyHash.map(shortHash(_:)) ?? "none"
        let summaryState = status.summary.isCurrentWithHistory ? "current" : "stale"
        let feedbackSummaryState = status.feedback.summary.isCurrentWithHistory ? "current" : "stale"
        let lexicalState = status.lexicalProfile.containsAcceptedAISummary ? "yes" : "no"
        let warnings = status.warnings.isEmpty
            ? "Warnings: none"
            : "Warnings: \(status.warnings.joined(separator: ", "))"
        return """
        \(action)KnowType accepted AI learning
        History: \(status.history.exists ? "exists" : "missing"), records=\(status.history.recordCount), hash=\(historyHash), mtime=\(status.history.mtime ?? "none")
        Summary: \(status.summary.exists ? "exists" : "missing"), state=\(summaryState), accepted=\(status.summary.acceptedCount), terms=\(status.summary.termCount), commits=\(status.summary.recentCommitCount), hash=\(summaryHash), generatedAt=\(status.summary.generatedAt ?? "none")
        Mirror: \(status.mirror.exists ? "exists" : "missing"), mtime=\(status.mirror.mtime ?? "none")
        Feedback: history=\(status.feedback.history.exists ? "exists" : "missing"), records=\(status.feedback.history.recordCount), hash=\(feedbackHash), summary=\(feedbackSummaryState), strong=\(status.feedback.summary.strongCount), avoidTerms=\(status.feedback.summary.avoidTermCount), mirror=\(status.feedback.mirror.exists ? "exists" : "missing")
        LEXICAL_PROFILE.md accepted-ai-summary: \(lexicalState), mtime=\(status.lexicalProfile.mtime ?? "none")
        \(warnings)
        Commands:
          ./scripts/accepted-learning.sh status
          ./scripts/accepted-learning.sh rebuild
          ./scripts/accepted-learning.sh clear --yes
        """
    }

    private static func shortHash(_ hash: String) -> String {
        String(hash.prefix(8))
    }

    private static func usage() -> String {
        """
        Usage:
          knowtype-accepted-learning-tool status [--app-support-dir PATH] [--json]
          knowtype-accepted-learning-tool rebuild [--app-support-dir PATH] [--json]
          knowtype-accepted-learning-tool clear --yes [--app-support-dir PATH] [--json]

        Options:
          --app-support-dir PATH   Override Application Support/KnowType directory path
                                   (defaults to KNOWTYPE_APP_SUPPORT_DIR or ~/Library/Application Support/KnowType).
          --json                   Print machine-readable JSON status output.
          --yes                    Confirm deletion for the clear command.

        Maintains KnowType accepted AI learning and verified feedback history,
        summaries, and readable mirrors.
        The clear command deletes accepted-learning/feedback files and scrubs accepted-AI
        lexical-profile context. It never deletes Rime, provider, Keychain,
        ENV.md, or CORRECTION.md data.
        """
    }
}

private struct CommandResult {
    var stdout: String = ""
    var stderr: String = ""
    var exitCode: ExitCode
}
