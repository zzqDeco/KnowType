#if canImport(InputMethodKit)
import AppKit
import Darwin
import InputMethodKit
import KnowTypeCore
import KnowTypeInputMethod
import KnowTypeInputSourceSupport
import OSLog

private let inputMethodLogger = Logger(
    subsystem: "com.knowtype.inputmethod.KnowType",
    category: "input-method-app"
)

private enum RimeRuntimeSmoke {
    static let flag = "--knowtype-rime-smoke"

    static func isRequested(in arguments: [String]) -> Bool {
        arguments.dropFirst().contains(flag)
    }

    static func run() -> Int32 {
        var environment = ProcessInfo.processInfo.environment
        environment["KNOWTYPE_RIME_ENABLED"] = "1"
        guard var configuration = NativeRimeConfiguration.defaultConfiguration(environment: environment) else {
            fputs("rime.smoke=unavailable\n", stderr)
            return 1
        }
        let sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-rime-smoke-\(UUID().uuidString)", isDirectory: true)
        configuration.userDataURL = sandbox.appendingPathComponent("user", isDirectory: true)
        configuration.logURL = sandbox.appendingPathComponent("logs", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: sandbox)
        }
        defer {
            RimeConversionEngine.shutdownAndFinalize()
        }

        let exitCode: Int32 = {
            let engine = RimeConversionEngine(configuration: configuration)
            guard engine.process(.text("w")).handled else {
                fputs("rime.smoke=session-unavailable\n", stderr)
                return 1
            }
            guard engine.isNativeActive else {
                fputs("rime.smoke=session-unavailable\n", stderr)
                return 1
            }
            _ = engine.process(.text("o"))
            guard !engine.snapshot.candidates.isEmpty else {
                fputs("rime.smoke=no-candidates\n", stderr)
                return 1
            }
            let result = engine.process(.space)
            guard result.commitText?.isEmpty == false else {
                fputs("rime.smoke=no-commit\n", stderr)
                return 1
            }
            print("rime.smoke=ok")
            return 0
        }()
        return exitCode
    }
}

final class KnowTypeAppDelegate: NSObject, NSApplicationDelegate {
    private var server: IMKServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let bundle = Bundle.main
        let bundleIdentifier = bundle.bundleIdentifier ?? KnowTypeInputSourceIDs.parent
        let rawConnectionName = (bundle.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let connectionName = (rawConnectionName?.isEmpty == false ? rawConnectionName : nil)
            ?? KnowTypeInputSourceIDs.connectionName
        server = IMKServer(name: connectionName, bundleIdentifier: bundleIdentifier)
        guard server != nil else {
            inputMethodLogger.fault(
                "KnowTypeInputMethodApp failed to create IMKServer bundle=\(bundleIdentifier, privacy: .public) connection=\(connectionName, privacy: .public)"
            )
            fputs(
                "KnowTypeInputMethodApp failed to create IMKServer for bundle=\(bundleIdentifier) connection=\(connectionName)\n",
                stderr
            )
            exit(1)
        }
        inputMethodLogger.notice(
            "KnowTypeInputMethodApp launched bundle=\(bundleIdentifier, privacy: .public) connection=\(connectionName, privacy: .public)"
        )
    }
}

let arguments = CommandLine.arguments
let startupExitCode = KnowTypeInputMethodStartupPolicy.run(
    explicitCommandRequested: RimeRuntimeSmoke.isRequested(in: arguments),
    serveInputMethod: {
        MainActor.assumeIsolated {
            let application = NSApplication.shared
            let delegate = KnowTypeAppDelegate()
            application.delegate = delegate
            application.setActivationPolicy(.accessory)
            application.mainMenu = KnowTypeApplicationMainMenuBuilder.makeMainMenu()

            signal(SIGTERM, SIG_IGN)
            let sigtermSource = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
            sigtermSource.setEventHandler {
                inputMethodLogger.notice(
                    "KnowTypeInputMethodApp received SIGTERM; finalizing Rime before exit"
                )
                RimeConversionEngine.shutdownAndFinalize()
                _exit(0)
            }
            sigtermSource.resume()

            withExtendedLifetime((delegate, sigtermSource)) {
                application.run()
            }
        }
    },
    runExplicitCommand: {
        RimeRuntimeSmoke.run()
    }
)
if let startupExitCode {
    exit(startupExitCode)
}
#else
import Foundation

fputs("KnowTypeInputMethodApp requires macOS InputMethodKit.\n", stderr)
exit(1)
#endif
