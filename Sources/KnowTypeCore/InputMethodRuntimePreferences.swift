import Foundation

public enum CandidatePanelLayoutMode: String, Codable, Sendable, Equatable, CaseIterable {
    case adaptive
    case verticalPreferred
}

public struct InputMethodRuntimePreferences: Codable, Sendable, Equatable {
    public static let adaptiveCandidatePageSize = 6
    public static let maximumCandidatePageSize = 9

    public var inputScheme: TraditionalInputEngine.Scheme
    public var candidatePageSize: Int {
        didSet {
            let clamped = Self.clampedCandidatePageSize(candidatePageSize)
            if candidatePageSize != clamped {
                candidatePageSize = clamped
            }
        }
    }
    public var candidateLayoutMode: CandidatePanelLayoutMode
    public var cloudContinuationEnabled: Bool
    public var localContinuationEnabledWhenNoProvider: Bool
    public var continuationLengthLevel: ContinuationLengthLevel
    public var maxContinuationCandidates: Int {
        didSet {
            let clamped = Self.clampedContinuationCandidateCount(maxContinuationCandidates)
            if maxContinuationCandidates != clamped {
                maxContinuationCandidates = clamped
            }
        }
    }

    private enum CodingKeys: String, CodingKey {
        case inputScheme
        case candidatePageSize
        case candidateLayoutMode
        case cloudContinuationEnabled
        case localContinuationEnabledWhenNoProvider
        case continuationLengthLevel
        case maxContinuationCandidates
    }

    public init(
        inputScheme: TraditionalInputEngine.Scheme = .fullPinyin,
        candidatePageSize: Int = InputMethodRuntimePreferences.adaptiveCandidatePageSize,
        candidateLayoutMode: CandidatePanelLayoutMode = .adaptive,
        cloudContinuationEnabled: Bool = true,
        localContinuationEnabledWhenNoProvider: Bool = true,
        continuationLengthLevel: ContinuationLengthLevel = .medium,
        maxContinuationCandidates: Int = 6
    ) {
        self.inputScheme = inputScheme
        self.candidatePageSize = Self.clampedCandidatePageSize(candidatePageSize)
        self.candidateLayoutMode = candidateLayoutMode
        self.cloudContinuationEnabled = cloudContinuationEnabled
        self.localContinuationEnabledWhenNoProvider = localContinuationEnabledWhenNoProvider
        self.continuationLengthLevel = continuationLengthLevel
        self.maxContinuationCandidates = Self.clampedContinuationCandidateCount(maxContinuationCandidates)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = Self.standard
        let inputScheme = try container.decodeIfPresent(TraditionalInputEngine.Scheme.self, forKey: .inputScheme)
            ?? standard.inputScheme
        let candidatePageSize = try container.decodeIfPresent(Int.self, forKey: .candidatePageSize)
            ?? standard.candidatePageSize
        let candidateLayoutMode = try container.decodeIfPresent(CandidatePanelLayoutMode.self, forKey: .candidateLayoutMode)
            ?? standard.candidateLayoutMode
        let cloudContinuationEnabled = try container.decodeIfPresent(Bool.self, forKey: .cloudContinuationEnabled)
            ?? standard.cloudContinuationEnabled
        let localContinuationEnabledWhenNoProvider = try container.decodeIfPresent(Bool.self, forKey: .localContinuationEnabledWhenNoProvider)
            ?? standard.localContinuationEnabledWhenNoProvider
        let continuationLengthLevel = try container.decodeIfPresent(ContinuationLengthLevel.self, forKey: .continuationLengthLevel)
            ?? standard.continuationLengthLevel
        let maxContinuationCandidates = try container.decodeIfPresent(Int.self, forKey: .maxContinuationCandidates)
            ?? standard.maxContinuationCandidates
        self.init(
            inputScheme: inputScheme,
            candidatePageSize: candidatePageSize,
            candidateLayoutMode: candidateLayoutMode,
            cloudContinuationEnabled: cloudContinuationEnabled,
            localContinuationEnabledWhenNoProvider: localContinuationEnabledWhenNoProvider,
            continuationLengthLevel: continuationLengthLevel,
            maxContinuationCandidates: maxContinuationCandidates
        )
    }

    public static let standard = InputMethodRuntimePreferences()

    public var effectiveCandidatePageSize: Int {
        switch candidateLayoutMode {
        case .adaptive:
            return min(candidatePageSize, Self.adaptiveCandidatePageSize)
        case .verticalPreferred:
            return candidatePageSize
        }
    }

