import CoreGraphics
import Foundation
import KnowTypeCore

public enum CandidateAnchorSource: String, Sendable, Equatable {
    case firstRectMarkedEnd
    case firstRectSelectedEnd
    case firstRectMarkedStart
    case firstRectSelectedStart
    case lineHeightRect
    case accessibilityFocusedRange
    case lastUsableScoped
    case safeScreenFallback
    case none
}

public struct CandidateAnchorContext: Sendable, Equatable {
    public var compositionID: Int
    public var appBundleID: String?
    public var clientPID: pid_t?
    public var now: Date

    public init(
        compositionID: Int,
        appBundleID: String? = nil,
        clientPID: pid_t? = nil,
        now: Date = Date()
    ) {
        self.compositionID = compositionID
        self.appBundleID = appBundleID
        self.clientPID = clientPID
        self.now = now
    }
}

public struct CandidateAnchorResult: Sendable, Equatable {
    public var rect: CGRect
    public var source: CandidateAnchorSource
    public var isFresh: Bool

    public init(rect: CGRect, source: CandidateAnchorSource, isFresh: Bool) {
        self.rect = rect
        self.source = source
        self.isFresh = isFresh
    }

    public static let none = CandidateAnchorResult(rect: .zero, source: .none, isFresh: false)
}

public struct CandidateAnchorCharacterRange: Sendable, Equatable {
    public var range: NSRange
    public var source: CandidateAnchorSource

    public init(range: NSRange, source: CandidateAnchorSource) {
        self.range = range
        self.source = source
    }
}

public struct CandidateAnchorScreen: Sendable, Equatable {
    public var identifier: String
    public var frame: CGRect
    public var visibleFrame: CGRect

