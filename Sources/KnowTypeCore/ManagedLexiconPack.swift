import CryptoKit
import Foundation

public enum ManagedLexiconPackFormat: String, Codable, Sendable, Equatable {
    case rimeDictYAML
}

public struct ManagedLexiconPack: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var displayName: String
    public var sourceURL: URL
    public var sourceVersion: String
    public var sourceSHA256: String
    public var licenseName: String
    public var licenseURL: URL
    public var outputFileName: String
    public var metadataFileName: String
    public var format: ManagedLexiconPackFormat

    public init(
        id: String,
        displayName: String,
        sourceURL: URL,
        sourceVersion: String,
        sourceSHA256: String,
        licenseName: String,
        licenseURL: URL,
        outputFileName: String,
        metadataFileName: String,
        format: ManagedLexiconPackFormat
    ) {
        self.id = id
        self.displayName = displayName
        self.sourceURL = sourceURL
        self.sourceVersion = sourceVersion
        self.sourceSHA256 = sourceSHA256
        self.licenseName = licenseName
        self.licenseURL = licenseURL
        self.outputFileName = outputFileName
        self.metadataFileName = metadataFileName
        self.format = format
    }
}

public enum ManagedLexiconPacks {
    public static let rimePinyinSimplified = ManagedLexiconPack(
        id: "rime-pinyin-simp",
        displayName: "Rime Pinyin Simplified",
        sourceURL: URL(
            string: "https://raw.githubusercontent.com/rime/rime-pinyin-simp/0c6861ef7420ee780270ca6d993d18d4101049d0/pinyin_simp.dict.yaml"
        )!,
        sourceVersion: "0c6861ef7420ee780270ca6d993d18d4101049d0",
        sourceSHA256: "e341598343a0f0f2035bb1aafc34a7f3bb7887deeecb3f60796262aaa2983e6b",
        licenseName: "Apache-2.0",
        licenseURL: URL(
            string: "https://github.com/rime/rime-pinyin-simp/blob/0c6861ef7420ee780270ca6d993d18d4101049d0/LICENSE"
        )!,
        outputFileName: "rime-pinyin-simp.tsv",
        metadataFileName: "rime-pinyin-simp.metadata.json",
        format: .rimeDictYAML
    )

    public static let recommended = rimePinyinSimplified

    public static let all: [ManagedLexiconPack] = [
        rimePinyinSimplified
    ]

    public static func pack(id: String) -> ManagedLexiconPack? {
        all.first { $0.id == id }
    }
}

public struct InstalledLexiconPackMetadata: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var displayName: String
    public var sourceURL: URL
    public var sourceVersion: String
    public var sourceSHA256: String
    public var outputFileName: String
    public var entryCount: Int
    public var licenseName: String
    public var licenseURL: URL
    public var installedAt: Date

    public init(
        id: String,
        displayName: String,
        sourceURL: URL,
        sourceVersion: String,
        sourceSHA256: String,
        outputFileName: String,
        entryCount: Int,
        licenseName: String,
        licenseURL: URL,
        installedAt: Date
    ) {
        self.id = id
        self.displayName = displayName
        self.sourceURL = sourceURL
        self.sourceVersion = sourceVersion
        self.sourceSHA256 = sourceSHA256
        self.outputFileName = outputFileName
        self.entryCount = entryCount
        self.licenseName = licenseName
        self.licenseURL = licenseURL
        self.installedAt = installedAt
    }
}

public struct RimeDictionaryConversionResult: Sendable, Equatable {
    public var tsvData: Data
    public var entryCount: Int
    public var skippedLineCount: Int

    public init(tsvData: Data, entryCount: Int, skippedLineCount: Int) {
        self.tsvData = tsvData
        self.entryCount = entryCount
        self.skippedLineCount = skippedLineCount
    }
}

public enum RimeDictionaryConverterError: Error, Sendable, Equatable, LocalizedError {
    case invalidUTF8
    case missingDataSection
    case noEntries

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8:
            return "Rime dictionary is not valid UTF-8."
        case .missingDataSection:
            return "Rime dictionary data section marker was not found."
        case .noEntries:
            return "Rime dictionary did not contain any valid entries."
        }
    }
}

