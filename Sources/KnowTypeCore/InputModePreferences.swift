import Foundation

public enum InputTextMode: String, Codable, Sendable, Equatable, CaseIterable {
    case chinese
    case ascii

    public mutating func toggle() {
        self = toggled
    }

    public var toggled: InputTextMode {
        switch self {
        case .chinese:
            return .ascii
        case .ascii:
            return .chinese
        }
    }
}

public enum InputSymbolMode: String, Codable, Sendable, Equatable, CaseIterable {
    case chinese
    case english

    public mutating func toggle() {
        self = toggled
    }

    public var toggled: InputSymbolMode {
        switch self {
        case .chinese:
            return .english
        case .english:
            return .chinese
        }
    }
}

public enum InputSymbolWidth: String, Codable, Sendable, Equatable, CaseIterable {
    case halfWidth
    case fullWidth

    public mutating func toggle() {
        self = toggled
    }

    public var toggled: InputSymbolWidth {
        switch self {
        case .halfWidth:
            return .fullWidth
        case .fullWidth:
            return .halfWidth
        }
    }
}

public struct InputModeState: Codable, Sendable, Equatable {
    public var textMode: InputTextMode
    public var punctuationMode: InputSymbolMode
    public var symbolWidth: InputSymbolWidth

    public init(
        textMode: InputTextMode = .chinese,
        punctuationMode: InputSymbolMode = .chinese,
        symbolWidth: InputSymbolWidth = .halfWidth
    ) {
        self.textMode = textMode
        self.punctuationMode = punctuationMode
        self.symbolWidth = symbolWidth
    }

    public mutating func togglePunctuationMode() {
        punctuationMode.toggle()
    }

    public mutating func toggleTextMode() {
        textMode.toggle()
    }

    public mutating func toggleSymbolWidth() {
        symbolWidth.toggle()
    }
}

public struct InputModePreferences: Codable, Sendable, Equatable {
    public var globalSymbolWidth: InputSymbolWidth

    public init(globalSymbolWidth: InputSymbolWidth = .halfWidth) {
        self.globalSymbolWidth = globalSymbolWidth
    }

    public static let standard = InputModePreferences()
    public static let didChangeNotification = Notification.Name(
        "com.knowtype.preferences.inputModeDidChange"
    )
}

public protocol InputModePreferenceStore: Sendable {
    func loadPreferences() -> InputModePreferences
    func savePreferences(_ preferences: InputModePreferences) throws
}

public struct UserDefaultsInputModePreferenceStore: InputModePreferenceStore, @unchecked Sendable {
    public static let defaultSuiteName = "com.knowtype.preferences"

    private enum Key {
        static let globalSymbolWidth = "input.global.symbolWidth"
        static let legacyDefaultSymbolWidth = "input.default.symbolWidth"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public static func defaultStore() -> UserDefaultsInputModePreferenceStore {
        UserDefaultsInputModePreferenceStore(
            defaults: UserDefaults(suiteName: defaultSuiteName) ?? .standard
        )
    }

    public func loadPreferences() -> InputModePreferences {
        let standard = InputModePreferences.standard
        let globalSymbolWidth = symbolWidth(forKey: Key.globalSymbolWidth)
            ?? symbolWidth(forKey: Key.legacyDefaultSymbolWidth)
            ?? standard.globalSymbolWidth
        return InputModePreferences(globalSymbolWidth: globalSymbolWidth)
    }

    public func savePreferences(_ preferences: InputModePreferences) throws {
        defaults.set(preferences.globalSymbolWidth.rawValue, forKey: Key.globalSymbolWidth)
    }

    private func symbolWidth(forKey key: String) -> InputSymbolWidth? {
        defaults.string(forKey: key).flatMap(InputSymbolWidth.init(rawValue:))
    }
}
