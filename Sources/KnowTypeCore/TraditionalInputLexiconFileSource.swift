import Foundation

public struct TraditionalInputLexiconFileSource: Sendable {
    private let catalogLoader: TraditionalInputLexiconCatalogLoader

    public init(catalogLoader: TraditionalInputLexiconCatalogLoader = TraditionalInputLexiconCatalogLoader()) {
        self.catalogLoader = catalogLoader
    }

    public func loadFiles(_ fileURLs: [URL]) -> TraditionalInputLexiconCatalog {
        var resources: [TraditionalInputLexiconResource] = []
        var diagnostics: [TraditionalInputLexiconDiagnostic] = []

        for fileURL in fileURLs {
            let resourceID = fileURL.lastPathComponent
            guard let format = Self.format(for: fileURL) else {
                diagnostics.append(
                    TraditionalInputLexiconDiagnostic(
                        resourceID: resourceID,
                        error: .unsupportedFormat(fileURL.pathExtension)
                    )
                )
                continue
            }

            do {
                resources.append(
                    TraditionalInputLexiconResource(
                        id: resourceID,
                        format: format,
                        data: try Data(contentsOf: fileURL)
                    )
                )
            } catch {
                diagnostics.append(
                    TraditionalInputLexiconDiagnostic(
                        resourceID: resourceID,
                        error: .unreadableResource(error.localizedDescription)
                    )
                )
            }
        }

        let catalog = catalogLoader.load(resources)
        return TraditionalInputLexiconCatalog(
            entries: catalog.entries,
            diagnostics: diagnostics + catalog.diagnostics
        )
    }

    public func loadDirectory(_ directoryURL: URL) -> TraditionalInputLexiconCatalog {
        do {
            return loadFiles(try Self.lexiconFileURLs(in: directoryURL))
        } catch {
            return TraditionalInputLexiconCatalog(
                entries: [],
                diagnostics: [
                    TraditionalInputLexiconDiagnostic(
                        resourceID: directoryURL.lastPathComponent,
                        error: .unreadableResource(error.localizedDescription)
                    )
                ]
            )
        }
    }

    public static func format(for fileURL: URL) -> TraditionalInputLexiconResourceFormat? {
        switch fileURL.pathExtension.lowercased() {
        case "json":
            return .json
        case "tsv":
            return .tsv
        default:
            return nil
        }
    }

    public static func isLexiconResourceFile(_ fileURL: URL) -> Bool {
        !fileURL.lastPathComponent.hasPrefix(".")
            && !isManagedPackMetadataFile(fileURL)
            && format(for: fileURL) != nil
    }

    public static func isManagedPackMetadataFile(_ fileURL: URL) -> Bool {
        guard fileURL.lastPathComponent.hasSuffix(".metadata.json") else {
            return false
        }
        if ManagedLexiconPacks.all.contains(where: { pack in
            fileURL.lastPathComponent == pack.metadataFileName
        }) {
            return true
        }
        return isInstalledPackMetadataFile(fileURL)
    }

    private static func isInstalledPackMetadataFile(_ fileURL: URL) -> Bool {
        guard let data = try? Data(contentsOf: fileURL) else {
            return false
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(InstalledLexiconPackMetadata.self, from: data)) != nil
    }

    private static func lexiconFileURLs(in directoryURL: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsPackageDescendants]
        )
        .filter { url in
            guard !url.lastPathComponent.hasPrefix(".") else {
                return false
            }
            let entryValues = try? url.resourceValues(forKeys: [.isHiddenKey, .isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey])
            guard entryValues?.isHidden != true else {
                return false
            }
            let resolvedURL = entryValues?.isSymbolicLink == true
                ? url.resolvingSymlinksInPath()
                : url
            let resolvedValues = try? resolvedURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            guard resolvedValues?.isRegularFile == true,
                  resolvedValues?.isDirectory != true,
                  resolvedValues?.isSymbolicLink != true else {
                return false
            }
            return isLexiconResourceFile(url)
        }
        .sorted { lhs, rhs in
            lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
        }
    }
}
