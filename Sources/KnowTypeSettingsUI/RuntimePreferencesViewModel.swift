import Combine
import Foundation
import KnowTypeCore

@MainActor
public final class RuntimePreferencesViewModel: ObservableObject {
    @Published public private(set) var preferences: InputMethodRuntimePreferences
    @Published public private(set) var lastErrorMessage: String?

    private let store: any InputMethodRuntimePreferenceStore
    private let notificationCenter: NotificationCenter
    private let defaultsObserver: UserDefaultsObserverBox

    public init(
        store: any InputMethodRuntimePreferenceStore = UserDefaultsInputMethodRuntimePreferenceStore.defaultStore(),
        notificationCenter: NotificationCenter = .default
    ) {
        self.store = store
        self.notificationCenter = notificationCenter
        self.preferences = store.loadPreferences()
        self.lastErrorMessage = nil
        self.defaultsObserver = UserDefaultsObserverBox(center: notificationCenter)
        let defaultsToken = notificationCenter.addObserver(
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
        let preferenceToken = notificationCenter.addObserver(
            forName: InputMethodRuntimePreferences.didChangeNotification,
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
        self.defaultsObserver.install([defaultsToken, preferenceToken])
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
            notificationCenter.post(
                name: InputMethodRuntimePreferences.didChangeNotification,
                object: nil
            )
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }
}

final class UserDefaultsObserverBox: @unchecked Sendable {
    private let center: NotificationCenter
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    init(center: NotificationCenter) {
        self.center = center
    }

    func install(_ newTokens: [NSObjectProtocol]) {
        lock.lock()
        let previous = self.tokens
        self.tokens = newTokens
        lock.unlock()
        for token in previous {
            center.removeObserver(token)
        }
    }

    deinit {
        lock.lock()
        let current = tokens
        tokens = []
        lock.unlock()
        for token in current {
            center.removeObserver(token)
        }
    }
}
