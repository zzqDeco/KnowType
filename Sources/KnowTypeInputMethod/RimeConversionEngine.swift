import Foundation
import KnowTypeAI
import KnowTypeCore
import KnowTypeRimeBridge

public struct ConversionEngineCandidate: Sendable, Equatable {
    public var text: String
    public var comment: String?
    public var index: Int
    public var confidence: Double
    public var source: String

    public init(
        text: String,
        comment: String? = nil,
        index: Int,
        confidence: Double = 1,
        source: String
    ) {
        self.text = text
        self.comment = comment
        self.index = index
        self.confidence = confidence
        self.source = source
    }
}

enum ConversionCandidateSource {
    private static let nativeIndexMarker = "#native-index="

    static func encode(_ source: String, nativeIndex: Int) -> String {
        guard source != "traditional-fallback" else {
            return source
        }
        return "\(source)\(nativeIndexMarker)\(nativeIndex)"
    }

    static func nativeIndex(from source: String) -> Int? {
        guard let range = source.range(of: nativeIndexMarker, options: .backwards) else {
            return nil
        }
        return Int(source[range.upperBound...])
    }
}

public struct ConversionEngineSnapshot: Sendable, Equatable {
    public var rawInput: String
    public var preedit: String
    public var commitTextPreview: String
    public var candidates: [ConversionEngineCandidate]
    public var highlightedIndex: Int
    public var pageSize: Int
    public var pageNumber: Int
    public var isLastPage: Bool
    public var engineName: String

    public var hasComposition: Bool {
        !rawInput.isEmpty || !preedit.isEmpty || !candidates.isEmpty
    }

    public init(
        rawInput: String = "",
        preedit: String = "",
        commitTextPreview: String = "",
        candidates: [ConversionEngineCandidate] = [],
        highlightedIndex: Int = 0,
        pageSize: Int = 0,
        pageNumber: Int = 0,
        isLastPage: Bool = true,
        engineName: String = "rime-unavailable"
    ) {
        self.rawInput = rawInput
        self.preedit = preedit
        self.commitTextPreview = commitTextPreview
        self.candidates = candidates
        self.highlightedIndex = highlightedIndex
        self.pageSize = pageSize
        self.pageNumber = pageNumber
        self.isLastPage = isLastPage
        self.engineName = engineName
    }
}

public enum ConversionEngineKey: Sendable, Equatable {
    case text(String)
    case space
    case deleteBackward
    case selectCandidateOnCurrentPage(Int)
    case selectCandidate(Int)
    case highlightCandidateOnCurrentPage(Int)
    case pageUp
    case pageDown
    case commitComposition
}

public struct ConversionEngineResult: Sendable, Equatable {
    public var handled: Bool
    public var commitText: String?
    public var snapshot: ConversionEngineSnapshot

    public init(handled: Bool, commitText: String? = nil, snapshot: ConversionEngineSnapshot) {
        self.handled = handled
        self.commitText = commitText
        self.snapshot = snapshot
    }
}

public protocol KnowTypeConversionEngine: Sendable {
    var isNativeActive: Bool { get }
    var canPreemptPendingNativePrewarm: Bool { get }
    var snapshot: ConversionEngineSnapshot { get }
    var activeSchemaID: String { get }

    mutating func synchronizeInputMode(_ snapshot: InputModeSnapshot)
    mutating func reset()
    mutating func process(_ key: ConversionEngineKey) -> ConversionEngineResult
}

public extension KnowTypeConversionEngine {
    var canPreemptPendingNativePrewarm: Bool {
        false
    }

    var activeSchemaID: String {
        "pinyin_simp"
    }

    mutating func synchronizeInputMode(_: InputModeSnapshot) {}

    func userDBTextSnapshot(schemaID _: String) async throws -> RimeUserDBTextSnapshot {
        throw RimeUserDBTextSnapshotProviderError.unavailable
    }
}

public final class RimeConversionEngine: KnowTypeConversionEngine, @unchecked Sendable {
    private final class ActiveCompositionRegistry: @unchecked Sendable {
        private let lock = NSLock()
        private var activeEngineIDs: Set<ObjectIdentifier> = []

        func setComposing(_ isComposing: Bool, for id: ObjectIdentifier) {
            lock.lock()
            if isComposing {
                activeEngineIDs.insert(id)
            } else {
                activeEngineIDs.remove(id)
            }
            lock.unlock()
        }

        var hasActiveCompositions: Bool {
            lock.lock()
            defer { lock.unlock() }
            return !activeEngineIDs.isEmpty
        }
    }

    private static let activeCompositionRegistry = ActiveCompositionRegistry()

    private let nativeConfiguration: NativeRimeConfiguration?
    private var nativeSession: NativeRimeSession?
    private var nativeSessionCreationFailedUntilReset = false
    private var nativeSessionPreemptedByPrewarm = false
    private var currentSnapshot: ConversionEngineSnapshot
    private var nativeBypassUntilReset = false
    private var nativeRawInputMirror = ""
    private let configuredSchemaID: String
    private var desiredInputModeSnapshot: InputModeSnapshot
    private var appliedNativeInputModeSnapshot: InputModeSnapshot?
    private var isRegisteredAsComposing = false

    public var isNativeActive: Bool {
        nativeSession != nil && !nativeBypassUntilReset
    }

    public var canPreemptPendingNativePrewarm: Bool {
        guard nativeSession == nil,
              !nativeBypassUntilReset,
              !nativeSessionCreationFailedUntilReset,
              let nativeConfiguration else {
            return false
        }
        return nativeSessionPreemptedByPrewarm
            || NativeRimeSession.isSpeculativePrewarmInFlight
            || NativeRimeSession.hasPrewarmedSession(for: nativeConfiguration)
    }

    public var snapshot: ConversionEngineSnapshot {
        currentSnapshot
    }

    public var activeSchemaID: String {
        guard let nativeSession, nativeSession.isAlive else {
            return configuredSchemaID
        }
        return nativeSession.currentSchemaID() ?? configuredSchemaID
    }

    static func canPerformBackgroundMaintenance() -> Bool {
        !activeCompositionRegistry.hasActiveCompositions && !NativeRimeSession.isSpeculativePrewarmInFlight
    }

    public init(
        configuration: NativeRimeConfiguration? = NativeRimeConfiguration.defaultConfiguration(),
        inputModeSnapshot: InputModeSnapshot = InputModeStateMachine().snapshot
    ) {
        self.nativeConfiguration = configuration
        self.configuredSchemaID = configuration?.schemaID ?? "pinyin_simp"
        self.nativeSession = nil
        self.currentSnapshot = Self.unavailableSnapshot(rawInput: "")
        self.desiredInputModeSnapshot = inputModeSnapshot
        self.appliedNativeInputModeSnapshot = nil
    }

    deinit {
        if isRegisteredAsComposing {
            Self.activeCompositionRegistry.setComposing(false, for: ObjectIdentifier(self))
        }
    }

    @discardableResult
    static func prewarmNativeSession(
        configuration: NativeRimeConfiguration? = NativeRimeConfiguration.defaultConfiguration()
    ) -> Bool {
        guard let configuration else {
            traceStartupEvent("rime_prewarm_done", elapsed: 0, details: "schema=<none> success=false")
            return false
        }
        traceStartupEvent("rime_prewarm_start", details: "schema=\(configuration.schemaID)")
        let startedAt = Date()
        let success = NativeRimeSession.prewarm(configuration: configuration)
        traceStartupEvent(
            "rime_prewarm_done",
            elapsed: Date().timeIntervalSince(startedAt),
            details: "schema=\(configuration.schemaID) success=\(success)"
        )
        return success
    }

    public static func shutdownAndFinalize() {
        NativeRimeSession.clearPrewarmedSessionForShutdown()
        ktb_rime_finalize()
    }

    public func reset() {
        nativeBypassUntilReset = false
        nativeSessionCreationFailedUntilReset = false
        nativeSessionPreemptedByPrewarm = false
        nativeRawInputMirror = ""
        if let existingSession = nativeSession, !existingSession.isAlive {
            nativeSession = nil
            appliedNativeInputModeSnapshot = nil
        }
        nativeSession?.reset()
        currentSnapshot = nativeSession?.snapshot() ?? Self.unavailableSnapshot(rawInput: "")
        updateActiveCompositionRegistration()
    }

    public func synchronizeInputMode(_ snapshot: InputModeSnapshot) {
        desiredInputModeSnapshot = snapshot
        synchronizeNativeInputModeIfNeeded()
    }

