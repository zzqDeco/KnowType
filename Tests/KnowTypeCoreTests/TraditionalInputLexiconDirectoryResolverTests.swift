import Foundation
import XCTest
@testable import KnowTypeCore

final class TraditionalInputLexiconDirectoryResolverTests: XCTestCase {
    func testDefaultDirectoryUsesKnowTypeApplicationSupport() {
        let home = URL(fileURLWithPath: "/tmp/knowtype-home")

        XCTAssertEqual(
            TraditionalInputLexiconDirectoryResolver.defaultDirectories(
                environment: [:],
                homeDirectory: home
            ).map(\.path),
            ["/tmp/knowtype-home/Library/Application Support/KnowType/Lexicons"]
        )
    }

    func testEnvironmentDirectoriesAreResolvedBeforeApplicationSupportAndDeduplicated() {
        let home = URL(fileURLWithPath: "/tmp/knowtype-home")

        let directories = TraditionalInputLexiconDirectoryResolver.defaultDirectories(
            environment: [
                TraditionalInputLexiconDirectoryResolver.environmentDirectoryKey: "/tmp/one",
                TraditionalInputLexiconDirectoryResolver.environmentDirectoriesKey: "/tmp/two:/tmp/one:/tmp/three"
            ],
            homeDirectory: home
        )

        XCTAssertEqual(directories.map(\.path), [
            "/tmp/one",
            "/tmp/two",
            "/tmp/three",
            "/tmp/knowtype-home/Library/Application Support/KnowType/Lexicons"
        ])
    }

    func testEnvironmentDirectoriesTrimEmptyPaths() {
        let home = URL(fileURLWithPath: "/tmp/knowtype-home")

        let directories = TraditionalInputLexiconDirectoryResolver.defaultDirectories(
            environment: [
                TraditionalInputLexiconDirectoryResolver.environmentDirectoryKey: "  /tmp/one  ",
                TraditionalInputLexiconDirectoryResolver.environmentDirectoriesKey: " : /tmp/two : "
            ],
            homeDirectory: home
        )

        XCTAssertEqual(directories.map(\.path), [
            "/tmp/one",
            "/tmp/two",
            "/tmp/knowtype-home/Library/Application Support/KnowType/Lexicons"
        ])
    }

    func testUniqueDirectoriesUsesStandardizedFilePath() {
        let directories = TraditionalInputLexiconDirectoryResolver.uniqueDirectories([
            URL(fileURLWithPath: "/tmp/one"),
            URL(fileURLWithPath: "/tmp/../tmp/one"),
            URL(fileURLWithPath: "/tmp/two")
        ])

        XCTAssertEqual(directories.map(\.path), [
            "/tmp/one",
            "/tmp/two"
        ])
    }

    func testEnvironmentDirectoriesExpandTildeAndDeduplicateCanonicalSymlinkedPaths() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeDirResolver-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let custom = root.appendingPathComponent("custom", isDirectory: true)
        let alias = root.appendingPathComponent("alias")
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: custom)

        let directories = TraditionalInputLexiconDirectoryResolver.defaultDirectories(
            environment: [
                TraditionalInputLexiconDirectoryResolver.environmentDirectoryKey: "~/custom",
                TraditionalInputLexiconDirectoryResolver.environmentDirectoriesKey: "\(alias.path):~/Library/Application Support/KnowType/Lexicons"
            ],
            homeDirectory: root
        )

        XCTAssertEqual(directories.count, 2)
        XCTAssertEqual(directories[0].resolvingSymlinksInPath().path, custom.resolvingSymlinksInPath().path)
        XCTAssertEqual(
            directories[1].resolvingSymlinksInPath().path,
            TraditionalInputLexiconDirectoryResolver.applicationSupportLexiconDirectory(homeDirectory: root)
                .resolvingSymlinksInPath().path
        )
    }
}