public struct RimeDictionaryConverter: Sendable {
    private struct Row: Equatable {
        var text: String
        var pinyin: String
        var weight: Double?
    }

    public init() {}

    public func convert(_ data: Data) throws -> RimeDictionaryConversionResult {
        guard var source = String(data: data, encoding: .utf8) else {
            throw RimeDictionaryConverterError.invalidUTF8
        }
        if source.hasPrefix("\u{FEFF}") {
            source.removeFirst()
        }
        let normalizedSource = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var rows: [Row] = []
        var skipped = 0
        var inDataSection = false

        for rawLineSubstring in normalizedSource.split(separator: "\n", omittingEmptySubsequences: false) {
            let rawLine = String(rawLineSubstring)
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if !inDataSection {
                if trimmed == "..." {
                    inDataSection = true
                }
                continue
            }
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            let columns = rawLine.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard columns.count >= 2 else {
                skipped += 1
                continue
            }

            let text = columns[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let pinyin = columns[1]
                .split(whereSeparator: \.isWhitespace)
                .map(String.init)
                .joined(separator: " ")
            guard !text.isEmpty, !pinyin.isEmpty else {
                skipped += 1
                continue
            }

            let weight: Double?
            if columns.count >= 3,
               let parsed = Double(columns[2].trimmingCharacters(in: .whitespacesAndNewlines)),
               parsed.isFinite,
               parsed > 0 {
                weight = parsed
            } else {
                weight = nil
            }
            rows.append(Row(text: text, pinyin: pinyin, weight: weight))
        }

        guard inDataSection else {
            throw RimeDictionaryConverterError.missingDataSection
        }
        guard !rows.isEmpty else {
            throw RimeDictionaryConverterError.noEntries
        }

        let maxWeight = rows.compactMap(\.weight).filter { $0.isFinite && $0 > 0 }.max() ?? 0
        var outputRows = [
            "# Generated from Rime dictionary by KnowType.",
            "# Format: pinyin<TAB>text<TAB>confidence"
        ]
        outputRows.reserveCapacity(rows.count + outputRows.count)
        for row in rows {
            outputRows.append(
                "\(row.pinyin)\t\(row.text)\t\(Self.confidence(weight: row.weight, maxWeight: maxWeight, text: row.text))"
            )
        }
        let output = outputRows.joined(separator: "\n") + "\n"

        return RimeDictionaryConversionResult(
            tsvData: Data(output.utf8),
            entryCount: rows.count,
            skippedLineCount: skipped
        )
    }

    private static func confidence(weight: Double?, maxWeight: Double, text: String) -> String {
        let value: Double
        if let weight, weight.isFinite, weight > 0, maxWeight.isFinite, maxWeight > 0 {
            let normalized = log10(weight + 1) / log10(maxWeight + 1)
            var weighted = 0.50 + normalized * 0.495
            if text.count == 1, weight < maxWeight * 0.001 {
                weighted -= 0.08
            }
            value = min(0.995, max(0.50, weighted))
        } else {
            value = text.count == 1 ? 0.55 : 0.72
        }
        let scaled = Int((value * 1000).rounded())
        let whole = scaled / 1000
        let fraction = scaled % 1000
        let fractionText = String(fraction)
        return "\(whole).\(String(repeating: "0", count: 3 - fractionText.count))\(fractionText)"
    }
}

public enum ManagedLexiconPackInstallerError: Error, Sendable, Equatable, LocalizedError {
    case unknownPack(String)
    case checksumMismatch(expected: String, actual: String)
    case outputAlreadyExists(String)
    case unsupportedFormat(ManagedLexiconPackFormat)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .unknownPack(id):
            return "Unknown lexicon pack: \(id)"
        case let .checksumMismatch(expected, actual):
            return "Lexicon pack checksum mismatch. Expected \(expected), got \(actual)."
        case let .outputAlreadyExists(path):
            return "Lexicon pack output already exists: \(path)"
        case let .unsupportedFormat(format):
            return "Lexicon pack format is unsupported: \(format.rawValue)"
        case let .writeFailed(reason):
            return "Lexicon pack could not be written: \(reason)"
        }
    }
}

public struct ManagedLexiconPackInstaller {
    public typealias DataProvider = @Sendable (URL) async throws -> Data
    typealias FilePublisher = @Sendable (URL, URL, Bool, FileManager) throws -> Void