    public func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        guard InputDebugDiagnostics.isEnabled(.rime) else {
            return processWithoutTracing(key)
        }
        let startedAt = ContinuousClock.now
        let result = processWithoutTracing(key)
        Self.traceProcess(
            key: key,
            result: result,
            elapsedMilliseconds: InputDebugDiagnostics.milliseconds(startedAt.duration(to: .now))
        )
        return result
    }

    private func processWithoutTracing(_ key: ConversionEngineKey) -> ConversionEngineResult {
        if Self.containsNonASCIIText(key) {
            return processRawBypass(key)
        }

        guard !nativeBypassUntilReset else {
            return processUnavailable(key, engineName: "rime-raw-bypass")
        }

        guard let (nativeSession, replayedCommitText) = ensureNativeSession(for: key) else {
            return processUnavailable(key)
        }

        var result = nativeSession.process(key)
        if !replayedCommitText.isEmpty {
            result.commitText = replayedCommitText + (result.commitText ?? "")
            result.handled = true
        }
        nativeRawInputMirror = NativeRawInputMirrorPolicy.updatedMirror(
            current: nativeRawInputMirror,
            key: key,
            result: result
        )
        if result.snapshot.rawInput.isEmpty,
           result.snapshot.hasComposition,
           !nativeRawInputMirror.isEmpty {
            result.snapshot.rawInput = nativeRawInputMirror
        }
        currentSnapshot = result.snapshot
        updateActiveCompositionRegistration()
        return result
    }

    private func ensureNativeSession(for key: ConversionEngineKey) -> (session: NativeRimeSession, replayedCommitText: String)? {
        if let existingSession = nativeSession {
            if existingSession.isAlive {
                return (existingSession, "")
            }
            let preservedMirror = rawMirrorOrSnapshotInput()
            nativeSession = nil
            appliedNativeInputModeSnapshot = nil
            nativeRawInputMirror = preservedMirror
        }
        guard !nativeSessionCreationFailedUntilReset,
              let nativeConfiguration else {
            return nil
        }
        let startedAt = Date()
        let creationResult = NativeRimeSession.createForeground(
            configuration: nativeConfiguration,
            foregroundMayPreemptSpeculative: Self.shouldPreemptSpeculativePrewarm(
                for: key,
                rawInput: rawMirrorOrSnapshotInput()
            )
        )
        let success: Bool
        let details: String
        var replayedCommitText = ""
        switch creationResult {
        case .created(let session):
            nativeSessionCreationFailedUntilReset = false
            nativeSessionPreemptedByPrewarm = false
            nativeSession = session
            appliedNativeInputModeSnapshot = nil
            synchronizeNativeInputModeIfNeeded()
            replayedCommitText = replayNativeRawInputMirrorIfNeeded(into: session)
            if var replayedSnapshot = nativeSession?.snapshot() {
                if !replayedSnapshot.rawInput.isEmpty {
                    nativeRawInputMirror = replayedSnapshot.rawInput
                } else if replayedSnapshot.hasComposition, !nativeRawInputMirror.isEmpty {
                    replayedSnapshot.rawInput = nativeRawInputMirror
                } else if !replayedSnapshot.hasComposition {
                    nativeRawInputMirror = ""
                }
                currentSnapshot = replayedSnapshot
                updateActiveCompositionRegistration()
            }
            success = true
            details = "schema=\(configuredSchemaID) success=true"
        case .preemptedBySpeculativePrewarm:
            nativeSessionPreemptedByPrewarm = true
            success = false
            details = "schema=\(configuredSchemaID) success=false reason=prewarm_busy"
        case .failed:
            nativeSessionCreationFailedUntilReset = true
            nativeSessionPreemptedByPrewarm = false
            success = false
            details = "schema=\(configuredSchemaID) success=false"
        }
        Self.traceStartupEvent(
            "first_rime_session_create",
            elapsed: Date().timeIntervalSince(startedAt),
            details: details
        )
        guard success, let nativeSession else {
            return nil
        }
        return (nativeSession, replayedCommitText)
    }

    private func synchronizeNativeInputModeIfNeeded() {
        if let existingSession = nativeSession, !existingSession.isAlive {
            let preservedMirror = rawMirrorOrSnapshotInput()
            nativeSession = nil
            appliedNativeInputModeSnapshot = nil
            nativeRawInputMirror = preservedMirror
            return
        }
        guard appliedNativeInputModeSnapshot != desiredInputModeSnapshot,
              let nativeSession,
              nativeSession.synchronizeInputMode(desiredInputModeSnapshot.state) else {
            return
        }
        appliedNativeInputModeSnapshot = desiredInputModeSnapshot
    }

    private func updateActiveCompositionRegistration() {
        let isComposing = currentSnapshot.hasComposition || !nativeRawInputMirror.isEmpty
        guard isComposing != isRegisteredAsComposing else {
            return
        }
        isRegisteredAsComposing = isComposing
        Self.activeCompositionRegistry.setComposing(isComposing, for: ObjectIdentifier(self))
    }

    func nativeOptionValue(_ name: String) -> Bool? {
        nativeSession?.optionValue(name)
    }

    private static func shouldPreemptSpeculativePrewarm(
        for key: ConversionEngineKey,
        rawInput: String
    ) -> Bool {
        switch key {
        case .text,
             .deleteBackward:
            return true
        case .space,
             .selectCandidateOnCurrentPage,
             .selectCandidate,
             .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown,
             .commitComposition:
            return rawInput.isEmpty
        }
    }

    private func replayNativeRawInputMirrorIfNeeded(into nativeSession: NativeRimeSession) -> String {
        Self.replayRawInputMirror(nativeRawInputMirror) { scalarText in
            nativeSession.process(.text(scalarText))
        }
    }

    static func replayRawInputMirror(
        _ rawInputMirror: String,
        processText: (String) -> ConversionEngineResult
    ) -> String {
        guard !rawInputMirror.isEmpty else {
            return ""
        }
        var accumulatedCommit = ""
        for scalar in rawInputMirror.unicodeScalars where Self.isPrintableASCIIScalar(scalar) {
            let result = processText(String(scalar))
            if let commitText = result.commitText, !commitText.isEmpty {
                accumulatedCommit += commitText
            }
        }
        return accumulatedCommit
    }

    private static func isPrintableASCIIScalar(_ scalar: UnicodeScalar) -> Bool {
        (0x20...0x7e).contains(scalar.value)
    }

    private static func traceStartupEvent(_ event: String, elapsed: TimeInterval, details: String = "") {
        guard InputDebugDiagnostics.isEnabled(.startup) else {
            return
        }
        var fields: [InputDebugDiagnostics.Field] = [
            .init(.stage, event),
            .init(.elapsedMs, String(format: "%.1f", elapsed * 1_000))
        ]
        if !details.isEmpty {
            fields.append(.init(.reason, details))
        }
        InputDebugDiagnostics.emit(category: .startup, fields: fields)
    }

    private static func traceStartupEvent(_ event: String, details: String = "") {
        guard InputDebugDiagnostics.isEnabled(.startup) else {
            return
        }
        var fields: [InputDebugDiagnostics.Field] = [
            .init(.stage, event)
        ]
        if !details.isEmpty {
            fields.append(.init(.reason, details))
        }
        InputDebugDiagnostics.emit(category: .startup, fields: fields)
    }

    private static func traceProcess(
        key: ConversionEngineKey,
        result: ConversionEngineResult,
        elapsedMilliseconds: Double
    ) {
        InputDebugDiagnostics.emit(
            category: .rime,
            fields: [
                .init(.stage, "native_rime_process"),
                .init(.elapsedMs, String(format: "%.2f", elapsedMilliseconds)),
                .init(.reason, "key=\(key.privacySafeName);engine=\(result.snapshot.engineName)"),
                .init(.rawLength, result.snapshot.rawInput.count),
                .init(.handled, result.handled)
            ]
        )
    }

    private func processRawBypass(_ key: ConversionEngineKey) -> ConversionEngineResult {
        let existingComposition = rawMirrorOrSnapshotInput()
        nativeBypassUntilReset = true
        nativeSession?.reset()
        nativeRawInputMirror = existingComposition
        return processUnavailable(key, engineName: "rime-raw-bypass")
    }

    private func processUnavailable(
        _ key: ConversionEngineKey,
        engineName: String = "rime-unavailable"
    ) -> ConversionEngineResult {
        switch key {
        case .text(let text):
            nativeRawInputMirror += text
            currentSnapshot = Self.unavailableSnapshot(rawInput: nativeRawInputMirror, engineName: engineName)
            updateActiveCompositionRegistration()
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .deleteBackward:
            if !nativeRawInputMirror.isEmpty {
                nativeRawInputMirror.removeLast()
            }
            currentSnapshot = Self.unavailableSnapshot(rawInput: nativeRawInputMirror, engineName: engineName)
            updateActiveCompositionRegistration()
            return ConversionEngineResult(handled: true, snapshot: currentSnapshot)
        case .space,
             .selectCandidateOnCurrentPage,
             .selectCandidate,
             .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown,
             .commitComposition:
            currentSnapshot = Self.unavailableSnapshot(rawInput: nativeRawInputMirror, engineName: engineName)
            updateActiveCompositionRegistration()
            return ConversionEngineResult(handled: false, snapshot: currentSnapshot)
        }
    }

    private func rawMirrorOrSnapshotInput() -> String {
        if !nativeRawInputMirror.isEmpty {
            return nativeRawInputMirror
        }
        if !currentSnapshot.rawInput.isEmpty {
            return currentSnapshot.rawInput
        }
        return currentSnapshot.preedit
    }

    private static func unavailableSnapshot(
        rawInput: String,
        engineName: String = "rime-unavailable"
    ) -> ConversionEngineSnapshot {
        ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: rawInput,
            candidates: [],
            highlightedIndex: 0,
            pageSize: 0,
            pageNumber: 0,
            isLastPage: true,
            engineName: engineName
        )
    }

    private static func containsNonASCIIText(_ key: ConversionEngineKey) -> Bool {
        guard case .text(let text) = key else {
            return false
        }
        return text.unicodeScalars.contains { !$0.isASCII }
    }
}

