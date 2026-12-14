import Foundation

#if canImport(PreferencePanes)
@preconcurrency import AppKit
import KnowTypeSettingsUI
import PreferencePanes
@preconcurrency import SwiftUI

@objc(KnowTypePreferencePane)
public final class KnowTypePreferencePane: NSPreferencePane {
    private var hostingView: NSView?

    public override func loadMainView() -> NSView {
        let view = MainActor.assumeIsolated {
            Self.makeSettingsView()
        }
        hostingView = view
        mainView = view
        return view
    }

    @MainActor
    private static func makeSettingsView() -> NSView {
        let view = NSHostingView(
            rootView: KnowTypeSettingsRootView()
                .frame(minHeight: 480)
        )
        view.frame = NSRect(x: 0, y: 0, width: 668, height: 560)
        view.autoresizingMask = [.width, .height]
        return view
    }
}
#endif
