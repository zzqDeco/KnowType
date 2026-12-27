import CryptoKit
import Foundation
import KnowTypeAI
import KnowTypeCore
import KnowTypeProviders
import XCTest
@testable import KnowTypeSettingsUI

final class InstallationDiagnosticsStatusTests: XCTestCase {
    func testStatusShowsInstallRuntimeAIUserDataAndBackupRowsWithoutDeveloperCommands() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-install-status-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: root)
        }

        let home = root.appendingPathComponent("Home", isDirectory: true)
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        let bundle = root.appendingPathComponent("KnowType.app", isDirectory: true)
        try makeBundle(at: bundle, version: "0.2.0", build: "2026052401")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: support.appendingPathComponent("AI", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("{}".utf8).write(to: support.appendingPathComponent("AI/lexical-profile.json"))
        try Data("env".utf8).write(to: support.appendingPathComponent("AI/ENV.md"))
        try Data("correction".utf8).write(to: support.appendingPathComponent("AI/CORRECTION.md"))
        try Data("lexical\n- accepted-ai-summary: terms=1 commits=1 history=abc123\n".utf8)
            .write(to: support.appendingPathComponent("AI/LEXICAL_PROFILE.md"))
        let acceptedTextHash = sha256("JSON Schema 可以继续推进")
        let acceptedHistoryHash = sha256(acceptedTextHash)
        try Data(
            """
            {"schemaVersion":1,"acceptedAt":"2026-05-24T00:00:00Z","schemaID":"pinyin_simp","rawInput":"json","acceptedText":"JSON Schema 可以继续推进","provider":"ai-test","contextVersion":"test","textHash":"\(acceptedTextHash)","commitKind":"ai","candidateSource":"ai:ai-test","extractedTerms":[]}

            """.utf8
        ).write(to: support.appendingPathComponent("AI/accepted-ai-learning.jsonl"))
        try writeJSON(
            [
                "schemaVersion": 1,
                "generatedAt": "2026-05-24T00:01:00Z",
                "historyHash": acceptedHistoryHash,
                "acceptedCount": 1,
                "termProfile": [
                    ["text": "JSON", "score": 1.0, "source": "accepted-ai"]
                ],
                "styleProfile": [
                    "register": "neutral",
                    "technicalDensity": 0.5,
                    "codeSwitchingRatio": 0.2,
                    "punctuationStyle": "standard",
                    "connectors": [],
                    "endings": []
                ],
                "recentAcceptedCommits": ["JSON Schema 可以继续推进"],
                "sourceSummary": ["accepted-ai-summary: terms=1 commits=1 history=\(String(acceptedHistoryHash.prefix(8)))"]
            ],
            to: support.appendingPathComponent("AI/accepted-ai-summary.json")
        )
        try Data("Accepted count: 1\n".utf8).write(to: support.appendingPathComponent("AI/ACCEPTED_AI_LEARNING.md"))
        let acceptID = "11111111-1111-1111-1111-111111111111"
        let acceptedFeedbackHash = sha256(
            [
                acceptID,
                acceptedTextHash,
                "12:4",
                "冗长表达",
                "简洁说法",
                "0.5000",
                "strong"
            ].joined(separator: "|")
        )
        try Data(
            """
            {"schemaVersion":1,"observedAt":"2026-05-24T00:02:00Z","acceptID":"\(acceptID)","schemaID":"pinyin_simp","provider":"ai-test","contextVersion":"test","acceptedTextHash":"\(acceptedTextHash)","deletedRanges":[{"location":12,"length":4}],"deletedTexts":["冗长表达"],"deletedVisibleCharacterCount":4,"deletedRatio":0.5,"strength":"strong","replacementText":"简洁说法","reason":"delete_idle"}

            """.utf8
        ).write(to: support.appendingPathComponent("AI/accepted-ai-feedback.jsonl"))
        try writeJSON(
            [
                "schemaVersion": 1,
                "generatedAt": "2026-05-24T00:03:00Z",
                "historyHash": acceptedFeedbackHash,
                "feedbackCount": 1,
                "strongCount": 1,
                "avoidTerms": ["冗长表达"],
                "styleAdjustments": ["Prefer shorter AI continuations when context is ambiguous."],
                "replacementPatterns": [
                    "冗长表达 -> 简洁说法"
                ],
                "sourceSummary": ["accepted-ai-feedback-summary: records=1 strong=1 history=\(String(acceptedFeedbackHash.prefix(8)))"]
            ],
            to: support.appendingPathComponent("AI/accepted-ai-feedback-summary.json")
        )
        try Data("Feedback count: 1\n".utf8).write(to: support.appendingPathComponent("AI/ACCEPTED_AI_FEEDBACK.md"))

        try writeJSON(
            [
                "schemaVersion": 1,
                "installedAt": "2026-05-24T00:00:00Z",
                "source": "dmg-dev-preview",
                "version": "0.2.0",
                "build": "2026052401",
                "gitCommit": "abc123",
                "gitTag": "v0.2.0",
                "releaseManifestDigest": "digest123",
                "bundlePath": bundle.path,
                "previousBackupID": "20260524T000000Z-0000-0.1.0-1"
            ],
            to: support.appendingPathComponent("install-state.json")
        )
        let profile = ProviderProfile(
            id: "spark",
            displayName: "Local Spark",
            kind: .openAIChat,
            baseURL: URL(string: "http://127.0.0.1:8317/v1")!,
            model: "gpt-5.3-codex-spark",
            isDefault: true
        )
        let profilesData = try JSONEncoder().encode(ProviderProfilesFile(profiles: [profile]))
        try profilesData.write(to: support.appendingPathComponent("providers.v2.json"))

        let backup = support
            .appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent("20260524T000000Z-0000-0.1.0-1", isDirectory: true)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        try Data("zip-archive".utf8).write(
            to: backup.appendingPathComponent("KnowType.app.zip", isDirectory: false)
        )
        try writeJSON(
            [
                "backupID": backup.lastPathComponent,
                "timestamp": "2026-05-24T00:00:00Z",
                "version": "0.1.0",
                "build": "1",
                "source": bundle.path,
                "bundleIdentifier": "com.knowtype.inputmethod.KnowType",
                "appArchive": "KnowType.app.zip"
            ],
            to: backup.appendingPathComponent("manifest.json")
        )
        let legacyUnpackedBackup = support
            .appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent("20260523T000000Z-0000-0.0.9-1", isDirectory: true)
        try FileManager.default.createDirectory(
            at: legacyUnpackedBackup.appendingPathComponent("KnowType.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        try writeJSON(
            [
                "schemaVersion": 2,
                "backupID": legacyUnpackedBackup.lastPathComponent,
                "createdAt": "2026-05-23T00:00:00Z",
                "sourceVersion": "0.0.9",
                "sourceBuild": "1",
                "bundleIdentifier": "com.knowtype.inputmethod.KnowType"
            ],
            to: legacyUnpackedBackup.appendingPathComponent("manifest.json")
        )
        let ambiguousBackup = support
            .appendingPathComponent("Backups", isDirectory: true)
            .appendingPathComponent("20260525T000000Z-0000-0.2.0-1", isDirectory: true)
        try FileManager.default.createDirectory(
            at: ambiguousBackup.appendingPathComponent("KnowType.app", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("zip-archive".utf8).write(
            to: ambiguousBackup.appendingPathComponent("KnowType.app.zip", isDirectory: false)
        )
        try writeJSON(
            [
                "backupID": ambiguousBackup.lastPathComponent,
                "timestamp": "2026-05-25T00:00:00Z",
                "version": "0.2.0",
                "build": "1",
                "bundleIdentifier": "com.knowtype.inputmethod.KnowType",
                "appArchive": "KnowType.app.zip"
            ],
            to: ambiguousBackup.appendingPathComponent("manifest.json")
        )
        try FileManager.default.createDirectory(
            at: support
                .appendingPathComponent("Backups", isDirectory: true)
                .appendingPathComponent("zzzz-unmanaged", isDirectory: true),
            withIntermediateDirectories: true
        )

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: support,
            homeDirectoryURL: home,
            inputMethodBundleURL: bundle,
            runningBundleURL: nil,
            systemInputMethodsURL: root.appendingPathComponent("SystemInputMethods", isDirectory: true),
            accessibilityTrusted: true,
            runtimePreferences: InputMethodRuntimePreferences(
                cloudContinuationEnabled: true
            )
        )

        XCTAssertEqual(status.bundleStatus, .installed(version: "0.2.0 (2026052401)"))
        XCTAssertEqual(value("版本", in: status.installRows), "0.2.0 (2026052401)")
        XCTAssertEqual(value("代码签名", in: status.installRows), "未签名 / 临时签名构建")
        XCTAssertEqual(value("来源", in: status.installRows), "开发者预览 DMG")
        XCTAssertEqual(value("Commit", in: status.installRows), "abc123")
        XCTAssertEqual(value("Manifest", in: status.installRows), "digest123")
        XCTAssertEqual(value("Rime dylib", in: status.runtimeRows), "存在")
        XCTAssertEqual(value("辅助功能（可选）", in: status.runtimeRows), "已授权")
        XCTAssertEqual(value("云端续写", in: status.aiRows), "已启用")
        XCTAssertFalse(status.aiRows.contains { $0.label == "本地 fallback" })
        XCTAssertTrue(value("默认 provider", in: status.aiRows).contains("gpt-5.3-codex-spark"))
        XCTAssertEqual(value("配置存储", in: status.aiRows), "当前")
        XCTAssertNotEqual(value("ENV.md", in: status.userDataRows), "缺失")
        XCTAssertEqual(value("接受记录数", in: status.acceptedLearningRows), "1")
        XCTAssertEqual(value("Summary 状态", in: status.acceptedLearningRows), "当前")
        XCTAssertEqual(value("接受词条", in: status.acceptedLearningRows), "1")
        XCTAssertEqual(value("近期提交", in: status.acceptedLearningRows), "1")
        XCTAssertEqual(value("已进入 LEXICAL_PROFILE.md", in: status.acceptedLearningRows), "是")
        XCTAssertEqual(value("反馈记录数", in: status.acceptedFeedbackRows), "1")
        XCTAssertEqual(value("Feedback Summary", in: status.acceptedFeedbackRows), "当前")
        XCTAssertEqual(value("强反馈", in: status.acceptedFeedbackRows), "1")
        XCTAssertEqual(value("降权词条", in: status.acceptedFeedbackRows), "1")
        XCTAssertEqual(value("ACCEPTED_AI_FEEDBACK.md", in: status.acceptedFeedbackRows), "存在")
        XCTAssertEqual(value("备份数量", in: status.backupRows), "2")
        XCTAssertEqual(value("备份版本", in: status.backupRows), "0.1.0 (1)")
        XCTAssertFalse(status.runtimeRows.contains { $0.id == "settings.diagnostics.runtime.prefpane" })

        let reflected = String(reflecting: status)
        XCTAssertFalse(reflected.contains("./scripts/"))
        XCTAssertFalse(reflected.contains("rollback-inputmethod.sh"))
        XCTAssertFalse(reflected.contains("accepted-learning.sh"))

        // All rows carry stable semantic IDs rather than relying on localized labels alone.
        XCTAssertEqual(status.installRows.first?.id, "settings.diagnostics.install.version")
    }

    func testAcceptedLearningCorruptSummaryIsShownAsStale() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-accepted-learning-status-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: root)
        }
        let home = root.appendingPathComponent("Home", isDirectory: true)
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        try FileManager.default.createDirectory(
            at: support.appendingPathComponent("AI", isDirectory: true),
            withIntermediateDirectories: true
        )
        try Data("{not-json".utf8).write(to: support.appendingPathComponent("AI/accepted-ai-summary.json"))

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: support,
            homeDirectoryURL: home,
            inputMethodBundleURL: root.appendingPathComponent("KnowType.app", isDirectory: true)
        )

        XCTAssertEqual(status.bundleStatus, .missing)
        XCTAssertEqual(value("Summary 状态", in: status.acceptedLearningRows), "过期")
    }

    func testUnreadableAcceptedLearningAndFeedbackHistoriesAreReportedAsUnreadable() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-unreadable-history-status-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let home = root.appendingPathComponent("Home", isDirectory: true)
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        let aiDir = support.appendingPathComponent("AI", isDirectory: true)
        try FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: aiDir.appendingPathComponent("accepted-ai-learning.jsonl", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: aiDir.appendingPathComponent("accepted-ai-feedback.jsonl", isDirectory: true),
            withIntermediateDirectories: true
        )

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: support,
            homeDirectoryURL: home,
            inputMethodBundleURL: root.appendingPathComponent("KnowType.app", isDirectory: true)
        )

        XCTAssertEqual(value("接受记录数", in: status.acceptedLearningRows), "无法读取")
        XCTAssertEqual(value("Summary 状态", in: status.acceptedLearningRows), "无法读取")
        XCTAssertEqual(value("反馈记录数", in: status.acceptedFeedbackRows), "无法读取")
        XCTAssertEqual(value("Feedback Summary", in: status.acceptedFeedbackRows), "无法读取")
    }

    func testProviderDiagnosticSummaryRemovesUserInfoQueryAndFragment() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-provider-diagnostic-redaction-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let profile = ProviderProfile(
            id: "work",
            displayName: "Work",
            kind: .openAIResponses,
            baseURL: URL(string: "https://user:pass@example.com/v1?api_key=TOPSECRET#trace")!,
            model: "gpt-test",
            isDefault: true
        )
        try JSONEncoder().encode(ProviderProfilesFile(revision: 1, profiles: [profile]))
            .write(to: support.appendingPathComponent("providers.v2.json"))

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: support,
            homeDirectoryURL: root,
            inputMethodBundleURL: root.appendingPathComponent("KnowType.app", isDirectory: true)
        )

        let summary = value("默认 provider", in: status.aiRows)
        XCTAssertTrue(summary.contains("https://example.com/v1"))
        XCTAssertFalse(summary.contains("user"))
        XCTAssertFalse(summary.contains("pass"))
        XCTAssertFalse(summary.contains("api_key"))
        XCTAssertFalse(summary.contains("TOPSECRET"))
        XCTAssertFalse(summary.contains("trace"))
    }

    func testProviderDiagnosticFlagsLegacyWriterWithoutReadingItsProfile() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-provider-diagnostic-legacy-writer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let canonical = ProviderProfile(
            id: "canonical",
            displayName: "Canonical",
            kind: .openAIResponses,
            baseURL: URL(string: "https://canonical.example.com/v1")!,
            model: "current-model",
            isDefault: true
        )
        let stale = ProviderProfile(
            id: "stale",
            displayName: "Stale",
            kind: .openAIChat,
            baseURL: URL(string: "https://stale.example.com/v1")!,
            model: "stale-model",
            isDefault: true
        )
        try JSONEncoder().encode(ProviderProfilesFile(revision: 4, profiles: [canonical]))
            .write(to: support.appendingPathComponent("providers.v2.json"))
        try JSONEncoder().encode(ProviderProfilesFile(revision: 1, profiles: [stale]))
            .write(to: support.appendingPathComponent("providers.json"))

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: support,
            homeDirectoryURL: root,
            inputMethodBundleURL: root.appendingPathComponent("KnowType.app", isDirectory: true)
        )

        XCTAssertEqual(value("配置存储", in: status.aiRows), "检测到旧版本写入")
        XCTAssertTrue(value("默认 provider", in: status.aiRows).contains("Canonical"))
        XCTAssertFalse(value("默认 provider", in: status.aiRows).contains("Stale"))
    }

    func testProviderDiagnosticTreatsLeftoverLegacyTombstoneWithoutCanonicalAsMissing() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-provider-diagnostic-tombstone-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Support/KnowType", isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try Data(
            """
            {"canonicalFile":"providers.v2.json","canonicalExpected":true,"profiles":[],"schemaVersion":"migrated-to-providers.v2.json"}
            """.utf8
        ).write(to: support.appendingPathComponent("providers.json"))

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: support,
            homeDirectoryURL: root,
            inputMethodBundleURL: root.appendingPathComponent("KnowType.app", isDirectory: true)
        )

        XCTAssertEqual(value("配置存储", in: status.aiRows), "未创建")
    }

    @MainActor
    func testInstallationDiagnosticsViewModelLoadsOffMainThreadAndDropsStaleResults() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diagnostics-vm-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let firstStatus = InstallationDiagnosticsStatus(
            applicationSupportURL: root.appendingPathComponent("Support1", isDirectory: true),
            homeDirectoryURL: root,
            inputMethodBundleURL: root.appendingPathComponent("Missing1.app", isDirectory: true)
        )
        let secondBundle = root.appendingPathComponent("Installed2.app", isDirectory: true)
        try makeBundle(at: secondBundle, version: "2.0.0", build: "200")
        let secondStatus = InstallationDiagnosticsStatus(
            applicationSupportURL: root.appendingPathComponent("Support2", isDirectory: true),
            homeDirectoryURL: root,
            inputMethodBundleURL: secondBundle
        )

        actor Coordinator {
            var callCount = 0
            var ranOffMainThread: [Bool] = []
            var firstContinuation: CheckedContinuation<InstallationDiagnosticsStatus, Never>?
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
                secondStatus: InstallationDiagnosticsStatus
            ) async -> InstallationDiagnosticsStatus {
                callCount += 1
                ranOffMainThread.append(ranOffMain)
                if callCount == 1 {
                    firstStartedContinuation?.resume()
                    firstStartedContinuation = nil
                    return await withCheckedContinuation { continuation in
                        firstContinuation = continuation
                    }
                }
                return secondStatus
            }

            func finishFirst(with status: InstallationDiagnosticsStatus) {
                firstContinuation?.resume(returning: status)
                firstContinuation = nil
            }

            func recordedState() -> (Int, [Bool]) {
                (callCount, ranOffMainThread)
            }
        }

        let coordinator = Coordinator()
        let viewModel = InstallationDiagnosticsViewModel(loader: {
            let offMain = Self.isRunningOffMainThread()
            return await coordinator.nextResult(ranOffMain: offMain, secondStatus: secondStatus)
        })

        // Init must remain lazy with zero synchronous I/O.
        XCTAssertNil(viewModel.status)
        XCTAssertFalse(viewModel.isLoading)
        let initialCounts = await coordinator.recordedState()
        XCTAssertEqual(initialCounts.0, 0)

        let firstTask = Task {
            await viewModel.refresh()
        }
        await coordinator.waitForFirstStart()
        XCTAssertTrue(viewModel.isLoading)

        // Start a newer refresh while the first is still suspended, and finish the newer one first.
        await viewModel.refresh()
        XCTAssertEqual(viewModel.status, secondStatus)
        XCTAssertFalse(viewModel.isLoading)

        // Finish the stale first load afterwards; generation guard must ignore it.
        await coordinator.finishFirst(with: firstStatus)
        await firstTask.value
        XCTAssertEqual(viewModel.status, secondStatus)
        XCTAssertFalse(viewModel.isLoading)

        // refreshIfNeeded must not trigger a redundant load once status is populated.
        await viewModel.refreshIfNeeded()
        let finalState = await coordinator.recordedState()
        XCTAssertEqual(finalState.0, 2)
        XCTAssertEqual(finalState.1, [true, true])
    }

    func testBundleWithoutExecutableIsReportedAsMissingWithFailures() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-missing-exec-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Input Methods/KnowType.app", isDirectory: true)
        try makeBundle(at: bundle, version: "0.2.0", build: "1", includeExecutable: false)

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: root.appendingPathComponent("Support/KnowType", isDirectory: true),
            homeDirectoryURL: root,
            inputMethodBundleURL: bundle,
            runtimePreferences: .standard
        )

        XCTAssertEqual(status.bundleStatus, .missing)
        XCTAssertEqual(value("主程序可执行文件", in: status.runtimeRows), "缺失")
        XCTAssertFalse(status.failures.isEmpty)
        XCTAssertTrue(status.failures.contains("KnowType 主程序可执行文件缺失或缺少执行权限。"))
    }

    func testLocalizedDiagnosticCodesSigningBadgesPkgSourceAndJSONExport() throws {
        XCTAssertEqual(InstallationDiagnosticsStatus.installSourceDisplay("pkg"), "官方安装包 (.pkg)")

        let failureCodes = [
            "bundle_missing",
            "executable_missing",
            "info_plist_missing",
            "info_plist_invalid",
            "bundle_identifier_mismatch",
            "input_mode_missing",
            "rime_dylib_missing",
            "rime_data_missing",
            "settings_ui_bundle_missing",
            "codesign_invalid"
        ]
        for code in failureCodes {
            let localized = InstallationDiagnosticsStatus.localizedFailureMessage(for: code)
            XCTAssertNotEqual(localized, code, "Expected localized Chinese message for failure \(code)")
            XCTAssertFalse(localized.contains(code), "Localized failure must not leak raw code: \(localized)")
        }

        let warningCodes = [
            "duplicate_input_method_bundles",
            "install_state_missing",
            "install_state_version_mismatch",
            "provider_storage_legacy_diverged",
            "provider_storage_legacy_unmigrated",
            "accepted_learning_history_unreadable",
            "accepted_feedback_history_unreadable"
        ]
        for code in warningCodes {
            let localized = InstallationDiagnosticsStatus.localizedWarningMessage(for: code)
            XCTAssertNotEqual(localized, code, "Expected localized Chinese message for warning \(code)")
            XCTAssertFalse(localized.contains(code), "Localized warning must not leak raw code: \(localized)")
        }

        let devIDValid = InstallationDiagnosticsStatus.signingTrustDisplay(
            .init(signatureKind: .developerID, teamIdentifier: "TEAM123", authority: "Developer ID Application: KnowType", hardenedRuntime: true, isValid: true)
        )
        XCTAssertEqual(devIDValid.text, "官方签名版本 (Developer ID)")
        XCTAssertEqual(devIDValid.tone, .verified)

        let devIDNoHR = InstallationDiagnosticsStatus.signingTrustDisplay(
            .init(signatureKind: .developerID, teamIdentifier: "TEAM123", authority: "Developer ID Application: KnowType", hardenedRuntime: false, isValid: true)
        )
        XCTAssertEqual(devIDNoHR.text, "Developer ID 签名（未启用 Hardened Runtime）")
        XCTAssertEqual(devIDNoHR.tone, .warning)

        let appleDev = InstallationDiagnosticsStatus.signingTrustDisplay(
            .init(signatureKind: .appleDevelopment, teamIdentifier: "DEV123", authority: "Apple Development: Dev", hardenedRuntime: false, isValid: true)
        )
        XCTAssertEqual(appleDev.text, "本地开发构建 (Apple Development)")
        XCTAssertEqual(appleDev.tone, .info)

        let adHoc = InstallationDiagnosticsStatus.signingTrustDisplay(
            .init(signatureKind: .adHoc, isValid: true)
        )
        XCTAssertEqual(adHoc.text, "未签名 / 临时签名构建")
        XCTAssertEqual(adHoc.tone, .warning)

        let invalid = InstallationDiagnosticsStatus.signingTrustDisplay(
            .init(signatureKind: .invalid, isValid: false)
        )
        XCTAssertEqual(invalid.text, "签名校验失败")
        XCTAssertEqual(invalid.tone, .error)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowtype-diag-json-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let systemInputMethods = root.appendingPathComponent("SystemInputMethods", isDirectory: true)
        let systemBundle = systemInputMethods.appendingPathComponent("KnowType.app", isDirectory: true)
        let userBundle = root.appendingPathComponent("Home/Library/Input Methods/KnowType.app", isDirectory: true)
        try makeBundle(at: systemBundle, version: "1.0.0", build: "10")
        try makeBundle(at: userBundle, version: "0.9.0", build: "9")

        let status = InstallationDiagnosticsStatus(
            applicationSupportURL: root.appendingPathComponent("Support/KnowType", isDirectory: true),
            homeDirectoryURL: root.appendingPathComponent("Home", isDirectory: true),
            runningBundleURL: nil,
            systemInputMethodsURL: systemInputMethods,
            codeSigningInspector: StubCodeSigningInspector(
                section: .init(
                    signatureKind: .developerID,
                    teamIdentifier: "TEAM123456",
                    authority: "Developer ID Application: KnowType (TEAM123456)",
                    hardenedRuntime: true,
                    isValid: true
                )
            ),
            accessibilityTrusted: false,
            runtimePreferences: .standard
        )

        XCTAssertEqual(status.bundleStatus, .installed(version: "1.0.0 (10)"))
        XCTAssertEqual(value("代码签名", in: status.installRows), "官方签名版本 (Developer ID)")
        XCTAssertEqual(value("签名团队", in: status.installRows), "TEAM123456")
        XCTAssertTrue(value("重复安装路径", in: status.installRows).contains(systemBundle.path))
        XCTAssertEqual(value("辅助功能（可选）", in: status.runtimeRows), "未授权（可选）")
        XCTAssertTrue(status.warnings.contains { $0.contains("/Library/Input Methods") })

        let jsonString = try status.formattedDiagnosticsJSON()
        let decoded = try JSONDecoder().decode(
            InstallationDiagnosticsSnapshot.self,
            from: Data(jsonString.utf8)
        )
        XCTAssertEqual(decoded, status.snapshot)
    }

    private func makeBundle(at url: URL, version: String, build: String, includeExecutable: Bool = true) throws {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Frameworks", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/rime-data", isDirectory: true),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: contents.appendingPathComponent("Resources/KnowType_KnowTypeSettingsUI.bundle", isDirectory: true),
            withIntermediateDirectories: true
        )
        if includeExecutable {
            let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
            try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
            let executable = macOS.appendingPathComponent("KnowTypeInputMethodApp")
            try Data("#!/bin/sh\n".utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        }
        try Data().write(to: contents.appendingPathComponent("Frameworks/librime.1.dylib"))
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.knowtype.inputmethod.KnowType",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build,
            "ComponentInputModeDict": [
                "tsInputModeListKey": [
                    "com.knowtype.inputmethod.KnowType.Hans": [
                        "TISInputSourceID": "com.knowtype.inputmethod.KnowType.Hans",
                        "tsInputModeIsVisibleKey": true
                    ]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
    }

    private func writeJSON(_ object: [String: Any], to url: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url)
    }

    private func value(_ label: String, in rows: [SettingsKeyValuePresentation]) -> String {
        rows.first { $0.label == label }?.value ?? ""
    }

    private func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }

    nonisolated private static func isRunningOffMainThread() -> Bool {
        !Thread.isMainThread
    }
}

private struct StubCodeSigningInspector: BundleCodeSigningInspecting {
    let section: InstallationDiagnosticsSnapshot.CodeSigningSection

    func inspect(bundleURL _: URL) -> InstallationDiagnosticsSnapshot.CodeSigningSection {
        section
    }
}