private extension ConversionEngineKey {
    var privacySafeName: String {
        switch self {
        case .text:
            return "text"
        case .space:
            return "space"
        case .deleteBackward:
            return "deleteBackward"
        case .selectCandidateOnCurrentPage:
            return "selectCandidateOnCurrentPage"
        case .selectCandidate:
            return "selectCandidate"
        case .highlightCandidateOnCurrentPage:
            return "highlightCandidateOnCurrentPage"
        case .pageUp:
            return "pageUp"
        case .pageDown:
            return "pageDown"
        case .commitComposition:
            return "commitComposition"
        }
    }
}

enum NativeRawInputMirrorPolicy {
    static func updatedMirror(
        current: String,
        key: ConversionEngineKey,
        result: ConversionEngineResult
    ) -> String {
        if !result.snapshot.hasComposition {
            return ""
        }
        if !result.snapshot.rawInput.isEmpty {
            return result.snapshot.rawInput
        }
        guard result.handled else {
            return current
        }

        switch key {
        case .text(let text):
            return current + text
        case .deleteBackward:
            var updated = current
            if !updated.isEmpty {
                updated.removeLast()
            }
            return updated
        case .highlightCandidateOnCurrentPage,
             .pageUp,
             .pageDown:
            return current
        case .space,
             .selectCandidateOnCurrentPage,
             .selectCandidate,
             .commitComposition:
            return result.snapshot.preedit
        }
    }
}

public struct NativeRimeConfiguration: Sendable, Equatable {
    public var libraryURL: URL
    public var sharedDataURL: URL
    public var userDataURL: URL
    public var logURL: URL
    public var distributionVersion: String
    public var appName: String
    public var schemaID: String

    public init(
        libraryURL: URL,
        sharedDataURL: URL,
        userDataURL: URL,
        logURL: URL,
        distributionVersion: String = "0",
        appName: String = "rime.knowtype",
        schemaID: String = "pinyin_simp"
    ) {
        self.libraryURL = libraryURL
        self.sharedDataURL = sharedDataURL
        self.userDataURL = userDataURL
        self.logURL = logURL
        self.distributionVersion = distributionVersion
        self.appName = appName
        self.schemaID = schemaID
    }

    public static func defaultConfiguration(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        currentDirectoryURL: URL? = nil
    ) -> NativeRimeConfiguration? {
        if environment["KNOWTYPE_RIME_ENABLED"] == "0" {
            return nil
        }
        let explicitLibraryPath = environment["KNOWTYPE_RIME_LIBRARY_PATH"]
        let explicitSharedDataPath = environment["KNOWTYPE_RIME_SHARED_DATA_DIR"]
        let enableSourceTreeArtifacts = environment["KNOWTYPE_RIME_ENABLED"] == "1"
        guard let libraryURL = firstExistingURL(
            environmentValue: explicitLibraryPath,
            candidates: defaultLibraryCandidates(
                includeSourceTreeArtifacts: enableSourceTreeArtifacts,
                fileManager: fileManager,
                currentDirectoryURL: currentDirectoryURL
            ),
            fileManager: fileManager
        ),
            let sharedDataURL = firstExistingURL(
                environmentValue: explicitSharedDataPath,
                candidates: defaultSharedDataCandidates(
                    includeSourceTreeArtifacts: enableSourceTreeArtifacts,
                    fileManager: fileManager,
                    currentDirectoryURL: currentDirectoryURL
                ),
                fileManager: fileManager
            ) else {
            return nil
        }

        let supportDirectory = applicationSupportDirectory(environment: environment, fileManager: fileManager)
        let userDataURL = environment["KNOWTYPE_RIME_USER_DATA_DIR"].flatMap {
            $0.isEmpty ? nil : environmentFileURL(path: $0, isDirectory: true)
        }
            ?? supportDirectory.appendingPathComponent("Rime", isDirectory: true)
        let logURL = environment["KNOWTYPE_RIME_LOG_DIR"].flatMap {
            $0.isEmpty ? nil : environmentFileURL(path: $0, isDirectory: true)
        }
            ?? fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Logs/KnowType/Rime", isDirectory: true)
        return NativeRimeConfiguration(
            libraryURL: libraryURL,
            sharedDataURL: sharedDataURL,
            userDataURL: userDataURL,
            logURL: logURL,
            distributionVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
            appName: "rime.knowtype",
            schemaID: environment["KNOWTYPE_RIME_SCHEMA_ID"].flatMap { $0.isEmpty ? nil : $0 } ?? "pinyin_simp"
        )
    }

    private static func firstExistingURL(
        environmentValue: String?,
        candidates: [URL],
        fileManager: FileManager
    ) -> URL? {
        if let environmentValue, !environmentValue.isEmpty {
            let url = environmentFileURL(path: environmentValue)
            if fileManager.fileExists(atPath: url.path) {
                return url
            }
        }
        return candidates.first { fileManager.fileExists(atPath: $0.path) }
    }

    static func environmentFileURL(path: String, isDirectory: Bool = false) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: isDirectory)
    }

    static func defaultLibraryCandidates(
        includeSourceTreeArtifacts: Bool,
        fileManager: FileManager,
        currentDirectoryURL: URL?
    ) -> [URL] {
        var urls: [URL] = []
        if let frameworksPath = Bundle.main.privateFrameworksPath {
            let frameworksURL = URL(fileURLWithPath: frameworksPath, isDirectory: true)
            urls.append(frameworksURL.appendingPathComponent("librime.1.dylib"))
            urls.append(frameworksURL.appendingPathComponent("librime.1.16.1.dylib"))
        }
        if includeSourceTreeArtifacts {
            let currentDirectory = currentDirectoryURL
                ?? URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
            urls.append(currentDirectory.appendingPathComponent("Vendor/Rime/dist/lib/librime.1.dylib"))
            urls.append(currentDirectory.appendingPathComponent("Vendor/Rime/dist/lib/librime.1.16.1.dylib"))
            urls.append(URL(fileURLWithPath: "/opt/homebrew/opt/librime/lib/librime.1.dylib"))
            urls.append(URL(fileURLWithPath: "/usr/local/opt/librime/lib/librime.1.dylib"))
        }
        return urls
    }

    private static func defaultSharedDataCandidates(
        includeSourceTreeArtifacts: Bool,
        fileManager: FileManager,
        currentDirectoryURL: URL?
    ) -> [URL] {
        var urls: [URL] = []
        if let resourcePath = Bundle.main.resourcePath {
            let resourceURL = URL(fileURLWithPath: resourcePath, isDirectory: true)
            urls.append(resourceURL.appendingPathComponent("rime-data", isDirectory: true))
            urls.append(resourceURL.appendingPathComponent("Rime", isDirectory: true))
        }
        if includeSourceTreeArtifacts {
            let currentDirectory = currentDirectoryURL
                ?? URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
            urls.append(currentDirectory.appendingPathComponent("Vendor/Rime/share", isDirectory: true))
            urls.append(currentDirectory.appendingPathComponent("Vendor/Rime/data", isDirectory: true))
        }
        return urls
    }

    private static func applicationSupportDirectory(
        environment: [String: String],
        fileManager: FileManager
    ) -> URL {
        if let rawOverride = environment[KnowTypeApplicationSupport.environmentVariable]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !rawOverride.isEmpty {
            return KnowTypeApplicationSupport.directoryURL(
                environment: environment,
                fileManager: fileManager,
                create: true
            )
        }
        if isXCTestEnvironment(environment) {
            return fileManager.temporaryDirectory
                .appendingPathComponent("KnowTypeRimeXCTest-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        return KnowTypeApplicationSupport.directoryURL(
            environment: environment,
            fileManager: fileManager,
            create: true
        )
    }

    private static func isXCTestEnvironment(_ environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || ProcessInfo.processInfo.processName.contains(".xctest")
            || Bundle.main.bundlePath.contains(".xctest")
    }
}

