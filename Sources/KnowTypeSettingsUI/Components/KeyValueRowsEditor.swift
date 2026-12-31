import KnowTypeDesignSystem
import SwiftUI

/// Generic editable key-value row model for pure SwiftUI key-value list editing.
struct KeyValueEditorRow: Identifiable, Equatable, Sendable {
    var id: UUID
    var key: String
    var value: String

    init(id: UUID = UUID(), key: String, value: String) {
        self.id = id
        self.key = key
        self.value = value
    }
}

/// Pure reusable key-value rows editor (used for custom HTTP headers) backed by DesignSystem tokens.
struct KeyValueRowsEditor: View {
    let title: String
    let addButtonTitle: String
    let emptyMessage: String
    let keyPlaceholder: String
    let valuePlaceholder: String
    let removeHelpText: String
    @Binding var rows: [KeyValueEditorRow]
    let validationErrors: [String]
    let onRowsChanged: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSpacing.md) {
            HStack {
                Text(title)
                    .font(DesignTypography.Settings.sectionHeading)
                Spacer()
                Button {
                    rows.append(KeyValueEditorRow(key: "", value: ""))
                    onRowsChanged()
                } label: {
                    Label(addButtonTitle, systemImage: "plus")
                }
                .buttonStyle(.borderless)
            }

            if rows.isEmpty {
                Text(emptyMessage)
                    .font(DesignTypography.Settings.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach($rows) { $row in
                    HStack(spacing: DesignSpacing.md) {
                        TextField(keyPlaceholder, text: $row.key)
                            .onChange(of: row.key) { _ in
                                onRowsChanged()
                            }
                        TextField(valuePlaceholder, text: $row.value)
                            .onChange(of: row.value) { _ in
                                onRowsChanged()
                            }
                        Button(role: .destructive) {
                            rows.removeAll { $0.id == row.id }
                            onRowsChanged()
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help(removeHelpText)
                    }
                }
            }

            if !validationErrors.isEmpty {
                InlineNoticeBanner(tone: .danger, messages: validationErrors)
            }
        }
    }
}
