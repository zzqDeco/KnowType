import Foundation

public enum KnowTypePreferencePlistLoadResult {
    case loaded([String: Any])
    case missing
}

public enum KnowTypePreferencePlistError: Error, LocalizedError, Equatable {
    case unreadableFile(path: String, reason: String)
    case invalidPropertyList(path: String, reason: String)
    case nonDictionaryRoot(path: String)
    case nonArrayValue(path: String, key: String)
    case missingRequiredDomain(domain: String, path: String)
    case refusedEmptySelectedInputSources(path: String)

    public var errorDescription: String? {
        switch self {
        case let .unreadableFile(path, reason):
            return "Failed to read preference plist at \(path): \(reason)"
        case let .invalidPropertyList(path, reason):
            return "Failed to parse preference plist at \(path): \(reason)"
        case let .nonDictionaryRoot(path):
            return "Preference plist at \(path) does not have a dictionary root."
        case let .nonArrayValue(path, key):
            return "Preference key '\(key)' at \(path) is not an array of dictionaries."
        case let .missingRequiredDomain(domain, path):
            return "Refusing to create missing required preference plist for \(domain) at \(path)."
        case let .refusedEmptySelectedInputSources(path):
            return "Refusing to write empty AppleSelectedInputSources to \(path) because no fallback input source is available."
        }
    }
}

public struct KnowTypeSelectedInputSourcesRepairResult {
    public var entries: [[String: Any]]
    public var removed: Int
    public var added: Int
    public var changed: Bool
    public var refusedEmpty: Bool

    public init(
        entries: [[String: Any]],
        removed: Int,
        added: Int,
        changed: Bool,
        refusedEmpty: Bool
    ) {
        self.entries = entries
        self.removed = removed
        self.added = added
        self.changed = changed
        self.refusedEmpty = refusedEmpty
    }
}

public enum KnowTypePreferencePlistSupport {
    public static func loadDictionary(
        at url: URL,
        fileManager: FileManager = .default
    ) throws -> KnowTypePreferencePlistLoadResult {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            if isMissingFileError(error), !itemExistsWithoutFollowingSymlink(at: url, fileManager: fileManager) {
                return .missing
            }
            throw KnowTypePreferencePlistError.unreadableFile(
                path: url.path,
                reason: error.localizedDescription
            )
        }

        let plist: Any
        do {
            plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            throw KnowTypePreferencePlistError.invalidPropertyList(
                path: url.path,
                reason: error.localizedDescription
            )
        }

        guard let dictionary = plist as? [String: Any] else {
            throw KnowTypePreferencePlistError.nonDictionaryRoot(path: url.path)
        }

        return .loaded(dictionary)
    }

    public static func arrayValue(
        in dictionary: [String: Any],
        key: String,
        url: URL
    ) throws -> [[String: Any]] {
        guard let rawValue = dictionary[key] else {
            return []
        }
        guard let entries = rawValue as? [[String: Any]] else {
            throw KnowTypePreferencePlistError.nonArrayValue(path: url.path, key: key)
        }
        return entries
    }

    public static func preferredLayoutName(for inputSourceID: String) -> String? {
        let prefix = "com.apple.keylayout."
        guard inputSourceID.hasPrefix(prefix) else {
            return nil
        }
        let suffix = String(inputSourceID.dropFirst(prefix.count))
        guard !suffix.isEmpty else {
            return nil
        }
        if suffix == "US" {
            return "U.S."
        }
        return suffix
    }

    public static func fallbackSelectedInputSourceEntry(
        from candidates: [[String: Any]],
        preferredLayoutName: String? = nil,
        excluding isExcluded: ([String: Any]) -> Bool
    ) -> [String: Any]? {
        let eligible = candidates.filter { !isExcluded($0) }
        guard !eligible.isEmpty else {
            return nil
        }

        if let preferredLayoutName, !preferredLayoutName.isEmpty,
           let preferredLayout = eligible.first(where: { entry in
               (entry["InputSourceKind"] as? String) == "Keyboard Layout"
                   && (entry["KeyboardLayout Name"] as? String) == preferredLayoutName
           }) {
            return preferredLayout
        }

        if let layout = eligible.first(where: { entry in
            (entry["InputSourceKind"] as? String) == "Keyboard Layout"
        }) {
            return layout
        }

        if let inputMode = eligible.first(where: { entry in
            (entry["InputSourceKind"] as? String) == "Input Mode"
        }) {
            return inputMode
        }

        return eligible.first { entry in
            guard let kind = entry["InputSourceKind"] as? String else {
                return false
            }
            return !kind.isEmpty && kind != "Keyboard Input Method"
        }
    }

    public static func safeSelectedInputSources(
        currentEntries: [[String: Any]],
        liveSelectedEntries: [[String: Any]] = [],
        historyEntries: [[String: Any]] = [],
        enabledEntries: [[String: Any]] = [],
        preferredLayoutName: String? = nil,
        isExcluded: ([String: Any]) -> Bool
    ) -> KnowTypeSelectedInputSourcesRepairResult {
        var retained: [[String: Any]] = []
        var removed = 0
        for entry in currentEntries {
            if isExcluded(entry) {
                removed += 1
            } else {
                retained.append(entry)
            }
        }

        guard removed > 0 else {
            return KnowTypeSelectedInputSourcesRepairResult(
                entries: currentEntries,
                removed: 0,
                added: 0,
                changed: false,
                refusedEmpty: false
            )
        }

        if !retained.isEmpty {
            return KnowTypeSelectedInputSourcesRepairResult(
                entries: retained,
                removed: removed,
                added: 0,
                changed: !entriesAreEqual(currentEntries, retained),
                refusedEmpty: false
            )
        }

        let liveRetained = liveSelectedEntries.filter { !isExcluded($0) }
        if !liveRetained.isEmpty {
            return KnowTypeSelectedInputSourcesRepairResult(
                entries: liveRetained,
                removed: removed,
                added: liveRetained.count,
                changed: !entriesAreEqual(currentEntries, liveRetained),
                refusedEmpty: false
            )
        }

        if let fallback = fallbackSelectedInputSourceEntry(
            from: historyEntries + enabledEntries,
            preferredLayoutName: preferredLayoutName,
            excluding: isExcluded
        ) {
            let replacement = [fallback]
            return KnowTypeSelectedInputSourcesRepairResult(
                entries: replacement,
                removed: removed,
                added: 1,
                changed: !entriesAreEqual(currentEntries, replacement),
                refusedEmpty: false
            )
        }

        return KnowTypeSelectedInputSourcesRepairResult(
            entries: currentEntries,
            removed: 0,
            added: 0,
            changed: false,
            refusedEmpty: true
        )
    }

    private static func entriesAreEqual(_ lhs: [[String: Any]], _ rhs: [[String: Any]]) -> Bool {
        NSArray(array: lhs).isEqual(NSArray(array: rhs))
    }

    private static func itemExistsWithoutFollowingSymlink(
        at url: URL,
        fileManager: FileManager
    ) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path)) != nil
    }

    private static func isMissingFileError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isMissingFileError(underlying)
        }
        return false
    }
}