    private let dataProvider: DataProvider
    private let fileManager: FileManager
    private let dateProvider: () -> Date
    private let filePublisher: FilePublisher

    public init(
        dataProvider: @escaping DataProvider = ManagedLexiconPackInstaller.defaultDataProvider,
        fileManager: FileManager = .default,
        dateProvider: @escaping () -> Date = Date.init
    ) {
        self.init(
            dataProvider: dataProvider,
            fileManager: fileManager,
            dateProvider: dateProvider,
            filePublisher: Self.publishStagedFile
        )
    }

    init(
        dataProvider: @escaping DataProvider = ManagedLexiconPackInstaller.defaultDataProvider,
        fileManager: FileManager = .default,
        dateProvider: @escaping () -> Date = Date.init,
        filePublisher: @escaping FilePublisher
    ) {
        self.dataProvider = dataProvider
        self.fileManager = fileManager
        self.dateProvider = dateProvider
        self.filePublisher = filePublisher
    }

    public func installRecommended(
        destinationDirectory: URL = TraditionalInputLexiconDirectoryResolver.applicationSupportLexiconDirectory(),
        force: Bool = false
    ) async throws -> InstalledLexiconPackMetadata {
        try await install(
            ManagedLexiconPacks.recommended,
            destinationDirectory: destinationDirectory,
            force: force
        )
    }

