import Foundation
import XCTest
@testable import KnowTypeCore

final class ManagedLexiconPackTests: XCTestCase {
    func testRimeConverterSkipsHeaderAndConvertsRows() throws {
        let source = """
        # Rime dictionary
        ---
        name: fixture
        ...
        你好\tni hao\t20728
        broken
        你是谁\tni shi shei\t134
        为什么\twei shen me\t50907
        没权重\tmei quan zhong
        """

        let result = try RimeDictionaryConverter().convert(Data(source.utf8))
        let converted = String(decoding: result.tsvData, as: UTF8.self)

        XCTAssertEqual(result.entryCount, 4)
        XCTAssertEqual(result.skippedLineCount, 1)
        XCTAssertTrue(converted.contains("ni hao\t你好\t"))
        XCTAssertTrue(converted.contains("ni shi shei\t你是谁\t"))
        XCTAssertTrue(converted.contains("wei shen me\t为什么\t"))
        XCTAssertTrue(converted.contains("mei quan zhong\t没权重\t0.720"))
    }

    func testRimeConvertedRowsFeedTraditionalEngine() throws {
        let source = """
        ---
        name: fixture
        ...
        你是谁\tni shi shei\t134
        为什么\twei shen me\t50907
        现在\txian zai\t246263
        """
        let result = try RimeDictionaryConverter().convert(Data(source.utf8))
        let entries = try TraditionalInputLexiconResourceLoader().loadTSV(result.tsvData)
        let engine = TraditionalInputEngine(additionalLexiconEntries: entries)

        XCTAssertTrue(engine.candidates(for: "nishishei").contains { $0.text == "你是谁" })
        XCTAssertTrue(engine.candidates(for: "weishenme").contains { $0.text == "为什么" })
        XCTAssertTrue(engine.candidates(for: "xianzai").contains { $0.text == "现在" })
    }

    func testRimeConverterRejectsInvalidUTF8() {
        XCTAssertThrowsError(
            try RimeDictionaryConverter().convert(Data([0xFF]))
        ) { error in
            XCTAssertEqual(error as? RimeDictionaryConverterError, .invalidUTF8)
        }
    }

    func testInstallerRejectsChecksumMismatch() async throws {
        let pack = ManagedLexiconPack(
            id: "fixture",
            displayName: "Fixture",
            sourceURL: URL(string: "https://example.com/fixture.dict.yaml")!,
            sourceVersion: "fixture",
            sourceSHA256: "expected",
            licenseName: "Apache-2.0",
            licenseURL: URL(string: "https://example.com/license")!,
            outputFileName: "fixture.tsv",
            metadataFileName: "fixture.metadata.json",
            format: .rimeDictYAML
        )
        let installer = ManagedLexiconPackInstaller(dataProvider: { _ in
            Data("not matching".utf8)
        })

        do {
            _ = try await installer.install(pack, destinationDirectory: try makeTemporaryDirectory())
            XCTFail("Expected checksum mismatch")
        } catch let error as ManagedLexiconPackInstallerError {
            guard case .checksumMismatch = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
        }
    }

    func testInstallerWritesTSVAndMetadataWithoutOverwritingByDefault() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = """
        ---
        name: fixture
        ...
        你好\tni hao\t20728
        """
        let sourceData = Data(source.utf8)
        let pack = ManagedLexiconPack(
            id: "fixture",
            displayName: "Fixture",
            sourceURL: URL(string: "https://example.com/fixture.dict.yaml")!,
            sourceVersion: "fixture",
            sourceSHA256: ManagedLexiconPackInstaller.sha256Hex(sourceData),
            licenseName: "Apache-2.0",
            licenseURL: URL(string: "https://example.com/license")!,
            outputFileName: "fixture.tsv",
            metadataFileName: "fixture.metadata.json",
            format: .rimeDictYAML
        )
        let installer = ManagedLexiconPackInstaller(
            dataProvider: { _ in sourceData },
            dateProvider: { Date(timeIntervalSince1970: 1_234) }
        )

        let metadata = try await installer.install(pack, destinationDirectory: directory)

