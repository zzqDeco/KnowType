import Foundation

#if canImport(AppKit)
import AppKit
import KnowTypeDesignSystem
import KnowTypeSettingsUI
import SwiftUI

@objc(KnowTypePreferencesWindowController)
public final class KnowTypePreferencesWindowController: NSWindowController {
    @MainActor
    private static var sharedInstance: KnowTypePreferencesWindowController?

    private let notificationCenter: NotificationCenter

    @MainActor
    public static var shared: KnowTypePreferencesWindowController {
        shared { KnowTypePreferencesWindowController() }
    }

    @MainActor
    static func shared(
        makeController: @MainActor () -> KnowTypePreferencesWindowController
    ) -> KnowTypePreferencesWindowController {
        if let sharedInstance {
            return sharedInstance
        }
        let controller = makeController()
        sharedInstance = controller
        return controller
    }

    @MainActor
    static func resetSharedInstanceForTesting() {
        sharedInstance = nil
    }

    public convenience init() {
        self.init(window: Self.makeWindow(), notificationCenter: .default)
    }

    convenience init(
        rootView: KnowTypeSettingsRootView,
        notificationCenter: NotificationCenter = .default
    ) {
        self.init(window: Self.makeWindow(rootView: rootView), notificationCenter: notificationCenter)
    }

    public override init(window: NSWindow?) {
        self.notificationCenter = .default
        super.init(window: window ?? Self.makeWindow())
    }

    init(window: NSWindow?, notificationCenter: NotificationCenter) {
        self.notificationCenter = notificationCenter
        super.init(window: window ?? Self.makeWindow())
    }

    public required init?(coder: NSCoder) {
        self.notificationCenter = .default
        super.init(coder: coder)
        window = Self.makeWindow()
    }

    public override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        notificationCenter.post(
            name: KnowTypeSettingsNotifications.windowDidShow,
            object: window
        )
    }

    private static func makeWindow(
        rootView: KnowTypeSettingsRootView = KnowTypeSettingsRootView()
    ) -> NSWindow {
        let contentView = NSHostingView(
            rootView: rootView
                .frame(
                    minWidth: SettingsLayoutTokens.windowMinWidth,
                    minHeight: SettingsLayoutTokens.windowMinHeight
                )
        )
        let window = NSWindow(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: SettingsLayoutTokens.windowDefaultWidth,
                height: SettingsLayoutTokens.windowDefaultHeight
            ),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = SettingsLocalization.string("settings.window.title")
        window.minSize = NSSize(
            width: SettingsLayoutTokens.windowMinWidth,
            height: SettingsLayoutTokens.windowMinHeight
        )
        window.contentView = contentView
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = false
        window.tabbingMode = .disallowed
        if #available(macOS 11.0, *) {
            window.toolbarStyle = .unified
        }
        window.center()
        window.setFrameAutosaveName("KnowTypePreferencesWindow")
        return window
    }
}
#endif
