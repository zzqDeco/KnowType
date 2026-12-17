import Combine
import Foundation
import KnowTypeCore

@MainActor
public final class RuntimePreferencesViewModel: ObservableObject {
    @Published public private(set) var preferences: InputMethodRuntimePreferences
    @Published public private(set) var lastErrorMessage: String?

    private let store: any InputMethodRuntimePreferenceStore
    private let defaultsObserver: UserDefaultsObserverBox

    public init(
        store: any InputMethodRuntimePreferenceStore = UserDefaultsInputMethodRuntimePreferenceStore.defaultStore(),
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

    public func setCandidatePageSize(_ pageSize: Int) {
        update { $0.candidatePageSize = InputMethodRuntimePreferences.clampedCandidatePageSize(pageSize) }
    }

    public func setCandidateLayoutMode(_ mode: CandidatePanelLayoutMode) {
        update { $0.candidateLayoutMode = mode }
    }

    public func setCloudContinuationEnabled(_ isEnabled: Bool) {
        update { $0.cloudContinuationEnabled = isEnabled }
    }

    public func resetToDefaults() {
        persist(.standard)
    }

    private func update(_ mutate: (inout InputMethodRuntimePreferences) -> Void) {
        var updated = preferences
        mutate(&updated)
        persist(updated)
    }

    private func persist(_ updated: InputMethodRuntimePreferences) {
        do {
            try store.savePreferences(updated)
            preferences = updated
            lastErrorMessage = nil
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }
}

final class UserDefaultsObserverBox: @unchecked Sendable {
    private let center: NotificationCenter
    private let lock = NSLock()
    private var token: NSObjectProtocol?

    init(center: NotificationCenter) {
        self.center = center
    }

    func install(_ token: NSObjectProtocol) {
        lock.lock()
        let previous = self.token
        self.token = token
        lock.unlock()
        if let previous {
            center.removeObserver(previous)
        }
    }

    deinit {
        lock.lock()
        let current = token
        token = nil
        lock.unlock()
        if let current {
            center.removeObserver(current)
        }
    }
}
