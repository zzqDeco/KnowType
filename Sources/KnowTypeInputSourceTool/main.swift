import Carbon
import Foundation
import KnowTypeInputSourceSupport
import KnowTypeProviders

private let defaultParentID = KnowTypeInputSourceIDs.parent
private let defaultModeID = KnowTypeInputSourceIDs.activeMode
private let defaultLegacyModeIDs = KnowTypeInputSourceIDs.legacyModes
private let defaultFallbackID = KnowTypeInputSourceIDs.fallback
private typealias LSSupport = KnowTypeLaunchServicesSupport
private typealias TISSupport = KnowTypeTISSupport

private enum ExitCode: Int32 {
    case ok = 0
    case usage = 2
    case failure = 1
}

private func usage(_ message: String? = nil, exitCode: ExitCode = .usage) -> Never {
    let stream = exitCode == .ok ? stdout : stderr
    if let message {
        fputs("knowtype-inputsource-tool: \(message)\n", stderr)
    }
    fputs(
        """
        Usage:
          knowtype-inputsource-tool status [--parent-id ID] [--mode-id ID] [--legacy-mode-id ID]
          knowtype-inputsource-tool dump [--bundle-id ID]
          knowtype-inputsource-tool disable [--bundle-id ID]
          knowtype-inputsource-tool inspect-preferences [--bundle-id ID] [--mode-id ID] [--legacy-mode-id ID]
          knowtype-inputsource-tool repair-preferences [--bundle-id ID] [--mode-id ID] [--legacy-mode-id ID] [--include-history] [--include-selected] [--add-active] [--remove-parent-anchor]
          knowtype-inputsource-tool switch-away [--prefix ID_PREFIX] [--fallback-id ID] [--parent-id ID] [--mode-id ID] [--legacy-mode-id ID]
          knowtype-inputsource-tool register --path PATH [--parent-id ID] [--mode-id ID] [--select]
          knowtype-inputsource-tool bootstrap --path PATH [--parent-id ID] [--mode-id ID] [--legacy-mode-id ID] [--select] [--require-selected]
          knowtype-inputsource-tool purge-legacy --path PATH [--parent-id ID] [--mode-id ID] [--legacy-mode-id ID]
          knowtype-inputsource-tool select [--parent-id ID] [--mode-id ID] [--require-selected]
          knowtype-inputsource-tool migrate-provider-profiles
          knowtype-inputsource-tool downgrade-provider-profiles
          knowtype-inputsource-tool rollback-provider-profile-migration --expected-revision REVISION
          knowtype-inputsource-tool check-legacy-provider-storage --path PATH
          knowtype-inputsource-tool write-install-state --path PATH
          knowtype-inputsource-tool write-backup-manifest --path PATH

        This helper performs KnowType Text Input Source diagnostics and legacy
        cleanup through TIS APIs. switch-away can clear stale KnowType selected
        preferences before install so macOS does not relaunch the host.
        Preference inspection is read-only; repair-preferences is an explicit local development cleanup
        for stale selected/history parent rows or .Mode rows in protected input-source preferences.
        Use --add-active only for local cache repair; it writes the required
        parent anchor plus visible .Hans input mode to enabled preferences, while
        history repair keeps KnowType available and selected repair is reserved
        for explicit verified selection. .Mode is treated as legacy cleanup.
        --remove-parent-anchor is an explicit uninstall cleanup mode for removing
        enabled KnowType rows after the bundle is gone.

        """,
        stream
    )
    exit(exitCode.rawValue)
}

private struct Arguments {
    var values: [String]

    mutating func flag(_ name: String) -> Bool {
        guard let index = values.firstIndex(of: name) else {
            return false
        }
        values.remove(at: index)
        return true
    }

    mutating func option(_ name: String, default defaultValue: String? = nil) -> String? {
        guard let index = values.firstIndex(of: name) else {
            return defaultValue
        }
        let valueIndex = values.index(after: index)
        guard valueIndex < values.endIndex else {
            usage("missing value for \(name)")
        }
        let value = values[valueIndex]
        guard !value.hasPrefix("--") && value != "-h" else {
            usage("missing value for \(name) (got flag '\(value)')")
        }
        values.remove(at: valueIndex)
        values.remove(at: index)
        return value
    }

    mutating func options(_ name: String) -> [String] {
        var result: [String] = []
        while let index = values.firstIndex(of: name) {
            let valueIndex = values.index(after: index)
            guard valueIndex < values.endIndex else {
                usage("missing value for \(name)")
            }
            let value = values[valueIndex]
            guard !value.hasPrefix("--") && value != "-h" else {
                usage("missing value for \(name) (got flag '\(value)')")
            }
            result.append(value)
            values.remove(at: valueIndex)
            values.remove(at: index)
        }
        return result
    }

    func ensureConsumed() {
        if !values.isEmpty {
            usage("unexpected argument(s): \(values.joined(separator: " "))")
        }
    }
}

private func legacyModeIDs(from arguments: inout Arguments) -> [String] {
    let explicit = arguments.options("--legacy-mode-id")
    return explicit.isEmpty ? defaultLegacyModeIDs : explicit
}

private struct InputSourcePreferenceSnapshot {
    let hitoolboxSelected: [[String: Any]]
    let hitoolboxEnabled: [[String: Any]]
    let hitoolboxHistory: [[String: Any]]
    let thirdPartyEnabled: [[String: Any]]

    static func load() -> InputSourcePreferenceSnapshot {
        CFPreferencesAppSynchronize("com.apple.HIToolbox" as CFString)
        let selected = CFPreferencesCopyAppValue("AppleSelectedInputSources" as CFString, "com.apple.HIToolbox" as CFString) as? [[String: Any]] ?? []
        let enabled = CFPreferencesCopyAppValue("AppleEnabledInputSources" as CFString, "com.apple.HIToolbox" as CFString) as? [[String: Any]] ?? []
        let history = CFPreferencesCopyAppValue("AppleInputSourceHistory" as CFString, "com.apple.HIToolbox" as CFString) as? [[String: Any]] ?? []

        let thirdParty: [[String: Any]]
        if let direct = directUserPreferenceArray(key: "AppleEnabledThirdPartyInputSources", domain: "com.apple.inputsources") {
            thirdParty = direct
        } else {
            CFPreferencesAppSynchronize("com.apple.inputsources" as CFString)
            thirdParty = CFPreferencesCopyAppValue("AppleEnabledThirdPartyInputSources" as CFString, "com.apple.inputsources" as CFString) as? [[String: Any]] ?? []
        }

        return InputSourcePreferenceSnapshot(
            hitoolboxSelected: selected,
            hitoolboxEnabled: enabled,
            hitoolboxHistory: history,
            thirdPartyEnabled: thirdParty
        )
    }
}

private func preferencesDirectoryOverride() -> URL? {
    guard let override = ProcessInfo.processInfo.environment["KNOWTYPE_PREFERENCES_DIR"],
          !override.isEmpty else {
        return nil
    }
    return URL(fileURLWithPath: override, isDirectory: true)
}