        XCTAssertEqual(metadata.entryCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("fixture.tsv").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("fixture.metadata.json").path))
        do {
            _ = try await installer.install(pack, destinationDirectory: directory)
            XCTFail("Expected existing output error")
        } catch {
            XCTAssertEqual(
                error as? ManagedLexiconPackInstallerError,
                .outputAlreadyExists(directory.appendingPathComponent("fixture.tsv").path)
            )
        }
    }

    func testInstallerChecksExistingOutputBeforeDownloading() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pack = ManagedLexiconPack(
            id: "fixture",
            displayName: "Fixture",
            sourceURL: URL(string: "https://example.com/fixture.dict.yaml")!,
            sourceVersion: "fixture",
            sourceSHA256: "unused",
            licenseName: "Apache-2.0",
            licenseURL: URL(string: "https://example.com/license")!,
            outputFileName: "fixture.tsv",
            metadataFileName: "fixture.metadata.json",
            format: .rimeDictYAML
        )
        try Data("old".utf8).write(to: directory.appendingPathComponent("fixture.tsv"))
        let installer = ManagedLexiconPackInstaller(dataProvider: { _ in
            throw URLError(.cannotLoadFromNetwork)
        })

        do {
            _ = try await installer.install(pack, destinationDirectory: directory)
            XCTFail("Expected existing output error")
        } catch {
            XCTAssertEqual(
                error as? ManagedLexiconPackInstallerError,
                .outputAlreadyExists(directory.appendingPathComponent("fixture.tsv").path)
            )
        }
    }

    func testInstallerRechecksExistingOutputAfterDownloadBeforeWriting() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = """
        ---
        name: fixture
        ...
        你好\tni hao\t20728
        """
        let sourceData = Data(source.utf8)
        let pack = ManagedLexiconPack(
            id: "fixture",
            displayName: "Fixture",
            sourceURL: URL(string: "https://example.com/fixture.dict.yaml")!,
            sourceVersion: "fixture",
            sourceSHA256: ManagedLexiconPackInstaller.sha256Hex(sourceData),
            licenseName: "Apache-2.0",
            licenseURL: URL(string: "https://example.com/license")!,
            outputFileName: "fixture.tsv",
            metadataFileName: "fixture.metadata.json",
            format: .rimeDictYAML
        )
        let outputURL = directory.appendingPathComponent("fixture.tsv")
        let installer = ManagedLexiconPackInstaller(dataProvider: { _ in
            try Data("concurrent".utf8).write(to: outputURL)
            return sourceData
        })

        do {
            _ = try await installer.install(pack, destinationDirectory: directory)
            XCTFail("Expected existing output error")
        } catch {
            XCTAssertEqual(
                error as? ManagedLexiconPackInstallerError,
                .outputAlreadyExists(outputURL.path)
            )
        }

        XCTAssertEqual(String(decoding: try Data(contentsOf: outputURL), as: UTF8.self), "concurrent")
    }

    func testInstallerForceReplacesExistingOutput() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = """
        ---
        name: fixture
        ...
        你好\tni hao\t20728
        """
        let sourceData = Data(source.utf8)
        let pack = ManagedLexiconPack(
            id: "fixture",
            displayName: "Fixture",
            sourceURL: URL(string: "https://example.com/fixture.dict.yaml")!,
            sourceVersion: "fixture",
            sourceSHA256: ManagedLexiconPackInstaller.sha256Hex(sourceData),
            licenseName: "Apache-2.0",
            licenseURL: URL(string: "https://example.com/license")!,
            outputFileName: "fixture.tsv",
            metadataFileName: "fixture.metadata.json",
            format: .rimeDictYAML
        )
        try Data("old".utf8).write(to: directory.appendingPathComponent("fixture.tsv"))
        let installer = ManagedLexiconPackInstaller(dataProvider: { _ in sourceData })

        _ = try await installer.install(pack, destinationDirectory: directory, force: true)

        let installed = String(
            decoding: try Data(contentsOf: directory.appendingPathComponent("fixture.tsv")),
            as: UTF8.self
        )
        XCTAssertTrue(installed.contains("ni hao\t你好\t"))
    }

    func testRimeConverterStripsBOMNormalizesCRLFAndIgnoresNonFiniteWeights() throws {
        let raw = "\u{FEFF}---\r\nname: fixture\r\n...\r\n你好\tni hao\t20728\r\n无限\twu xian\tinf\r\n非数\tfei shu\tNaN\r\n负权\tfu quan\t-5\r\n零权\tling quan\t0\r\n"
        let result = try RimeDictionaryConverter().convert(Data(raw.utf8))
        let converted = String(decoding: result.tsvData, as: UTF8.self)

        XCTAssertEqual(result.entryCount, 5)
        XCTAssertEqual(result.skippedLineCount, 0)
        // Finite top-weight row must keep full normalized confidence (0.995), not collapse to 0.500.
        XCTAssertTrue(converted.contains("ni hao\t你好\t0.995"), converted)
        XCTAssertTrue(converted.contains("wu xian\t无限\t0.720"), converted)
        XCTAssertTrue(converted.contains("fei shu\t非数\t0.720"), converted)
        XCTAssertTrue(converted.contains("fu quan\t负权\t0.720"), converted)
        XCTAssertTrue(converted.contains("ling quan\t零权\t0.720"), converted)
    }

    func testInstallerRejectsPathTraversalDuplicateNamesSymlinksAndDirectories() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceData = Data("---\n...\n你好\tni hao\t100\n".utf8)
        let checksum = ManagedLexiconPackInstaller.sha256Hex(sourceData)
        let installer = ManagedLexiconPackInstaller(dataProvider: { _ in sourceData })

        let invalidPairs: [(String, String)] = [
            ("../escape.tsv", "ok.metadata.json"),
            ("ok.tsv", "../escape.metadata.json"),
            ("sub/dir.tsv", "ok.metadata.json"),
            ("sub\\dir.tsv", "ok.metadata.json"),
            ("..", "ok.metadata.json"),
            ("", "ok.metadata.json"),
            ("same.tsv", "same.tsv")
        ]
        for (outputName, metadataName) in invalidPairs {
            let pack = ManagedLexiconPack(
                id: "bad",
                displayName: "Bad",
                sourceURL: URL(string: "https://example.com/bad.dict.yaml")!,
                sourceVersion: "1",
                sourceSHA256: checksum,
                licenseName: "Apache-2.0",
                licenseURL: URL(string: "https://example.com/license")!,
                outputFileName: outputName,
                metadataFileName: metadataName,
                format: .rimeDictYAML
            )
            do {
                _ = try await installer.install(pack, destinationDirectory: directory, force: true)
                XCTFail("Expected invalid filename failure for (\(outputName), \(metadataName))")
            } catch let error as ManagedLexiconPackInstallerError {
                guard case .writeFailed = error else {
                    XCTFail("Unexpected error: \(error)")
                    return
                }
            }
        }

        // Dangling symlink, active symlink, and directory must all be rejected even with force: true.
        let danglingLink = directory.appendingPathComponent("dangling.tsv")
        try FileManager.default.createSymbolicLink(
            atPath: danglingLink.path,
            withDestinationPath: directory.appendingPathComponent("does-not-exist").path
        )
        let activeTarget = directory.appendingPathComponent("real.txt")
        try Data("keep".utf8).write(to: activeTarget)
        let activeLink = directory.appendingPathComponent("active.tsv")
        try FileManager.default.createSymbolicLink(at: activeLink, withDestinationURL: activeTarget)
        let dirTarget = directory.appendingPathComponent("dir.tsv")
        try FileManager.default.createDirectory(at: dirTarget, withIntermediateDirectories: true)

        for outputName in ["dangling.tsv", "active.tsv", "dir.tsv"] {
            let pack = ManagedLexiconPack(
                id: "unsafe",
                displayName: "Unsafe",
                sourceURL: URL(string: "https://example.com/unsafe.dict.yaml")!,
                sourceVersion: "1",
                sourceSHA256: checksum,
                licenseName: "Apache-2.0",
                licenseURL: URL(string: "https://example.com/license")!,
                outputFileName: outputName,
                metadataFileName: "\(outputName).metadata.json",
                format: .rimeDictYAML
            )
            do {
                _ = try await installer.install(pack, destinationDirectory: directory, force: true)
                XCTFail("Expected unsafe destination rejection for \(outputName)")
            } catch let error as ManagedLexiconPackInstallerError {
                guard case .writeFailed = error else {
                    XCTFail("Unexpected error: \(error)")
                    return
                }
            }
        }
        XCTAssertEqual(String(decoding: try Data(contentsOf: activeTarget), as: UTF8.self), "keep")
    }

    func testInstallerRollsBackOutputWhenMetadataPublishFails() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sourceData = Data("---\n...\n你好\tni hao\t100\n".utf8)
        let pack = ManagedLexiconPack(
            id: "rollback",
            displayName: "Rollback",
            sourceURL: URL(string: "https://example.com/rollback.dict.yaml")!,
            sourceVersion: "1",
            sourceSHA256: ManagedLexiconPackInstaller.sha256Hex(sourceData),
            licenseName: "Apache-2.0",
            licenseURL: URL(string: "https://example.com/license")!,
            outputFileName: "rollback.tsv",
            metadataFileName: "rollback.metadata.json",
            format: .rimeDictYAML
        )
        let failingMetadataInstaller = ManagedLexiconPackInstaller(
            dataProvider: { _ in sourceData },
            filePublisher: { staged, destination, exists, fileManager in
                if destination.lastPathComponent == "rollback.metadata.json" {
                    throw CocoaError(.fileWriteOutOfSpace)
                }
                if exists {
                    _ = try fileManager.replaceItemAt(destination, withItemAt: staged)
                } else {
                    try fileManager.moveItem(at: staged, to: destination)
                }
            }
        )

        // Fresh install failure deletes newly published output.
        let outputURL = directory.appendingPathComponent("rollback.tsv")
        do {
            _ = try await failingMetadataInstaller.install(pack, destinationDirectory: directory)
            XCTFail("Expected metadata publish failure")
        } catch let error as ManagedLexiconPackInstallerError {
            guard case .writeFailed = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))

        // Force overwrite failure restores previous output contents.
        try Data("previous-tsv".utf8).write(to: outputURL)
        do {
            _ = try await failingMetadataInstaller.install(pack, destinationDirectory: directory, force: true)
            XCTFail("Expected metadata publish failure on overwrite")
        } catch let error as ManagedLexiconPackInstallerError {
            guard case .writeFailed = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
        }
        XCTAssertEqual(String(decoding: try Data(contentsOf: outputURL), as: UTF8.self), "previous-tsv")
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeManagedLexiconPackTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
