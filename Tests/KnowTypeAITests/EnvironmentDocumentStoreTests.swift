import Foundation
import KnowTypeCore
import KnowTypeProviders
import XCTest
@testable import KnowTypeAI

final class EnvironmentDocumentStoreTests: XCTestCase {
    func testDigestCandidateRejectsMarkersTitlesMultipleLinesAndEmptyWithoutWriting() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ENV.md")
        let store = EnvironmentDocumentStore(fileURL: url)
        let before = try store.loadSnapshot().content

        for candidate in [
            "<!-- KNOWTYPE:BEGIN GENERATED -->",
            "# KnowType Environment",
            "## User Notes",
            "   \n\n"
        ] {
            XCTAssertThrowsError(try store.replaceGeneratedSection(with: candidate))
        }
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), before)
    }

    func testRecursivePollutionFailsOpenOnLoadAndBacksUpOnceOnNextDigestWrite() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ENV.md")
        let notes = "- keep this exact note\n\n- and this tail\n"
        let polluted = """
        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - old
        <!-- KNOWTYPE:END GENERATED -->

        # KnowType Environment

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - recursive
        <!-- KNOWTYPE:END GENERATED -->

        ## User Notes
        \(notes)
        """
        try Data(polluted.utf8).write(to: url)
        let store = EnvironmentDocumentStore(fileURL: url)

        // Read fails open and returns canonical projection without mutating disk.
        let snapshot = try store.loadSnapshot()
        XCTAssertEqual(
            EnvironmentDocumentStore.generatedSection(from: snapshot.content),
            EnvironmentDocumentStore.generatedSection(from: EnvironmentDocumentStore.defaultContent)
        )
        XCTAssertTrue(snapshot.content.hasSuffix("## User Notes\n\(notes)"))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), polluted)

        // Next digest write normalizes disk, creates one 0600 backup, and preserves exact user notes.
        let updated = try store.replaceGeneratedSection(with: "## Global Style\n- Fresh digest.")
        XCTAssertEqual(EnvironmentDocumentStore.generatedSection(from: updated.content), "## Global Style\n- Fresh digest.")
        XCTAssertTrue(updated.content.hasSuffix("## User Notes\n\(notes)"))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), updated.content)

        let backupsDir = directory.appendingPathComponent("backups")
        let backups = try FileManager.default.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(backups.count, 1)
        let permissions = try FileManager.default.attributesOfItem(atPath: backups[0].path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue ?? 0, 0o600)
    }

    func testMarkerlessDocumentBecomesUserNotesAndNormalizesOnDigestWrite() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ENV.md")
        let markerless = "# Personal notes\n- keep markerless content\n"
        try Data(markerless.utf8).write(to: url)
        let store = EnvironmentDocumentStore(fileURL: url)

        let snapshot = try store.loadSnapshot()
        let userNotesSections = snapshot.content.components(separatedBy: EnvironmentDocumentStore.userNotesTitle)
        XCTAssertEqual(userNotesSections.count, 2)
        XCTAssertEqual(
            userNotesSections.last?.trimmingCharacters(in: .whitespacesAndNewlines),
            markerless.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("backups").path))

        let updated = try store.replaceGeneratedSection(with: "## Global Style\n- Learned.")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), updated.content)
        XCTAssertTrue(updated.content.contains("- keep markerless content"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("backups").path))
    }

    func testRelaxedParsingHandlesDuplicateUserNotesAndDisturbedMarkersWithoutThrowing() throws {
        let fixtures: [(content: String, expectedNoteFragment: String)] = [
            (
                """
                # KnowType Environment

                <!-- KNOWTYPE:BEGIN GENERATED -->
                ## Global Style
                - existing
                <!-- KNOWTYPE:END GENERATED -->

                ## User Notes
                one
                ## User Notes
                two
                """,
                "two"
            ),
            (
                """
                # KnowType Environment

                ## User Notes
                note before pair

                <!-- KNOWTYPE:BEGIN GENERATED -->
                ## Global Style
                - generated
                <!-- KNOWTYPE:END GENERATED -->
                """,
                "note before pair"
            ),
            (
                """
                # KnowType Environment

                <!-- KNOWTYPE:BEGIN GENERATED -->
                ## Global Style
                - generated
                ## User Notes
                note inside pair
                <!-- KNOWTYPE:END GENERATED -->
                """,
                "note inside pair"
            ),
            (
                """
                # KnowType Environment

                <!-- KNOWTYPE:BEGIN GENERATED -->
                <!-- KNOWTYPE:BEGIN GENERATED -->
                ## Global Style
                - overlapping generated structure
                <!-- KNOWTYPE:END GENERATED -->
                <!-- KNOWTYPE:END GENERATED -->

                ## User Notes
                note after overlapping pairs
                """,
                "note after overlapping pairs"
            ),
            (
                """
                # KnowType Environment

                <!-- KNOWTYPE:BEGIN GENERATED -->
                ## Global Style
                - missing end marker

                ## User Notes
                note after missing end
                """,
                "note after missing end"
            )
        ]

        for (content, expectedNote) in fixtures {
            let directory = makeDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("ENV.md")
            try Data(content.utf8).write(to: url)
            let store = EnvironmentDocumentStore(fileURL: url)

            let snapshot = try store.loadSnapshot()
            XCTAssertTrue(snapshot.content.contains(expectedNote), "Expected \(expectedNote) in \(snapshot.content)")
            let canonicalLines = snapshot.content.components(separatedBy: "\n")
            XCTAssertEqual(canonicalLines.filter { $0 == EnvironmentDocumentStore.generatedStart }.count, 1)
            XCTAssertEqual(canonicalLines.filter { $0 == EnvironmentDocumentStore.generatedEnd }.count, 1)

            // Digest write normalizes on disk cleanly.
            let written = try store.replaceGeneratedSection(with: "## Global Style\n- Normalized.")
            XCTAssertTrue(written.content.contains(expectedNote))
            XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), written.content)
        }
    }

    func testOversizedUserNotesTruncateCleanlyInSnapshotWhilePreservingFullDiskContent() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ENV.md")
        let hugeNotes = String(repeating: "中文笔记🚀", count: 900) // > 9 KiB UTF-8
        let rawDoc = EnvironmentDocumentStore.defaultContent + "\n" + hugeNotes
        try Data(rawDoc.utf8).write(to: url)
        let store = EnvironmentDocumentStore(fileURL: url)

        let snapshot = try store.loadSnapshot()
        XCTAssertLessThanOrEqual(Data(snapshot.content.utf8).count, AIRequestBudget.digestEnvironmentProjection)
        XCTAssertNoThrow(
            try ProviderRequestBudget.validate(
                LLMRequest(
                    task: .continuation,
                    lockedPrefix: "测试",
                    rawInput: "jixu",
                    locale: .mixed,
                    contextDocuments: ["ENV.md": snapshot.content]
                )
            )
        )
        // Disk file is untouched by read.
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), rawDoc)

        // Digest write updates generated section while preserving full on-disk user notes,
        // and still returns a budget-safe projection.
        let updated = try store.replaceGeneratedSection(with: "## Global Style\n- Compact.")
        XCTAssertLessThanOrEqual(Data(updated.content.utf8).count, AIRequestBudget.digestEnvironmentProjection)
        let diskAfterDigest = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(diskAfterDigest.contains(hugeNotes))
        XCTAssertTrue(diskAfterDigest.contains("- Compact."))
    }

    func testMarkerWordsInsideOrdinaryTextDoNotDefineManagedBoundary() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ENV.md")
        let literalStart = "keep literal <!-- KNOWTYPE:BEGIN GENERATED --> text"
        let literalEnd = "keep literal <!-- KNOWTYPE:END GENERATED --> text"
        let content = """
        # KnowType Environment

        \(literalStart)

        <!-- KNOWTYPE:BEGIN GENERATED -->
        ## Global Style
        - stable generated value
        <!-- KNOWTYPE:END GENERATED -->

        \(literalEnd)
        """
        try Data(content.utf8).write(to: url)
        let store = EnvironmentDocumentStore(fileURL: url)

        let first = try store.loadSnapshot()
        XCTAssertEqual(EnvironmentDocumentStore.generatedSection(from: first.content), "## Global Style\n- stable generated value")
        XCTAssertTrue(first.content.contains(literalStart))
        XCTAssertTrue(first.content.contains(literalEnd))
        XCTAssertEqual(try store.loadSnapshot(), first)
    }

    func testEnvironmentStoreStatCacheAvoidsRedundantReadsAndDoesNotChmodOnRead() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("ENV.md")
        try Data(EnvironmentDocumentStore.defaultContent.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        let readCounter = LockedCounter()
        let store = EnvironmentDocumentStore(fileURL: url, onRead: { readCounter.increment() })

        let first = try store.loadSnapshot()
        let second = try store.loadSnapshot()
        XCTAssertEqual(first, second)
        XCTAssertEqual(readCounter.value, 1, "Second loadSnapshot must hit stat cache")

        // Read must NOT chmod existing file.
        let permsAfterRead = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permsAfterRead?.intValue, 0o644)

        // Modifying file invalidates stat cache and triggers a single fresh read.
        try Data((EnvironmentDocumentStore.defaultContent + "\n- new note").utf8).write(to: url, options: .atomic)
        let third = try store.loadSnapshot()
        XCTAssertTrue(third.content.contains("- new note"))
        XCTAssertEqual(readCounter.value, 2)

        // Writing via replaceGeneratedSection sets 0600 permissions.
        _ = try store.replaceGeneratedSection(with: "## Global Style\n- Written.")
        let permsAfterWrite = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permsAfterWrite?.intValue, 0o600)
    }

    func testCorrectionInstructionStoreTruncatesOversizedUTF8CachesStatAndRejectsInvalidUTF8() throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("CORRECTION.md")
        let readCounter = LockedCounter()
        let store = CorrectionInstructionStore(fileURL: url, onRead: { readCounter.increment() })

        // Small invalid UTF-8 still throws .invalidUTF8.
        try Data([0xFF, 0xFE, 0x80, 0x81]).write(to: url)
        XCTAssertThrowsError(try store.loadSnapshot()) { error in
            XCTAssertEqual(error as? EnvironmentDocumentError, .invalidUTF8)
        }

        // Oversized (> 4 KiB) multibyte UTF-8 truncates cleanly within 4 KiB without throwing.
        let oversized = "# Custom Rules\n" + String(repeating: "保留中文和emoji🚀", count: 500)
        try Data(oversized.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        let first = try store.loadSnapshot()
        let second = try store.loadSnapshot()
        XCTAssertEqual(first, second)
        XCTAssertLessThanOrEqual(Data(first.content.utf8).count, AIRequestBudget.correction)
        XCTAssertTrue(first.content.hasPrefix("# Custom Rules\n"))
        XCTAssertNoThrow(
            try ProviderRequestBudget.validate(
                LLMRequest(
                    task: .continuation,
                    lockedPrefix: "测试",
                    rawInput: "jixu",
                    locale: .mixed,
                    contextDocuments: ["CORRECTION.md": first.content]
                )
            )
        )
        // Read must NOT chmod existing file, and second load must hit stat cache.
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o644)
        XCTAssertEqual(readCounter.value, 2) // 1 for invalid UTF-8 attempt + 1 for oversized load
    }

    private func makeDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