protocol RimeUserDBSnapshotSession: Sendable {
    func userDataDirectory() -> URL?
    func userDataSyncDirectory() -> URL?
    func userDictionaryName(schemaID: String) -> String?
}

protocol RimeUserDBMaintenanceSession: RimeUserDBSnapshotSession {
    func syncUserData() -> Bool
}

final class NativeRimeSession: RimeUserDBMaintenanceSession, @unchecked Sendable {
    private enum CreationLockMode {
        case blocking
        case speculative
    }

    enum ForegroundCreationResult {
        case created(NativeRimeSession)
        case preemptedBySpeculativePrewarm
        case failed
    }

    private struct ClaimedSessionPointer {
        let pointer: OpaquePointer
        let destroyer: (@Sendable (OpaquePointer) -> Void)?
        let isAlive: (@Sendable (OpaquePointer) -> Bool)?
    }

    private enum PointerAcquisitionResult {
        case acquired(ClaimedSessionPointer)
        case cachedForPrewarm
        case preemptedBySpeculativePrewarm
        case failed
    }

    private enum CreationSlotAcquireResult {
        case acquired
        case reusedPrewarmed(ClaimedSessionPointer)
        case alreadyPrewarmed
        case preemptedBySpeculativePrewarm
        case unavailable
    }

    private final class PrewarmedSessionBox {
        let configuration: NativeRimeConfiguration
        private var claimed: ClaimedSessionPointer?

        init(
            configuration: NativeRimeConfiguration,
            claimed: ClaimedSessionPointer
        ) {
            self.configuration = configuration
            self.claimed = claimed
        }

        func takePointer() -> ClaimedSessionPointer? {
            guard let claimed else {
                return nil
            }
            self.claimed = nil
            return claimed
        }

        func destroyIfUnclaimed() {
            guard let claimed = takePointer() else {
                return
            }
            NativeRimeSession.destroyClaimedPointer(claimed)
        }

        deinit {
            destroyIfUnclaimed()
        }
    }

    private final class CreationState: @unchecked Sendable {
        let condition = NSCondition()
        var activeCreationMode: CreationLockMode?
        var foregroundCreationRequested = false
        var prewarmedSession: PrewarmedSessionBox?
        var sessionCreateCalls = 0
        var prewarmCacheHits = 0
        var sessionPointerFactoryOverride: (@Sendable (NativeRimeConfiguration) -> OpaquePointer?)?
        var sessionPointerDestroyerOverride: (@Sendable (OpaquePointer) -> Void)?
        var sessionPointerLivenessOverride: (@Sendable (OpaquePointer) -> Bool)?
    }

    private static let creationState = CreationState()

    private let session: OpaquePointer
    private let sessionPointerDestroyer: (@Sendable (OpaquePointer) -> Void)?
    private let sessionPointerIsAlive: (@Sendable (OpaquePointer) -> Bool)?

    init?(configuration: NativeRimeConfiguration, fileManager: FileManager = .default) {
        switch Self.acquireSessionPointer(
            configuration: configuration,
            fileManager: fileManager,
            lockMode: .blocking,
            foregroundMayPreemptSpeculative: false
        ) {
        case .acquired(let claimed):
            self.session = claimed.pointer
            self.sessionPointerDestroyer = claimed.destroyer
            self.sessionPointerIsAlive = claimed.isAlive
        case .cachedForPrewarm,
             .preemptedBySpeculativePrewarm,
             .failed:
            return nil
        }
    }

    static func createForeground(
        configuration: NativeRimeConfiguration,
        fileManager: FileManager = .default,
        foregroundMayPreemptSpeculative: Bool = true
    ) -> ForegroundCreationResult {
        switch acquireSessionPointer(
            configuration: configuration,
            fileManager: fileManager,
            lockMode: .blocking,
            foregroundMayPreemptSpeculative: foregroundMayPreemptSpeculative
        ) {
        case .acquired(let claimed):
            return .created(
                NativeRimeSession(
                    session: claimed.pointer,
                    sessionPointerDestroyer: claimed.destroyer,
                    sessionPointerIsAlive: claimed.isAlive
                )
            )
        case .preemptedBySpeculativePrewarm:
            return .preemptedBySpeculativePrewarm
        case .cachedForPrewarm,
             .failed:
            return .failed
        }
    }

    @discardableResult
    static func prewarm(
        configuration: NativeRimeConfiguration,
        fileManager: FileManager = .default
    ) -> Bool {
        switch acquireSessionPointer(
            configuration: configuration,
            fileManager: fileManager,
            lockMode: .speculative,
            foregroundMayPreemptSpeculative: false
        ) {
        case .cachedForPrewarm:
            return true
        case .acquired(let claimed):
            destroyClaimedPointer(claimed)
            return false
        case .preemptedBySpeculativePrewarm,
             .failed:
            return false
        }
    }

    static var isSpeculativePrewarmInFlight: Bool {
        creationState.condition.lock()
        defer {
            creationState.condition.unlock()
        }
        return creationState.activeCreationMode == .speculative
    }

    static func hasPrewarmedSession(for configuration: NativeRimeConfiguration) -> Bool {
        creationState.condition.lock()
        defer {
            creationState.condition.unlock()
        }
        guard let cached = creationState.prewarmedSession else {
            return false
        }
        return cached.configuration == configuration
    }

    static func prewarmMetricsForTesting() -> (sessionCreateCalls: Int, prewarmCacheHits: Int, hasCachedSession: Bool) {
        creationState.condition.lock()
        defer {
            creationState.condition.unlock()
        }
        return (
            creationState.sessionCreateCalls,
            creationState.prewarmCacheHits,
            creationState.prewarmedSession != nil
        )
    }

    static func clearPrewarmedSessionForShutdown() {
        var staleBox: PrewarmedSessionBox?
        creationState.condition.lock()
        while creationState.activeCreationMode != nil {
            creationState.condition.wait()
        }
        staleBox = creationState.prewarmedSession
        creationState.prewarmedSession = nil
        creationState.foregroundCreationRequested = false
        creationState.condition.unlock()
        staleBox?.destroyIfUnclaimed()
    }

    static func resetPrewarmStateForTesting() {
        var staleBox: PrewarmedSessionBox?
        creationState.condition.lock()
        while creationState.activeCreationMode != nil {
            creationState.condition.wait()
        }
        staleBox = creationState.prewarmedSession
        creationState.prewarmedSession = nil
        creationState.foregroundCreationRequested = false
        creationState.sessionCreateCalls = 0
        creationState.prewarmCacheHits = 0
        creationState.condition.unlock()
        staleBox?.destroyIfUnclaimed()
    }

    static func withSessionPointerHooksForTesting<T>(
        create: @escaping @Sendable (NativeRimeConfiguration) -> OpaquePointer?,
        destroy: @escaping @Sendable (OpaquePointer) -> Void,
        isAlive: (@Sendable (OpaquePointer) -> Bool)? = nil,
        body: () throws -> T
    ) rethrows -> T {
        resetPrewarmStateForTesting()
        creationState.condition.lock()
        creationState.sessionPointerFactoryOverride = create
        creationState.sessionPointerDestroyerOverride = destroy
        creationState.sessionPointerLivenessOverride = isAlive ?? { _ in true }
        creationState.condition.unlock()
        defer {
            var staleBox: PrewarmedSessionBox?
            creationState.condition.lock()
            while creationState.activeCreationMode != nil {
                creationState.condition.wait()
            }
            staleBox = creationState.prewarmedSession
            creationState.prewarmedSession = nil
            creationState.foregroundCreationRequested = false
            creationState.sessionPointerFactoryOverride = nil
            creationState.sessionPointerDestroyerOverride = nil
            creationState.sessionPointerLivenessOverride = nil
            creationState.condition.unlock()
            staleBox?.destroyIfUnclaimed()
        }
        return try body()
    }

