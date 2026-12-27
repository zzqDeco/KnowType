import Foundation

public enum CandidatePanelLayoutMode: String, Codable, Sendable, Equatable, CaseIterable {
    case adaptive
    case verticalPreferred
}

public struct InputMethodRuntimePreferences: Codable, Sendable, Equatable {
    public static let adaptiveCandidatePageSize = 6
    public static let maximumCandidatePageSize = 9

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

    private enum CodingKeys: String, CodingKey {
        case candidatePageSize
        case candidateLayoutMode
        case cloudContinuationEnabled
    }

    public init(
        candidatePageSize: Int = InputMethodRuntimePreferences.adaptiveCandidatePageSize,
        candidateLayoutMode: CandidatePanelLayoutMode = .adaptive,
        cloudContinuationEnabled: Bool = true
    ) {
        self.candidatePageSize = Self.clampedCandidatePageSize(candidatePageSize)
        self.candidateLayoutMode = candidateLayoutMode
        self.cloudContinuationEnabled = cloudContinuationEnabled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let standard = Self.standard
        let candidatePageSize = try container.decodeIfPresent(Int.self, forKey: .candidatePageSize)
            ?? standard.candidatePageSize
        let candidateLayoutMode = try container.decodeIfPresent(CandidatePanelLayoutMode.self, forKey: .candidateLayoutMode)
            ?? standard.candidateLayoutMode
        let cloudContinuationEnabled = try container.decodeIfPresent(Bool.self, forKey: .cloudContinuationEnabled)
            ?? standard.cloudContinuationEnabled
        self.init(
            candidatePageSize: candidatePageSize,
            candidateLayoutMode: candidateLayoutMode,
            cloudContinuationEnabled: cloudContinuationEnabled
        )
    }

    public static let standard = InputMethodRuntimePreferences()
    public static let didChangeNotification = Notification.Name(
        "com.knowtype.preferences.runtimeDidChange"
    )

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
}

public protocol InputMethodRuntimePreferenceStore: Sendable {
    func loadPreferences() -> InputMethodRuntimePreferences
    func savePreferences(_ preferences: InputMethodRuntimePreferences) throws
}

public struct UserDefaultsInputMethodRuntimePreferenceStore: InputMethodRuntimePreferenceStore, @unchecked Sendable {
    private enum Key {
        static let candidatePageSize = "runtime.candidates.pageSize"
        static let candidateLayoutMode = "runtime.candidates.layoutMode"
        static let cloudContinuationEnabled = "runtime.ai.cloudContinuationEnabled"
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
            candidatePageSize: intValue(forKey: Key.candidatePageSize) ?? standard.candidatePageSize,
            candidateLayoutMode: stringValue(forKey: Key.candidateLayoutMode).flatMap(CandidatePanelLayoutMode.init(rawValue:)) ?? standard.candidateLayoutMode,
            cloudContinuationEnabled: boolValue(forKey: Key.cloudContinuationEnabled) ?? standard.cloudContinuationEnabled
        )
    }

    public func savePreferences(_ preferences: InputMethodRuntimePreferences) throws {
        defaults.set(preferences.candidatePageSize, forKey: Key.candidatePageSize)
        defaults.set(preferences.candidateLayoutMode.rawValue, forKey: Key.candidateLayoutMode)
        defaults.set(preferences.cloudContinuationEnabled, forKey: Key.cloudContinuationEnabled)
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
