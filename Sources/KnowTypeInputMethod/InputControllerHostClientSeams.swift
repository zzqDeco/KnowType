import Foundation
import KnowTypeCore

struct InputClientMarkedText: @unchecked Sendable {
    static let tsmUnderlineAttribute = NSAttributedString.Key("NSUnderline")
    static let tsmMarkedClauseSegmentAttribute = NSAttributedString.Key("NSMarkedClauseSegment")

    private enum Storage {
        case plain(String)
        case attributed(NSAttributedString)
    }

    private let storage: Storage

    var string: String {
        switch storage {
        case .plain(let text):
            return text
        case .attributed(let text):
            return text.string
        }
    }

    var isAttributed: Bool {
        if case .attributed = storage {
            return true
        }
        return false
    }

    var attributeKeyNames: Set<String> {
        guard case .attributed(let text) = storage,
              text.length > 0 else {
            return []
        }
        var names: Set<String> = []
        text.enumerateAttributes(
            in: NSRange(location: 0, length: text.length),
            options: []
        ) { attributes, _, _ in
            attributes.keys.forEach { names.insert($0.rawValue) }
        }
        return names
    }

    var imkObject: Any {
        switch storage {
        case .plain(let text):
            return text
        case .attributed(let text):
            return text
        }
    }

    static func plain(_ text: String) -> InputClientMarkedText {
        InputClientMarkedText(storage: .plain(text))
    }

    static func attributed(_ text: NSAttributedString) -> InputClientMarkedText {
        InputClientMarkedText(storage: .attributed(text))
    }

    static func emptyAttributed() -> InputClientMarkedText {
        .attributed(NSAttributedString())
    }

    static func composition(_ text: String) -> InputClientMarkedText {
        .attributed(markedAttributedString(text))
    }

    static func placeholder(_ text: String) -> InputClientMarkedText {
        .attributed(markedAttributedString(text))
    }

    private static func markedAttributedString(_ text: String) -> NSAttributedString {
        let range = NSRange(location: 0, length: (text as NSString).length)
        let attributedText = NSMutableAttributedString(string: text)
        if range.length > 0 {
            attributedText.setAttributes(
                [
                    tsmUnderlineAttribute: 1,
                    tsmMarkedClauseSegmentAttribute: 0
                ],
                range: range
            )
        }
        return attributedText
    }
}

protocol InputControllerClient: AnyObject, Sendable, InputClientGeometryProviding {
    var bundleIdentifier: String? { get }
    var feedbackTrackingID: ObjectIdentifier { get }
    var windowLevel: Int { get }

    func setMarkedText(
        _ text: InputClientMarkedText,
        selectionRange: NSRange,
        replacementRange: NSRange
    )
    func insertText(_ text: String, replacementRange: NSRange)
    func characterBeforeCaret() -> Character?
    func characterBeforeCaret(at selectedRange: NSRange) -> Character?
    func precedingTextBeforeCaret(maxUTF16Length: Int) -> String?
}

extension InputControllerClient {
    var feedbackTrackingID: ObjectIdentifier {
        ObjectIdentifier(self)
    }

    var windowLevel: Int {
        0
    }

    func characterBeforeCaret() -> Character? {
        nil
    }

    func characterBeforeCaret(at _: NSRange) -> Character? {
        characterBeforeCaret()
    }

    func precedingTextBeforeCaret(maxUTF16Length _: Int) -> String? {
        nil
    }
}

protocol InputControllerHost: AnyObject {
    var currentClient: InputControllerClient? { get }

    func applyCandidatePanelFrame(_ frame: CandidatePanelFrame, locale: KnowTypeLocale)
    func scheduleDelayedReanchor(_ operation: @escaping @Sendable () -> Void)
    func schedulePostInsertCaretVerification(_ operation: @escaping @Sendable () -> Void)
}


#if canImport(InputMethodKit)
import AppKit
@preconcurrency import InputMethodKit

final class IMKClientAdapterCache: @unchecked Sendable {
    private struct Entry {
        let clientID: ObjectIdentifier
        let client: IMKTextInput
        let adapter: IMKInputControllerClientAdapter
    }

