import Foundation
import KnowTypeAI

private enum ExitCode: Int32 {
    case ok = 0
    case failure = 1
    case usage = 2
}

private enum DiagnosticsToolError: LocalizedError {
    case invalidArgument(String)
    case jsonEncodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidArgument(let message):
            return message
        case .jsonEncodingFailed:
            return "failed to encode diagnostics snapshot as UTF-8 JSON"
        }
    }
}

@main
struct KnowTypeDiagnosticsTool {
    static func main() {
        do {
            let exitCode = try run(arguments: Array(CommandLine.arguments.dropFirst()))
            if exitCode != .ok {
                Foundation.exit(exitCode.rawValue)
            }
        } catch let error as DiagnosticsToolError {
            fputs("knowtype-diagnostics-tool: \(error.localizedDescription)\n", stderr)
            switch error {
            case .invalidArgument:
                Foundation.exit(ExitCode.usage.rawValue)
            case .jsonEncodingFailed:
                Foundation.exit(ExitCode.failure.rawValue)
            }
        } catch {
            fputs("knowtype-diagnostics-tool: \(error.localizedDescription)\n", stderr)
            Foundation.exit(ExitCode.failure.rawValue)
        }
    }

    private static func run(arguments: [String]) throws -> ExitCode {
        if arguments.isEmpty {
            printUsage()
            return .ok
        }

        var values = arguments
        let command = values.removeFirst()
        if command == "--help" || command == "-h" {
            printUsage()
            return .ok
        }
        guard command == "snapshot" else {
            throw DiagnosticsToolError.invalidArgument("unknown command: \(command)")
        }

        var bundlePath: String?
        var systemInputMethodsPath: String?
        var installStatePath: String?
        var backupRootPath: String?
        var appSupportPath: String?
        var rimeUserDataPath: String?
        var homePath: String?
        var strict = false
        var shellSummary = false

        var index = 0
        while index < values.count {
            let arg = values[index]
            switch arg {
            case "--json":
                shellSummary = false
                index += 1
            case "--shell-summary":
                shellSummary = true
                index += 1
            case "--strict":
                strict = true
                index += 1
            case "--bundle-path":
                bundlePath = try nextValue(after: index, in: values, flag: arg)
                index += 2
            case "--system-input-methods-dir":
                systemInputMethodsPath = try nextValue(after: index, in: values, flag: arg)
                index += 2
            case "--install-state-path":
                installStatePath = try nextValue(after: index, in: values, flag: arg)
                index += 2
            case "--backup-root":
                backupRootPath = try nextValue(after: index, in: values, flag: arg)
                index += 2
            case "--app-support-dir":
                appSupportPath = try nextValue(after: index, in: values, flag: arg)
                index += 2
            case "--rime-user-data-dir":
                rimeUserDataPath = try nextValue(after: index, in: values, flag: arg)
                index += 2
            case "--home-dir":
                homePath = try nextValue(after: index, in: values, flag: arg)
                index += 2
            case "-h", "--help":
                printUsage()
                return .ok
            default:
                throw DiagnosticsToolError.invalidArgument("unknown argument: \(arg)")
            }
        }

        let env = ProcessInfo.processInfo.environment
        let envAppSupport = env["KNOWTYPE_APP_SUPPORT_DIR"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAppSupport = appSupportPath
            ?? (envAppSupport?.isEmpty == false ? envAppSupport : nil)
        let resolvedSystemInputMethods = systemInputMethodsPath
            ?? env["KNOWTYPE_SYSTEM_INPUT_METHODS_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let resolvedInstallState = installStatePath
            ?? env["KNOWTYPE_INSTALL_STATE_PATH"].flatMap { $0.isEmpty ? nil : $0 }
        let resolvedBackupRoot = backupRootPath
            ?? env["KNOWTYPE_BACKUP_ROOT_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        let resolvedRimeUserData = rimeUserDataPath
            ?? env["KNOWTYPE_RIME_USER_DATA_DIR"].flatMap { $0.isEmpty ? nil : $0 }

        let resolvedAppSupportURL = resolvedAppSupport.map {
            AIUserDirectory.applicationSupportDirectory(explicitPath: $0)
        }
        let snapshot = InstallationDiagnosticsSnapshot.collect(
            homeDirectoryURL: homePath.map { URL(fileURLWithPath: $0, isDirectory: true) },
            applicationSupportURL: resolvedAppSupportURL,
            inputMethodBundleURL: bundlePath.map { URL(fileURLWithPath: $0, isDirectory: true) },
            installStateURL: resolvedInstallState.map { URL(fileURLWithPath: $0, isDirectory: false) },
            backupRootURL: resolvedBackupRoot.map { URL(fileURLWithPath: $0, isDirectory: true) },
            rimeUserDataURL: resolvedRimeUserData.map { URL(fileURLWithPath: $0, isDirectory: true) },
            systemInputMethodsURL: resolvedSystemInputMethods.map { URL(fileURLWithPath: $0, isDirectory: true) }
        )

        if shellSummary {
            for line in snapshot.shellSummaryLines() {
                print(line)
            }
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(snapshot)
            guard let json = String(data: data, encoding: .utf8) else {
                throw DiagnosticsToolError.jsonEncodingFailed
            }
            print(json)
        }

        if strict && !snapshot.failures.isEmpty {
            return .failure
        }
        return .ok
    }

    private static func nextValue(after index: Int, in values: [String], flag: String) throws -> String {
        let valueIndex = index + 1
        guard valueIndex < values.count else {
            throw DiagnosticsToolError.invalidArgument("\(flag) requires a value")
        }
        let value = values[valueIndex]
        guard !value.isEmpty else {
            throw DiagnosticsToolError.invalidArgument("\(flag) must not be empty")
        }
        return value
    }

    private static func printUsage() {
        print(
            """
            Usage:
              knowtype-diagnostics-tool snapshot [options]

            Options:
              --json                       Print machine-readable JSON snapshot (default).
              --shell-summary              Print key=value summary lines for shell scripts.
              --strict                     Exit non-zero when snapshot.failures is non-empty.
              --bundle-path PATH           Inspect a specific KnowType.app bundle path.
              --system-input-methods-dir PATH
                                           Override /Library/Input Methods directory path.
              --install-state-path PATH    Override install-state.json path.
              --backup-root PATH           Override Backups directory path.
              --app-support-dir PATH       Override Application Support/KnowType directory path.
              --rime-user-data-dir PATH    Override Rime user data directory path.
              --home-dir PATH              Override home directory path.
              -h, --help                   Show this help.
            """
        )
    }
}
