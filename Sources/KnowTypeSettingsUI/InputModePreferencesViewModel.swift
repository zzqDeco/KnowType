import Combine
import Foundation
import KnowTypeCore

@MainActor
public final class InputModePreferencesViewModel: ObservableObject {
    @Published public private(set) var preferences: InputModePreferences
    @Published public private(set) var lastErrorMessage: String?

    private let store: any InputModePreferenceStore
    private let defaultsObserver: UserDefaultsObserverBox

    public init(
        store: any InputModePreferenceStore = UserDefaultsInputModePreferenceStore.defaultStore(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.store = store
        self.preferences = store.loadPreferences()
        self.lastErrorMessage = nil
        self.defaultsObserver = UserDefaultsObserverBox(center: notificationCenter)
        let token = notificationCenter.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.reload()
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.reload()
                }
            }
        }
        self.defaultsObserver.install(token)
    }

    public func reload() {
        let latest = store.loadPreferences()
        if latest != preferences {
            preferences = latest
        }
    }

    public func setGlobalSymbolWidth(_ width: InputSymbolWidth) {
        update { $0.globalSymbolWidth = width }
    }

    public func resetToDefaults() {
        persist(.standard)
    }

    private func update(_ mutate: (inout InputModePreferences) -> Void) {
        var updated = preferences
        mutate(&updated)
        persist(updated)
    }

    private func persist(_ updated: InputModePreferences) {
        do {
            try store.savePreferences(updated)
            preferences = updated
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }
}