private func userPreferencePlistURL(domain: String) -> URL {
    if let override = preferencesDirectoryOverride() {
        return override.appendingPathComponent("\(domain).plist")
    }
    return URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/Preferences")
        .appendingPathComponent("\(domain).plist")
}

private func directUserPreferenceDictionary(domain: String) throws -> KnowTypePreferencePlistLoadResult {
    let url = userPreferencePlistURL(domain: domain)
    return try KnowTypePreferencePlistSupport.loadDictionary(at: url)
}

private func directUserPreferenceArray(key: String, domain: String) -> [[String: Any]]? {
    let url = userPreferencePlistURL(domain: domain)
    do {
        guard case let .loaded(dictionary) = try KnowTypePreferencePlistSupport.loadDictionary(at: url) else {
            return nil
        }
        return try KnowTypePreferencePlistSupport.arrayValue(in: dictionary, key: key, url: url)
    } catch {
        fputs("Warning: failed to read \(domain) \(key): \(error.localizedDescription)\n", stderr)
        return nil
    }
}

private func loadWritableUserPreferenceDictionary(
    domain: String,
    allowCreateIfMissing: Bool
) throws -> [String: Any] {
    if preferencesDirectoryOverride() == nil {
        CFPreferencesAppSynchronize(domain as CFString)
    }
    let url = userPreferencePlistURL(domain: domain)
    switch try KnowTypePreferencePlistSupport.loadDictionary(at: url) {
    case let .loaded(dictionary):
        return dictionary
    case .missing:
        guard allowCreateIfMissing else {
            throw KnowTypePreferencePlistError.missingRequiredDomain(domain: domain, path: url.path)
        }
        return [:]
    }
}

private func modePreferenceEntry(bundleID: String, modeID: String) -> [String: String] {
    [
        "Bundle ID": bundleID,
        "Input Mode": modeID,
        "InputSourceKind": "Input Mode"
    ]
}

private func parentPreferenceEntry(bundleID: String) -> [String: String] {
    [
        "Bundle ID": bundleID,
        "InputSourceKind": "Keyboard Input Method"
    ]
}

private func activePreferenceEntry(bundleID: String, modeID: String) -> [String: String] {
    modeID == bundleID
        ? parentPreferenceEntry(bundleID: bundleID)
        : modePreferenceEntry(bundleID: bundleID, modeID: modeID)
}

private func preferenceEntryMatches(_ entry: [String: Any], target: [String: String]) -> Bool {
    target.allSatisfy { key, value in
        entry[key] as? String == value
    }
}

private func preferencesContainEntry(_ entries: [[String: Any]], target: [String: String]) -> Bool {
    entries.contains { preferenceEntryMatches($0, target: target) }
}

private func inputSourcePreferenceSignature(_ entry: [String: Any]) -> String {
    [
        entry["InputSourceKind"] as? String ?? "",
        entry["Bundle ID"] as? String ?? "",
        entry["Input Mode"] as? String ?? "",
        String(describing: entry["KeyboardLayout ID"] ?? ""),
        entry["KeyboardLayout Name"] as? String ?? ""
    ].joined(separator: "|")
}

private func isKnowTypePreferenceEntry(_ entry: [String: Any], bundleID: String, modeIDs: Set<String>) -> Bool {
    guard entry["Bundle ID"] as? String == bundleID else {
        return false
    }
    let kind = entry["InputSourceKind"] as? String
    if kind == "Keyboard Input Method" {
        return true
    }
    guard kind == "Input Mode", let inputMode = entry["Input Mode"] as? String else {
        return false
    }
    return modeIDs.isEmpty || modeIDs.contains(inputMode)
}

private func isLegacyModePreferenceEntry(_ entry: [String: Any], bundleID: String, legacyModeIDs: Set<String>) -> Bool {
    guard entry["Bundle ID"] as? String == bundleID,
          entry["InputSourceKind"] as? String == "Input Mode",
          let inputMode = entry["Input Mode"] as? String else {
        return false
    }
    return legacyModeIDs.contains(inputMode)
}

private func isStalePreferenceEntry(
    _ entry: [String: Any],
    bundleID: String,
    modeID: String,
    legacyModeIDs: Set<String>,
    removeParent: Bool
) -> Bool {
    if removeParent {
        return isKnowTypePreferenceEntry(
            entry,
            bundleID: bundleID,
            modeIDs: Set([modeID] + Array(legacyModeIDs))
        )
    }
    return isLegacyModePreferenceEntry(entry, bundleID: bundleID, legacyModeIDs: legacyModeIDs)
}

private func preferenceDuplicateCount(
    _ entries: [[String: Any]],
    bundleID: String,
    modeIDs: Set<String>
) -> Int {
    var seen = Set<String>()
    var removed = 0

    for entry in entries {
        guard isKnowTypePreferenceEntry(entry, bundleID: bundleID, modeIDs: modeIDs) else {
            continue
        }
        let signature = inputSourcePreferenceSignature(entry)
        if !seen.insert(signature).inserted {
            removed += 1
        }
    }

    return removed
}

private func inputModePreferenceCount(
    _ entries: [[String: Any]],
    bundleID: String,
    modeIDs: Set<String>
) -> Int {
    entries.filter { entry in
        guard entry["Bundle ID"] as? String == bundleID else {
            return false
        }
        if entry["InputSourceKind"] as? String == "Keyboard Input Method" {
            return modeIDs.contains(bundleID)
        }
        return entry["InputSourceKind"] as? String == "Input Mode" &&
            modeIDs.contains(entry["Input Mode"] as? String ?? "")
    }.count
}

private func hitoolboxSelectedModeID(from entries: [[String: Any]]) -> String? {
    for entry in entries {
        if entry["InputSourceKind"] as? String == "Input Mode",
           let mode = entry["Input Mode"] as? String {
            return mode
        }
        if entry["InputSourceKind"] as? String == "Keyboard Input Method",
           let bundle = entry["Bundle ID"] as? String {
            return bundle
        }
    }
    return nil
}

@discardableResult
private func enableInputSource(_ source: TISInputSource, label: String) -> Bool {
    if TISSupport.boolProperty(source, kTISPropertyInputSourceIsEnabled) {
        return true
    }
    let status = TISEnableInputSource(source)
    if status != noErr {
        fputs("Warning: TISEnableInputSource(\(label)) returned \(status)\n", stderr)
        return false
    }
    return true
}

private func disableInputSources(bundleID: String) {
    let sources = TISSupport.inputSources(bundleID: bundleID)
    var disabledCount = 0
    for source in sources.sorted(by: TISSupport.disableModesBeforeParent) {
        guard TISSupport.boolProperty(source, kTISPropertyInputSourceIsEnabled) else {
            continue
        }
        let id = TISSupport.stringProperty(source, kTISPropertyInputSourceID) ?? "<unknown>"
        let status = TISDisableInputSource(source)
        if status == noErr {
            disabledCount += 1
        } else {
            fputs("Warning: TISDisableInputSource(\(id)) returned \(status)\n", stderr)
        }
    }
    if disabledCount > 0 {
        TISSupport.postNotification(kTISNotifyEnabledKeyboardInputSourcesChanged)
    }
    print("disabled.bundle=\(bundleID)")
    print("disabled.count=\(disabledCount)")
}

