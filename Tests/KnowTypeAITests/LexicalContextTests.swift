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
}
