import Foundation

#if canImport(SwiftUI)
import SwiftUI
#endif

/// Motion and feedback timing tokens shared across AppKit and SwiftUI components.
public enum DesignMotion: Sendable {
    public static let hoverDuration: TimeInterval = 0.10
    public static let copyFeedbackResetNanoseconds: UInt64 = 2_000_000_000

    #if canImport(SwiftUI)
    public static let microEaseOut: Animation = .easeOut(duration: hoverDuration)
    #endif
}