    private let lock = NSLock()
    private let windowLevelCacheTTL: TimeInterval
    private let monotonicNow: @Sendable () -> TimeInterval
    private var currentEntry: Entry?

    init(
        windowLevelCacheTTL: TimeInterval = IMKInputControllerClientAdapter.defaultWindowLevelCacheTTL,
        monotonicNow: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.windowLevelCacheTTL = max(0, windowLevelCacheTTL)
        self.monotonicNow = monotonicNow
    }

    func adapter(for sender: Any?) -> IMKInputControllerClientAdapter? {
        guard let client = sender as? IMKTextInput else {
            return nil
        }
        let clientObject = client as AnyObject
        let clientID = ObjectIdentifier(clientObject)
        lock.lock()
        defer { lock.unlock() }
        if let existing = currentEntry,
           existing.clientID == clientID,
           (existing.client as AnyObject) === clientObject {
            return existing.adapter
        }
        let created = IMKInputControllerClientAdapter(
            client: client,
            windowLevelCacheTTL: windowLevelCacheTTL,
            monotonicNow: monotonicNow
        )
        currentEntry = Entry(
            clientID: clientID,
            client: client,
            adapter: created
        )
        return created
    }

    func invalidateWindowLevel() {
        lock.lock()
        let adapter = currentEntry?.adapter
        lock.unlock()
        adapter?.invalidateCachedWindowLevel()
    }

    func clear() {
        lock.lock()
        currentEntry = nil
        lock.unlock()
    }
}

final class IMKInputControllerClientAdapter: InputControllerClient, @unchecked Sendable {
    static let defaultWindowLevelCacheTTL: TimeInterval = 1.0

    private let client: IMKTextInput
    private let windowLevelCacheTTL: TimeInterval
    private let monotonicNow: @Sendable () -> TimeInterval
    private let metadataLock = NSLock()
    private var cachedBundleIdentifier: String??
    private var cachedWindowLevel: (level: Int, timestamp: TimeInterval)?

    init(
        client: IMKTextInput,
        windowLevelCacheTTL: TimeInterval = IMKInputControllerClientAdapter.defaultWindowLevelCacheTTL,
        monotonicNow: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.client = client
        self.windowLevelCacheTTL = max(0, windowLevelCacheTTL)
        self.monotonicNow = monotonicNow
    }

    var bundleIdentifier: String? {
        metadataLock.lock()
        if let cachedBundleIdentifier {
            metadataLock.unlock()
            return cachedBundleIdentifier
        }
        metadataLock.unlock()
        let resolved = client.bundleIdentifier()
        metadataLock.lock()
        cachedBundleIdentifier = .some(resolved)
        metadataLock.unlock()
        return resolved
    }

