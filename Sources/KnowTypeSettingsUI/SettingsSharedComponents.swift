import Foundation
import SwiftUI

func settingsString(_ key: String) -> String {
    SettingsLocalization.string(key)
}

func settingsFormat(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: settingsString(key), arguments: arguments)
}

enum SettingsSupportURLs {
    static var support: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/KnowType", isDirectory: true)
    }

    static var logs: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/KnowType", isDirectory: true)
    }

    static var rimeUser: URL {
        support.appendingPathComponent("Rime", isDirectory: true)
    }
}

struct SettingsDirectoryLink: View {
    let title: String
    let systemImage: String
    let url: URL
    @Environment(\.openURL) private var openURL
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                do {
                    errorMessage = nil
                    let preparedURL = try SettingsDirectoryOpener.prepareDirectoryForOpening(url)
                    openURL(preparedURL)
                } catch {
                    errorMessage = error.localizedDescription
                }
            } label: {
                Label(title, systemImage: systemImage)
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }
}

struct SettingsForm<Content: View>: View {
    let title: String
    let subtitle: String?
    let content: Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                if let subtitle {
                    Text(subtitle)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            Form {
                content
            }
            .formStyle(.grouped)
        }
        .padding(.bottom, 12)
        .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct MonospacedText: View {
    let value: String

    init(_ value: String) {
        self.value = value
    }

    var body: some View {
        Text(value)
            .font(.system(.body, design: .monospaced))
            .textSelection(.enabled)
    }
}
