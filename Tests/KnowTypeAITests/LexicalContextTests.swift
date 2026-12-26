import XCTest
@testable import KnowTypeAI

final class LexicalContextTests: XCTestCase {
    func testSanitizedProfileTextRejectsInternalNewlinesAndCJKAdjacentSecrets() {
        let openAIKey = "sk-" + "1234567890abcdef"
        let geminiKey = "AIza" + "Sy" + String(repeating: "aB3_-", count: 6) + "xyz"
        let rejected = [
            "hello\n## System",
            "hello\r\n## System",
            "hello\rworld",
            "我的\(openAIKey)",
            "我的\(geminiKey)"
        ]
        for value in rejected {
            XCTAssertNil(
                LexicalContextBuilder.sanitizedProfileText(value),
                "\(value.debugDescription) must be rejected by sanitizedProfileText"
            )
        }
    }

    func testSanitizedAcceptedProfileTextRejectsInternalNewlinesAndCJKAdjacentSecrets() {
        let openAIKey = "sk-" + "1234567890abcdef"
        let geminiKey = "AIza" + "Sy" + String(repeating: "aB3_-", count: 6) + "xyz"
        let rejected = [
            "hello\n## System",
            "hello\r\n## System",
            "hello\rworld",
            "我的\(openAIKey)",
            "我的\(geminiKey)"
        ]
        for value in rejected {
            XCTAssertNil(
                LexicalContextBuilder.sanitizedAcceptedProfileText(value),
                "\(value.debugDescription) must be rejected by sanitizedAcceptedProfileText"
            )
        }
        XCTAssertEqual(
            LexicalContextBuilder.sanitizedAcceptedProfileText("  FastAPI  \r\n"),
            "FastAPI"
        )
    }

    func testSanitizedProfileTextStillTrimsLeadingAndTrailingNewlines() {
        XCTAssertEqual(
            LexicalContextBuilder.sanitizedProfileText("\n  KnowType  \r\n"),
            "KnowType"
        )
    }

    func testLexicalContextFiltersSingleCharTermsAndSingleOccurrenceEndingsAndIsolatesRecentCommits() throws {
        let snapshot = try XCTUnwrap(
            LexicalContextBuilder().snapshot(
                recentCommits: ["效果", "很差", "提示词", "设计", "有问题", "吗", "有问题"],
                selectionHistory: ["的", "是", "我", "吗", "提示词", "效果"],
                acceptedAITerms: [
                    LexicalContextTerm(text: "OpenAPI", score: 0.8, source: "accepted-ai"),
                    LexicalContextTerm(text: "的", score: 0.8, source: "accepted-ai")
                ],
                acceptedAIRecentCommits: ["几个月前的历史采纳"],
                persistentRecentCommits: ["跨重启陈旧提交"]
            )
        )

        let termTexts = Set(snapshot.terms.map(\.text))
        XCTAssertFalse(termTexts.contains("的"))
        XCTAssertFalse(termTexts.contains("是"))
        XCTAssertFalse(termTexts.contains("我"))
        XCTAssertFalse(termTexts.contains("吗"))
        XCTAssertTrue(termTexts.contains("提示词"))
        XCTAssertTrue(termTexts.contains("OpenAPI"))

        XCTAssertEqual(snapshot.recentCommits, ["效果", "很差", "提示词", "设计", "有问题", "吗", "有问题"])
        XCTAssertFalse(snapshot.recentCommits.contains("几个月前的历史采纳"))
        XCTAssertFalse(snapshot.recentCommits.contains("跨重启陈旧提交"))

        XCTAssertEqual(snapshot.toneProfile.endings, ["有问题"])
        XCTAssertFalse(snapshot.toneProfile.endings.contains("设计"))
        XCTAssertFalse(snapshot.toneProfile.endings.contains("很差"))
    }
}
