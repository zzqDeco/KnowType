import Foundation

public enum KnowTypeApplicationSupport {
    public static let environmentVariable = "KNOWTYPE_APP_SUPPORT_DIR"

    public static func directoryURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default,
        homeDirectoryURL: URL? = nil,
        create: Bool = false
    ) -> URL {
        if let rawOverride = environment[environmentVariable]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !rawOverride.isEmpty {
            let expanded = (rawOverride as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
            if create {
                try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            }
            return url
        }

        if let homeDirectoryURL {
            let url = homeDirectoryURL
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent("KnowType", isDirectory: true)
            if create {
                try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            }
            return url
        }

        let base: URL
        if let systemSupport = try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: create
        ) {
            base = systemSupport
        } else {
            base = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
        }
        let url = base.appendingPathComponent("KnowType", isDirectory: true)
        if create {
            try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }
}
