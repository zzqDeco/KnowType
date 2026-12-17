import Foundation
import KnowTypeCore
import KnowTypeProviders
import XCTest
@testable import KnowTypeAI

final class LexicalProfileStoreTests: XCTestCase {
    func testRimeUserDBTextParserAcceptsTabSeparatedFrequencyRows() {
        let content = """
        # Rime user dictionary export
        方案\tfang an\t8
        ce shi\t测试\tc=12 d=0 t=1700000000
        回退方案\tfallback\tc=9 d=0 t=1700000000
        真实词\tzhen1 shi2 ci2\tc=11 d=0 t=1700000000
        fei4 yong4\t费用\tc=13 d=0 t=1700000000
        接口\tjie kou\t3
        123456\tshu zi\t99
        shu zi\t123456\tc=99 d=0 t=1700000000
        API\tapi\t20
        malformed
        方案\tfang an\t10
        """

        let terms = RimeUserDBTextParser(maxTerms: 5).parse(content)

        XCTAssertEqual(terms.map(\.text), ["API", "费用", "测试", "真实词", "方案"])
        XCTAssertEqual(terms.first?.source, "rime-userdb")
        XCTAssertEqual(terms.first?.score, 1)
        XCTAssertLessThan(terms[1].score, 1)
    }

    func testLexicalProfileStoreWritesJSONAndMarkdownMirror() throws {
        let directory = temporaryDirectory()
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                recentCommits: ["请同步这个方案"],
                persistentTerms: [
                    LexicalContextTerm(text: "方案", score: 1, source: "rime-userdb")
                ],
                persistentSourceSummary: ["rime-userdb-snapshot: abc123"]
            )
        )

        let profile = try store.save(
            snapshot: snapshot,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: directory.appendingPathComponent("pinyin_simp.userdb.txt"),
            rimeSnapshotModifiedAt: Date(timeIntervalSince1970: 1),
            generatedAt: Date(timeIntervalSince1970: 2)
        )
        let reloaded = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let markdown = try String(contentsOf: markdownURL, encoding: .utf8)

        XCTAssertEqual(profile.sha256, snapshot.sha256)
        XCTAssertEqual(reloaded.currentSnapshot()?.sha256, snapshot.sha256)
        XCTAssertTrue(markdown.contains("方案"))
        XCTAssertTrue(markdown.contains("rime-userdb"))
    }

    func testLexicalProfileStoreInitDoesNotCreateMissingDirectory() {
        let directory = temporaryDirectory().appendingPathComponent("missing-profile", isDirectory: true)
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        defer {
            try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
        }

        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)

        XCTAssertNil(store.currentProfile())
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testLexicalProfileStoreSkipsConditionalSaveWhenGenerationIsStale() throws {
        let directory = temporaryDirectory()
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "不会写入", score: 1, source: "rime-userdb")
                ]
            )
        )

        let profile = try store.saveIfCurrent(
            snapshot: snapshot,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil,
            shouldCommit: { false }
        )

        XCTAssertNil(profile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: jsonURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: markdownURL.path))
        XCTAssertNil(store.currentProfile())
    }

    func testLexicalProfileStoreDiscardsPreparedSaveWhenGenerationTurnsStale() throws {
        let directory = temporaryDirectory()
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let oldSnapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "旧画像", score: 1, source: "rime-userdb")
                ]
            )
        )
        let oldProfile = try store.save(
            snapshot: oldSnapshot,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let newSnapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "不应覆盖", score: 1, source: "rime-userdb")
                ]
            )
        )
        var checks = 0

        let profile = try store.saveIfCurrent(
            snapshot: newSnapshot,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil,
            shouldCommit: {
                checks += 1
                return checks == 1
            }
        )

        XCTAssertNil(profile)
        XCTAssertEqual(store.currentProfile()?.sha256, oldProfile.sha256)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(
            try decoder.decode(PersistentLexicalProfile.self, from: Data(contentsOf: jsonURL)).sha256,
            oldProfile.sha256
        )
        XCTAssertTrue(try String(contentsOf: markdownURL, encoding: .utf8).contains("旧画像"))
        XCTAssertFalse(try String(contentsOf: markdownURL, encoding: .utf8).contains("不应覆盖"))
    }

    func testLexicalProfileStoreSkipsCommitUnderLockWhenGenerationTurnsStale() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let oldSnapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "旧画像", score: 1, source: "rime-userdb")
                ]
            )
        )
        let oldProfile = try store.save(
            snapshot: oldSnapshot,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let newSnapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [
                    LexicalContextTerm(text: "发布中断", score: 1, source: "rime-userdb")
                ]
            )
        )
        var checks = 0

        let profile = try store.saveIfCurrent(
            snapshot: newSnapshot,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil,
            shouldCommit: {
                checks += 1
                return checks == 1
            }
        )

        XCTAssertNil(profile)
        XCTAssertEqual(store.currentProfile()?.sha256, oldProfile.sha256)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(
            try decoder.decode(PersistentLexicalProfile.self, from: Data(contentsOf: jsonURL)).sha256,
            oldProfile.sha256
        )
        XCTAssertTrue(try String(contentsOf: markdownURL, encoding: .utf8).contains("旧画像"))
        XCTAssertFalse(try String(contentsOf: markdownURL, encoding: .utf8).contains("发布中断"))
    }

    func testLexicalMergeIgnoresRealtimeRimeCandidates() throws {
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                rimeCandidates: ["当前候选"],
                recentCommits: ["这个方向可以继续"],
                selectionHistory: ["刚选过"],
                persistentTerms: [
                    LexicalContextTerm(text: "长期高频", score: 1, source: "rime-userdb")
                ]
            )
        )

        XCTAssertFalse(snapshot.terms.contains { $0.text == "当前候选" })
        XCTAssertTrue(snapshot.terms.contains { $0.text == "长期高频" })
        XCTAssertTrue(snapshot.sourceSummary.contains("rime-userdb: 1"))
        XCTAssertFalse(snapshot.sourceSummary.contains { $0.hasPrefix("rime-candidates:") })
    }

    func testRimeUserDBTextParserRejectsNonFiniteFrequenciesPreservesLeadingTabAndColumn1LowercasePhrase() {
        let content = """
        无限词\twu xian\t+inf
        非数词\tfei shu\tc=nan d=0
        正无穷\tzheng wu qiong\tc=infinity d=0
        \t前导制表符\tc=10 d=0
        he lo\thello world\tc=8 d=0
        正常词\tzheng chang\t5
        """

        let terms = RimeUserDBTextParser(maxTerms: 10).parse(content)

        XCTAssertEqual(terms.map(\.text), ["前导制表符", "hello world", "正常词"])
        XCTAssertEqual(terms[0].score, 1.0, accuracy: 0.0001)
        XCTAssertEqual(terms[1].score, 0.8, accuracy: 0.0001)
        XCTAssertEqual(terms[2].score, 0.5, accuracy: 0.0001)
    }

    func testRimeUserDBTextParserHandlesCRLFWithCommentHeaderAndLeadingTabRows() {
        let crlfContent = [
            "# Rime user dictionary",
            "#/db_name\tpinyin_simp",
            "\t前导制表符\tc=12 d=0 t=1700000000",
            "ce shi\t测试词\tc=10 d=0 t=1700000000",
            "he lo\thello world\tc=8 d=0 t=1700000000",
            "方案\tfang an\t6"
        ].joined(separator: "\r\n") + "\r\n"

        let terms = RimeUserDBTextParser(maxTerms: 10).parse(crlfContent)

        XCTAssertEqual(terms.map(\.text), ["前导制表符", "测试词", "hello world", "方案"])
        XCTAssertEqual(terms[0].score, 1.0, accuracy: 0.0001)
        XCTAssertEqual(terms[1].score, 10.0 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(terms[2].score, 8.0 / 12.0, accuracy: 0.0001)
        XCTAssertEqual(terms[3].score, 0.5, accuracy: 0.0001)

        // Also verify standalone CR line endings and CRLF without a comment header.
        let crAndHeaderlessCRLF = "第一\tdi yi\t10\r第二\tdi er\t5\r\n\t第三\tc=20 d=0"
        let mixedTerms = RimeUserDBTextParser(maxTerms: 10).parse(crAndHeaderlessCRLF)
        XCTAssertEqual(mixedTerms.map(\.text), ["第三", "第一", "第二"])
    }

    func testLexicalProfileStoreWrites0600AndReadsCleanlyInReadOnlyDirectory() throws {
        let directory = temporaryDirectory()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let lockURL = directory.appendingPathComponent("lexical-profile.lock")
        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [LexicalContextTerm(text: "只读验证", score: 1, source: "rime-userdb")]
            )
        )

        let saved = try store.save(
            snapshot: snapshot,
            schemaID: "pinyin_simp",
            rimeSnapshotURL: nil,
            rimeSnapshotModifiedAt: nil
        )
        let jsonPerms = try FileManager.default.attributesOfItem(atPath: jsonURL.path)[.posixPermissions] as? NSNumber
        let mdPerms = try FileManager.default.attributesOfItem(atPath: markdownURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(jsonPerms?.intValue, 0o600)
        XCTAssertEqual(mdPerms?.intValue, 0o600)

        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: lockURL.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: lockURL.path)
        }

        let reloaded = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        XCTAssertEqual(reloaded.currentProfile()?.sha256, saved.sha256)
        XCTAssertEqual(reloaded.reloadFromDisk()?.sha256, saved.sha256)
    }

    func testLexicalContextSnapshotRenderMarkdownStaysWithinUTF8ByteBudgetForMultibyteChineseAndEmoji() throws {
        let terms = (0..<40).map { index in
            LexicalContextTerm(
                text: "高频多字节中文词汇👨‍👩‍👧‍👦第\(index)条" + String(repeating: "词", count: 30),
                score: 1.0 - Double(index) * 0.01,
                source: "rime-userdb"
            )
        }
        let commits = (0..<12).map { index in
            "最近提交记录🚀第\(index)条：" + String(repeating: "中文内容", count: 30)
        }
        let sources = (0..<20).map { index in
            "source-\(index): " + String(repeating: "信息", count: 40)
        }

        let snapshot = LexicalContextSnapshot(
            terms: terms,
            recentCommits: commits,
            toneProfile: ToneProfile(
                register: "formal",
                technicalDensity: 0.5,
                codeSwitchingRatio: 0.5,
                punctuationStyle: "zh",
                connectors: ["所以", "另外", "但是"],
                endings: ["推进", "确认"]
            ),
            sourceSummary: sources
        )

        let byteCount = Data(snapshot.markdown.utf8).count
        XCTAssertLessThanOrEqual(byteCount, AIRequestBudget.lexical)
        XCTAssertTrue(snapshot.markdown.hasSuffix("\n"))
        XCTAssertNoThrow(
            try ProviderRequestBudget.validate(
                LLMRequest(
                    task: .continuation,
                    lockedPrefix: "测试前缀",
                    rawInput: "jixu",
                    locale: .mixed,
                    contextDocuments: ["LEXICAL_PROFILE.md": snapshot.markdown]
                )
            )
        )
    }

    func testSanitizedProfileTextRejectsSecretCredentials() {
        let secrets = [
            "sk-abcdefghijklmnopqrstuvwxyz123456",
            "AKIA1234567890ABCDEF",
            "DB_PASSWORD=hunter2",
            "Authorization: Token abcdef123456",
            "postgres://user:pass@host/db"
        ]
        for secret in secrets {
            XCTAssertNil(
                LexicalContextBuilder.sanitizedProfileText(secret),
                "\(secret) must not enter lexical profile"
            )
        }
    }

    func testSanitizedProfileTextRetainsEnglishAndTechnicalTokensWhileFilteringProtectedValues() {
        let allowed = [
            "Swift",
            "FastAPI",
            "macOS",
            "KnowType",
            "JSON",
            "API",
            "camelCase",
            "snake_case",
            "hello world",
            "使用 FastAPI 和 Swift 开发"
        ]
        for token in allowed {
            XCTAssertEqual(
                LexicalContextBuilder.sanitizedProfileText(token),
                token,
                "\(token) should be retained in lexical profile"
            )
        }

        let rejected = [
            "123456",
            "https://example.com/path",
            "www.example.com",
            "github.com",
            "support@example.com",
            "/Users/zq/project",
            "~/Library/Input Methods",
            "./scripts/env.sh",
            "../README.md",
            "..."
        ]
        for value in rejected {
            XCTAssertNil(
                LexicalContextBuilder.sanitizedProfileText(value),
                "\(value) should be filtered from lexical profile"
            )
        }
    }

    func testCurrentProfileReloadsWhenExternallyModifiedOrDeletedAndRejectsStaleReload() throws {
        let directory = temporaryDirectory()
        let jsonURL = directory.appendingPathComponent("lexical-profile.json")
        let markdownURL = directory.appendingPathComponent("LEXICAL_PROFILE.md")
        let store = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)
        let peerStore = LexicalProfileStore(jsonURL: jsonURL, markdownURL: markdownURL)

        let snapshotA = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [LexicalContextTerm(text: "词条甲", score: 1, source: "rime-userdb")]
            )
        )
        let snapshotB = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [LexicalContextTerm(text: "词条乙", score: 1, source: "rime-userdb")]
            )
        )
        let snapshotC = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                persistentTerms: [LexicalContextTerm(text: "词条丙", score: 1, source: "rime-userdb")]
            )
        )

        let savedA = try store.save(snapshot: snapshotA, schemaID: "pinyin_simp", rimeSnapshotURL: nil, rimeSnapshotModifiedAt: nil)
        XCTAssertEqual(store.currentProfile()?.sha256, savedA.sha256)

        let savedB = try peerStore.save(snapshot: snapshotB, schemaID: "pinyin_simp", rimeSnapshotURL: nil, rimeSnapshotModifiedAt: nil)
        XCTAssertEqual(store.currentProfile()?.sha256, savedB.sha256)

        // Stale reloadFromDisk must not overwrite a concurrent newer save.
        let gate = NSLock()
        nonisolated(unsafe) var injected = false
        store.setBeforeLoadCommitHookForTesting {
            gate.lock()
            let shouldRun = !injected
            injected = true
            gate.unlock()
            guard shouldRun else { return }
            store.setBeforeLoadCommitHookForTesting(nil)
            _ = try? store.save(snapshot: snapshotC, schemaID: "pinyin_simp", rimeSnapshotURL: nil, rimeSnapshotModifiedAt: nil)
        }
        let reloaded = store.reloadFromDisk()
        XCTAssertEqual(reloaded?.sha256, snapshotC.sha256)
        XCTAssertEqual(store.currentProfile()?.sha256, snapshotC.sha256)

        // External deletion (e.g. clear --yes) invalidates cached profile.
        try FileManager.default.removeItem(at: jsonURL)
        XCTAssertNil(store.currentProfile())
    }

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("KnowTypeLexicalProfileTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }
}
