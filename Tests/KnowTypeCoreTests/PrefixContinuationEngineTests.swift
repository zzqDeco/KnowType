import XCTest
@testable import KnowTypeCore

final class PrefixContinuationEngineTests: XCTestCase {
    func testSanitizeContinuationCropsRepeatedLockedPrefix() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuation(
                "我觉得这个方案还有进一步优化空间",
                lockedPrefix: "我觉得这个方案"
            ),
            "还有进一步优化空间"
        )
        XCTAssertNil(
            PrefixContinuationEngine.sanitizeContinuation(
                "我觉得这个方案",
                lockedPrefix: "我觉得这个方案"
            )
        )
        XCTAssertNil(
            PrefixContinuationEngine.sanitizeContinuation(
                "  \n",
                lockedPrefix: "我觉得这个方案"
            )
        )
    }

    func testRepeatedPrefixRepairPreservesBoundaryPunctuation() {
        let cases: [(name: String, prefix: String, response: String, suffix: String)] = [
            ("English comma", "I think", "I think, therefore I am", ", therefore I am"),
            ("Chinese comma", "我觉得这个方案", "我觉得这个方案，还有空间", "，还有空间"),
            ("English period", "This works", "This works. Next step", ". Next step"),
            ("Chinese period", "结论", "结论。下一步", "。下一步"),
            ("English semicolon", "The result", "The result; however", "; however"),
            ("Chinese semicolon", "结论", "结论；仍需验证", "；仍需验证"),
            ("English colon", "Result", "Result: ready", ": ready"),
            ("Chinese colon", "结论", "结论：可以推进", "：可以推进")
        ]

        for testCase in cases {
            XCTAssertEqual(
                PrefixContinuationEngine.sanitizeContinuationDetailed(
                    testCase.response,
                    lockedPrefix: testCase.prefix
                ),
                ContinuationSanitizationResult(
                    text: testCase.suffix,
                    reason: .repeatedPrefixRepaired
                ),
                testCase.name
            )
        }
    }

    func testRepeatedPrefixRepairRemovesOnlyOneExactDuplicatePunctuation() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "I think,, therefore I am",
                lockedPrefix: "I think,"
            ),
            ContinuationSanitizationResult(
                text: " therefore I am",
                reason: .repeatedPrefixRepaired
            )
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "I think,. However",
                lockedPrefix: "I think,"
            ),
            ContinuationSanitizationResult(
                text: ". However",
                reason: .repeatedPrefixRepaired
            )
        )
    }

    func testRepeatedPrefixRepairKeepsPunctuationOnlySuffixWhenItIsNotDuplicated() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案，",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(
                text: "，",
                reason: .repeatedPrefixRepaired
            )
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案，，",
                lockedPrefix: "我觉得这个方案，"
            ),
            ContinuationSanitizationResult(text: nil, reason: .noUsableSuffix)
        )
    }

    func testRepeatedPrefixRepairRejectsPureVisualSeparators() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案 | ｜ \n",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: nil, reason: .noUsableSuffix)
        )
    }

    func testPunctuationPrefixedRepeatIsRejectedWithOrWithoutProtocolSeparator() {
        for response in [
            "| ，我觉得这个方案还有问题",
            "，我觉得这个方案还有问题"
        ] {
            XCTAssertEqual(
                PrefixContinuationEngine.sanitizeContinuationDetailed(
                    response,
                    lockedPrefix: "我觉得这个方案"
                ),
                ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix),
                response
            )
        }
    }

    func testSanitizerKeepsSuffixOnlyOutputUnchanged() {
        let suffixes = ["还有进一步优化空间。", ", therefore I am"]

        for suffix in suffixes {
            XCTAssertEqual(
                PrefixContinuationEngine.sanitizeContinuationDetailed(
                    suffix,
                    lockedPrefix: "我觉得这个方案"
                ),
                ContinuationSanitizationResult(text: suffix, reason: .accepted)
            )
        }
    }

    func testDetailedSanitizerReportsRejectionAndRepairReasons() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案还有进一步优化空间",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(
                text: "还有进一步优化空间",
                reason: .repeatedPrefixRepaired
            )
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed("我觉得这个方案", lockedPrefix: "我觉得这个方案"),
            ContinuationSanitizationResult(text: nil, reason: .sameAsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed("   ", lockedPrefix: "我觉得这个方案"),
            ContinuationSanitizationResult(text: nil, reason: .empty)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案，我觉得这个方案还有问题",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案 | ｜",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: nil, reason: .noUsableSuffix)
        )
    }

    func testSanitizerPreservesTrailingPipeAndStripsResidualProtocolSeparatorAfterDuplicatePunctuation() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "| col1 | col2 |",
                lockedPrefix: "| header |"
            ),
            ContinuationSanitizationResult(text: "col1 | col2 |", reason: .accepted)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案 | col1 | col2 |",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: "col1 | col2 |", reason: .repeatedPrefixRepaired)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案，， | 还有空间",
                lockedPrefix: "我觉得这个方案，"
            ),
            ContinuationSanitizationResult(text: "还有空间", reason: .repeatedPrefixRepaired)
        )
    }

    func testSanitizerHandlesExclamationQuestionAndIdeographicCommaBoundaries() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "太好了！！下一步继续",
                lockedPrefix: "太好了！"
            ),
            ContinuationSanitizationResult(text: "下一步继续", reason: .repeatedPrefixRepaired)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "！我觉得这个方案还有问题",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "? Hello world again",
                lockedPrefix: "Hello world"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "、我觉得这个方案还有问题",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
    }

    func testSanitizerPreservesMeaningfulSingleLeadingSpaceWithoutBreakingTightSuffixes() {
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                " I think",
                lockedPrefix: "Wait,"
            ),
            ContinuationSanitizationResult(text: " I think", reason: .accepted)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                " is fast",
                lockedPrefix: "KnowType"
            ),
            ContinuationSanitizationResult(text: " is fast", reason: .accepted)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "   is fast  \n",
                lockedPrefix: "KnowType"
            ),
            ContinuationSanitizationResult(text: " is fast", reason: .accepted)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "\tis fast\n",
                lockedPrefix: "KnowType"
            ),
            ContinuationSanitizationResult(text: " is fast", reason: .accepted)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "s",
                lockedPrefix: "KnowType"
            ),
            ContinuationSanitizationResult(text: "s", reason: .accepted)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                " is fast",
                lockedPrefix: "KnowType "
            ),
            ContinuationSanitizationResult(text: "is fast", reason: .accepted)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "\n\nis fast\n",
                lockedPrefix: "KnowType"
            ),
            ContinuationSanitizationResult(text: "is fast", reason: .accepted)
        )
    }

    func testSanitizerAllowsNaturalShortPrefixContinuationsAndReduplicationWhileRejectingLongEchoes() {
        let shortAllowed: [(prefix: String, response: String, expected: ContinuationSanitizationResult)] = [
            ("今天", "，今天天气不错", ContinuationSanitizationResult(text: "，今天天气不错", reason: .accepted)),
            ("今天", "今天，今天天气不错", ContinuationSanitizationResult(text: "，今天天气不错", reason: .repeatedPrefixRepaired)),
            ("可以", "，可以先验证一下", ContinuationSanitizationResult(text: "，可以先验证一下", reason: .accepted)),
            ("不", "，不知道", ContinuationSanitizationResult(text: "，不知道", reason: .accepted)),
            ("the", ", the other one", ContinuationSanitizationResult(text: ", the other one", reason: .accepted)),
            ("Hello", "? Hello world", ContinuationSanitizationResult(text: "? Hello world", reason: .accepted)),
            ("甲", "、甲乙", ContinuationSanitizationResult(text: "、甲乙", reason: .accepted)),
            ("哈哈", "哈哈哈哈", ContinuationSanitizationResult(text: "哈哈", reason: .repeatedPrefixRepaired))
        ]
        for testCase in shortAllowed {
            XCTAssertEqual(
                PrefixContinuationEngine.sanitizeContinuationDetailed(
                    testCase.response,
                    lockedPrefix: testCase.prefix
                ),
                testCase.expected,
                "\(testCase.prefix) + \(testCase.response)"
            )
        }

        // Exact duplicate before stripping must still be rejected even for short prefixes.
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed("哈哈", lockedPrefix: "哈哈"),
            ContinuationSanitizationResult(text: nil, reason: .sameAsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed("今天", lockedPrefix: "今天"),
            ContinuationSanitizationResult(text: nil, reason: .sameAsPrefix)
        )

        // Genuine long-prefix echoes and direct prefix echoes remain rejected.
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "，我觉得这个方案不错",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "我觉得这个方案我觉得这个方案",
                lockedPrefix: "我觉得这个方案"
            ),
            ContinuationSanitizationResult(text: nil, reason: .sameAsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "InputMethodKitInputMethodKit is useful",
                lockedPrefix: "InputMethodKit"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                ", InputMethodKit is useful",
                lockedPrefix: "InputMethodKit"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
        XCTAssertEqual(
            PrefixContinuationEngine.sanitizeContinuationDetailed(
                "HelloHello world",
                lockedPrefix: "Hello"
            ),
            ContinuationSanitizationResult(text: nil, reason: .stillRepeatsPrefix)
        )
    }

    func testRepeatedPrefixRepairPreservesLeadingSpaceUnlessProtocolSeparatorOrTrailingPrefixSpace() {
        let cases: [(prefix: String, response: String, expected: String)] = [
            ("KnowType", "KnowType is fast", " is fast"),
            ("I think,", "I think, therefore I am", " therefore I am"),
            ("KnowType ", "KnowType is fast", "is fast"),
            ("KnowType", "KnowType | is fast", "is fast"),
            ("KnowType", "KnowType ｜ is fast", "is fast"),
            ("KnowType", "KnowTypes", "s"),
            ("KnowType", "KnowType\nis fast", "is fast")
        ]
        for testCase in cases {
            XCTAssertEqual(
                PrefixContinuationEngine.sanitizeContinuationDetailed(
                    testCase.response,
                    lockedPrefix: testCase.prefix
                ),
                ContinuationSanitizationResult(text: testCase.expected, reason: .repeatedPrefixRepaired),
                "\(testCase.prefix) + \(testCase.response)"
            )
        }
    }
}