private func inspectPreferences(bundleID: String, modeIDs: Set<String>) {
    let snapshot = InputSourcePreferenceSnapshot.load()
    let targets: [(String, String, [[String: Any]])] = [
        ("com.apple.HIToolbox", "AppleEnabledInputSources", snapshot.hitoolboxEnabled),
        ("com.apple.HIToolbox", "AppleSelectedInputSources", snapshot.hitoolboxSelected),
        ("com.apple.HIToolbox", "AppleInputSourceHistory", snapshot.hitoolboxHistory),
        ("com.apple.inputsources", "AppleEnabledThirdPartyInputSources", snapshot.thirdPartyEnabled)
    ]

    var totalDuplicates = 0
    for (domain, key, current) in targets {
        let duplicateCount = preferenceDuplicateCount(current, bundleID: bundleID, modeIDs: modeIDs)
        let modeCount = inputModePreferenceCount(current, bundleID: bundleID, modeIDs: modeIDs)
        totalDuplicates += duplicateCount
        print("preference.\(domain).\(key).knowtype.mode.count=\(modeCount)")
        print("preference.\(domain).\(key).duplicate.count=\(duplicateCount)")
    }
    print("preference.duplicate.total=\(totalDuplicates)")
    print("preference.writes=skipped")
}

private struct PreferenceRepairResult {
    var domain: String
    var key: String
    var removed: Int
    var added: Int
    var changed: Bool
}

private enum ActivePreferencePlacement {
    case prepend
    case append
    case afterFirstRetained
}

private func plistEntriesAreEqual(_ lhs: [[String: Any]], _ rhs: [[String: Any]]) -> Bool {
    NSArray(array: lhs).isEqual(NSArray(array: rhs))
}

private func repairPreferenceEntries(
    _ entries: [[String: Any]],
    bundleID: String,
    modeID: String,
    legacyModeIDs: [String],
    removeParent: Bool,
    addParent: Bool,
    activePlacement: ActivePreferencePlacement,
    addActive: Bool
) -> (entries: [[String: Any]], removed: Int, added: Int, changed: Bool) {
    let knowTypeModeIDs = Set([modeID] + legacyModeIDs)
    let legacyModeIDSet = Set(legacyModeIDs)
    var retained: [[String: Any]] = []
    var removed = 0

    for entry in entries {
        let shouldRemove = addActive
            ? isKnowTypePreferenceEntry(entry, bundleID: bundleID, modeIDs: knowTypeModeIDs)
            : isStalePreferenceEntry(
                entry,
                bundleID: bundleID,
                modeID: modeID,
                legacyModeIDs: legacyModeIDSet,
                removeParent: removeParent
            )
        if shouldRemove {
            removed += 1
        } else {
            retained.append(entry)
        }
    }

    var repaired = retained
    var added = 0
    if addActive {
        let activeEntry = activePreferenceEntry(bundleID: bundleID, modeID: modeID)
        var entriesToAdd: [[String: Any]] = []
        if addParent && modeID != bundleID {
            entriesToAdd.append(parentPreferenceEntry(bundleID: bundleID) as [String: Any])
            added += 1
        }
        entriesToAdd.append(activeEntry as [String: Any])
        added += 1

        switch activePlacement {
        case .prepend:
            repaired = entriesToAdd + retained
        case .append:
            repaired = retained + entriesToAdd
        case .afterFirstRetained:
            if let first = retained.first {
                repaired = [first] + entriesToAdd + retained.dropFirst()
            } else {
                repaired = entriesToAdd
            }
        }
    }

    return (
        entries: repaired,
        removed: removed,
        added: added,
        changed: !plistEntriesAreEqual(entries, repaired)
    )
}

private func writeUserPreferenceDictionary(_ dictionary: [String: Any], domain: String) throws {
    let url = userPreferencePlistURL(domain: domain)
    try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    let data = try PropertyListSerialization.data(fromPropertyList: dictionary, format: .binary, options: 0)
    try data.write(to: url, options: .atomic)
}

private struct PreferenceRepairFailure: Error {
    var domain: String
    var key: String?
    var underlying: Error
}

private func stagePreferenceArrayRepair(
    in dictionary: inout [String: Any],
    domain: String,
    key: String,
    bundleID: String,
    modeID: String,
    legacyModeIDs: [String],
    removeParent: Bool,
    addParent: Bool,
    activePlacement: ActivePreferencePlacement = .append,
    addActive: Bool
) throws -> PreferenceRepairResult {
    let url = userPreferencePlistURL(domain: domain)
    let current: [[String: Any]]
    do {
        current = try KnowTypePreferencePlistSupport.arrayValue(in: dictionary, key: key, url: url)
    } catch {
        throw PreferenceRepairFailure(domain: domain, key: key, underlying: error)
    }

    var repair = repairPreferenceEntries(
        current,
        bundleID: bundleID,
        modeID: modeID,
        legacyModeIDs: legacyModeIDs,
        removeParent: removeParent,
        addParent: addParent,
        activePlacement: activePlacement,
        addActive: addActive
    )

    if domain == "com.apple.HIToolbox",
       key == "AppleSelectedInputSources",
       repair.entries.isEmpty,
       !current.isEmpty {
        let modeIDs = Set([modeID] + legacyModeIDs)
        let liveSelected: [[String: Any]] = preferencesDirectoryOverride() == nil
            ? (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? [[String: Any]] ?? [])
            : []
        let history = (try? KnowTypePreferencePlistSupport.arrayValue(
            in: dictionary,
            key: "AppleInputSourceHistory",
            url: url
        )) ?? (preferencesDirectoryOverride() == nil
            ? (CFPreferencesCopyAppValue("AppleInputSourceHistory" as CFString, domain as CFString) as? [[String: Any]] ?? [])
            : [])
        let enabled = (try? KnowTypePreferencePlistSupport.arrayValue(
            in: dictionary,
            key: "AppleEnabledInputSources",
            url: url
        )) ?? (preferencesDirectoryOverride() == nil
            ? (CFPreferencesCopyAppValue("AppleEnabledInputSources" as CFString, domain as CFString) as? [[String: Any]] ?? [])
            : [])
        let safe = KnowTypePreferencePlistSupport.safeSelectedInputSources(
            currentEntries: current,
            liveSelectedEntries: liveSelected,
            historyEntries: history,
            enabledEntries: enabled,
            preferredLayoutName: KnowTypePreferencePlistSupport.preferredLayoutName(for: defaultFallbackID),
            isExcluded: { entry in
                isKnowTypePreferenceEntry(entry, bundleID: bundleID, modeIDs: modeIDs)
            }
        )
        if safe.refusedEmpty {
            throw PreferenceRepairFailure(
                domain: domain,
                key: key,
                underlying: KnowTypePreferencePlistError.refusedEmptySelectedInputSources(path: url.path)
            )
        }
        repair = (
            entries: safe.entries,
            removed: safe.removed,
            added: safe.added,
            changed: safe.changed
        )
    }

    if repair.changed {
        dictionary[key] = repair.entries
    }

    return PreferenceRepairResult(
        domain: domain,
        key: key,
        removed: repair.removed,
        added: repair.added,
        changed: repair.changed
    )
}

