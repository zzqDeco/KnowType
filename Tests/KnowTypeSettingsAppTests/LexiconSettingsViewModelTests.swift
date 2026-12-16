import Foundation
import KnowTypeCore
import XCTest
@testable import KnowTypeSettingsUI

@MainActor
final class LexiconSettingsViewModelTests: XCTestCase {
    func testDefaultDirectoryUsesKnowTypeApplicationSupport() {
        let home = URL(fileURLWithPath: "/tmp/knowtype-home")

        XCTAssertEqual(
            LexiconSettingsViewModel.defaultLexiconDirectories(environment: [:], homeDirectory: home).map(\.path),
            ["/tmp/knowtype-home/Library/Application Support/KnowType/Lexicons"]
        )
    }

    func testDefaultDirectoriesUseEnvironmentBeforeApplicationSupport() {
        let home = URL(fileURLWithPath: "/tmp/knowtype-home")

        XCTAssertEqual(
            LexiconSettingsViewModel.defaultLexiconDirectories(
                environment: [
                    LexiconSettingsViewModel.environmentDirectoryKey: "/tmp/one",
                    LexiconSettingsViewModel.environmentDirectoriesKey: "/tmp/two:/tmp/one:/tmp/three"
                ],
                homeDirectory: home
            ).map(\.path),
            [
                "/tmp/one",
                "/tmp/two",
                "/tmp/three",
                "/tmp/knowtype-home/Library/Application Support/KnowType/Lexicons"
            ]
        )
    }

    func testInitIsLazyAndRefreshLoadsOffMainThreadDroppingStaleResults() async throws {
        let dir1 = URL(fileURLWithPath: "/tmp/lex-1")
        let dir2 = URL(fileURLWithPath: "/tmp/lex-2")
        let firstSnapshot = [
            LexiconDirectoryStatus(
                directory: dir1,
                exists: true,
                resourceFileCount: 1,
                loadedEntryCount: 10,
                diagnostics: []
            )
        ]
        let secondSnapshot = [
            LexiconDirectoryStatus(
                directory: dir2,
                exists: true,
                resourceFileCount: 2,
                loadedEntryCount: 25,
                diagnostics: []
            )
        ]

        actor Coordinator {
            var callCount = 0
            var ranOffMainThread: [Bool] = []
            var firstContinuation: CheckedContinuation<[LexiconDirectoryStatus], Never>?
            var firstStartedContinuation: CheckedContinuation<Void, Never>?

            func waitForFirstStart() async {
                if callCount >= 1 {
                    return
                }
                await withCheckedContinuation { continuation in
                    firstStartedContinuation = continuation
                }
            }

            func nextResult(
                ranOffMain: Bool,
                secondSnapshot: [LexiconDirectoryStatus]
            ) async -> [LexiconDirectoryStatus] {
                callCount += 1
                ranOffMainThread.append(ranOffMain)
                if callCount == 1 {
                    firstStartedContinuation?.resume()
                    firstStartedContinuation = nil
                    return await withCheckedContinuation { continuation in
                        firstContinuation = continuation
                    }
                }
                return secondSnapshot
            }

            func finishFirst(with snapshot: [LexiconDirectoryStatus]) {
                firstContinuation?.resume(returning: snapshot)
                firstContinuation = nil
            }

            func recordedState() -> (Int, [Bool]) {
                (callCount, ranOffMainThread)
            }
        }

        let coordinator = Coordinator()
        let viewModel = LexiconSettingsViewModel(
            directoryURLs: [dir1],
            directoryScanner: { _ in
                let offMain = Self.isRunningOffMainThread()
                return await coordinator.nextResult(ranOffMain: offMain, secondSnapshot: secondSnapshot)
            }
        )

        // Init must remain completely lazy with zero synchronous scanning.
        XCTAssertTrue(viewModel.directories.isEmpty)
        XCTAssertEqual(viewModel.totalLoadedEntryCount, 0)
        XCTAssertNil(viewModel.lastRefreshDate)
        XCTAssertFalse(viewModel.isLoading)
        let initialState = await coordinator.recordedState()
        XCTAssertEqual(initialState.0, 0)

        let firstTask = Task {
            await viewModel.refresh()
        }
        await coordinator.waitForFirstStart()
        XCTAssertTrue(viewModel.isLoading)

        // Newer refresh finishes before the first one.
        await viewModel.refresh()
        XCTAssertEqual(viewModel.directories, secondSnapshot)
        XCTAssertEqual(viewModel.totalLoadedEntryCount, 25)
        XCTAssertFalse(viewModel.isLoading)

        // Stale first load finishes later; generation guard must ignore it.
        await coordinator.finishFirst(with: firstSnapshot)
        await firstTask.value
        XCTAssertEqual(viewModel.directories, secondSnapshot)
        XCTAssertEqual(viewModel.totalLoadedEntryCount, 25)
        XCTAssertFalse(viewModel.isLoading)

        // refreshIfNeeded must not trigger a redundant load once refreshed.
        await viewModel.refreshIfNeeded()
        let finalState = await coordinator.recordedState()
        XCTAssertEqual(finalState.0, 2)
        XCTAssertEqual(finalState.1, [true, true])
    }

