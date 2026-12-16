import Foundation
import KnowTypeCore
import XCTest
@testable import KnowTypeSettingsUI

final class LexiconSettingsPresentationTests: XCTestCase {
    func testPresentationShowsMissingDirectoryActionAndStatusRows() throws {
        let directory = URL(fileURLWithPath: "/tmp/KnowType/Lexicons")
        let status = LexiconDirectoryStatus(
            directory: directory,
            exists: false,
            resourceFileCount: 0,
            loadedEntryCount: 0,
            diagnostics: []
        )

        let presentation = LexiconSettingsPresentation(
            totalLoadedEntryCount: 0,
            lastRefreshDate: Date(timeIntervalSince1970: 123),
            directories: [status],
            lastActionMessage: "Created 1 lexicon directory."
        )

        XCTAssertEqual(
            presentation.loadedEntries,
            SettingsKeyValuePresentation(id: "lexicon.loadedEntries", label: "已载入词条", value: "0")
        )
        XCTAssertEqual(presentation.lastRefreshLabel, "上次刷新")
        XCTAssertEqual(presentation.lastRefreshDate, Date(timeIntervalSince1970: 123))
        XCTAssertEqual(presentation.refreshActionLabel, "刷新")
        XCTAssertEqual(presentation.createSampleActionLabel, "创建示例 TSV")
        XCTAssertEqual(presentation.installRecommendedPackActionLabel, "安装推荐词库")
        XCTAssertFalse(presentation.isInstallingRecommendedPack)
        XCTAssertFalse(presentation.isLoading)
        XCTAssertEqual(presentation.createMissingDirectoriesActionLabel, "创建缺失目录")
        XCTAssertTrue(presentation.showsCreateMissingDirectoriesAction)
        XCTAssertEqual(presentation.lastActionMessage, "Created 1 lexicon directory.")

        let directoryPresentation = try XCTUnwrap(presentation.directories.first)
        XCTAssertEqual(directoryPresentation.sectionTitle, "目录")
        XCTAssertEqual(directoryPresentation.status.label, "状态")
        XCTAssertEqual(directoryPresentation.status.value, "缺失")
        XCTAssertEqual(directoryPresentation.resourceFiles.label, "资源文件")
        XCTAssertEqual(directoryPresentation.resourceFiles.value, "0")
        XCTAssertEqual(directoryPresentation.loadedEntries.label, "已载入词条")
        XCTAssertEqual(directoryPresentation.loadedEntries.value, "0")
        XCTAssertEqual(directoryPresentation.pathLabel, "路径")
        XCTAssertEqual(directoryPresentation.path, "/tmp/KnowType/Lexicons")
        XCTAssertTrue(directoryPresentation.diagnostics.isEmpty)
    }

    func testPresentationHidesMissingDirectoryActionAndMapsDiagnostics() throws {
        let diagnostic = LexiconDiagnosticStatus(
            resourceID: "broken.tsv",
            message: "Line 1 has too few columns."
        )
        let status = LexiconDirectoryStatus(
            directory: URL(fileURLWithPath: "/tmp/KnowType/Lexicons"),
            exists: true,
            resourceFileCount: 2,
            loadedEntryCount: 1,
            diagnostics: [diagnostic]
        )

        let presentation = LexiconSettingsPresentation(
            totalLoadedEntryCount: 1,
            lastRefreshDate: nil,
            directories: [status],
            lastActionMessage: nil,
            isLoading: true
        )

        XCTAssertTrue(presentation.isLoading)
        XCTAssertEqual(presentation.loadingLabel, "正在扫描词库目录...")
        XCTAssertEqual(presentation.loadedEntries.value, "1")
        XCTAssertNil(presentation.lastRefreshDate)
        XCTAssertFalse(presentation.showsCreateMissingDirectoriesAction)
        XCTAssertNil(presentation.lastActionMessage)
        XCTAssertEqual(
            presentation.formatRows,
            [
                SettingsKeyValuePresentation(id: "lexicon.format.tsv", label: "TSV", value: "pinyin<TAB>text<TAB>confidence"),
                SettingsKeyValuePresentation(id: "lexicon.format.json", label: "JSON", value: "TraditionalInputLexiconEntry array")
            ]
        )

        let directoryPresentation = try XCTUnwrap(presentation.directories.first)
        XCTAssertEqual(directoryPresentation.status.value, "可用")
        XCTAssertEqual(directoryPresentation.resourceFiles.value, "2")
        XCTAssertEqual(directoryPresentation.loadedEntries.value, "1")
        let diagnosticPresentation = try XCTUnwrap(directoryPresentation.diagnostics.first)
        XCTAssertEqual(diagnosticPresentation.id, "broken.tsv:Line 1 has too few columns.")
        XCTAssertEqual(diagnosticPresentation.title, "broken.tsv")
        XCTAssertEqual(diagnosticPresentation.message, "Line 1 has too few columns.")
    }

    func testPresentationMapsInstalledManagedPacksAndInstallingState() throws {
        let status = LexiconDirectoryStatus(
            directory: URL(fileURLWithPath: "/tmp/KnowType/Lexicons"),
            exists: true,
            resourceFileCount: 1,
            loadedEntryCount: 1,
            installedPacks: [
                InstalledLexiconPackStatus(
                    metadata: InstalledLexiconPackMetadata(
                        id: "fixture",
                        displayName: "Fixture Pack",
                        sourceURL: URL(string: "https://example.com/source")!,
                        sourceVersion: "fixture",
                        sourceSHA256: "abc",
                        outputFileName: "fixture.tsv",
                        entryCount: 1,
                        licenseName: "Apache-2.0",
                        licenseURL: URL(string: "https://example.com/license")!,
                        installedAt: Date(timeIntervalSince1970: 1_234)
                    )
                )
            ],
            diagnostics: []
        )

        let presentation = LexiconSettingsPresentation(
            totalLoadedEntryCount: 1,
            lastRefreshDate: nil,
            directories: [status],
            lastActionMessage: nil,
            isInstallingRecommendedPack: true
        )

        XCTAssertEqual(presentation.installRecommendedPackActionLabel, "正在安装推荐词库...")
        XCTAssertTrue(presentation.isInstallingRecommendedPack)
        let pack = try XCTUnwrap(presentation.directories.first?.installedPacks.first)
        XCTAssertEqual(pack.id, "fixture")
        XCTAssertEqual(pack.title, "Fixture Pack")
        XCTAssertEqual(pack.entries.label, "词条")
        XCTAssertEqual(pack.entries.value, "1")
        XCTAssertEqual(pack.license.label, "许可证")
        XCTAssertEqual(pack.license.value, "Apache-2.0")
        XCTAssertEqual(pack.source.label, "来源")
        XCTAssertEqual(pack.source.value, "https://example.com/source")
    }
}