private func repairPreferences(
    bundleID: String,
    modeID: String,
    legacyModeIDs: [String],
    includeHistory: Bool,
    includeSelected: Bool,
    addActive: Bool,
    removeParentAnchor: Bool
) {
    let addParentAnchor = addActive && modeID != bundleID
    let removeEnabledParentAnchor = removeParentAnchor && !addActive
    let hitoolboxDomain = "com.apple.HIToolbox"
    let thirdPartyDomain = "com.apple.inputsources"

    var hitoolboxDict: [String: Any]
    var thirdPartyDict: [String: Any]
    var results: [PreferenceRepairResult] = []
    do {
        do {
            hitoolboxDict = try loadWritableUserPreferenceDictionary(
                domain: hitoolboxDomain,
                allowCreateIfMissing: false
            )
        } catch {
            throw PreferenceRepairFailure(domain: hitoolboxDomain, key: nil, underlying: error)
        }
        do {
            thirdPartyDict = try loadWritableUserPreferenceDictionary(
                domain: thirdPartyDomain,
                allowCreateIfMissing: true
            )
        } catch {
            throw PreferenceRepairFailure(domain: thirdPartyDomain, key: nil, underlying: error)
        }

        results.append(
            try stagePreferenceArrayRepair(
                in: &hitoolboxDict,
                domain: hitoolboxDomain,
                key: "AppleEnabledInputSources",
                bundleID: bundleID,
                modeID: modeID,
                legacyModeIDs: legacyModeIDs,
                removeParent: removeEnabledParentAnchor,
                addParent: addParentAnchor,
                addActive: addActive
            )
        )
        results.append(
            try stagePreferenceArrayRepair(
                in: &thirdPartyDict,
                domain: thirdPartyDomain,
                key: "AppleEnabledThirdPartyInputSources",
                bundleID: bundleID,
                modeID: modeID,
                legacyModeIDs: legacyModeIDs,
                removeParent: removeEnabledParentAnchor,
                addParent: addParentAnchor,
                addActive: addActive
            )
        )

        if includeHistory {
            results.append(
                try stagePreferenceArrayRepair(
                    in: &hitoolboxDict,
                    domain: hitoolboxDomain,
                    key: "AppleInputSourceHistory",
                    bundleID: bundleID,
                    modeID: modeID,
                    legacyModeIDs: legacyModeIDs,
                    removeParent: true,
                    addParent: false,
                    activePlacement: includeSelected ? .prepend : .afterFirstRetained,
                    addActive: addActive
                )
            )
        }

        if includeSelected {
            results.append(
                try stagePreferenceArrayRepair(
                    in: &hitoolboxDict,
                    domain: hitoolboxDomain,
                    key: "AppleSelectedInputSources",
                    bundleID: bundleID,
                    modeID: modeID,
                    legacyModeIDs: legacyModeIDs,
                    removeParent: true,
                    addParent: false,
                    activePlacement: .prepend,
                    addActive: addActive
                )
            )
        }
    } catch let failure as PreferenceRepairFailure {
        let target = failure.key.map { "\(failure.domain) \($0)" } ?? failure.domain
        fputs("Failed to repair \(target): \(failure.underlying.localizedDescription)\n", stderr)
        exit(ExitCode.failure.rawValue)
    } catch {
        fputs("Failed to repair preferences: \(error.localizedDescription)\n", stderr)
        exit(ExitCode.failure.rawValue)
    }

    let hitoolboxChanged = results.contains { $0.domain == hitoolboxDomain && $0.changed }
    let thirdPartyChanged = results.contains { $0.domain == thirdPartyDomain && $0.changed }
    let pendingWrites: [(String, [String: Any])] = [
        hitoolboxChanged ? (hitoolboxDomain, hitoolboxDict) : nil,
        thirdPartyChanged ? (thirdPartyDomain, thirdPartyDict) : nil
    ].compactMap { $0 }

    for (domain, dictionary) in pendingWrites {
        do {
            try writeUserPreferenceDictionary(dictionary, domain: domain)
            if preferencesDirectoryOverride() == nil {
                CFPreferencesAppSynchronize(domain as CFString)
            }
        } catch {
            fputs("Failed to repair \(domain): \(error)\n", stderr)
            exit(ExitCode.failure.rawValue)
        }
    }

    for result in results {
        let prefix = "preference.repair.\(result.domain).\(result.key)"
        print("\(prefix).changed=\(result.changed)")
        print("\(prefix).removed=\(result.removed)")
        print("\(prefix).added=\(result.added)")
    }
    print("preference.repair.active.inputsource.id=\(modeID)")
    print("preference.repair.active.mode.id=\(modeID)")
    print("preference.repair.include.history=\(includeHistory)")
    print("preference.repair.include.selected=\(includeSelected)")
    print("preference.repair.add.active=\(addActive)")
    print("preference.repair.add.parent.anchor=\(addParentAnchor)")
    print("preference.repair.remove.parent.anchor=\(removeEnabledParentAnchor)")
    if preferencesDirectoryOverride() == nil {
        TISSupport.postNotification(kTISNotifyEnabledKeyboardInputSourcesChanged)
        if includeSelected {
            TISSupport.postNotification(kTISNotifySelectedKeyboardInputSourceChanged)
        }
    }
}

