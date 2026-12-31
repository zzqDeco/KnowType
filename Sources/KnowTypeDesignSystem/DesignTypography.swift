import CoreGraphics
import Foundation

#if canImport(AppKit)
import AppKit
#endif

#if canImport(SwiftUI)
import SwiftUI
#endif

/// Typography scale and font builders shared across Candidate Panel (AppKit) and Settings Center (SwiftUI).
public enum DesignTypography: Sendable {
    public enum CandidatePanel: Sendable {
        public static let primaryTextSize: CGFloat = 15
        public static let shortcutTextSize: CGFloat = 10.5
        public static let rawTextSize: CGFloat = 13.5
        public static let aiBadgeTextSize: CGFloat = 9.5

        #if canImport(AppKit)
        public static func primaryFont() -> NSFont {
            .systemFont(ofSize: primaryTextSize, weight: .regular)
        }

        public static func aiRecommendationFont() -> NSFont {
            .systemFont(ofSize: primaryTextSize, weight: .regular)
        }

        public static func rawInputFont() -> NSFont {
            .monospacedSystemFont(ofSize: rawTextSize, weight: .regular)
        }

        public static func shortcutFont() -> NSFont {
            .monospacedDigitSystemFont(ofSize: shortcutTextSize, weight: .medium)
        }

        public static func aiBadgeFont() -> NSFont {
            .systemFont(ofSize: aiBadgeTextSize, weight: .semibold)
        }
        #endif
    }

    #if canImport(SwiftUI)
    public enum Settings: Sendable {
        public static let pageTitle: Font = .title2.weight(.semibold)
        public static let pageSubtitle: Font = .body
        public static let sectionHeading: Font = .headline
        public static let cardTitle: Font = .subheadline.weight(.medium)
        public static let cardValue: Font = .callout.weight(.semibold)
        public static let actionTileTitle: Font = .callout.weight(.medium)
        public static let body: Font = .body
        public static let callout: Font = .callout
        public static let footnote: Font = .footnote
        public static let caption: Font = .caption
        public static let badge: Font = .caption.weight(.medium)
        public static let keycap: Font = .system(size: 11.5, weight: .medium, design: .rounded)
        public static let monospacedBody: Font = .system(.body, design: .monospaced)
        public static let monospacedCaption: Font = .system(.caption, design: .monospaced)
    }
    #endif
}
