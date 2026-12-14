import XCTest
@testable import KnowTypeCore

final class TraditionalInputSeedLexiconTests: XCTestCase {
    func testSeedLexiconLoadsFromBundledResource() {
        let catalog = TraditionalInputSeedLexicon.catalog()

        XCTAssertFalse(catalog.hasDiagnostics)
        XCTAssertGreaterThan(catalog.entries.count, 80)
        XCTAssertTrue(catalog.entries.contains { entry in
            entry.pinyin == ["ni", "shi", "shei"]
                && entry.outputs.contains { $0.text == "你是谁" }
        })
    }

    func testDefaultEngineUsesBundledSeedLexicon() {
        let engine = TraditionalInputEngine()

        XCTAssertEqual(engine.candidates(for: "wsm").first?.text, "为什么")
        XCTAssertEqual(engine.candidates(for: "nishishei").first?.text, "你是谁")
    }

    func testPackagedSeedLookupFindsContentsResourcesAndPreferencePaneHostLayout() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeSeedLookup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let prefPane = root.appendingPathComponent("KnowType.prefPane", isDirectory: true)
        let dylibBundle = prefPane.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        let nestedSeed = prefPane
            .appendingPathComponent("Contents/Resources/KnowType_KnowTypeCore.bundle/Contents/Resources/seed.tsv")
        try FileManager.default.createDirectory(at: dylibBundle, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: nestedSeed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("ni\t你\t0.99\n".utf8).write(to: nestedSeed)

        let foundNested = TraditionalInputSeedLexicon.packagedSeedResourceURL(
            bundleURLs: [dylibBundle]
        )
        XCTAssertEqual(foundNested?.standardizedFileURL, nestedSeed.standardizedFileURL)

        let flatRoot = root.appendingPathComponent("FlatApp.app", isDirectory: true)
        let flatSeed = flatRoot.appendingPathComponent("Contents/Resources/KnowType_KnowTypeCore.bundle/seed.tsv")
        try FileManager.default.createDirectory(at: flatSeed.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("hao\t好\t0.99\n".utf8).write(to: flatSeed)

        let foundFlat = TraditionalInputSeedLexicon.packagedSeedResourceURL(
            bundleURLs: [flatRoot]
        )
        XCTAssertEqual(foundFlat?.standardizedFileURL, flatSeed.standardizedFileURL)
    }
}