private func printStatus(parentID: String, modeID: String, legacyModeIDs: [String]) {
    let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
    let currentID = TISSupport.stringProperty(current, kTISPropertyInputSourceID) ?? ""
    let usesSingleInputSource = modeID == parentID
    let rawParentSources = TISSupport.inputSources(id: parentID)
    let rawModeSources = usesSingleInputSource ? rawParentSources : TISSupport.inputSources(id: modeID)
    let parentSources = TISSupport.deduplicatedDiagnosticSources(rawParentSources)
    let modeSources = usesSingleInputSource ? parentSources : TISSupport.deduplicatedDiagnosticSources(rawModeSources)
    let parent = TISSupport.bestActivationTarget(rawParentSources)
    let mode = TISSupport.bestSelectionTarget(rawModeSources)
    let activeModeCount = modeSources.count
    let legacySourcesByID = legacyModeIDs.map { ($0, TISSupport.deduplicatedDiagnosticSources(TISSupport.inputSources(id: $0))) }
    let userVisibleModeCount = TISSupport.visibleUserModeCount(
        sources: parentSources + modeSources + legacySourcesByID.flatMap(\.1)
    )
    let legacyCounts = legacySourcesByID.map { ($0, $1.count) }
    let legacyTotal = legacyCounts.reduce(0) { $0 + $1.1 }

    print("current.id=\(currentID)")
    print("inputSource.found=\(mode != nil)")
    print("inputSource.enabled=\(TISSupport.boolProperty(mode, kTISPropertyInputSourceIsEnabled))")
    print("inputSource.selectCapable=\(TISSupport.boolProperty(mode, kTISPropertyInputSourceIsSelectCapable))")
    print("inputSource.selected=\(currentID == modeID)")
    print("inputSource.type=\(TISSupport.stringProperty(mode, kTISPropertyInputSourceType) ?? "")")
    print("inputSource.name=\(TISSupport.stringProperty(mode, kTISPropertyLocalizedName) ?? "")")
    print("inputSource.id=\(modeID)")
    print("inputSource.raw.count=\(rawModeSources.count)")
    print("inputSource.count=\(activeModeCount)")
    print("inputSource.singleSource=\(usesSingleInputSource)")
    print("parent.found=\(parent != nil)")
    print("parent.enabled=\(TISSupport.boolProperty(parent, kTISPropertyInputSourceIsEnabled))")
    print("parent.selectCapable=\(TISSupport.boolProperty(parent, kTISPropertyInputSourceIsSelectCapable))")
    print("parent.type=\(TISSupport.stringProperty(parent, kTISPropertyInputSourceType) ?? "")")
    print("parent.name=\(TISSupport.stringProperty(parent, kTISPropertyLocalizedName) ?? "")")
    print("mode.found=\(mode != nil)")
    print("mode.enabled=\(TISSupport.boolProperty(mode, kTISPropertyInputSourceIsEnabled))")
    print("mode.selectCapable=\(TISSupport.boolProperty(mode, kTISPropertyInputSourceIsSelectCapable))")
    print("mode.type=\(TISSupport.stringProperty(mode, kTISPropertyInputSourceType) ?? "")")
    print("mode.selected=\(currentID == modeID)")
    print("mode.name=\(TISSupport.stringProperty(mode, kTISPropertyLocalizedName) ?? "")")
    print("mode.count=\(activeModeCount)")
    print("user.visible.mode.count=\(userVisibleModeCount)")
    print("active.mode.id=\(modeID)")
    print("active.mode.raw.count=\(rawModeSources.count)")
    print("active.mode.count=\(activeModeCount)")
    print("legacy.mode.count=\(legacyTotal)")
    for (index, legacy) in legacyCounts.enumerated() {
        print("legacy.mode.\(index).id=\(legacy.0)")
        print("legacy.mode.\(index).count=\(legacy.1)")
    }
    let preferences = InputSourcePreferenceSnapshot.load()
    let activeEntry = activePreferenceEntry(bundleID: parentID, modeID: modeID)
    let parentEntry = parentPreferenceEntry(bundleID: parentID)
    let legacyEntries = legacyModeIDs.map { activePreferenceEntry(bundleID: parentID, modeID: $0) }
    let historyIndex = preferences.hitoolboxHistory.firstIndex { preferenceEntryMatches($0, target: activeEntry) }

    print("preference.selected.mode=\(hitoolboxSelectedModeID(from: preferences.hitoolboxSelected) ?? "")")
    print("preference.selected.knowtype=\(preferencesContainEntry(preferences.hitoolboxSelected, target: activeEntry))")
    print("preference.selected.parent.knowtype=\(modeID != parentID && preferencesContainEntry(preferences.hitoolboxSelected, target: parentEntry))")
    print("preference.enabled.knowtype=\(preferencesContainEntry(preferences.hitoolboxEnabled, target: activeEntry))")
    print("preference.enabled.parent.knowtype=\(modeID != parentID && preferencesContainEntry(preferences.hitoolboxEnabled, target: parentEntry))")
    print("preference.enabled.legacy.knowtype=\(legacyEntries.contains { preferencesContainEntry(preferences.hitoolboxEnabled, target: $0) })")
    print("preference.thirdparty.enabled.knowtype=\(preferencesContainEntry(preferences.thirdPartyEnabled, target: activeEntry))")
    print("preference.thirdparty.enabled.parent.knowtype=\(modeID != parentID && preferencesContainEntry(preferences.thirdPartyEnabled, target: parentEntry))")
    print("preference.thirdparty.enabled.legacy.knowtype=\(legacyEntries.contains { preferencesContainEntry(preferences.thirdPartyEnabled, target: $0) })")
    print("preference.history.knowtype=\(preferencesContainEntry(preferences.hitoolboxHistory, target: activeEntry))")
    print("preference.history.parent.knowtype=\(modeID != parentID && preferencesContainEntry(preferences.hitoolboxHistory, target: parentEntry))")
    print("preference.history.index.knowtype=\(historyIndex.map(String.init) ?? "-1")")
}

private func printDump(bundleID: String) {
    let rawSources = TISSupport.inputSources(bundleID: bundleID)
    let sources = TISSupport.deduplicatedDiagnosticSources(rawSources)
    print("bundle.id=\(bundleID)")
    print("bundle.raw.count=\(rawSources.count)")
    print("bundle.count=\(sources.count)")

    for (index, source) in sources.enumerated() {
        let id = TISSupport.stringProperty(source, kTISPropertyInputSourceID) ?? ""
        let modeID = TISSupport.stringProperty(source, kTISPropertyInputModeID) ?? ""
        let name = TISSupport.stringProperty(source, kTISPropertyLocalizedName) ?? ""
        let category = TISSupport.stringProperty(source, kTISPropertyInputSourceCategory) ?? ""
        let type = TISSupport.stringProperty(source, kTISPropertyInputSourceType) ?? ""

        print("source.\(index).id=\(id)")
        print("source.\(index).mode=\(modeID)")
        print("source.\(index).name=\(name)")
        print("source.\(index).category=\(category)")
        print("source.\(index).type=\(type)")
        print("source.\(index).enabled=\(TISSupport.boolProperty(source, kTISPropertyInputSourceIsEnabled))")
        print("source.\(index).enableCapable=\(TISSupport.boolProperty(source, kTISPropertyInputSourceIsEnableCapable))")
        print("source.\(index).selectCapable=\(TISSupport.boolProperty(source, kTISPropertyInputSourceIsSelectCapable))")
        print("source.\(index).asciiCapable=\(TISSupport.boolProperty(source, kTISPropertyInputSourceIsASCIICapable))")
    }
}

