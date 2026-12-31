#if canImport(AppKit)
import AppKit

/// Gesture and scroll-wheel paging state machine for candidate panel page navigation.
struct CandidatePanelScrollPagingState {
    static let deltaThreshold: CGFloat = 3
    static let wheelCooldown: TimeInterval = 0.120

    private var accumulatedGestureDelta: CGFloat = 0
    private var isGestureActive = false
    private var didPageDuringGesture = false
    private var lastWheelPageTimestamp: TimeInterval?

    mutating func navigation(
        forDelta delta: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase,
        timestamp: TimeInterval
    ) -> InputCandidateNavigation? {
        guard momentumPhase.isEmpty else {
            return nil
        }

        if phase.isEmpty {
            return wheelNavigation(
                forDelta: delta,
                hasPreciseScrollingDeltas: hasPreciseScrollingDeltas,
                timestamp: timestamp
            )
        }

        if phase.contains(.cancelled) {
            endGesture()
            return nil
        }
        if phase.contains(.began) || !isGestureActive {
            beginGesture()
        }

        accumulatedGestureDelta += delta
        var navigation: InputCandidateNavigation?
        if !didPageDuringGesture,
           abs(accumulatedGestureDelta) >= Self.deltaThreshold {
            didPageDuringGesture = true
            navigation = Self.navigation(forDelta: accumulatedGestureDelta)
        }

        if phase.contains(.ended) {
            endGesture()
        }
        return navigation
    }

    private mutating func wheelNavigation(
        forDelta delta: CGFloat,
        hasPreciseScrollingDeltas: Bool,
        timestamp: TimeInterval
    ) -> InputCandidateNavigation? {
        let reachesPagingThreshold = hasPreciseScrollingDeltas
            ? abs(delta) >= Self.deltaThreshold
            : delta != 0
        guard reachesPagingThreshold else {
            return nil
        }
        if let lastWheelPageTimestamp {
            let elapsed = timestamp - lastWheelPageTimestamp
            if elapsed >= 0 && elapsed < Self.wheelCooldown {
                return nil
            }
        }
        lastWheelPageTimestamp = timestamp
        return Self.navigation(forDelta: delta)
    }

    private mutating func beginGesture() {
        accumulatedGestureDelta = 0
        isGestureActive = true
        didPageDuringGesture = false
    }

    private mutating func endGesture() {
        accumulatedGestureDelta = 0
        isGestureActive = false
        didPageDuringGesture = false
    }

    private static func navigation(forDelta delta: CGFloat) -> InputCandidateNavigation {
        delta < 0 ? .pageDown : .pageUp
    }
}
#endif
