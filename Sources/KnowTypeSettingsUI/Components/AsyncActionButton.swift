import KnowTypeDesignSystem
import SwiftUI

/// Standardized macOS action button displaying inline progress feedback while an async operation runs.
struct AsyncActionButton: View {
    let title: String
    let busyTitle: String?
    let systemImage: String
    let isBusy: Bool
    let isDisabled: Bool
    let role: ButtonRole?
    let action: () -> Void

    init(
        title: String,
        busyTitle: String? = nil,
        systemImage: String,
        isBusy: Bool,
        isDisabled: Bool = false,
        role: ButtonRole? = nil,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.busyTitle = busyTitle
        self.systemImage = systemImage
        self.isBusy = isBusy
        self.isDisabled = isDisabled
        self.role = role
        self.action = action
    }

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: DesignSpacing.sm) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: systemImage)
                }
                Text(isBusy ? (busyTitle ?? title) : title)
            }
        }
        .disabled(isBusy || isDisabled)
    }
}