private func repairSelectedPreferenceAwayFromKnowType(
    bundleID: String,
    modeID: String,
    legacyModeIDs: [String],
    preferredLayoutName: String? = nil
) -> PreferenceRepairResult {
    let domain = "com.apple.HIToolbox"
    let key = "AppleSelectedInputSources"
    let url = userPreferencePlistURL(domain: domain)
    CFPreferencesAppSynchronize(domain as CFString)

    var dictionary: [String: Any]
    let current: [[String: Any]]
    do {
        switch try directUserPreferenceDictionary(domain: domain) {
        case let .loaded(loadedDictionary):
            dictionary = loadedDictionary
        case .missing:
            return PreferenceRepairResult(
                domain: domain,
                key: key,
                removed: 0,
                added: 0,
                changed: false
            )
        }
        current = try KnowTypePreferencePlistSupport.arrayValue(in: dictionary, key: key, url: url)
    } catch {
        fputs("Failed to repair \(domain) \(key): \(error.localizedDescription)\n", stderr)
        exit(ExitCode.failure.rawValue)
    }

    let modeIDs = Set([modeID] + legacyModeIDs)
    let liveSelected = CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? [[String: Any]] ?? []
    let history = (try? KnowTypePreferencePlistSupport.arrayValue(
        in: dictionary,
        key: "AppleInputSourceHistory",
        url: url
    )) ?? (CFPreferencesCopyAppValue("AppleInputSourceHistory" as CFString, domain as CFString) as? [[String: Any]] ?? [])
    let enabled = (try? KnowTypePreferencePlistSupport.arrayValue(
        in: dictionary,
        key: "AppleEnabledInputSources",
        url: url
    )) ?? (CFPreferencesCopyAppValue("AppleEnabledInputSources" as CFString, domain as CFString) as? [[String: Any]] ?? [])

    let safe = KnowTypePreferencePlistSupport.safeSelectedInputSources(
        currentEntries: current,
        liveSelectedEntries: liveSelected,
        historyEntries: history,
        enabledEntries: enabled,
        preferredLayoutName: preferredLayoutName,
        isExcluded: { entry in
            isKnowTypePreferenceEntry(entry, bundleID: bundleID, modeIDs: modeIDs)
        }
    )
    if safe.refusedEmpty {
        let error = KnowTypePreferencePlistError.refusedEmptySelectedInputSources(path: url.path)
        fputs("Failed to repair \(domain) \(key): \(error.localizedDescription)\n", stderr)
        exit(ExitCode.failure.rawValue)
    }

    if safe.changed {
        dictionary[key] = safe.entries
        do {
            try writeUserPreferenceDictionary(dictionary, domain: domain)
            CFPreferencesAppSynchronize(domain as CFString)
        } catch {
            fputs("Failed to repair \(domain) \(key): \(error)\n", stderr)
            exit(ExitCode.failure.rawValue)
        }
    }

    return PreferenceRepairResult(
        domain: domain,
        key: key,
        removed: safe.removed,
        added: safe.added,
        changed: safe.changed
    )
}

private func switchAway(
    prefix: String,
    fallbackID: String,
    bundleID: String,
    modeID: String,
    legacyModeIDs: [String]
) {
    let beforeID = TISSupport.currentInputSourceID() ?? ""
    var selectStatus: OSStatus?
    let fallbackSource = TISSupport.bestSelectionTarget(TISSupport.inputSources(id: fallbackID))
    if beforeID.hasPrefix(prefix), let fallback = fallbackSource {
        selectStatus = TISSelectInputSource(fallback)
        if selectStatus == noErr {
            _ = TISSupport.waitForCurrentInputSourceID(fallbackID, timeout: 2.0)
        }
    }
    let preferredLayoutName = KnowTypePreferencePlistSupport.preferredLayoutName(for: fallbackID)
        ?? TISSupport.stringProperty(fallbackSource, kTISPropertyLocalizedName)
    let repair = repairSelectedPreferenceAwayFromKnowType(
        bundleID: bundleID,
        modeID: modeID,
        legacyModeIDs: legacyModeIDs,
        preferredLayoutName: preferredLayoutName
    )
    if selectStatus == noErr || repair.changed {
        TISSupport.postNotification(kTISNotifySelectedKeyboardInputSourceChanged)
    }
    print("switch-away.current.before=\(beforeID)")
    if let selectStatus {
        print("switch-away.select.status=\(selectStatus)")
    } else {
        print("switch-away.select.status=skipped")
    }
    print("switch-away.preference.selected.changed=\(repair.changed)")
    print("switch-away.preference.selected.removed=\(repair.removed)")
    print("switch-away.current.after=\(TISSupport.currentInputSourceID() ?? "")")
}

private func bootstrap(
    path: String,
    parentID: String,
    modeID: String,
    legacyModeIDs: [String],
    select: Bool,
    requireSelected: Bool = false
) {
    let registrationStatus = TISRegisterInputSource(URL(fileURLWithPath: path) as CFURL)
    if registrationStatus != noErr {
        fputs("Warning: TISRegisterInputSource returned \(registrationStatus)\n", stderr)
    }

    guard TISSupport.waitForInputSource(id: parentID, timeout: 5.0) != nil,
          let parent = TISSupport.bestActivationTarget(TISSupport.inputSources(id: parentID)) else {
        fputs("KnowType input source was not found after bootstrap.\n", stderr)
        exit(ExitCode.failure.rawValue)
    }
    guard TISSupport.waitForInputSource(id: modeID, timeout: 5.0) != nil,
          let mode = select
            ? TISSupport.bestSelectionTarget(TISSupport.inputSources(id: modeID))
            : TISSupport.bestActivationTarget(TISSupport.inputSources(id: modeID)) else {
        fputs("KnowType active input source was not found after bootstrap.\n", stderr)
        exit(ExitCode.failure.rawValue)
    }

    let parentEnabled = enableInputSource(parent, label: "parent")
    let modeEnabled = enableInputSource(mode, label: "mode")
    let filteredLegacyModeIDs = legacyModeIDs.filter { $0 != parentID && $0 != modeID }
    let legacyDisabled = disableLegacyModes(filteredLegacyModeIDs)

    TISSupport.postNotification(kTISNotifyEnabledKeyboardInputSourcesChanged)

    var selectStatus = noErr
    var selected = false
    if select {
        let outcome = selectMode(
            parentID: parentID,
            modeID: modeID,
            requireSelected: requireSelected,
            exitOnFailure: false
        )
        selectStatus = outcome.status
        selected = outcome.selected
    }

    print("bootstrap.path=\(path)")
    print("bootstrap.register.status=\(registrationStatus)")
    print("bootstrap.preference.writes=skipped")
    print("bootstrap.singleSource=\(modeID == parentID)")
    print("bootstrap.parent.enabled=\(parentEnabled)")
    print("bootstrap.mode.enabled=\(modeEnabled)")
    print("bootstrap.legacy.disabled=\(legacyDisabled)")
    print("bootstrap.selected=\(selected)")
    if !parentEnabled || !modeEnabled {
        exit(ExitCode.failure.rawValue)
    }
    if selectStatus != noErr {
        exit(ExitCode.failure.rawValue)
    }
}

private func disableLegacyModes(_ legacyModeIDs: [String]) -> Int {
    var disabled = 0
    for modeID in legacyModeIDs {
        for source in TISSupport.inputSources(id: modeID) {
            guard TISSupport.boolProperty(source, kTISPropertyInputSourceIsEnabled) else {
                continue
            }
            let status = TISDisableInputSource(source)
            if status == noErr {
                disabled += 1
            } else {
                fputs("Warning: TISDisableInputSource(\(modeID)) returned \(status)\n", stderr)
            }
        }
    }
    if disabled > 0 {
        TISSupport.postNotification(kTISNotifyEnabledKeyboardInputSourcesChanged)
    }
    return disabled
}