    private init(
        session: OpaquePointer,
        sessionPointerDestroyer: (@Sendable (OpaquePointer) -> Void)? = nil,
        sessionPointerIsAlive: (@Sendable (OpaquePointer) -> Bool)? = nil
    ) {
        self.session = session
        self.sessionPointerDestroyer = sessionPointerDestroyer
        self.sessionPointerIsAlive = sessionPointerIsAlive
    }

    private static func isPointerAlive(_ claimed: ClaimedSessionPointer) -> Bool {
        if let isAlive = claimed.isAlive {
            return isAlive(claimed.pointer)
        }
        return ktb_rime_session_is_alive(claimed.pointer)
    }

    private static func destroyClaimedPointer(_ claimed: ClaimedSessionPointer) {
        if let destroyer = claimed.destroyer {
            destroyer(claimed.pointer)
        } else {
            ktb_rime_session_destroy(claimed.pointer)
        }
    }

    private static func evictInvalidatedPrewarmedSessionIfNeeded() {
        var candidate: (configuration: NativeRimeConfiguration, claimed: ClaimedSessionPointer)?
        creationState.condition.lock()
        if let box = creationState.prewarmedSession,
           let claimed = box.takePointer() {
            creationState.prewarmedSession = nil
            candidate = (box.configuration, claimed)
        }
        creationState.condition.unlock()
        guard let candidate else {
            return
        }
        if !isPointerAlive(candidate.claimed) {
            destroyClaimedPointer(candidate.claimed)
            return
        }
        var duplicateToDestroy: ClaimedSessionPointer?
        creationState.condition.lock()
        if creationState.prewarmedSession == nil {
            creationState.prewarmedSession = PrewarmedSessionBox(
                configuration: candidate.configuration,
                claimed: candidate.claimed
            )
        } else {
            duplicateToDestroy = candidate.claimed
        }
        creationState.condition.unlock()
        if let duplicateToDestroy {
            destroyClaimedPointer(duplicateToDestroy)
        }
    }

    private static func acquireSessionPointer(
        configuration: NativeRimeConfiguration,
        fileManager: FileManager,
        lockMode: CreationLockMode,
        foregroundMayPreemptSpeculative: Bool
    ) -> PointerAcquisitionResult {
        if let fastResult = claimOrInspectPrewarmedBeforeDirectorySetup(
            lockMode: lockMode,
            configuration: configuration
        ) {
            return fastResult
        }

        slotLoop: while true {
            switch acquireCreationSlot(
                lockMode,
                configuration: configuration,
                foregroundMayPreemptSpeculative: foregroundMayPreemptSpeculative
            ) {
            case .acquired:
                break slotLoop
            case .reusedPrewarmed(let claimed):
                if isPointerAlive(claimed) {
                    recordPrewarmCacheHit()
                    return .acquired(claimed)
                }
                destroyClaimedPointer(claimed)
                continue slotLoop
            case .alreadyPrewarmed:
                return .cachedForPrewarm
            case .preemptedBySpeculativePrewarm:
                return .preemptedBySpeculativePrewarm
            case .unavailable:
                return .failed
            }
        }

        var createdBoxForPrewarmCache: PrewarmedSessionBox?
        var replacedPrewarmedBox: PrewarmedSessionBox?
        var discardedPrewarmedBox: PrewarmedSessionBox?
        defer {
            releaseCreationSlot(
                lockMode,
                configuration: configuration,
                createdPrewarmedBox: createdBoxForPrewarmCache,
                replacedPrewarmedBox: &replacedPrewarmedBox,
                discardedPrewarmedBox: &discardedPrewarmedBox
            )
            replacedPrewarmedBox?.destroyIfUnclaimed()
            discardedPrewarmedBox?.destroyIfUnclaimed()
        }

        do {
            try fileManager.createDirectory(at: configuration.userDataURL, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: configuration.logURL, withIntermediateDirectories: true)
        } catch {
            return .failed
        }

        let (factoryOverride, destroyerOverride, livenessOverride) = currentSessionPointerHooks()
        let pointer: OpaquePointer?
        if let factoryOverride {
            pointer = factoryOverride(configuration)
        } else {
            pointer = ktb_rime_session_create(
                configuration.libraryURL.path,
                configuration.sharedDataURL.path,
                configuration.userDataURL.path,
                configuration.logURL.path,
                configuration.distributionVersion,
                configuration.appName,
                configuration.schemaID
            )
        }
        guard let pointer else {
            return .failed
        }
        recordSessionCreated()
        let claimed = ClaimedSessionPointer(
            pointer: pointer,
            destroyer: destroyerOverride,
            isAlive: livenessOverride
        )
        if lockMode == .speculative {
            createdBoxForPrewarmCache = PrewarmedSessionBox(
                configuration: configuration,
                claimed: claimed
            )
            return .cachedForPrewarm
        }
        return .acquired(claimed)
    }

    private static func claimOrInspectPrewarmedBeforeDirectorySetup(
        lockMode: CreationLockMode,
        configuration: NativeRimeConfiguration
    ) -> PointerAcquisitionResult? {
        switch lockMode {
        case .blocking:
            creationState.condition.lock()
            let claimed = takePrewarmedPointerLocked(matching: configuration)
            creationState.condition.unlock()
            guard let claimed else {
                return nil
            }
            if isPointerAlive(claimed) {
                recordPrewarmCacheHit()
                return .acquired(claimed)
            }
            destroyClaimedPointer(claimed)
            return nil
        case .speculative:
            creationState.condition.lock()
            defer {
                creationState.condition.unlock()
            }
            guard let cached = creationState.prewarmedSession,
                  cached.configuration == configuration else {
                return nil
            }
            return .cachedForPrewarm
        }
    }

    private static func currentSessionPointerHooks() -> (
        factory: (@Sendable (NativeRimeConfiguration) -> OpaquePointer?)?,
        destroyer: (@Sendable (OpaquePointer) -> Void)?,
        isAlive: (@Sendable (OpaquePointer) -> Bool)?
    ) {
        creationState.condition.lock()
        defer {
            creationState.condition.unlock()
        }
        return (
            creationState.sessionPointerFactoryOverride,
            creationState.sessionPointerDestroyerOverride,
            creationState.sessionPointerLivenessOverride
        )
    }

    private static func recordSessionCreated() {
        creationState.condition.lock()
        creationState.sessionCreateCalls += 1
        creationState.condition.unlock()
    }

    private static func recordPrewarmCacheHit() {
        creationState.condition.lock()
        creationState.prewarmCacheHits += 1
        creationState.condition.unlock()
    }

    private static func acquireCreationSlot(
        _ mode: CreationLockMode,
        configuration: NativeRimeConfiguration,
        foregroundMayPreemptSpeculative: Bool
    ) -> CreationSlotAcquireResult {
        creationState.condition.lock()
        defer {
            creationState.condition.unlock()
        }

        switch mode {
        case .speculative:
            if let cached = creationState.prewarmedSession,
               cached.configuration == configuration {
                return .alreadyPrewarmed
            }
            guard creationState.activeCreationMode == nil,
                  !creationState.foregroundCreationRequested else {
                return .unavailable
            }
            creationState.activeCreationMode = .speculative
            return .acquired
        case .blocking:
            if let prewarmed = takePrewarmedPointerLocked(matching: configuration) {
                return .reusedPrewarmed(prewarmed)
            }
            if foregroundMayPreemptSpeculative,
               creationState.activeCreationMode == .speculative {
                creationState.foregroundCreationRequested = true
                return .preemptedBySpeculativePrewarm
            }
            while creationState.activeCreationMode != nil {
                creationState.condition.wait()
            }
            if let prewarmed = takePrewarmedPointerLocked(matching: configuration) {
                return .reusedPrewarmed(prewarmed)
            }
            creationState.foregroundCreationRequested = false
            creationState.activeCreationMode = .blocking
            return .acquired
        }
    }

    private static func takePrewarmedPointerLocked(
        matching configuration: NativeRimeConfiguration
    ) -> ClaimedSessionPointer? {
        guard let cached = creationState.prewarmedSession,
              cached.configuration == configuration,
              let claimed = cached.takePointer() else {
            return nil
        }
        creationState.prewarmedSession = nil
        creationState.foregroundCreationRequested = false
        return claimed
    }

    private static func releaseCreationSlot(
        _ mode: CreationLockMode,
        configuration: NativeRimeConfiguration,
        createdPrewarmedBox: PrewarmedSessionBox?,
        replacedPrewarmedBox: inout PrewarmedSessionBox?,
        discardedPrewarmedBox: inout PrewarmedSessionBox?
    ) {
        creationState.condition.lock()
        if mode == .speculative,
           let createdPrewarmedBox {
            if creationState.prewarmedSession == nil || creationState.prewarmedSession?.configuration != configuration {
                replacedPrewarmedBox = creationState.prewarmedSession
                creationState.prewarmedSession = createdPrewarmedBox
            } else {
                discardedPrewarmedBox = createdPrewarmedBox
            }
        }
        creationState.activeCreationMode = nil
        if mode == .blocking || mode == .speculative {
            creationState.foregroundCreationRequested = false
        }
        creationState.condition.broadcast()
        creationState.condition.unlock()
    }

