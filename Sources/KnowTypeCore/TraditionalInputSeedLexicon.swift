import Foundation

public enum TraditionalInputSeedLexicon {
    public static let resourceID = "seed.tsv"

    private static let cachedCatalog = loadCatalog()

    public static func catalog() -> TraditionalInputLexiconCatalog {
        cachedCatalog
    }

    public static func entries() -> [TraditionalInputLexiconEntry] {
        cachedCatalog.entries
    }

    private static func loadCatalog() -> TraditionalInputLexiconCatalog {
        guard let url = seedResourceURL() else {
            return TraditionalInputLexiconCatalog(
                entries: [],
                diagnostics: [
                    TraditionalInputLexiconDiagnostic(
                        resourceID: resourceID,
                        error: .unreadableResource("Bundled seed lexicon resource is missing.")
                    )
                ]
            )
        }

        return TraditionalInputLexiconFileSource().loadFiles([url])
    }

    private static func seedResourceURL() -> URL? {
        if let packagedURL = packagedSeedResourceURL() {
            return packagedURL
        }

        #if SWIFT_PACKAGE
        if isSwiftPMBuildOrTestProcess {
            return Bundle.module.url(forResource: "seed", withExtension: "tsv")
        }
        #endif

        return nil
    }

    private final class BundleToken {}

    private static func packagedSeedResourceURL() -> URL? {
        let hostBundles = [Bundle(for: BundleToken.self), Bundle.main]
            + Bundle.allBundles
            + Bundle.allFrameworks
        return packagedSeedResourceURL(
            bundleURLs: hostBundles.map(\.bundleURL),
            resourceURLs: hostBundles.compactMap(\.resourceURL)
        )
    }

    static func packagedSeedResourceURL(
        bundleURLs: [URL],
        resourceURLs: [URL] = [],
        fileManager: FileManager = .default
    ) -> URL? {
        for candidateBundleURL in candidateBundleURLs(bundleURLs: bundleURLs, resourceURLs: resourceURLs) {
            if let direct = existingSeedFileURL(in: candidateBundleURL, fileManager: fileManager) {
                return direct
            }
            if let bundle = Bundle(url: candidateBundleURL),
               let resourceURL = bundle.url(forResource: "seed", withExtension: "tsv"),
               isRegularFile(at: resourceURL, fileManager: fileManager) {
                return resourceURL
            }
        }
        return nil
    }

    private static func existingSeedFileURL(
        in bundleURL: URL,
        fileManager: FileManager
    ) -> URL? {
        let candidates = [
            bundleURL.appendingPathComponent("Contents/Resources/seed.tsv"),
            bundleURL.appendingPathComponent("seed.tsv")
        ]
        return candidates.first { isRegularFile(at: $0, fileManager: fileManager) }
    }

    private static func isRegularFile(at url: URL, fileManager: FileManager) -> Bool {
        var isDirectory: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
    }

    private static func candidateBundleURLs(
        bundleURLs: [URL],
        resourceURLs: [URL]
    ) -> [URL] {
        let bundleName = "KnowType_KnowTypeCore.bundle"
        var candidates: [URL] = []

        for resourceURL in resourceURLs {
            candidates.append(resourceURL.appendingPathComponent(bundleName))
        }
        for bundleURL in bundleURLs {
            if bundleURL.lastPathComponent == bundleName {
                candidates.append(bundleURL)
            }
            for baseURL in ancestorURLs(from: bundleURL, limit: 6) {
                candidates.append(baseURL.appendingPathComponent("Contents/Resources/\(bundleName)"))
                candidates.append(baseURL.appendingPathComponent(bundleName))
            }
        }

        var seen = Set<String>()
        return candidates.filter { url in
            let path = url.standardizedFileURL.path
            guard !seen.contains(path) else {
                return false
            }
            seen.insert(path)
            return true
        }
    }

    private static func ancestorURLs(from url: URL, limit: Int) -> [URL] {
        var urls: [URL] = []
        var current = url
        for _ in 0..<max(1, limit) {
            urls.append(current)
            let parent = current.deletingLastPathComponent()
            guard parent.path != current.path else {
                break
            }
            current = parent
        }
        return urls
    }

    private static var isSwiftPMBuildOrTestProcess: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return true
        }
        return CommandLine.arguments.contains { argument in
            argument.contains(".build") || argument.contains(".xctest")
        }
    }
}