private func purgeLegacy(path: String, parentID: String, modeID: String, legacyModeIDs: [String]) {
    let filteredLegacyModeIDs = legacyModeIDs.filter { $0 != parentID && $0 != modeID }
    let disabled = disableLegacyModes(filteredLegacyModeIDs)
    let unregistered = LSSupport.unregisterStaleLaunchServices(
        path: path,
        bundleID: parentID,
        warning: { fputs($0 + "\n", stderr) }
    )
    print("purge.legacy.disabled=\(disabled)")
    print("purge.legacy.preference.writes=skipped")
    print("purge.active.inputsource.id=\(modeID)")
    print("purge.active.mode.id=\(modeID)")
    print("purge.launchservices.unregistered=\(unregistered)")
    print("purge.launchservices.registered=false")
}

private func register(path: String, parentID: String, modeID: String, select: Bool) {
    bootstrap(path: path, parentID: parentID, modeID: modeID, legacyModeIDs: defaultLegacyModeIDs, select: select)
}

@discardableResult
private func selectMode(
    parentID: String,
    modeID: String,
    requireSelected: Bool,
    exitOnFailure: Bool = true
) -> (status: OSStatus, selected: Bool) {
    guard let parent = TISSupport.bestActivationTarget(TISSupport.inputSources(id: parentID)) else {
        fputs("KnowType input source was not found. Run ./scripts/install-inputmethod.sh first.\n", stderr)
        if exitOnFailure {
            exit(ExitCode.failure.rawValue)
        }
        return (OSStatus(paramErr), false)
    }
    guard let mode = TISSupport.bestSelectionTarget(TISSupport.inputSources(id: modeID)) else {
        fputs("KnowType active input source was not found. Run ./scripts/install-inputmethod.sh first.\n", stderr)
        if exitOnFailure {
            exit(ExitCode.failure.rawValue)
        }
        return (OSStatus(paramErr), false)
    }

    enableInputSource(parent, label: "parent")
    enableInputSource(mode, label: "mode")
    TISSupport.postNotification(kTISNotifyEnabledKeyboardInputSourcesChanged)

    let selectStatus = TISSelectInputSource(mode)
    if selectStatus == noErr {
        print("Requested KnowType input source selection: \(modeID)")
        print("preference.writes=skipped")
        TISSupport.postNotification(kTISNotifySelectedKeyboardInputSourceChanged)
    } else {
        fputs("TISSelectInputSource returned \(selectStatus). Enable or select KnowType from System Settings if macOS did not switch automatically.\n", stderr)
        print("select.status=\(selectStatus)")
        if exitOnFailure {
            exit(ExitCode.failure.rawValue)
        }
        return (selectStatus, false)
    }

    let currentID = TISSupport.waitForCurrentInputSourceID(modeID, timeout: 2.0)
    print("select.current=\(currentID ?? "")")

    if currentID == modeID {
        print("Verified KnowType only in this helper-local TIS context: \(modeID)")
        print("The macOS menu bar or another app may still use a different input source.")
        print("Select KnowType in the target text app, then type a real probe before accepting manual typing.")
        return (selectStatus, true)
    }

    let observed = currentID ?? "<unavailable>"
    fputs("Warning: this preflight TIS context is \(observed), not \(modeID). Activate the target text app, rerun this helper, then type a real probe in that app.\n", stderr)
    if requireSelected {
        if exitOnFailure {
            exit(ExitCode.failure.rawValue)
        }
        return (OSStatus(paramErr), false)
    }

    return (selectStatus, false)
}

private func isJSONBoolean(_ value: Any) -> Bool {
    if type(of: value) == Bool.self {
        return true
    }
    if let number = value as? NSNumber {
        return CFGetTypeID(number) == CFBooleanGetTypeID()
    }
    return false
}

private func checkLegacyProviderStorage(path: String) -> Int32 {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
        return 0
    }
    guard (attributes[.type] as? FileAttributeType) != .typeSymbolicLink
        || FileManager.default.fileExists(atPath: path) else {
        return 1
    }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rawSchemaVersion = payload["schemaVersion"],
          !isJSONBoolean(rawSchemaVersion),
          let schemaNumber = rawSchemaVersion as? NSNumber,
          !CFNumberIsFloatType(schemaNumber),
          schemaNumber.intValue == 1,
          let profiles = payload["profiles"] as? [Any] else {
        return 1
    }
    let requiredStrings = ["id", "displayName", "kind", "baseURL", "model"]
    let optionalStrings = ["secretName", "customBodyTemplate", "customResponsePath"]
    let allowedKinds = Set([
        "openai_chat", "openai_responses", "anthropic_messages",
        "gemini_native", "ollama_native", "custom_http"
    ])
    for item in profiles {
        guard let profile = item as? [String: Any] else { return 1 }
        if requiredStrings.contains(where: { !(profile[$0] is String) }) { return 1 }
        guard let kind = profile["kind"] as? String, allowedKinds.contains(kind) else { return 1 }
        guard let rawTimeout = profile["timeoutSeconds"],
              !isJSONBoolean(rawTimeout),
              let timeoutNumber = rawTimeout as? NSNumber,
              timeoutNumber.doubleValue.isFinite else { return 1 }
        guard let rawHeaders = profile["headers"] as? [String: Any],
              rawHeaders.values.allSatisfy({ $0 is String }) else { return 1 }
        guard let rawDefault = profile["isDefault"], isJSONBoolean(rawDefault) else { return 1 }
        for field in optionalStrings {
            if let value = profile[field], !(value is NSNull), !(value is String) {
                return 1
            }
        }
    }
    return 0
}