    deinit {
        Self.destroyClaimedPointer(
            ClaimedSessionPointer(
                pointer: session,
                destroyer: sessionPointerDestroyer,
                isAlive: sessionPointerIsAlive
            )
        )
    }

    var isAlive: Bool {
        if let sessionPointerIsAlive {
            return sessionPointerIsAlive(session)
        }
        return ktb_rime_session_is_alive(session)
    }

    func reset() {
        ktb_rime_clear_composition(session)
    }

    func synchronizeInputMode(_ state: InputModeState) -> Bool {
        let options = RimeSessionModeOptions(state: state)
        var didApplyAllOptions = true
        for option in options.namedValues {
            if !setOption(option.name, value: option.value) {
                didApplyAllOptions = false
            }
        }
        return didApplyAllOptions
    }

    func setOption(_ name: String, value: Bool) -> Bool {
        name.withCString { ktb_rime_set_option(session, $0, value) }
    }

    func optionValue(_ name: String) -> Bool? {
        var value = false
        let didRead = name.withCString { ktb_rime_get_option(session, $0, &value) }
        return didRead ? value : nil
    }

    func snapshot() -> ConversionEngineSnapshot {
        guard let context = ktb_rime_copy_context(session) else {
            return ConversionEngineSnapshot(engineName: "rime-native")
        }
        defer {
            ktb_rime_context_snapshot_free(context)
        }

        let rawInput = context.pointee.raw_input.map { String(cString: $0) } ?? ""
        let preedit = context.pointee.preedit.map { String(cString: $0) } ?? ""
        let commitTextPreview = context.pointee.commit_text_preview.map { String(cString: $0) } ?? ""
        let candidateCount = Int(context.pointee.candidate_count)
        let rawHighlightedIndex = Int(context.pointee.highlighted_candidate_index)
        var rawCandidates: [(text: String, comment: String?, nativeIndex: Int)] = []
        if let candidatePointer = context.pointee.candidates, candidateCount > 0 {
            rawCandidates.reserveCapacity(candidateCount)
            for index in 0..<candidateCount {
                let candidate = candidatePointer[index]
                let text = candidate.text.map { String(cString: $0) } ?? ""
                let comment = candidate.comment.map { String(cString: $0) }
                rawCandidates.append((text: text, comment: comment, nativeIndex: Int(candidate.index)))
            }
        }
        let mapped = Self.mapSnapshotCandidates(rawCandidates, rawHighlightedIndex: rawHighlightedIndex)
        return ConversionEngineSnapshot(
            rawInput: rawInput,
            preedit: preedit,
            commitTextPreview: commitTextPreview,
            candidates: mapped.candidates,
            highlightedIndex: mapped.highlightedIndex,
            pageSize: Int(context.pointee.page_size),
            pageNumber: Int(context.pointee.page_no),
            isLastPage: context.pointee.is_last_page,
            engineName: "rime-native"
        )
    }

    static func mapSnapshotCandidates(
        _ rawCandidates: [(text: String, comment: String?, nativeIndex: Int)],
        rawHighlightedIndex: Int
    ) -> (candidates: [ConversionEngineCandidate], highlightedIndex: Int) {
        var candidates: [ConversionEngineCandidate] = []
        var mappedHighlightedIndex: Int?
        for (index, candidate) in rawCandidates.enumerated() {
            guard !candidate.text.isEmpty else {
                continue
            }
            let resolvedNativeIndex = candidate.nativeIndex >= 0 ? candidate.nativeIndex : index
            if index == rawHighlightedIndex || resolvedNativeIndex == rawHighlightedIndex {
                mappedHighlightedIndex = mappedHighlightedIndex ?? candidates.count
            }
            candidates.append(
                ConversionEngineCandidate(
                    text: candidate.text,
                    comment: candidate.comment?.isEmpty == true ? nil : candidate.comment,
                    index: resolvedNativeIndex,
                    confidence: 1 - Double(index) * 0.01,
                    source: "rime-native"
                )
            )
        }
        return (candidates, mappedHighlightedIndex ?? 0)
    }

    func process(_ key: ConversionEngineKey) -> ConversionEngineResult {
        let handled: Bool
        switch key {
        case .text(let text):
            handled = processText(text)
        case .space:
            handled = ktb_rime_process_key(session, 0x20, 0)
        case .deleteBackward:
            handled = ktb_rime_process_key(session, 0xff08, 0)
        case .selectCandidateOnCurrentPage(let index):
            handled = ktb_rime_select_candidate_on_current_page(session, max(0, index))
        case .selectCandidate(let index):
            handled = ktb_rime_select_candidate(session, max(0, index))
        case .highlightCandidateOnCurrentPage(let index):
            handled = ktb_rime_highlight_candidate_on_current_page(session, max(0, index))
        case .pageUp:
            handled = ktb_rime_change_page(session, true)
        case .pageDown:
            handled = ktb_rime_change_page(session, false)
        case .commitComposition:
            handled = ktb_rime_commit_composition(session)
        }
        let commitText = consumeCommit()
        let snapshot = snapshot()
        return ConversionEngineResult(
            handled: handled || commitText != nil,
            commitText: commitText,
            snapshot: snapshot
        )
    }

    private func processText(_ text: String) -> Bool {
        guard !text.isEmpty,
              text.unicodeScalars.allSatisfy({ (0x20...0x7e).contains($0.value) }) else {
            return false
        }
        var handled = false
        for scalar in text.unicodeScalars {
            handled = ktb_rime_process_key(session, Int32(scalar.value), 0) || handled
        }
        return handled
    }

    private func consumeCommit() -> String? {
        guard let commit = ktb_rime_copy_commit(session) else {
            return nil
        }
        defer {
            ktb_rime_string_free(commit)
        }
        let text = String(cString: commit)
        return text.isEmpty ? nil : text
    }

    func syncUserData() -> Bool {
        let synced = ktb_rime_sync_user_data(session)
        Self.evictInvalidatedPrewarmedSessionIfNeeded()
        return synced
    }

