import Foundation

struct LexiconSettingsPresentation: Equatable, Sendable {
    var loadedEntries: SettingsKeyValuePresentation
    var lastRefreshLabel: String
    var lastRefreshDate: Date?
    var refreshActionLabel: String
    var loadingLabel: String
    var isLoading: Bool
    var createSampleActionLabel: String
    var installRecommendedPackActionLabel: String
    var isInstallingRecommendedPack: Bool
    var createMissingDirectoriesActionLabel: String
    var showsCreateMissingDirectoriesAction: Bool
    var lastActionMessage: String?
    var directories: [LexiconDirectoryPresentation]
    var formatRows: [SettingsKeyValuePresentation]

    @MainActor
    init(viewModel: LexiconSettingsViewModel) {
        self.init(
            totalLoadedEntryCount: viewModel.totalLoadedEntryCount,
            lastRefreshDate: viewModel.lastRefreshDate,
            directories: viewModel.directories,
            lastActionMessage: viewModel.lastActionMessage,
            isInstallingRecommendedPack: viewModel.isInstallingRecommendedPack,
            isLoading: viewModel.isLoading
        )
    }

    init(
        totalLoadedEntryCount: Int,
        lastRefreshDate: Date?,
        directories: [LexiconDirectoryStatus],
        lastActionMessage: String?,
        isInstallingRecommendedPack: Bool = false,
        isLoading: Bool = false
    ) {
        self.loadedEntries = SettingsKeyValuePresentation(
            id: "lexicon.loadedEntries",
            label: SettingsLocalization.string("settings.lexicon.loadedEntries"),
            value: "\(totalLoadedEntryCount)"
        )
        self.lastRefreshLabel = SettingsLocalization.string("settings.lexicon.lastRefresh")
        self.lastRefreshDate = lastRefreshDate
        self.refreshActionLabel = SettingsLocalization.string("settings.lexicon.refresh")
        self.loadingLabel = SettingsLocalization.string("settings.lexicon.loading")
        self.isLoading = isLoading
        self.createSampleActionLabel = SettingsLocalization.string("settings.lexicon.createSample")
        self.installRecommendedPackActionLabel = isInstallingRecommendedPack
            ? SettingsLocalization.string("settings.lexicon.installingRecommended")
            : SettingsLocalization.string("settings.lexicon.installRecommended")
        self.isInstallingRecommendedPack = isInstallingRecommendedPack
        self.createMissingDirectoriesActionLabel = SettingsLocalization.string("settings.lexicon.createMissingDirectories")
        self.showsCreateMissingDirectoriesAction = directories.contains { !$0.exists }
        self.lastActionMessage = lastActionMessage
        self.directories = directories.map(LexiconDirectoryPresentation.init(status:))
        self.formatRows = [
            SettingsKeyValuePresentation(id: "lexicon.format.tsv", label: "TSV", value: "pinyin<TAB>text<TAB>confidence"),
            SettingsKeyValuePresentation(id: "lexicon.format.json", label: "JSON", value: "TraditionalInputLexiconEntry array")
        ]
    }
}

struct LexiconDirectoryPresentation: Equatable, Identifiable, Sendable {
    var id: String
    var sectionTitle: String
    var status: SettingsKeyValuePresentation
    var resourceFiles: SettingsKeyValuePresentation
    var loadedEntries: SettingsKeyValuePresentation
    var pathLabel: String
    var path: String
    var installedPacks: [InstalledLexiconPackPresentation]
    var diagnostics: [LexiconDiagnosticPresentation]

    init(status: LexiconDirectoryStatus) {
        self.id = status.id
        self.sectionTitle = SettingsLocalization.string("settings.lexicon.directory")
        self.status = SettingsKeyValuePresentation(
            id: "\(status.id).status",
            label: SettingsLocalization.string("settings.lexicon.status"),
            value: status.exists
                ? SettingsLocalization.string("settings.lexicon.status.available")
                : SettingsLocalization.string("settings.lexicon.status.missing")
        )
        self.resourceFiles = SettingsKeyValuePresentation(
            id: "\(status.id).resourceFiles",
            label: SettingsLocalization.string("settings.lexicon.resourceFiles"),
            value: "\(status.resourceFileCount)"
        )
        self.loadedEntries = SettingsKeyValuePresentation(
            id: "\(status.id).loadedEntries",
            label: SettingsLocalization.string("settings.lexicon.loadedEntries"),
            value: "\(status.loadedEntryCount)"
        )
        self.pathLabel = SettingsLocalization.string("settings.lexicon.path")
        self.path = status.directory.path
        self.installedPacks = status.installedPacks.map(InstalledLexiconPackPresentation.init(status:))
        self.diagnostics = status.diagnostics.map(LexiconDiagnosticPresentation.init(diagnostic:))
    }
}

struct InstalledLexiconPackPresentation: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var entries: SettingsKeyValuePresentation
    var license: SettingsKeyValuePresentation
    var source: SettingsKeyValuePresentation
    var installedAt: SettingsKeyValuePresentation

    init(status: InstalledLexiconPackStatus) {
        self.id = status.id
        self.title = status.displayName
        self.entries = SettingsKeyValuePresentation(
            id: "\(status.id).entries",
            label: SettingsLocalization.string("settings.lexicon.entries"),
            value: "\(status.entryCount)"
        )
        self.license = SettingsKeyValuePresentation(
            id: "\(status.id).license",
            label: SettingsLocalization.string("settings.lexicon.license"),
            value: status.licenseName
        )
        self.source = SettingsKeyValuePresentation(
            id: "\(status.id).source",
            label: SettingsLocalization.string("settings.lexicon.source"),
            value: status.sourceURL.absoluteString
        )
        self.installedAt = SettingsKeyValuePresentation(
            id: "\(status.id).installedAt",
            label: SettingsLocalization.string("settings.lexicon.installedAt"),
            value: status.installedAt.formatted(date: .abbreviated, time: .shortened)
        )
    }
}

struct LexiconDiagnosticPresentation: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var message: String

    init(diagnostic: LexiconDiagnosticStatus) {
        self.id = diagnostic.id
        self.title = diagnostic.resourceID
        self.message = diagnostic.message
    }
}