    public static func clampedCandidatePageSize(_ value: Int) -> Int {
        min(max(value, 1), maximumCandidatePageSize)
    }

    public static func clampedContinuationCandidateCount(_ value: Int) -> Int {
        min(max(value, 1), 6)
    }
}

public protocol InputMethodRuntimePreferenceStore: Sendable {
    func loadPreferences() -> InputMethodRuntimePreferences
    func savePreferences(_ preferences: InputMethodRuntimePreferences) throws
}

public struct UserDefaultsInputMethodRuntimePreferenceStore: InputMethodRuntimePreferenceStore, @unchecked Sendable {
    private enum Key {
        static let inputScheme = "runtime.input.scheme"
        static let candidatePageSize = "runtime.candidates.pageSize"
        static let candidateLayoutMode = "runtime.candidates.layoutMode"
        static let cloudContinuationEnabled = "runtime.ai.cloudContinuationEnabled"
        static let localContinuationEnabledWhenNoProvider = "runtime.ai.localContinuationEnabledWhenNoProvider"
        static let continuationLengthLevel = "runtime.ai.continuationLengthLevel"
        static let maxContinuationCandidates = "runtime.ai.maxContinuationCandidates"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public static func defaultStore() -> UserDefaultsInputMethodRuntimePreferenceStore {
        UserDefaultsInputMethodRuntimePreferenceStore(
            defaults: UserDefaults(suiteName: UserDefaultsInputModePreferenceStore.defaultSuiteName) ?? .standard
        )
    }

    public func loadPreferences() -> InputMethodRuntimePreferences {
        let standard = InputMethodRuntimePreferences.standard
        return InputMethodRuntimePreferences(
            inputScheme: stringValue(forKey: Key.inputScheme).flatMap(TraditionalInputEngine.Scheme.init(rawValue:)) ?? standard.inputScheme,
            candidatePageSize: intValue(forKey: Key.candidatePageSize) ?? standard.candidatePageSize,
            candidateLayoutMode: stringValue(forKey: Key.candidateLayoutMode).flatMap(CandidatePanelLayoutMode.init(rawValue:)) ?? standard.candidateLayoutMode,
            cloudContinuationEnabled: boolValue(forKey: Key.cloudContinuationEnabled) ?? standard.cloudContinuationEnabled,
            localContinuationEnabledWhenNoProvider: boolValue(forKey: Key.localContinuationEnabledWhenNoProvider) ?? standard.localContinuationEnabledWhenNoProvider,
            continuationLengthLevel: stringValue(forKey: Key.continuationLengthLevel).flatMap(ContinuationLengthLevel.init(rawValue:)) ?? standard.continuationLengthLevel,
            maxContinuationCandidates: intValue(forKey: Key.maxContinuationCandidates) ?? standard.maxContinuationCandidates
        )
    }

    public func savePreferences(_ preferences: InputMethodRuntimePreferences) throws {
        defaults.set(preferences.inputScheme.rawValue, forKey: Key.inputScheme)
        defaults.set(preferences.candidatePageSize, forKey: Key.candidatePageSize)
        defaults.set(preferences.candidateLayoutMode.rawValue, forKey: Key.candidateLayoutMode)
        defaults.set(preferences.cloudContinuationEnabled, forKey: Key.cloudContinuationEnabled)
        defaults.set(preferences.localContinuationEnabledWhenNoProvider, forKey: Key.localContinuationEnabledWhenNoProvider)
        defaults.set(preferences.continuationLengthLevel.rawValue, forKey: Key.continuationLengthLevel)
        defaults.set(preferences.maxContinuationCandidates, forKey: Key.maxContinuationCandidates)
    }

    private func stringValue(forKey key: String) -> String? {
        defaults.object(forKey: key) as? String
    }

    private func intValue(forKey key: String) -> Int? {
        guard let raw = defaults.object(forKey: key) as? NSNumber else {
            return nil
        }
        let cfValue: CFTypeRef = raw
        guard CFGetTypeID(cfValue) == CFNumberGetTypeID(),
              !CFNumberIsFloatType(raw as CFNumber) else {
            return nil
        }
        return raw.intValue
    }

    private func boolValue(forKey key: String) -> Bool? {
        guard let raw = defaults.object(forKey: key) as? NSNumber else {
            return nil
        }
        let cfValue: CFTypeRef = raw
        guard CFGetTypeID(cfValue) == CFBooleanGetTypeID() else {
            return nil
        }
        return raw.boolValue
    }
}
