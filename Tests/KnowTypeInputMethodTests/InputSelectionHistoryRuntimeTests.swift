@testable import KnowTypeInputMethod
import XCTest

final class InputSelectionHistoryRuntimeTests: XCTestCase {
    func testRecordSelectionPublishesTrimmedEventAndRecordsSelection() {
        let runtime = InputSelectionHistoryRuntime(maxEntries: 3)

        let event = runtime.recordSelection(
            "  方法  ",
            rawInput: "fang fa",
            appBundleID: "com.example.Editor",
            schemaID: "luna_pinyin",
            compositionID: 42
        )

        XCTAssertEqual(
            event,
            .candidateSelected(text: "方法", schemaID: "luna_pinyin", compositionID: 42)
        )
        XCTAssertEqual(runtime.recentSelectionHistory, ["方法"])
    }

    func testProtectedSelectionAndRawInputAreSkipped() {
        let runtime = InputSelectionHistoryRuntime(maxEntries: 3)

        XCTAssertNil(
            runtime.recordSelection(
                "https://example.com",
                rawInput: "wang zhan",
                appBundleID: "com.example.Editor",
                schemaID: "luna_pinyin",
                compositionID: 1
            )
        )
        XCTAssertNil(
            runtime.recordSelection(
                "候选",
                rawInput: "git status",
                appBundleID: "com.example.Editor",
                schemaID: "luna_pinyin",
                compositionID: 2
            )
        )

        XCTAssertTrue(runtime.recentSelectionHistory.isEmpty)
    }

    func testSecretSelectionAndRawInputAreSkipped() {
        let runtime = InputSelectionHistoryRuntime(maxEntries: 3)

        XCTAssertNil(
            runtime.recordSelection(
                "sk-abcdefghijklmnopqrstuvwxyz123456",
                rawInput: "mi yao",
                appBundleID: "com.example.Editor",
                schemaID: "luna_pinyin",
                compositionID: 1
            )
        )
        XCTAssertNil(
            runtime.recordSelection(
                "密码",
                rawInput: "DB_PASSWORD=hunter2",
                appBundleID: "com.example.Editor",
                schemaID: "luna_pinyin",
                compositionID: 2
            )
        )

        XCTAssertTrue(runtime.recentSelectionHistory.isEmpty)
    }

    func testRecentSelectionHistoryIsBounded() {
        let runtime = InputSelectionHistoryRuntime(maxEntries: 2)

        XCTAssertTrue(runtime.recentSelectionHistory.isEmpty)

        _ = runtime.recordSelection(
            "一",
            rawInput: "yi",
            appBundleID: "com.example.Editor",
            schemaID: "luna_pinyin",
            compositionID: 1
        )
        _ = runtime.recordSelection(
            "二",
            rawInput: "er",
            appBundleID: "com.example.Editor",
            schemaID: "luna_pinyin",
            compositionID: 2
        )
        _ = runtime.recordSelection(
            "三",
            rawInput: "san",
            appBundleID: "com.example.Editor",
            schemaID: "luna_pinyin",
            compositionID: 3
        )

        XCTAssertEqual(runtime.recentSelectionHistory, ["二", "三"])
    }

    func testZeroMaxEntriesDropsRecentHistory() {
        let runtime = InputSelectionHistoryRuntime(maxEntries: 0)

        _ = runtime.recordSelection(
            "新",
            rawInput: "xin",
            appBundleID: "com.example.Editor",
            schemaID: "luna_pinyin",
            compositionID: 1
        )

        XCTAssertTrue(runtime.recentSelectionHistory.isEmpty)
    }
}