    public func install(
        _ pack: ManagedLexiconPack,
        destinationDirectory: URL = TraditionalInputLexiconDirectoryResolver.applicationSupportLexiconDirectory(),
        force: Bool = false
    ) async throws -> InstalledLexiconPackMetadata {
        try Self.validatePackFileNames(
            outputFileName: pack.outputFileName,
            metadataFileName: pack.metadataFileName
        )

        let outputURL = destinationDirectory.appendingPathComponent(pack.outputFileName)
        let metadataURL = destinationDirectory.appendingPathComponent(pack.metadataFileName)
        let preflightOutputExists = try Self.inspectDestinationRegularFile(at: outputURL, fileManager: fileManager)
        _ = try Self.inspectDestinationRegularFile(at: metadataURL, fileManager: fileManager)
        if preflightOutputExists, !force {
            throw ManagedLexiconPackInstallerError.outputAlreadyExists(outputURL.path)
        }

        let sourceData = try await dataProvider(pack.sourceURL)
        let actualChecksum = Self.sha256Hex(sourceData)
        guard actualChecksum == pack.sourceSHA256 else {
            throw ManagedLexiconPackInstallerError.checksumMismatch(
                expected: pack.sourceSHA256,
                actual: actualChecksum
            )
        }

        let conversion: RimeDictionaryConversionResult
        switch pack.format {
        case .rimeDictYAML:
            conversion = try RimeDictionaryConverter().convert(sourceData)
        }

        try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let metadata = InstalledLexiconPackMetadata(
            id: pack.id,
            displayName: pack.displayName,
            sourceURL: pack.sourceURL,
            sourceVersion: pack.sourceVersion,
            sourceSHA256: actualChecksum,
            outputFileName: pack.outputFileName,
            entryCount: conversion.entryCount,
            licenseName: pack.licenseName,
            licenseURL: pack.licenseURL,
            installedAt: dateProvider()
        )
        let metadataEncoder = JSONEncoder()
        metadataEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        metadataEncoder.dateEncodingStrategy = .iso8601

        let outputTempURL = destinationDirectory.appendingPathComponent(".\(pack.outputFileName).\(UUID().uuidString).tmp")
        let metadataTempURL = destinationDirectory.appendingPathComponent(".\(pack.metadataFileName).\(UUID().uuidString).tmp")
        let outputBackupURL = destinationDirectory.appendingPathComponent(".\(pack.outputFileName).\(UUID().uuidString).bak")
        defer {
            try? fileManager.removeItem(at: outputTempURL)
            try? fileManager.removeItem(at: metadataTempURL)
            try? fileManager.removeItem(at: outputBackupURL)
        }

        do {
            let metadataData = try metadataEncoder.encode(metadata)
            try conversion.tsvData.write(to: outputTempURL, options: [.atomic])
            try metadataData.write(to: metadataTempURL, options: [.atomic])

            let outputExisted = try Self.inspectDestinationRegularFile(at: outputURL, fileManager: fileManager)
            let metadataExisted = try Self.inspectDestinationRegularFile(at: metadataURL, fileManager: fileManager)
            if outputExisted, !force {
                throw ManagedLexiconPackInstallerError.outputAlreadyExists(outputURL.path)
            }

            if outputExisted {
                try fileManager.copyItem(at: outputURL, to: outputBackupURL)
            }

            try filePublisher(outputTempURL, outputURL, outputExisted, fileManager)
            do {
                try filePublisher(metadataTempURL, metadataURL, metadataExisted, fileManager)
            } catch {
                if outputExisted {
                    Self.restoreOutputBackup(
                        backupURL: outputBackupURL,
                        destinationURL: outputURL,
                        fileManager: fileManager
                    )
                } else {
                    try? fileManager.removeItem(at: outputURL)
                }
                throw error
            }
        } catch let error as ManagedLexiconPackInstallerError {
            throw error
        } catch {
            throw ManagedLexiconPackInstallerError.writeFailed(error.localizedDescription)
        }

        return metadata
    }

    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data)
            .map { byte in
                let text = String(byte, radix: 16)
                return byte < 16 ? "0\(text)" : text
            }
            .joined()
    }

    public static func defaultDataProvider(url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let response = response as? HTTPURLResponse,
           !(200...299).contains(response.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func validatePackFileNames(outputFileName: String, metadataFileName: String) throws {
        try validateSingleSegmentFileName(outputFileName, label: "outputFileName")
        try validateSingleSegmentFileName(metadataFileName, label: "metadataFileName")
        guard outputFileName != metadataFileName else {
            throw ManagedLexiconPackInstallerError.writeFailed(
                "outputFileName and metadataFileName must be distinct."
            )
        }
    }

    private static func validateSingleSegmentFileName(_ name: String, label: String) throws {
        guard !name.isEmpty,
              name != ".",
              name != "..",
              !name.contains("/"),
              !name.contains("\\"),
              !name.contains("\0"),
              !name.contains(where: { $0.isNewline }),
              (name as NSString).lastPathComponent == name else {
            throw ManagedLexiconPackInstallerError.writeFailed(
                "Invalid \(label): '\(name)' must be a single safe file name."
            )
        }
    }

    private static func inspectDestinationRegularFile(at url: URL, fileManager: FileManager) throws -> Bool {
        do {
            let attributes = try fileManager.attributesOfItem(atPath: url.path)
            let fileType = attributes[.type] as? FileAttributeType
            if fileType == .typeSymbolicLink {
                throw ManagedLexiconPackInstallerError.writeFailed(
                    "Refusing to write to symbolic link: \(url.path)"
                )
            }
            if fileType == .typeDirectory {
                throw ManagedLexiconPackInstallerError.writeFailed(
                    "Refusing to overwrite directory: \(url.path)"
                )
            }
            guard fileType == .typeRegular else {
                throw ManagedLexiconPackInstallerError.writeFailed(
                    "Refusing to overwrite non-regular file: \(url.path)"
                )
            }
            return true
        } catch let error as ManagedLexiconPackInstallerError {
            throw error
        } catch {
            if isNoSuchFileError(error) {
                return false
            }
            throw ManagedLexiconPackInstallerError.writeFailed(error.localizedDescription)
        }
    }

    private static func isNoSuchFileError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isNoSuchFileError(underlying)
        }
        return false
    }

    private static func publishStagedFile(
        stagedURL: URL,
        destinationURL: URL,
        destinationExists: Bool,
        fileManager: FileManager
    ) throws {
        if destinationExists {
            _ = try fileManager.replaceItemAt(destinationURL, withItemAt: stagedURL)
        } else {
            try fileManager.moveItem(at: stagedURL, to: destinationURL)
        }
    }

    private static func restoreOutputBackup(
        backupURL: URL,
        destinationURL: URL,
        fileManager: FileManager
    ) {
        if (try? fileManager.replaceItemAt(destinationURL, withItemAt: backupURL)) != nil {
            return
        }
        try? fileManager.removeItem(at: destinationURL)
        try? fileManager.moveItem(at: backupURL, to: destinationURL)
    }
}
