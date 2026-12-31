import CoreGraphics
import Foundation

/// Primitive and semantic spacing tokens shared across KnowType AppKit and SwiftUI surfaces.
public enum DesignSpacing: Sendable {
    public static let xxs: CGFloat = 2
    public static let xs: CGFloat = 4
    public static let sm: CGFloat = 6
    public static let md: CGFloat = 8
    public static let lg: CGFloat = 12
    public static let xl: CGFloat = 16
    public static let xxl: CGFloat = 20

    public enum CandidatePanel: Sendable {
        public static let contentTopBottom: CGFloat = 4
        public static let contentLeadingTrailing: CGFloat = 5
        public static let itemTopBottom: CGFloat = 1
        public static let itemLeading: CGFloat = 5
        public static let itemTrailing: CGFloat = 7
        public static let horizontalItemSpacing: CGFloat = 2
        public static let verticalItemSpacing: CGFloat = 2
        public static let shortcutTextSpacing: CGFloat = 3
        public static let accessoryTextSpacing: CGFloat = 4
        public static let aiBadgeSpacing: CGFloat = 4
        public static let headerSeparatorExtraSpacing: CGFloat = 5
        public static let visibleFrameInset: CGFloat = 8
        public static let verticalAnchorSpacing: CGFloat = 6
    }

    public enum Settings: Sendable {
        public static let pageHeaderTop: CGFloat = 18
        public static let pageHeaderHorizontal: CGFloat = 20
        public static let pageHeaderTitleSpacing: CGFloat = 4
        public static let pageSectionSpacing: CGFloat = 12
        public static let pageBottomPadding: CGFloat = 12
        public static let cardPadding: CGFloat = 14
        public static let cardContentSpacing: CGFloat = 8
        public static let cardGridSpacing: CGFloat = 12
        public static let bannerPaddingHorizontal: CGFloat = 12
        public static let bannerPaddingVertical: CGFloat = 10
        public static let pillPaddingHorizontal: CGFloat = 8
        public static let pillPaddingVertical: CGFloat = 3
        public static let keycapPaddingHorizontal: CGFloat = 6
        public static let keycapPaddingVertical: CGFloat = 2
        public static let keycapSpacing: CGFloat = 4
    }
}