private func writeJSONObject(_ object: [String: Any], to path: String) -> Int32 {
    do {
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var data = try JSONSerialization.data(
            withJSONObject: object,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        data.append(0x0A)
        try data.write(to: url, options: .atomic)
        return 0
    } catch {
        fputs("knowtype-inputsource-tool: failed to write JSON to \(path): \(error.localizedDescription)\n", stderr)
        return ExitCode.failure.rawValue
    }
}

private func writeInstallState(path: String) -> Int32 {
    let env = ProcessInfo.processInfo.environment
    func optional(_ key: String) -> Any {
        if let value = env[key], !value.isEmpty {
            return value
        }
        return NSNull()
    }
    guard let installedAt = env["KNOWTYPE_STATE_INSTALLED_AT"],
          let source = env["KNOWTYPE_STATE_SOURCE"],
          let bundlePath = env["KNOWTYPE_STATE_BUNDLE_PATH"] else {
        fputs("knowtype-inputsource-tool: missing required KNOWTYPE_STATE_* environment variables\n", stderr)
        return ExitCode.usage.rawValue
    }
    let payload: [String: Any] = [
        "schemaVersion": 1,
        "installedAt": installedAt,
        "source": source,
        "version": env["KNOWTYPE_STATE_VERSION"] ?? "",
        "build": env["KNOWTYPE_STATE_BUILD"] ?? "",
        "gitCommit": optional("KNOWTYPE_STATE_GIT_COMMIT"),
        "gitTag": optional("KNOWTYPE_STATE_GIT_TAG"),
        "bundlePath": bundlePath,
        "previousBackupID": optional("KNOWTYPE_STATE_PREVIOUS_BACKUP_ID"),
        "bundleIdentifier": env["KNOWTYPE_STATE_BUNDLE_ID"] ?? "",
        "modeID": env["KNOWTYPE_STATE_MODE_ID"] ?? "",
        "releaseManifestDigest": optional("KNOWTYPE_STATE_RELEASE_MANIFEST_DIGEST")
    ]
    return writeJSONObject(payload, to: path)
}

private func writeBackupManifest(path: String) -> Int32 {
    let env = ProcessInfo.processInfo.environment
    guard let backupID = env["KNOWTYPE_BACKUP_ID"],
          let timestamp = env["KNOWTYPE_BACKUP_TIMESTAMP"] else {
        fputs("knowtype-inputsource-tool: missing required KNOWTYPE_BACKUP_* environment variables\n", stderr)
        return ExitCode.usage.rawValue
    }
    let payload: [String: Any] = [
        "backupID": backupID,
        "version": env["KNOWTYPE_BACKUP_VERSION"] ?? "",
        "build": env["KNOWTYPE_BACKUP_BUILD"] ?? "",
        "timestamp": timestamp,
        "source": env["KNOWTYPE_BACKUP_SOURCE"] ?? "",
        "bundleIdentifier": env["KNOWTYPE_BACKUP_BUNDLE_ID"] ?? "",
        "appArchive": "KnowType.app.zip"
    ]
    return writeJSONObject(payload, to: path)
}

private var arguments = Arguments(values: Array(CommandLine.arguments.dropFirst()))
guard !arguments.values.isEmpty else {
    usage("missing command")
}

let command = arguments.values.removeFirst()
if command == "-h" || command == "--help" {
    usage(exitCode: .ok)
}
switch command {
case "status":
    let parentID = arguments.option("--parent-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let legacyModeIDs = legacyModeIDs(from: &arguments)
    arguments.ensureConsumed()
    printStatus(parentID: parentID, modeID: modeID, legacyModeIDs: legacyModeIDs)
case "dump":
    let bundleID = arguments.option("--bundle-id", default: defaultParentID) ?? defaultParentID
    arguments.ensureConsumed()
    printDump(bundleID: bundleID)
case "disable":
    let bundleID = arguments.option("--bundle-id", default: defaultParentID) ?? defaultParentID
    arguments.ensureConsumed()
    disableInputSources(bundleID: bundleID)
case "inspect-preferences":
    let bundleID = arguments.option("--bundle-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let legacyModeIDs = legacyModeIDs(from: &arguments)
    arguments.ensureConsumed()
    inspectPreferences(bundleID: bundleID, modeIDs: Set([modeID] + legacyModeIDs))
case "repair-preferences":
    let bundleID = arguments.option("--bundle-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let legacyModeIDs = legacyModeIDs(from: &arguments)
    let includeHistory = arguments.flag("--include-history")
    let includeSelected = arguments.flag("--include-selected")
    let addActive = arguments.flag("--add-active")
    let removeParentAnchor = arguments.flag("--remove-parent-anchor")
    arguments.ensureConsumed()
    repairPreferences(
        bundleID: bundleID,
        modeID: modeID,
        legacyModeIDs: legacyModeIDs,
        includeHistory: includeHistory,
        includeSelected: includeSelected,
        addActive: addActive,
        removeParentAnchor: removeParentAnchor
    )
case "switch-away":
    let prefix = arguments.option("--prefix", default: defaultParentID) ?? defaultParentID
    let fallbackID = arguments.option("--fallback-id", default: defaultFallbackID) ?? defaultFallbackID
    let parentID = arguments.option("--parent-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let legacyModeIDs = legacyModeIDs(from: &arguments)
    arguments.ensureConsumed()
    switchAway(
        prefix: prefix,
        fallbackID: fallbackID,
        bundleID: parentID,
        modeID: modeID,
        legacyModeIDs: legacyModeIDs
    )
case "register":
    guard let path = arguments.option("--path"), !path.isEmpty else {
        usage("register requires --path")
    }
    let parentID = arguments.option("--parent-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let select = arguments.flag("--select")
    arguments.ensureConsumed()
    register(path: path, parentID: parentID, modeID: modeID, select: select)
case "bootstrap":
    guard let path = arguments.option("--path"), !path.isEmpty else {
        usage("bootstrap requires --path")
    }
    let parentID = arguments.option("--parent-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let legacyModeIDs = legacyModeIDs(from: &arguments)
    let select = arguments.flag("--select")
    let requireSelected = arguments.flag("--require-selected")
    if requireSelected && !select {
        usage("bootstrap --require-selected requires --select")
    }
    arguments.ensureConsumed()
    bootstrap(
        path: path,
        parentID: parentID,
        modeID: modeID,
        legacyModeIDs: legacyModeIDs,
        select: select,
        requireSelected: requireSelected
    )
case "purge-legacy":
    guard let path = arguments.option("--path"), !path.isEmpty else {
        usage("purge-legacy requires --path")
    }
    let parentID = arguments.option("--parent-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let legacyModeIDs = legacyModeIDs(from: &arguments)
    arguments.ensureConsumed()
    purgeLegacy(path: path, parentID: parentID, modeID: modeID, legacyModeIDs: legacyModeIDs)
case "select":
    let parentID = arguments.option("--parent-id", default: defaultParentID) ?? defaultParentID
    let modeID = arguments.option("--mode-id", default: defaultModeID) ?? defaultModeID
    let requireSelected = arguments.flag("--require-selected")
    arguments.ensureConsumed()
    _ = selectMode(parentID: parentID, modeID: modeID, requireSelected: requireSelected)
case "migrate-provider-profiles":
    arguments.ensureConsumed()
    exit(ProviderProfileStorageCommand.migrate())
case "downgrade-provider-profiles":
    arguments.ensureConsumed()
    exit(ProviderProfileStorageCommand.downgradeForLegacyRuntime())
case "rollback-provider-profile-migration":
    guard let rawRevision = arguments.option("--expected-revision"),
          let revision = UInt64(rawRevision) else {
        usage("rollback-provider-profile-migration requires a valid unsigned integer --expected-revision")
    }
    arguments.ensureConsumed()
    exit(ProviderProfileStorageCommand.rollback(expectedCanonicalRevision: revision))
case "check-legacy-provider-storage":
    guard let path = arguments.option("--path"), !path.isEmpty else {
        usage("check-legacy-provider-storage requires --path")
    }
    arguments.ensureConsumed()
    exit(checkLegacyProviderStorage(path: path))
case "write-install-state":
    guard let path = arguments.option("--path"), !path.isEmpty else {
        usage("write-install-state requires --path")
    }
    arguments.ensureConsumed()
    exit(writeInstallState(path: path))
case "write-backup-manifest":
    guard let path = arguments.option("--path"), !path.isEmpty else {
        usage("write-backup-manifest requires --path")
    }
    arguments.ensureConsumed()
    exit(writeBackupManifest(path: path))
default:
    usage("unknown command: \(command)")
}
