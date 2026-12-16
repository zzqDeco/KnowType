import SwiftUI

struct LexiconSettingsView: View {
    @ObservedObject var viewModel: LexiconSettingsViewModel

    var body: some View {
        let presentation = LexiconSettingsPresentation(viewModel: viewModel)

        SettingsForm(title: SettingsSection.lexicons.title) {
            Section(settingsString("settings.lexicon.section.local")) {
                if presentation.isLoading && presentation.lastRefreshDate == nil {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(presentation.loadingLabel)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    LabeledContent(presentation.loadedEntries.label, value: presentation.loadedEntries.value)
                }
                if let lastRefreshDate = presentation.lastRefreshDate {
                    LabeledContent(presentation.lastRefreshLabel, value: lastRefreshDate.formatted(date: .abbreviated, time: .standard))
                }
                Button {
                    viewModel.triggerRefresh()
                } label: {
                    Label(presentation.refreshActionLabel, systemImage: "arrow.clockwise")
                }
                .disabled(presentation.isLoading)
                Button {
                    Task {
                        _ = await viewModel.createSampleLexiconResource()
                    }
                } label: {
                    Label(presentation.createSampleActionLabel, systemImage: "doc.badge.plus")
                }
                Button {
                    Task {
                        await viewModel.installRecommendedLexiconPack()
                    }
                } label: {
                    Label(presentation.installRecommendedPackActionLabel, systemImage: "square.and.arrow.down")
                }
                .disabled(presentation.isInstallingRecommendedPack)
                if presentation.showsCreateMissingDirectoriesAction {
                    Button {
                        Task {
                            _ = await viewModel.createMissingDirectories()
                        }
                    } label: {
                        Label(presentation.createMissingDirectoriesActionLabel, systemImage: "folder.badge.plus")
                    }
                }
                if let lastActionMessage = presentation.lastActionMessage {
                    Text(lastActionMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section(settingsString("settings.lexicon.section.advanced")) {
                DisclosureGroup(settingsString("settings.lexicon.disclosure.directories")) {
                    ForEach(presentation.directories) { directory in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(directory.sectionTitle)
                                .font(.headline)
                            LabeledContent(directory.status.label, value: directory.status.value)
                            LabeledContent(directory.resourceFiles.label, value: directory.resourceFiles.value)
                            LabeledContent(directory.loadedEntries.label, value: directory.loadedEntries.value)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(directory.pathLabel)
                                    .foregroundStyle(.secondary)
                                MonospacedText(directory.path)
                            }

                            ForEach(directory.installedPacks) { pack in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(pack.title)
                                        .font(.headline)
                                    LabeledContent(pack.entries.label, value: pack.entries.value)
                                    LabeledContent(pack.license.label, value: pack.license.value)
                                    LabeledContent(pack.installedAt.label, value: pack.installedAt.value)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(pack.source.label)
                                            .foregroundStyle(.secondary)
                                        MonospacedText(pack.source.value)
                                    }
                                }
                                .padding(.top, 4)
                            }

                            if !directory.diagnostics.isEmpty {
                                ForEach(directory.diagnostics) { diagnostic in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(diagnostic.title)
                                            .font(.headline)
                                        Text(diagnostic.message)
                                            .foregroundStyle(.red)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                DisclosureGroup(settingsString("settings.lexicon.section.format")) {
                    ForEach(presentation.formatRows) { row in
                        LabeledContent(row.label, value: row.value)
                    }
                }
            }
        }
        .task {
            await viewModel.refreshIfNeeded()
        }
    }
}