    func testRefreshLoadsEntriesAndReportsDiagnostics() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("ce shi ci\t测试词\t0.99\n".utf8)
            .write(to: directory.appendingPathComponent("valid.tsv"))
        try Data("broken row\n".utf8)
            .write(to: directory.appendingPathComponent("invalid.tsv"))

        let viewModel = LexiconSettingsViewModel(
            directoryURLs: [directory],
            dateProvider: { Date(timeIntervalSince1970: 1_234) }
        )
        await viewModel.refresh()

        XCTAssertEqual(viewModel.totalLoadedEntryCount, 1)
        XCTAssertEqual(viewModel.lastRefreshDate, Date(timeIntervalSince1970: 1_234))
        XCTAssertEqual(viewModel.directories.count, 1)
        XCTAssertEqual(viewModel.directories.first?.exists, true)
        XCTAssertEqual(viewModel.directories.first?.resourceFileCount, 2)
        XCTAssertEqual(viewModel.directories.first?.loadedEntryCount, 1)
        XCTAssertEqual(viewModel.directories.first?.diagnostics.count, 1)
        XCTAssertEqual(viewModel.directories.first?.diagnostics.first?.resourceID, "invalid.tsv")
    }

    func testRefreshReportsInstalledManagedPackMetadataWithoutCountingItAsResource() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("ce shi ci\t测试词\t0.99\n".utf8)
            .write(to: directory.appendingPathComponent("valid.tsv"))
        let metadata = """
        {
          "displayName" : "Fixture Pack",
          "entryCount" : 1,
          "id" : "fixture",
          "installedAt" : "1970-01-01T00:20:34Z",
          "licenseName" : "Apache-2.0",
          "licenseURL" : "https://example.com/license",
          "outputFileName" : "fixture.tsv",
          "sourceSHA256" : "abc",
          "sourceURL" : "https://example.com/source",
          "sourceVersion" : "fixture"
        }
        """
        try Data(metadata.utf8).write(to: directory.appendingPathComponent("rime-pinyin-simp.metadata.json"))

        let viewModel = LexiconSettingsViewModel(directoryURLs: [directory])
        await viewModel.refresh()

        XCTAssertEqual(viewModel.directories.first?.resourceFileCount, 1)
        XCTAssertEqual(viewModel.directories.first?.loadedEntryCount, 1)
        XCTAssertEqual(viewModel.directories.first?.installedPacks.first?.displayName, "Fixture Pack")
        XCTAssertEqual(viewModel.directories.first?.installedPacks.first?.entryCount, 1)
    }

    func testMissingDirectoryIsSilent() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeMissingLexicon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }

        let viewModel = LexiconSettingsViewModel(directoryURLs: [directory])
        await viewModel.refresh()

        XCTAssertEqual(viewModel.totalLoadedEntryCount, 0)
        XCTAssertEqual(viewModel.directories.count, 1)
        XCTAssertEqual(viewModel.directories.first?.exists, false)
        XCTAssertEqual(viewModel.directories.first?.resourceFileCount, 0)
        XCTAssertEqual(viewModel.directories.first?.loadedEntryCount, 0)
        XCTAssertEqual(viewModel.directories.first?.diagnostics, [])
    }

    func testCreateMissingDirectoriesCreatesAndRefreshesStatus() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeCreateLexicon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let viewModel = LexiconSettingsViewModel(directoryURLs: [directory])
        await viewModel.refresh()

        XCTAssertEqual(viewModel.directories.first?.exists, false)

        let created = await viewModel.createMissingDirectories()
        XCTAssertTrue(created)

        XCTAssertEqual(viewModel.directories.first?.exists, true)
        XCTAssertEqual(viewModel.lastActionMessage, "已创建 1 个词库目录。")
    }

    func testCreateMissingDirectoriesReportsNoopWhenAllExist() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let viewModel = LexiconSettingsViewModel(directoryURLs: [directory])

        let created = await viewModel.createMissingDirectories()
        XCTAssertTrue(created)

        XCTAssertEqual(viewModel.directories.first?.exists, true)
        XCTAssertEqual(viewModel.lastActionMessage, "所有词库目录都已存在。")
    }

    func testCreateSampleLexiconResourceCreatesDirectoryAndRefreshesStatus() async {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeSampleLexicon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let viewModel = LexiconSettingsViewModel(directoryURLs: [directory])

        let created = await viewModel.createSampleLexiconResource()
        XCTAssertTrue(created)

        let file = directory.appendingPathComponent(LexiconSettingsViewModel.sampleResourceFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(viewModel.directories.first?.exists, true)
        XCTAssertEqual(viewModel.directories.first?.resourceFileCount, 1)
        XCTAssertEqual(viewModel.directories.first?.loadedEntryCount, 2)
        XCTAssertEqual(viewModel.lastActionMessage, "已创建 knowtype-sample.tsv。")
    }

    func testCreateSampleLexiconResourceDoesNotOverwriteExistingFile() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent(LexiconSettingsViewModel.sampleResourceFileName)
        try Data("zi zao ci\t已有词\t0.5\n".utf8).write(to: file)
        let viewModel = LexiconSettingsViewModel(directoryURLs: [directory])

        let created = await viewModel.createSampleLexiconResource()
        XCTAssertTrue(created)

        XCTAssertEqual(
            String(decoding: try Data(contentsOf: file), as: UTF8.self),
            "zi zao ci\t已有词\t0.5\n"
        )
        XCTAssertEqual(viewModel.lastActionMessage, "knowtype-sample.tsv 已存在。")
    }

    func testInstallRecommendedLexiconPackCreatesDirectoryAndRefreshesStatus() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeInstallRecommendedLexicon-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let viewModel = LexiconSettingsViewModel(
            directoryURLs: [directory],
            recommendedPackInstaller: { pack, directory, _ in
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data("ni hao\t你好\t0.99\n".utf8)
                    .write(to: directory.appendingPathComponent(pack.outputFileName))
                let metadata = InstalledLexiconPackMetadata(
                    id: pack.id,
                    displayName: pack.displayName,
                    sourceURL: pack.sourceURL,
                    sourceVersion: pack.sourceVersion,
                    sourceSHA256: pack.sourceSHA256,
                    outputFileName: pack.outputFileName,
                    entryCount: 1,
                    licenseName: pack.licenseName,
                    licenseURL: pack.licenseURL,
                    installedAt: Date(timeIntervalSince1970: 1_234)
                )
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(metadata)
                    .write(to: directory.appendingPathComponent(pack.metadataFileName))
                return metadata
            }
        )

        let installed = await viewModel.installRecommendedLexiconPack()

        XCTAssertTrue(installed)
        XCTAssertEqual(viewModel.lastActionMessage, "已安装 Rime Pinyin Simplified，共 1 条词条。")
        XCTAssertEqual(viewModel.directories.first?.resourceFileCount, 1)
        XCTAssertEqual(viewModel.directories.first?.loadedEntryCount, 1)
        XCTAssertEqual(viewModel.directories.first?.installedPacks.first?.id, "rime-pinyin-simp")
        XCTAssertFalse(viewModel.isInstallingRecommendedPack)
    }

    func testInstallRecommendedLexiconPackKeepsExistingStatusOnFailure() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("ni hao\t你好\t0.99\n".utf8)
            .write(to: directory.appendingPathComponent("valid.tsv"))
        let viewModel = LexiconSettingsViewModel(
            directoryURLs: [directory],
            recommendedPackInstaller: { _, _, _ in
                throw ManagedLexiconPackInstallerError.outputAlreadyExists("fixture.tsv")
            }
        )

        let installed = await viewModel.installRecommendedLexiconPack()

        XCTAssertFalse(installed)
        XCTAssertEqual(viewModel.directories.first?.loadedEntryCount, 1)
        XCTAssertEqual(viewModel.lastActionMessage, "Lexicon pack output already exists: fixture.tsv")
        XCTAssertFalse(viewModel.isInstallingRecommendedPack)
    }

    func testDuplicateDirectoriesAreShownOnce() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let viewModel = LexiconSettingsViewModel(directoryURLs: [directory, directory])
        await viewModel.refresh()

        XCTAssertEqual(viewModel.directories.map(\.directory.path), [directory.path])
    }

    func testInstallRecommendedLexiconPackGuardsConcurrentReentrancy() async throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        actor InstallerGate {
            var invocations = 0
            var continuation: CheckedContinuation<InstalledLexiconPackMetadata, Error>?
            var startedContinuation: CheckedContinuation<Void, Never>?

            func waitForStart() async {
                if invocations >= 1 {
                    return
                }
                await withCheckedContinuation { continuation in
                    startedContinuation = continuation
                }
            }

            func run() async throws -> InstalledLexiconPackMetadata {
                invocations += 1
                startedContinuation?.resume()
                startedContinuation = nil
                return try await withCheckedThrowingContinuation { continuation in
                    self.continuation = continuation
                }
            }

            func finish(with metadata: InstalledLexiconPackMetadata) {
                continuation?.resume(returning: metadata)
                continuation = nil
            }

            func count() -> Int {
                invocations
            }
        }

        let gate = InstallerGate()
        let viewModel = LexiconSettingsViewModel(
            directoryURLs: [directory],
            recommendedPackInstaller: { _, _, _ in
                try await gate.run()
            }
        )

        let firstTask = Task {
            await viewModel.installRecommendedLexiconPack()
        }
        await gate.waitForStart()
        XCTAssertTrue(viewModel.isInstallingRecommendedPack)

        let secondResult = await viewModel.installRecommendedLexiconPack()
        XCTAssertFalse(secondResult)
        XCTAssertTrue(viewModel.isInstallingRecommendedPack)
        let invocationsWhileInFlight = await gate.count()
        XCTAssertEqual(invocationsWhileInFlight, 1)

        let pack = ManagedLexiconPacks.recommended
        await gate.finish(
            with: InstalledLexiconPackMetadata(
                id: pack.id,
                displayName: pack.displayName,
                sourceURL: pack.sourceURL,
                sourceVersion: pack.sourceVersion,
                sourceSHA256: pack.sourceSHA256,
                outputFileName: pack.outputFileName,
                entryCount: 42,
                licenseName: pack.licenseName,
                licenseURL: pack.licenseURL,
                installedAt: Date(timeIntervalSince1970: 1_234)
            )
        )

        let firstResult = await firstTask.value
        XCTAssertTrue(firstResult)
        XCTAssertFalse(viewModel.isInstallingRecommendedPack)
        let totalInvocations = await gate.count()
        XCTAssertEqual(totalInvocations, 1)
    }

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeLexiconSettingsViewModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    nonisolated private static func isRunningOffMainThread() -> Bool {
        !Thread.isMainThread
    }
}