    var processIdentifier: pid_t? {
        guard let bundleID = bundleIdentifier, !bundleID.isEmpty else {
            return nil
        }
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier == bundleID {
            return frontmost.processIdentifier
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        return (running.first(where: \.isActive) ?? running.first)?.processIdentifier
    }

    var feedbackTrackingID: ObjectIdentifier {
        ObjectIdentifier(client as AnyObject)
    }

    var windowLevel: Int {
        let now = monotonicNow()
        metadataLock.lock()
        if let cached = cachedWindowLevel,
           windowLevelCacheTTL > 0,
           now >= cached.timestamp,
           now - cached.timestamp < windowLevelCacheTTL {
            metadataLock.unlock()
            return cached.level
        }
        metadataLock.unlock()

        let resolved = Int(client.windowLevel())
        let resolvedAt = monotonicNow()
        metadataLock.lock()
        cachedWindowLevel = (resolved, resolvedAt)
        metadataLock.unlock()
        return resolved
    }

    func invalidateCachedWindowLevel() {
        metadataLock.lock()
        cachedWindowLevel = nil
        metadataLock.unlock()
    }

    var selectedRange: NSRange {
        client.selectedRange()
    }

    var markedRange: NSRange? {
        let range = client.markedRange()
        guard range.safeEndLocation != nil else {
            return nil
        }
        return range
    }

    func firstRect(forCharacterRange range: NSRange) -> CGRect {
        client.firstRect(forCharacterRange: range, actualRange: nil)
    }

    func lineHeightRect(forCharacterIndex index: Int) -> CGRect {
        var rect = NSRect.zero
        _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
        return rect
    }

    func characterBeforeCaret() -> Character? {
        characterBeforeCaret(at: selectedRange)
    }

    func characterBeforeCaret(at range: NSRange) -> Character? {
        guard range.isValidCollapsedRange,
              range.location > 0 else {
            return nil
        }
        let requestedRange = NSRange(location: range.location - 1, length: 1)
        guard let text = client.attributedSubstring(from: requestedRange)?.string else {
            return nil
        }
        let nsText = text as NSString
        guard nsText.length == 1 else {
            return nil
        }
        let codeUnit = nsText.character(at: 0)
        if Self.isUTF16LeadSurrogate(codeUnit) {
            return nil
        }
        if Self.isUTF16TrailSurrogate(codeUnit) {
            guard range.location >= 2 else {
                return nil
            }
            let surrogateRange = NSRange(location: range.location - 2, length: 2)
            guard let surrogateText = client.attributedSubstring(from: surrogateRange)?.string else {
                return nil
            }
            let nsSurrogate = surrogateText as NSString
            guard nsSurrogate.length == 2,
                  Self.isUTF16LeadSurrogate(nsSurrogate.character(at: 0)),
                  Self.isUTF16TrailSurrogate(nsSurrogate.character(at: 1)) else {
                return nil
            }
            return surrogateText.last
        }
        return text.first
    }

    func precedingTextBeforeCaret(maxUTF16Length: Int) -> String? {
        guard maxUTF16Length > 0 else {
            return nil
        }
        let range = selectedRange
        guard range.isValidCollapsedRange else {
            return nil
        }
        if range.location == 0 {
            return ""
        }
        let fetchLength = min(range.location, maxUTF16Length)
        let fetchRange = NSRange(location: range.location - fetchLength, length: fetchLength)
        guard let attributed = client.attributedSubstring(from: fetchRange) else {
            return nil
        }
        return Self.strippingOrphanSurrogates(CFAttributedStringGetString(attributed as CFAttributedString))
    }

    static func strippingOrphanSurrogates(_ cfText: CFString) -> String {
        let totalLength = CFStringGetLength(cfText)
        var start = 0
        var end = totalLength
        if start < end, isUTF16TrailSurrogate(CFStringGetCharacterAtIndex(cfText, start)) {
            start += 1
        }
        if start < end, isUTF16LeadSurrogate(CFStringGetCharacterAtIndex(cfText, end - 1)) {
            end -= 1
        }
        guard start < end else {
            return ""
        }
        if start == 0, end == totalLength {
            return cfText as String
        }
        guard let sliced = CFStringCreateWithSubstring(
            kCFAllocatorDefault,
            cfText,
            CFRange(location: start, length: end - start)
        ) else {
            return ""
        }
        return sliced as String
    }

    static func strippingOrphanSurrogates(_ text: String) -> String {
        var result = strippingOrphanSurrogates(text as CFString)
        if result.first == "\u{FFFD}" {
            result.removeFirst()
        }
        if result.last == "\u{FFFD}" {
            result.removeLast()
        }
        return result
    }

    private static func isUTF16LeadSurrogate(_ codeUnit: unichar) -> Bool {
        (0xD800...0xDBFF).contains(codeUnit)
    }

    private static func isUTF16TrailSurrogate(_ codeUnit: unichar) -> Bool {
        (0xDC00...0xDFFF).contains(codeUnit)
    }

    func setMarkedText(
        _ text: InputClientMarkedText,
        selectionRange: NSRange,
        replacementRange: NSRange
    ) {
        client.setMarkedText(
            text.imkObject,
            selectionRange: selectionRange,
            replacementRange: replacementRange
        )
    }

    func insertText(_ text: String, replacementRange: NSRange) {
        client.insertText(text, replacementRange: replacementRange)
    }
}
#endif