    func userDataDirectory() -> URL? {
        guard let path = ktb_rime_copy_user_data_dir(session) else {
            return nil
        }
        defer {
            ktb_rime_string_free(path)
        }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    func userDataSyncDirectory() -> URL? {
        guard let path = ktb_rime_copy_user_data_sync_dir(session) else {
            return nil
        }
        defer {
            ktb_rime_string_free(path)
        }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    func currentSchemaID() -> String? {
        guard let schemaID = ktb_rime_copy_current_schema(session) else {
            return nil
        }
        defer {
            ktb_rime_string_free(schemaID)
        }
        let value = String(cString: schemaID).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func userDictionaryName(schemaID: String) -> String? {
        guard let name = schemaID.withCString({ ktb_rime_copy_schema_user_dict(session, $0) }) else {
            return nil
        }
        defer {
            ktb_rime_string_free(name)
        }
        let value = String(cString: name).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

struct RimeSessionModeOptions: Sendable, Equatable {
    var asciiMode: Bool
    var asciiPunct: Bool
    var fullShape: Bool

    init(state: InputModeState) {
        self.asciiMode = state.textMode == .ascii
        self.asciiPunct = state.punctuationMode == .english
        self.fullShape = state.symbolWidth == .fullWidth
    }

    var namedValues: [(name: String, value: Bool)] {
        [
            ("ascii_mode", asciiMode),
            ("ascii_punct", asciiPunct),
            ("full_shape", fullShape)
        ]
    }
}

public enum RimeUserDBTextSnapshotProviderError: Error, Equatable {
    case unavailable
    case syncFailed
    case snapshotNotFound(schemaID: String)
}

enum RimeUserDBSnapshotLocation: Sendable, Equatable {
    case unsupported
    case notFound
    case found(URL)
}

protocol RimeUserDBTextSnapshotLocating: Sendable {
    func locateUserDBTextSnapshot(schemaID: String) async -> RimeUserDBSnapshotLocation
}

protocol RimeUserDBTextSnapshotSyncing: Sendable {
    func syncedUserDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot
}

protocol RimeUserDBTextSnapshotSyncScheduling: Sendable {
    func shouldSyncUserDBTextSnapshot(schemaID: String, locatedURL: URL?) async -> Bool
}

public actor RimeUserDBTextSnapshotProvider: RimeUserDBTextSnapshotProviding, RimeUserDBTextSnapshotLocating, RimeUserDBTextSnapshotSyncing {
    private let configuration: NativeRimeConfiguration?
    private let fileManager: FileManager
    private let locator: RimeUserDBSnapshotLocator
    private let customSessionFactory: (@Sendable (NativeRimeConfiguration) -> (any RimeUserDBSnapshotSession)?)?

    public init(
        configuration: NativeRimeConfiguration? = NativeRimeConfiguration.defaultConfiguration(),
        fileManager: FileManager = .default
    ) {
        self.configuration = configuration
        self.fileManager = fileManager
        self.locator = RimeUserDBSnapshotLocator(fileManager: fileManager)
        self.customSessionFactory = nil
    }

    init(
        configuration: NativeRimeConfiguration?,
        fileManager: FileManager = .default,
        sessionFactory: @escaping @Sendable (NativeRimeConfiguration) -> (any RimeUserDBSnapshotSession)?
    ) {
        self.configuration = configuration
        self.fileManager = fileManager
        self.locator = RimeUserDBSnapshotLocator(fileManager: fileManager)
        self.customSessionFactory = sessionFactory
    }

    func locateUserDBTextSnapshot(schemaID: String) async -> RimeUserDBSnapshotLocation {
        guard customSessionFactory == nil else {
            return .unsupported
        }
        guard let configuration else {
            return .notFound
        }
        let userDataDirectory = configuration.userDataURL
        let syncDirectory = locator.syncDirectory(in: userDataDirectory)
        let roots = snapshotSearchRoots(
            syncDirectory: syncDirectory,
            userDataDirectory: userDataDirectory
        )
        let userDictionaryName = locator.userDictionaryName(
            schemaID: schemaID,
            userDataDirectory: userDataDirectory,
            sharedDataDirectory: configuration.sharedDataURL
        ) ?? schemaID
        guard let url = locator.findUserDBTextSnapshot(userDBName: userDictionaryName, roots: roots) else {
            return .notFound
        }
        return .found(url)
    }

    public func userDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        try await loadUserDBTextSnapshot(schemaID: schemaID, syncBeforeRead: false)
    }

    public func syncedUserDBTextSnapshot(schemaID: String) async throws -> RimeUserDBTextSnapshot {
        try await loadUserDBTextSnapshot(schemaID: schemaID, syncBeforeRead: true)
    }

    private func loadUserDBTextSnapshot(
        schemaID: String,
        syncBeforeRead: Bool
    ) async throws -> RimeUserDBTextSnapshot {
        guard let configuration else {
            throw RimeUserDBTextSnapshotProviderError.unavailable
        }
        let syncSucceeded: Bool
        let roots: [URL]
        let userDictionaryName: String
        if let customSessionFactory {
            guard let session = customSessionFactory(configuration) else {
                throw RimeUserDBTextSnapshotProviderError.unavailable
            }
            syncSucceeded = syncBeforeRead
                ? (session as? any RimeUserDBMaintenanceSession)?.syncUserData() ?? false
                : true
            roots = snapshotSearchRoots(
                syncDirectory: session.userDataSyncDirectory(),
                userDataDirectory: session.userDataDirectory() ?? configuration.userDataURL
            )
            userDictionaryName = session.userDictionaryName(schemaID: schemaID) ?? schemaID
        } else if syncBeforeRead {
            guard let session = NativeRimeSession(configuration: configuration, fileManager: fileManager) else {
                throw RimeUserDBTextSnapshotProviderError.unavailable
            }
            syncSucceeded = session.syncUserData()
            roots = snapshotSearchRoots(
                syncDirectory: session.userDataSyncDirectory(),
                userDataDirectory: session.userDataDirectory() ?? configuration.userDataURL
            )
            userDictionaryName = session.userDictionaryName(schemaID: schemaID) ?? schemaID
        } else {
            syncSucceeded = true
            let userDataDirectory = configuration.userDataURL
            let syncDirectory = locator.syncDirectory(in: userDataDirectory)
            roots = snapshotSearchRoots(
                syncDirectory: syncDirectory,
                userDataDirectory: userDataDirectory
            )
            userDictionaryName = locator.userDictionaryName(
                schemaID: schemaID,
                userDataDirectory: userDataDirectory,
                sharedDataDirectory: configuration.sharedDataURL
            ) ?? schemaID
        }
        guard let snapshotURL = locator.findUserDBTextSnapshot(userDBName: userDictionaryName, roots: roots) else {
            if !syncSucceeded {
                throw RimeUserDBTextSnapshotProviderError.syncFailed
            }
            throw RimeUserDBTextSnapshotProviderError.snapshotNotFound(schemaID: schemaID)
        }
        let attributes = try? fileManager.attributesOfItem(atPath: snapshotURL.path)
        let modifiedAt = attributes?[.modificationDate] as? Date
        let content = try String(contentsOf: snapshotURL, encoding: .utf8)
        return RimeUserDBTextSnapshot(
            schemaID: schemaID,
            fileURL: snapshotURL,
            modifiedAt: modifiedAt,
            content: content
        )
    }

    private func snapshotSearchRoots(syncDirectory: URL?, userDataDirectory: URL) -> [URL] {
        locator.snapshotSearchRoots(syncDirectory: syncDirectory, userDataDirectory: userDataDirectory)
    }
}

struct RimeUserDBSnapshotLocator: @unchecked Sendable {
    var fileManager: FileManager

    func snapshotSearchRoots(syncDirectory: URL?, userDataDirectory: URL) -> [URL] {
        let installationID = installationID(in: userDataDirectory)
        let syncUnderUserData = userDataDirectory.appendingPathComponent("sync", isDirectory: true)
        var roots: [URL] = []
        if let syncDirectory, let installationID {
            roots.append(syncDirectory.appendingPathComponent(installationID, isDirectory: true))
        }
        if let installationID {
            roots.append(syncUnderUserData.appendingPathComponent(installationID, isDirectory: true))
        }
        if let syncDirectory {
            roots.append(syncDirectory)
        }
        roots.append(syncUnderUserData)
        roots.append(userDataDirectory)
        var seen = Set<String>()
        return roots.filter { root in
            let path = root.standardizedFileURL.path
            guard !seen.contains(path) else {
                return false
            }
            seen.insert(path)
            return fileManager.fileExists(atPath: path)
        }
    }

    func findUserDBTextSnapshot(userDBName: String, roots: [URL]) -> URL? {
        let filename = "\(userDBName).userdb.txt"
        var visitedRoots = Set<String>()
        for (rootIndex, root) in roots.enumerated() {
            let standardizedRoot = root.standardizedFileURL
            let resolvedRootPath = standardizedRoot.resolvingSymlinksInPath().path
            guard visitedRoots.insert(resolvedRootPath).inserted else {
                continue
            }
            let direct = standardizedRoot.appendingPathComponent(filename, isDirectory: false)
            if (try? direct.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                return direct
            }
            var candidates: [SnapshotCandidate] = []
            var seen = Set<String>()
            guard let enumerator = fileManager.enumerator(
                at: standardizedRoot,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for case let url as URL in enumerator {
                let resourceValues = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .contentModificationDateKey])
                if resourceValues?.isDirectory == true {
                    let resolvedDirPath = url.standardizedFileURL.resolvingSymlinksInPath().path
                    if visitedRoots.contains(resolvedDirPath) {
                        enumerator.skipDescendants()
                    }
                    continue
                }
                guard url.lastPathComponent == filename,
                      resourceValues?.isRegularFile == true else {
                    continue
                }
                appendCandidate(
                    url,
                    rootIndex: rootIndex,
                    isDirect: false,
                    modifiedAt: resourceValues?.contentModificationDate,
                    candidates: &candidates,
                    seen: &seen
                )
            }
            if let best = candidates.min() {
                return best.url
            }
        }
        return nil
    }

    func installationID(in userDataDirectory: URL) -> String? {
        installationScalarValue(forKey: "installation_id", in: userDataDirectory)
    }

    func syncDirectory(in userDataDirectory: URL) -> URL? {
        guard let rawValue = installationScalarValue(forKey: "sync_dir", in: userDataDirectory) else {
            return nil
        }
        let expanded = (rawValue as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        return userDataDirectory.appendingPathComponent(expanded, isDirectory: true).standardizedFileURL
    }

    func userDictionaryName(
        schemaID: String,
        userDataDirectory: URL,
        sharedDataDirectory: URL
    ) -> String? {
        guard !schemaID.isEmpty else {
            return nil
        }
        let candidates = [
            userDataDirectory.appendingPathComponent("build/\(schemaID).schema.yaml", isDirectory: false),
            userDataDirectory.appendingPathComponent("\(schemaID).schema.yaml", isDirectory: false),
            sharedDataDirectory.appendingPathComponent("build/\(schemaID).schema.yaml", isDirectory: false),
            sharedDataDirectory.appendingPathComponent("\(schemaID).schema.yaml", isDirectory: false)
        ]
        for candidateURL in candidates {
            guard let content = try? String(contentsOf: candidateURL, encoding: .utf8),
                  let dictName = Self.parseTranslatorDictionaryName(from: content) else {
                continue
            }
            return dictName
        }
        return nil
    }

    private func installationScalarValue(forKey key: String, in userDataDirectory: URL) -> String? {
        let installationURL = userDataDirectory.appendingPathComponent("installation.yaml", isDirectory: false)
        guard let content = try? String(contentsOf: installationURL, encoding: .utf8) else {
            return nil
        }
        let prefix = "\(key):"
        for line in content.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.hasPrefix("#"),
                  trimmed.hasPrefix(prefix),
                  let separator = trimmed.firstIndex(of: ":") else {
                continue
            }
            let candidateKey = trimmed[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
            guard candidateKey == key else {
                continue
            }
            return Self.parseYAMLScalar(from: trimmed[trimmed.index(after: separator)...])
        }
        return nil
    }

    private static func parseTranslatorDictionaryName(from content: String) -> String? {
        var inTranslatorSection = false
        var translatorIndent = 0
        var directChildIndent: Int?
        var userDict: String?
        var dictionary: String?

        for line in content.split(whereSeparator: \.isNewline) {
            let trimmedLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedLine.isEmpty, !trimmedLine.hasPrefix("#") else {
                continue
            }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            if !inTranslatorSection {
                let header = line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespacesAndNewlines)
                if indent == 0, header == "translator:" {
                    inTranslatorSection = true
                    translatorIndent = indent
                    directChildIndent = nil
                }
                continue
            }
            if indent <= translatorIndent {
                break
            }
            if directChildIndent == nil {
                directChildIndent = indent
            }
            guard indent == directChildIndent else {
                continue
            }
            guard let separator = trimmedLine.firstIndex(of: ":") else {
                continue
            }
            let key = trimmedLine[..<separator].trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = Self.parseYAMLScalar(from: trimmedLine[trimmedLine.index(after: separator)...]) else {
                continue
            }
            if key == "user_dict" {
                userDict = value
            } else if key == "dictionary" {
                dictionary = value
            }
        }
        return userDict ?? dictionary
    }

    private static func parseYAMLScalar(from rawSlice: Substring) -> String? {
        let trimmed = rawSlice.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else {
            return nil
        }
        if first == "\"" {
            var result = ""
            var escaping = false
            for character in trimmed.dropFirst() {
                if escaping {
                    switch character {
                    case "n":
                        result.append("\n")
                    case "r":
                        result.append("\r")
                    case "t":
                        result.append("\t")
                    default:
                        result.append(character)
                    }
                    escaping = false
                    continue
                }
                if character == "\\" {
                    escaping = true
                    continue
                }
                if character == "\"" {
                    return result.isEmpty ? nil : result
                }
                result.append(character)
            }
            let fallback = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return fallback.isEmpty ? nil : fallback
        }
        if first == "'" {
            var result = ""
            let characters = Array(trimmed.dropFirst())
            var index = 0
            while index < characters.count {
                let character = characters[index]
                if character == "'" {
                    if index + 1 < characters.count, characters[index + 1] == "'" {
                        result.append("'")
                        index += 2
                        continue
                    }
                    return result.isEmpty ? nil : result
                }
                result.append(character)
                index += 1
            }
            let fallback = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            return fallback.isEmpty ? nil : fallback
        }
        var result = ""
        var previousWasWhitespace = true
        for character in trimmed {
            if character == "#", previousWasWhitespace {
                break
            }
            previousWasWhitespace = character == " " || character == "\t"
            result.append(character)
        }
        let cleaned = result.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private func appendCandidate(
        _ url: URL,
        rootIndex: Int,
        isDirect: Bool,
        modifiedAt: Date?,
        candidates: inout [SnapshotCandidate],
        seen: inout Set<String>
    ) {
        let standardizedURL = url.standardizedFileURL
        guard !seen.contains(standardizedURL.path) else {
            return
        }
        seen.insert(standardizedURL.path)
        let resolvedModifiedAt = modifiedAt
            ?? (try? standardizedURL.resourceValues(forKeys: [.contentModificationDateKey]))
                .flatMap(\.contentModificationDate)
        candidates.append(
            SnapshotCandidate(
                url: standardizedURL,
                rootIndex: rootIndex,
                isDirect: isDirect,
                modifiedAt: resolvedModifiedAt
            )
        )
    }

    private struct SnapshotCandidate: Comparable {
        var url: URL
        var rootIndex: Int
        var isDirect: Bool
        var modifiedAt: Date?

        static func < (lhs: SnapshotCandidate, rhs: SnapshotCandidate) -> Bool {
            if lhs.rootIndex != rhs.rootIndex {
                return lhs.rootIndex < rhs.rootIndex
            }
            if lhs.isDirect != rhs.isDirect {
                return lhs.isDirect && !rhs.isDirect
            }
            switch (lhs.modifiedAt, rhs.modifiedAt) {
            case (.some(let lhsDate), .some(let rhsDate)) where lhsDate != rhsDate:
                return lhsDate > rhsDate
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                return lhs.url.path < rhs.url.path
            }
        }
    }
}

struct RimeAIRecommendationContext: Sendable, Equatable {
    var lockedPrefix: String?
    var unresolvedRawInput: String
    var unresolvedPreedit: String?
    var candidateHints: [AICandidateHint]
}

extension ConversionEngineSnapshot {
    func aiRecommendationContext(
        originalRawInput: String,
        maxHints: Int = 5
    ) -> RimeAIRecommendationContext {
        var hints: [AICandidateHint] = []
        var seenHintTexts: Set<String> = []
        let limit = max(0, maxHints)
        for (offset, candidate) in candidates.enumerated() {
            guard hints.count < limit else {
                break
            }
            let text = candidate.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, seenHintTexts.insert(text).inserted else {
                continue
            }
            hints.append(
                AICandidateHint(
                    text: text,
                    nativeIndex: candidate.index,
                    pageNumber: pageNumber,
                    isHighlighted: offset == highlightedIndex,
                    comment: candidate.comment
                )
            )
        }

        let trimmedPreedit = preedit.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRawPrintableASCII = !originalRawInput.isEmpty
            && originalRawInput.unicodeScalars.allSatisfy { (0x20...0x7e).contains($0.value) }
        if isRawPrintableASCII,
           !trimmedPreedit.isEmpty,
           let lastNonASCIIIndex = trimmedPreedit.lastIndex(where: { character in
               character.unicodeScalars.contains { !$0.isASCII }
           }) {
            let confirmedPrefix = String(trimmedPreedit[...lastNonASCIIIndex])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let afterNonASCII = trimmedPreedit.index(after: lastNonASCIIIndex)
            let trailingPreedit = String(trimmedPreedit[afterNonASCII...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let trailingIsASCII = !trailingPreedit.isEmpty
                && trailingPreedit.unicodeScalars.allSatisfy { $0.isASCII }
            if !confirmedPrefix.isEmpty, trailingIsASCII {
                let unresolvedRaw = trailingPreedit.filter { !$0.isWhitespace }
                return RimeAIRecommendationContext(
                    lockedPrefix: confirmedPrefix,
                    unresolvedRawInput: unresolvedRaw.isEmpty ? originalRawInput : unresolvedRaw,
                    unresolvedPreedit: trailingPreedit,
                    candidateHints: hints
                )
            }
        }

        return RimeAIRecommendationContext(
            lockedPrefix: nil,
            unresolvedRawInput: originalRawInput,
            unresolvedPreedit: trimmedPreedit.isEmpty ? nil : trimmedPreedit,
            candidateHints: hints
        )
    }

    func suggestionResponse(originalRawInput: String) -> SuggestionResponse? {
        guard !candidates.isEmpty else {
            return nil
        }
        let prefixCandidates = candidates.map { candidate in
            CorrectionCandidate(
                text: candidate.text,
                source: ConversionCandidateSource.encode(candidate.source, nativeIndex: candidate.index),
                confidence: candidate.confidence,
                correctionLevel: .contextual,
                protectedRanges: [],
                rawRange: TextRange(start: 0, length: originalRawInput.count)
            )
        }
        return SuggestionResponse(
            prefixCandidates: prefixCandidates,
            latencyMs: 0
        )
    }
}