    public init(identifier: String, frame: CGRect, visibleFrame: CGRect) {
        self.identifier = identifier
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

public protocol ScreenGeometryProviding {
    var screens: [CandidateAnchorScreen] { get }
}

public extension ScreenGeometryProviding {
    func screen(containing rect: CGRect) -> CandidateAnchorScreen? {
        let point = CGPoint(x: rect.minX, y: rect.midY)
        return screens.first { screen in
            screen.frame.insetBy(dx: -2, dy: -2).contains(point)
        } ?? screens.first { screen in
            let expandedRect = rect.insetBy(dx: rect.width == 0 ? -1 : 0, dy: -1)
            return screen.frame.intersects(expandedRect)
        }
    }
}

public protocol InputClientGeometryProviding {
    var selectedRange: NSRange { get }
    var markedRange: NSRange? { get }
    var processIdentifier: pid_t? { get }
    func firstRect(forCharacterRange range: NSRange) -> CGRect
    func lineHeightRect(forCharacterIndex index: Int) -> CGRect
}

public extension InputClientGeometryProviding {
    var processIdentifier: pid_t? { nil }
}

public protocol AccessibilityAnchorProviding {
    func focusedCaretRect(screenProvider: ScreenGeometryProviding) -> CGRect?
    func focusedCaretRect(
        screenProvider: ScreenGeometryProviding,
        preferredPID: pid_t?,
        preferredBundleID: String?
    ) -> CGRect?
}

public extension AccessibilityAnchorProviding {
    func focusedCaretRect(
        screenProvider: ScreenGeometryProviding,
        preferredPID _: pid_t?,
        preferredBundleID _: String?
    ) -> CGRect? {
        focusedCaretRect(screenProvider: screenProvider)
    }
}

public struct NoopAccessibilityAnchorProvider: AccessibilityAnchorProviding {
    public init() {}

    public func focusedCaretRect(screenProvider: ScreenGeometryProviding) -> CGRect? {
        nil
    }
}

public enum CandidateAnchorRejectionReason: String, Sendable, Equatable {
    case nullRect
    case infiniteRect
    case nonFiniteCoordinate
    case zeroHeight
    case offscreen
}

public enum CandidateAnchorValidation {
    public static let minimumCaretHeight: CGFloat = 3

    public static func normalized(_ rect: CGRect) -> CGRect {
        rect.standardized
    }

    public static func rejectionReason(
        for rect: CGRect,
        screenProvider: ScreenGeometryProviding
    ) -> CandidateAnchorRejectionReason? {
        if rect.isNull {
            return .nullRect
        }
        if rect.isInfinite {
            return .infiniteRect
        }
        guard rect.hasAllFiniteGeometry else {
            return .nonFiniteCoordinate
        }
        let standardized = rect.standardized
        guard standardized.hasAllFiniteGeometry else {
            return .nonFiniteCoordinate
        }
        if standardized.height <= minimumCaretHeight {
            return .zeroHeight
        }
        if screenProvider.screen(containing: standardized) == nil {
            return .offscreen
        }
        return nil
    }

    public static func isUsable(
        _ rect: CGRect,
        screenProvider: ScreenGeometryProviding
    ) -> Bool {
        rejectionReason(for: rect, screenProvider: screenProvider) == nil
    }
}

public enum CandidateAnchorCoordinateConverter {
    public static func appKitRect(
        fromAccessibilityRect rect: CGRect,
        screens: [CandidateAnchorScreen]
    ) -> CGRect? {
        guard !rect.isNull, !rect.isInfinite, rect.hasAllFiniteGeometry else {
            return nil
        }
        let standardized = rect.standardized
        guard standardized.hasAllFiniteGeometry,
              standardized.height > CandidateAnchorValidation.minimumCaretHeight else {
            return nil
        }
        guard let menuBarScreenTop = menuBarScreenTop(in: screens),
              menuBarScreenTop.isFinite else {
            return nil
        }

        let converted = CGRect(
            x: standardized.minX,
            y: menuBarScreenTop - standardized.maxY,
            width: standardized.width,
            height: standardized.height
        )
        guard converted.hasAllFiniteGeometry else {
            return nil
        }
        for screen in screens {
            let point = CGPoint(x: converted.minX, y: converted.midY)
            if screen.frame.insetBy(dx: -2, dy: -2).contains(point) {
                return converted
            }
        }
        return nil
    }

    private static func menuBarScreenTop(in screens: [CandidateAnchorScreen]) -> CGFloat? {
        screens.first(where: { $0.frame.minX == 0 && $0.frame.minY == 0 })?.frame.maxY
            ?? screens.first?.frame.maxY
    }
}

public final class CandidateAnchorResolver {
    static let accessibilityThrottleInterval: TimeInterval = 0.1

    private struct ScopedAnchor {
        var rect: CGRect
        var compositionID: Int
        var appBundleID: String?
        var screenID: String
        var timestamp: Date
    }

    private struct AccessibilityProbeScope: Hashable {
        var compositionID: Int
        var appBundleID: String?
    }

    private struct SnapshotScreenGeometryProvider: ScreenGeometryProviding {
        let screens: [CandidateAnchorScreen]
    }

    private let screenProvider: ScreenGeometryProviding
    private let accessibilityProvider: AccessibilityAnchorProviding
    private let maxLastUsableAge: TimeInterval
    private let traceEnabled: Bool
    private let perfDebugEnabled: Bool
    private let monotonicNow: () -> TimeInterval
    private var lastUsable: ScopedAnchor?
    private var accessibilityProbeTimes: [AccessibilityProbeScope: TimeInterval] = [:]
    private var imkGeometryFailureCounts: [AccessibilityProbeScope: Int] = [:]

    public init(
        screenProvider: ScreenGeometryProviding,
        accessibilityProvider: AccessibilityAnchorProviding = NoopAccessibilityAnchorProvider(),
        maxLastUsableAge: TimeInterval = 2,
        traceEnabled: Bool = ProcessInfo.processInfo.environment["KNOWTYPE_ANCHOR_DEBUG"] == "1",
        monotonicNow: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.screenProvider = screenProvider
        self.accessibilityProvider = accessibilityProvider
        self.maxLastUsableAge = maxLastUsableAge
        self.traceEnabled = traceEnabled
        self.perfDebugEnabled = InputDebugDiagnostics.isEnabled(.performance)
        self.monotonicNow = monotonicNow
    }

    public func reset() {
        lastUsable = nil
        accessibilityProbeTimes.removeAll(keepingCapacity: true)
        imkGeometryFailureCounts.removeAll(keepingCapacity: true)
    }

    public func resolve(
        client: InputClientGeometryProviding?,
        context: CandidateAnchorContext
    ) -> CandidateAnchorResult {
        var probeCount = 0
        let screens = SnapshotScreenGeometryProvider(screens: screenProvider.screens)
        let scope = AccessibilityProbeScope(
            compositionID: context.compositionID,
            appBundleID: context.appBundleID
        )
        imkGeometryFailureCounts = imkGeometryFailureCounts.filter {
            $0.key.compositionID == context.compositionID
        }
        let probeBudget = CandidateAnchorPolicy.geometryProbeBudget(
            bundleIdentifier: context.appBundleID,
            consecutiveIMKFailures: imkGeometryFailureCounts[scope] ?? 0
        )
        let shouldQueryIMKRanges = client != nil
            && (probeBudget.maxFirstRectProbes > 0 || probeBudget.maxLineHeightProbes > 0)
        let selectedRange = shouldQueryIMKRanges ? client?.selectedRange : nil
        let markedRange = shouldQueryIMKRanges ? client?.markedRange : nil

        if let client,
           let selectedRange,
           probeBudget.maxFirstRectProbes > 0 {
            for request in CandidateAnchorPolicy.characterRangeRequests(
                selectedRange: selectedRange,
                markedRange: markedRange
            ).prefix(probeBudget.maxFirstRectProbes) {
                probeCount += 1
                if let result = freshResult(
                    rect: client.firstRect(forCharacterRange: request.range),
                    source: request.source,
                    context: context,
                    probeCount: probeCount,
                    screens: screens
                ) {
                    imkGeometryFailureCounts[scope] = 0
                    return result
                }
            }
        }

        let scopedLastUsable = validatedScopedLastUsable(
            context: context,
            probeCount: probeCount,
            screens: screens
        )
        if let scopedLastUsable,
           canPrioritizeScopedAnchor(scopedLastUsable, screens: screens) {
            if client != nil, probeBudget.maxFirstRectProbes > 0 {
                imkGeometryFailureCounts[scope, default: 0] += 1
            }
            return scopedLastUsableResult(
                scopedLastUsable,
                context: context,
                probeCount: probeCount
            )
        }

        if let client,
           let selectedRange,
           probeBudget.maxLineHeightProbes > 0 {
            for index in CandidateAnchorPolicy.lineHeightCharacterIndexes(
                selectedRange: selectedRange,
                markedRange: markedRange
            ).prefix(probeBudget.maxLineHeightProbes) {
                probeCount += 1
                if let result = freshResult(
                    rect: client.lineHeightRect(forCharacterIndex: index),
                    source: .lineHeightRect,
                    context: context,
                    probeCount: probeCount,
                    screens: screens
                ) {
                    imkGeometryFailureCounts[scope] = 0
                    return result
                }
            }
        }

        if client != nil,
           probeBudget.maxFirstRectProbes > 0 || probeBudget.maxLineHeightProbes > 0 {
            imkGeometryFailureCounts[scope, default: 0] += 1
        }

        if shouldProbeAccessibility(context: context) {
            probeCount += 1
            let preferredPID = context.clientPID ?? client?.processIdentifier
            if let accessibilityRect = accessibilityProvider.focusedCaretRect(
                screenProvider: screens,
                preferredPID: preferredPID,
                preferredBundleID: context.appBundleID
            ) {
                if let result = freshResult(
                    rect: accessibilityRect,
                    source: .accessibilityFocusedRange,
                    context: context,
                    probeCount: probeCount,
                    screens: screens
                ) {
                    return result
                }
            } else {
                trace(
                    source: .accessibilityFocusedRange,
                    rect: .zero,
                    accepted: false,
                    reason: "unavailable",
                    context: context,
                    probeCount: probeCount
                )
            }
        } else {
            trace(
                source: .accessibilityFocusedRange,
                rect: .zero,
                accepted: false,
                reason: "throttled",
                context: context,
                probeCount: probeCount
            )
        }

        if let scopedLastUsable {
            return scopedLastUsableResult(
                scopedLastUsable,
                context: context,
                probeCount: probeCount
            )
        }

        if let result = safeScreenFallbackResult(context: context, probeCount: probeCount, screens: screens) {
            return result
        }

        trace(
            source: .none,
            rect: .zero,
            accepted: false,
            reason: "no-anchor",
            context: context,
            probeCount: probeCount
        )
        return .none
    }

    private func freshResult(
        rect: CGRect,
        source: CandidateAnchorSource,
        context: CandidateAnchorContext,
        probeCount: Int,
        screens: SnapshotScreenGeometryProvider
    ) -> CandidateAnchorResult? {
        if let rejection = CandidateAnchorValidation.rejectionReason(for: rect, screenProvider: screens) {
            trace(
                source: source,
                rect: rect,
                accepted: false,
                reason: rejection.rawValue,
                context: context,
                probeCount: probeCount
            )
            return nil
        }
        let normalizedRect = CandidateAnchorValidation.normalized(rect)
        guard let screen = screens.screen(containing: normalizedRect) else {
            trace(
                source: source,
                rect: rect,
                accepted: false,
                reason: CandidateAnchorRejectionReason.offscreen.rawValue,
                context: context,
                probeCount: probeCount
            )
            return nil
        }
        lastUsable = ScopedAnchor(
            rect: normalizedRect,
            compositionID: context.compositionID,
            appBundleID: context.appBundleID,
            screenID: screen.identifier,
            timestamp: context.now
        )
        trace(
            source: source,
            rect: normalizedRect,
            accepted: true,
            reason: nil,
            context: context,
            probeCount: probeCount
        )
        return CandidateAnchorResult(rect: normalizedRect, source: source, isFresh: true)
    }

    private func validatedScopedLastUsable(
        context: CandidateAnchorContext,
        probeCount: Int,
        screens: SnapshotScreenGeometryProvider
    ) -> ScopedAnchor? {
        guard let lastUsable else {
            return nil
        }
        guard lastUsable.compositionID == context.compositionID else {
            traceScopedAnchorRejection("composition-mismatch", context: context, probeCount: probeCount)
            return nil
        }
        guard lastUsable.appBundleID == context.appBundleID else {
            traceScopedAnchorRejection("app-mismatch", context: context, probeCount: probeCount)
            return nil
        }
        let age = context.now.timeIntervalSince(lastUsable.timestamp)
        guard age >= 0, age <= maxLastUsableAge else {
            traceScopedAnchorRejection("expired", context: context, probeCount: probeCount)
            return nil
        }
        guard let screen = screens.screen(containing: lastUsable.rect),
              screen.identifier == lastUsable.screenID else {
            traceScopedAnchorRejection("screen-mismatch", context: context, probeCount: probeCount)
            return nil
        }
        guard CandidateAnchorValidation.isUsable(lastUsable.rect, screenProvider: screens) else {
            traceScopedAnchorRejection("invalid-cache", context: context, probeCount: probeCount)
            return nil
        }
        return lastUsable
    }

    private func canPrioritizeScopedAnchor(
        _ anchor: ScopedAnchor,
        screens: SnapshotScreenGeometryProvider
    ) -> Bool {
        screens.screens.contains { $0.identifier == anchor.screenID }
    }

    private func scopedLastUsableResult(
        _ anchor: ScopedAnchor,
        context: CandidateAnchorContext,
        probeCount: Int
    ) -> CandidateAnchorResult {
        trace(
            source: .lastUsableScoped,
            rect: anchor.rect,
            accepted: true,
            reason: nil,
            context: context,
            probeCount: probeCount
        )
        return CandidateAnchorResult(rect: anchor.rect, source: .lastUsableScoped, isFresh: false)
    }

    private func shouldProbeAccessibility(context: CandidateAnchorContext) -> Bool {
        let attemptTime = monotonicNow()
        accessibilityProbeTimes = accessibilityProbeTimes.filter { _, timestamp in
            let elapsed = attemptTime - timestamp
            return elapsed >= 0 && elapsed < Self.accessibilityThrottleInterval
        }
        let scope = AccessibilityProbeScope(
            compositionID: context.compositionID,
            appBundleID: context.appBundleID
        )
        guard accessibilityProbeTimes[scope] == nil else {
            return false
        }
        accessibilityProbeTimes[scope] = attemptTime
        return true
    }

    private func traceScopedAnchorRejection(
        _ reason: String,
        context: CandidateAnchorContext,
        probeCount: Int
    ) {
        trace(
            source: .lastUsableScoped,
            rect: .zero,
            accepted: false,
            reason: reason,
            context: context,
            probeCount: probeCount
        )
    }

    private func safeScreenFallbackResult(
        context: CandidateAnchorContext,
        probeCount: Int,
        screens: SnapshotScreenGeometryProvider
    ) -> CandidateAnchorResult? {
        guard let screen = screens.screens.first else {
            trace(
                source: .safeScreenFallback,
                rect: .zero,
                accepted: false,
                reason: "no-screen",
                context: context,
                probeCount: probeCount
            )
            return nil
        }
        let visibleFrame = screen.visibleFrame
        guard visibleFrame.hasAllFiniteGeometry,
              visibleFrame.width > 0,
              visibleFrame.height > CandidateAnchorValidation.minimumCaretHeight else {
            trace(
                source: .safeScreenFallback,
                rect: visibleFrame,
                accepted: false,
                reason: "invalid-visible-frame",
                context: context,
                probeCount: probeCount
            )
            return nil
        }

        let rect = CGRect(
            x: visibleFrame.minX + min(max(visibleFrame.width * 0.15, 16), 96),
            y: visibleFrame.maxY - min(max(visibleFrame.height * 0.12, 40), 96),
            width: 0,
            height: max(18, CandidateAnchorValidation.minimumCaretHeight + 1)
        )
        if let rejection = CandidateAnchorValidation.rejectionReason(for: rect, screenProvider: screens) {
            trace(
                source: .safeScreenFallback,
                rect: rect,
                accepted: false,
                reason: rejection.rawValue,
                context: context,
                probeCount: probeCount
            )
            return nil
        }

        trace(
            source: .safeScreenFallback,
            rect: rect,
            accepted: true,
            reason: nil,
            context: context,
            probeCount: probeCount
        )
        return CandidateAnchorResult(rect: rect, source: .safeScreenFallback, isFresh: false)
    }

    private func trace(
        source: CandidateAnchorSource,
        rect: CGRect,
        accepted: Bool,
        reason: String?,
        context: CandidateAnchorContext,
        probeCount: Int
    ) {
        _ = rect
        guard traceEnabled || perfDebugEnabled else {
            return
        }
        InputDebugDiagnostics.emit(
            category: .anchor,
            fields: [
                .init(.stage, accepted ? "accepted" : "rejected"),
                .init(.anchorSource, source.rawValue),
                .init(.probeCount, probeCount),
                .init(.compositionID, context.compositionID),
                .init(.bundleID, context.appBundleID ?? "unknown"),
                .init(.handled, accepted),
                .init(.reason, reason ?? "-")
            ],
            force: traceEnabled
        )
    }
}

public enum CandidateAnchorRefreshPolicy {
    public static func shouldApplyDelayedAnchor(
        snapshotRawInput: String,
        currentRawInput: String,
        snapshotCompositionID: Int,
        currentCompositionID: Int,
        hasActiveComposition: Bool
    ) -> Bool {
        hasActiveComposition
            && !snapshotRawInput.isEmpty
            && snapshotRawInput == currentRawInput
            && snapshotCompositionID == currentCompositionID
    }
}

#if canImport(AppKit)
import AppKit

public struct AppKitScreenGeometryProvider: ScreenGeometryProviding {
    public init() {}

    public var screens: [CandidateAnchorScreen] {
        NSScreen.screens.enumerated().map { index, screen in
            let identifier = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
                .stringValue ?? "\(index)"
            return CandidateAnchorScreen(
                identifier: identifier,
                frame: screen.frame,
                visibleFrame: screen.visibleFrame
            )
        }
    }
}

#if canImport(ApplicationServices)
import ApplicationServices

public struct SystemAccessibilityAnchorProvider: AccessibilityAnchorProviding {
    enum ProbeTarget: Equatable {
        case application(pid_t)
        case systemWide
    }

    public init() {}

    public func focusedCaretRect(screenProvider: ScreenGeometryProviding) -> CGRect? {
        focusedCaretRect(
            screenProvider: screenProvider,
            preferredPID: nil,
            preferredBundleID: nil
        )
    }

    public func focusedCaretRect(
        screenProvider: ScreenGeometryProviding,
        preferredPID: pid_t?,
        preferredBundleID: String?
    ) -> CGRect? {
        guard AXIsProcessTrusted() else {
            return nil
        }

        let bundlePIDs: [pid_t]
        if let preferredBundleID, !preferredBundleID.isEmpty {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: preferredBundleID)
            let active = running.filter(\.isActive).map(\.processIdentifier)
            let inactive = running.filter { !$0.isActive }.map(\.processIdentifier)
            bundlePIDs = active + inactive
        } else {
            bundlePIDs = []
        }

        let targets = Self.probeTargets(
            preferredPID: preferredPID,
            bundlePIDs: bundlePIDs,
            frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            preferredBundleID: preferredBundleID
        )

        for target in targets {
            let rootElement: AXUIElement
            switch target {
            case .application(let pid):
                rootElement = AXUIElementCreateApplication(pid)
            case .systemWide:
                rootElement = AXUIElementCreateSystemWide()
            }
            let startedAt = ProcessInfo.processInfo.systemUptime
            if let rect = focusedCaretRect(forRootElement: rootElement, screenProvider: screenProvider) {
                return rect
            }
            if ProcessInfo.processInfo.systemUptime - startedAt >= Self.singleTargetTimeoutShortCircuitSeconds {
                break
            }
        }
        return nil
    }

    static let maximumProbeTargets = 2
    private static let singleTargetTimeoutShortCircuitSeconds: TimeInterval = 0.045

    static func candidatePIDs(
        preferredPID: pid_t?,
        bundlePIDs: [pid_t],
        frontmostPID: pid_t?
    ) -> [pid_t] {
        var ordered: [pid_t] = []
        var seen: Set<pid_t> = []
        func appendIfValid(_ pid: pid_t?) {
            guard let pid, pid > 0, seen.insert(pid).inserted else {
                return
            }
            ordered.append(pid)
        }
        appendIfValid(preferredPID)
        for pid in bundlePIDs {
            appendIfValid(pid)
        }
        appendIfValid(frontmostPID)
        return ordered
    }

    static func probeTargets(
        preferredPID: pid_t?,
        bundlePIDs: [pid_t],
        frontmostPID: pid_t?,
        preferredBundleID: String?
    ) -> [ProbeTarget] {
        var ordered: [ProbeTarget] = []
        var seenPIDs: Set<pid_t> = []
        func appendPIDIfValid(_ pid: pid_t?) {
            guard let pid, pid > 0, seenPIDs.insert(pid).inserted else {
                return
            }
            ordered.append(.application(pid))
        }

        let hasExplicitBundle = preferredBundleID?.isEmpty == false
        if hasExplicitBundle || (preferredPID ?? 0) > 0 {
            if let preferredPID, preferredPID > 0 {
                appendPIDIfValid(preferredPID)
            } else if let primaryBundlePID = bundlePIDs.first(where: { $0 > 0 }) {
                appendPIDIfValid(primaryBundlePID)
            }
            ordered.append(.systemWide)
        } else {
            ordered.append(.systemWide)
            appendPIDIfValid(frontmostPID)
        }
        return Array(ordered.prefix(maximumProbeTargets))
    }

    private static let messagingTimeoutSeconds: Float = 0.05

    private func focusedCaretRect(
        forRootElement rootElement: AXUIElement,
        screenProvider: ScreenGeometryProviding
    ) -> CGRect? {
        AXUIElementSetMessagingTimeout(rootElement, Self.messagingTimeoutSeconds)
        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            rootElement,
            kAXFocusedUIElementAttribute as CFString,
            &focusedValue
        ) == .success,
              let focusedElement = focusedValue else {
            return nil
        }
        guard CFGetTypeID(focusedElement) == AXUIElementGetTypeID() else {
            return nil
        }
        let focusedAXElement = focusedElement as! AXUIElement
        AXUIElementSetMessagingTimeout(focusedAXElement, Self.messagingTimeoutSeconds)

        var selectedRangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            focusedAXElement,
            kAXSelectedTextRangeAttribute as CFString,
            &selectedRangeValue
        ) == .success,
              let selectedRangeValue,
              CFGetTypeID(selectedRangeValue) == AXValueGetTypeID() else {
            return nil
        }

        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            focusedAXElement,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            selectedRangeValue,
            &boundsValue
        ) == .success,
              let boundsValue,
              CFGetTypeID(boundsValue) == AXValueGetTypeID() else {
            return nil
        }

        var accessibilityRect = CGRect.zero
        guard AXValueGetValue(boundsValue as! AXValue, .cgRect, &accessibilityRect) else {
            return nil
        }
        return CandidateAnchorCoordinateConverter.appKitRect(
            fromAccessibilityRect: accessibilityRect,
            screens: screenProvider.screens
        )
    }
}
#endif
#endif
