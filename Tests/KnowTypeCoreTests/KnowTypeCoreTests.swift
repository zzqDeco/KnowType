import XCTest
@testable import KnowTypeCore

final class KnowTypeCoreTests: XCTestCase {
    func testRecognizedBareDomainURLsMatchURLReasonAndRequireNoCorrection() {
        let bareURLs = [
            "example.com",
            "github.com",
            "openai.com",
            "ark.cn-beijing.volces.com",
            "www.example.com",
            "example.com/path",
            "openai.com/v1/chat",
            "api.deepseek.com:443",
            "knowtype.ai",
            "apple.com.cn",
            "github.io/repo",
            "api.local:8080",
            "service.internal",
            "dev.localhost:3000",
            "localhost",
            "example.eu",
            "self.com",
            "example.aero",
            "example.xn--p1ai",
            "nic.bar",
            "cocktail.bar",
            "NIC.BAR",
            "events.cocktail.bar",
            "drinks-menu.bar",
            "nic.bar:443",
            "nic.bar/registry?lang=en",
            "cocktail.bar/menu?lang=en",
            "https://example.name",
            "example.name/profile",
            "https://this.dev",
            "this.dev/docs",
            "https://super.ai"
        ]

        for bareURL in bareURLs {
            let standaloneRanges = TextProtection.detectProtectedRanges(in: bareURL)
            let urlRanges = standaloneRanges.filter { $0.reason == "url" }
            let matchedTexts = urlRanges.map { range in
                let start = bareURL.index(bareURL.startIndex, offsetBy: range.start)
                let end = bareURL.index(start, offsetBy: range.length)
                return String(bareURL[start..<end])
            }

            XCTAssertTrue(
                matchedTexts.contains(bareURL),
                "\(bareURL) should match reason: \"url\""
            )
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(bareURL),
                "\(bareURL) should trigger Level 0 protection"
            )

            let embeddedInput = "visit \(bareURL) now"
            let embeddedRanges = TextProtection.detectProtectedRanges(in: embeddedInput)
            let embeddedURLTexts = embeddedRanges
                .filter { $0.reason == "url" }
                .map { range in
                    let start = embeddedInput.index(embeddedInput.startIndex, offsetBy: range.start)
                    let end = embeddedInput.index(start, offsetBy: range.length)
                    return String(embeddedInput[start..<end])
                }

            XCTAssertTrue(
                embeddedURLTexts.contains(bareURL),
                "\(embeddedInput) should protect \(bareURL) as a URL range"
            )
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(embeddedInput),
                "\(embeddedInput) should trigger Level 0 protection"
            )
        }
    }

    func testBarDomainsAndExplicitDottedURLsKeepLocalProtection() throws {
        let urls = [
            "nic.bar",
            "cocktail.bar",
            "nic.bar/registry?lang=en",
            "cocktail.bar/menu?lang=en",
            "https://foo.bar",
            "https://self.bar",
            "https://self.coordinator",
            "https://user.name",
            "https://System.out",
            "https://config.json",
            "https://cocktail.bar()",
            "www.foo.bar",
            "foo.bar/menu?lang=en",
            "foo.bar:443"
        ]

        for url in urls {
            for prefix in ["", "visit "] {
                let input = prefix + url
                let protectedRanges = TextProtection.detectProtectedRanges(in: input)

                XCTAssertTrue(TextProtection.requiresNoCorrection(input), input)
                XCTAssertTrue(
                    protectedRanges.contains(
                        ProtectedRange(start: prefix.count, length: url.count, reason: "url")
                    ),
                    "\(input) should retain the complete URL range"
                )
            }
        }
    }

    func testDottedCodeIdentifiersAndProseMistakesDoNotMatchURLOrTriggerLevelZeroProtection() {
        let nonURLDottedTokens = [
            "Mr.Smith",
            "Dr.Zhang",
            "ok.thanks",
            "v1.beta",
            "account.id",
            "user.io",
            "data.ai",
            "config.dev",
            "item.to",
            "this.dev",
            "super.ai",
            "example.name",
            "Example.academy",
            "foo.bar",
            "self.bar",
            "user.bar",
            "bar.bar",
            "user.name",
            "self.coordinator",
            "config.json",
            "cocktail.json",
            "cocktail.coordinator",
            "cocktail.baz",
            "System.out",
            "System.out.println",
            "hello.world",
            "System.in.read",
            "user.id.value",
            "foo.com.bar",
            "com.apple.Xcode"
        ]

        for token in nonURLDottedTokens {
            let standaloneRanges = TextProtection.detectProtectedRanges(in: token)
            XCTAssertFalse(
                standaloneRanges.contains { $0.reason == "url" },
                "\(token) should not match reason: \"url\""
            )
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(token),
                "\(token) should not trigger Level 0 protection"
            )

            let embeddedInput = "check \(token) value"
            let embeddedRanges = TextProtection.detectProtectedRanges(in: embeddedInput)
            XCTAssertFalse(
                embeddedRanges.contains { $0.reason == "url" },
                "\(embeddedInput) should not match reason: \"url\""
            )
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(embeddedInput),
                "\(embeddedInput) should not trigger Level 0 protection"
            )
        }
    }

    func testDottedIdentifiersPreserveInnerCamelCaseAndSnakeCaseTokensWithoutLevelZero() async {
        let camelInput = "self.inputCoordinator"
        let camelRanges = TextProtection.detectProtectedRanges(in: camelInput)
        XCTAssertFalse(camelRanges.contains { $0.reason == "url" })
        XCTAssertEqual(
            camelRanges.filter { $0.reason == "camelCase" },
            [ProtectedRange(start: 5, length: 16, reason: "camelCase")]
        )
        XCTAssertFalse(TextProtection.requiresNoCorrection(camelInput))

        let snakeInput = "user.first_name"
        let snakeRanges = TextProtection.detectProtectedRanges(in: snakeInput)
        XCTAssertFalse(snakeRanges.contains { $0.reason == "url" })
        XCTAssertEqual(
            snakeRanges.filter { $0.reason == "snake_case" },
            [ProtectedRange(start: 5, length: 10, reason: "snake_case")]
        )
        XCTAssertFalse(TextProtection.requiresNoCorrection(snakeInput))
        XCTAssertFalse(TextProtection.requiresNoCorrection("I think self.coordinator works"))

        for dottedCall in [
            #"console.log("x")"#,
            #"console.log ("x")"#,
            "System.out.println()",
            "System.out.println ()",
            "foo.bar()",
            "foo.bar ()",
            "nic.bar()",
            "nic.bar ()",
            "cocktail.bar()",
            "cocktail.bar ()",
            "cocktail.bar\t()"
        ] {
            for input in [dottedCall, "check \(dottedCall) now"] {
                XCTAssertFalse(
                    TextProtection.detectProtectedRanges(in: input).contains { $0.reason == "url" },
                    "\(input) should not match reason: \"url\""
                )
                XCTAssertTrue(
                    TextProtection.requiresNoCorrection(input),
                    "\(input) should stay protected as code-like"
                )
            }
        }
    }

    func testSemicolonProseDoesNotTriggerCodeProtectionWhileCodeStatementsDo() {
        let proseInputs = [
            "I agree; however, we should wait",
            "The result; however, needs review",
            "Option A is fast; Option B is safer.",
            "We tested it; it worked well"
        ]
        for input in proseInputs {
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(input),
                "\(input) should remain editable prose"
            )
        }

        let codeInputs = [
            "return 0;",
            "int x = 1;",
            "const a = 1; const b = 2",
            "foo(); bar();",
            "a;b",
            "x++;",
            "self.value;"
        ]
        for input in codeInputs {
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(input),
                "\(input) should remain code-like Level 0"
            )
        }
    }

    func testSlashCommandsDoNotMatchFilePathWhileRealPathsStillDo() {
        let slashCommands = [
            "/help",
            "/今天",
            "/todo",
            "use /help to see options",
            "输入 /今天 插入日期",
            "Try /help.",
            "/"
        ]
        for input in slashCommands {
            XCTAssertFalse(
                TextProtection.detectProtectedRanges(in: input).contains { $0.reason == "file_path" },
                "\(input) should not match file_path"
            )
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(input),
                "\(input) should not trigger Level 0"
            )
        }

        let realPaths = [
            "/usr/bin",
            "/Users/zq/project/KnowType",
            "~/Library",
            "~/Library/Input Methods",
            "./foo",
            "../bar",
            "/README.md",
            "/.env",
            #"C:\Users\zq\file.txt"#
        ]
        for input in realPaths {
            XCTAssertTrue(
                TextProtection.detectProtectedRanges(in: input).contains { $0.reason == "file_path" },
                "\(input) should match file_path"
            )
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(input),
                "\(input) should trigger Level 0"
            )
        }
    }

    func testPublicProtectedAppBundleIDCheck() {
        XCTAssertTrue(TextProtection.isProtectedAppBundleID("com.apple.Terminal"))
        XCTAssertTrue(TextProtection.isProtectedAppBundleID("com.apple.dt.Xcode"))
        XCTAssertTrue(TextProtection.isProtectedAppBundleID("com.googlecode.iterm2"))
        XCTAssertTrue(TextProtection.isProtectedAppBundleID("com.googlecode.iterm2.beta"))
        XCTAssertFalse(TextProtection.isProtectedAppBundleID("com.apple.TextEdit"))
        XCTAssertFalse(TextProtection.isProtectedAppBundleID("com.apple.Notes"))
        XCTAssertFalse(TextProtection.isProtectedAppBundleID(nil))
    }

    func testContainsSecretLikeContentDetectsCJKAdjacentSecretsAndGeminiAPIKeys() {
        let openAIKey = "sk-" + "1234567890abcdef"
        let openAIProjKey = "sk-proj-" + "1234567890abcdef"
        let githubToken = "ghp_" + "12345678901234567890"
        let githubPAT = "github_pat_" + "12345678901234567890"
        let awsKey = "AKIA" + "IOSFODNN7EXAMPLE"
        let geminiKey = "AIza" + "Sy" + String(repeating: "aB3_-", count: 6) + "xyz"
        XCTAssertEqual(geminiKey.count, 39)

        let secrets = [
            "我的\(openAIKey)",
            "\(openAIKey)是我的",
            "这是\(openAIProjKey)测试",
            "这是\(githubToken)",
            "\(githubToken)测试",
            "我的\(githubPAT)测试",
            "看\(awsKey)",
            "\(awsKey)用这个",
            "看https://user:pass@example.com/v1",
            "看...https://user:pass@example.com/v1",
            "-\(openAIKey)",
            "-\(githubToken)",
            "-\(awsKey)",
            "-\(geminiKey)",
            "我的\(geminiKey)",
            "\(geminiKey)请保管"
        ]
        for input in secrets {
            XCTAssertTrue(
                TextProtection.containsSecretLikeContent(input),
                "\(input) must be detected as secret-like"
            )
        }

        let nonSecrets = [
            "prefix\(openAIKey)",
            "prefix\(awsKey)",
            "\(awsKey)X",
            "prefix\(geminiKey)",
            "\(geminiKey)x",
            "AIza" + "short"
        ]
        for input in nonSecrets {
            XCTAssertFalse(
                TextProtection.containsSecretLikeContent(input),
                "\(input) must not bypass ASCII token boundary checks"
            )
        }
    }

    func testContainsSecretLikeContentHandlesTrailingHanInURLQueryAndAssignmentsWithoutBreakingProse() {
        let secrets = [
            "https://example.com?api_key=mysecretpassword请看",
            "https://example.com/cb?token=abc12345请看",
            "api_key=mysecretpassword请看",
            "password: mysecretpassword请看",
            "password=mima密码123",
            "token: mySecretValue请看",
            "password: 1234请看"
        ]
        for input in secrets {
            XCTAssertTrue(
                TextProtection.containsSecretLikeContent(input),
                "\(input) must be detected as secret-like"
            )
        }

        let nonSecrets = [
            "max_token: 4096",
            "input_token=2000",
            "password: required",
            "password: required请看",
            "password: 密码",
            "token: 数量太多",
            "token: 4096请看",
            "token: token过期了",
            "secret: Santa请看",
            "https://example.com?token=test请看",
            "https://example.com?token=1234请看",
            "https://example.com?q=KnowType请看"
        ]
        for input in nonSecrets {
            XCTAssertFalse(
                TextProtection.containsSecretLikeContent(input),
                "\(input) must remain non-secret prose"
            )
        }
    }

    func testContainsSecretLikeContentDetectsJWTVariantsAndAllowsNonSecretTechnicalAndProseInputs() {
        let secretInputs = [
            "sk-abcdefghijklmnopqrstuvwxyz123456",
            "Authorization: Bearer abcdefghijklmnopqrstuvwxyz",
            "API_KEY=sk-abcdefghijklmnopqrstuvwxyz",
            "https://example.com/callback?token=abcdef123456",
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            // Whitespace-padded JWT header: { "alg": "HS256", "typ": "JWT" } (starts with eyAi)
            "eyAiYWxnIjogIkhTMjU2IiwgInR5cCI6ICJKV1QiIH0.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            // Multi-line JWT headers (eyAK / ewog)
            "eyAKICJhbGciOiAiUlMyNTYiIH0.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            "ewogICJhbGciOiAiUlMyNTYiCn0.eyJzdWIiOiIxMjM0NTYifQ.signature12"
        ]
        for input in secretInputs {
            XCTAssertTrue(
                TextProtection.containsSecretLikeContent(input),
                "\(input) must be detected as secret-like"
            )
        }

        let nonSecretTechnicalInputs = [
            "https://example.com/search?q=KnowType",
            "/Users/zq/project/KnowType",
            "git status",
            "InputMethodKit",
            "snake_case"
        ]
        for input in nonSecretTechnicalInputs {
            XCTAssertFalse(
                TextProtection.containsSecretLikeContent(input),
                "\(input) must not be classified as secret-like"
            )
        }

        let proseWithCommandOrCodeKeywords = [
            "go to market plan",
            "make this easier",
            "make sure this works",
            "make changes later",
            "> I think this",
            "$ I think this",
            "cat is cute",
            "touch base later",
            "brew coffee",
            "I think A > B",
            "price is < expected",
            "I think we should import data",
            "let me know the plan",
            "export data later",
            "source material",
            "I think camelCase naming works",
            "I think snake_case naming works"
        ]
        for input in proseWithCommandOrCodeKeywords {
            XCTAssertFalse(
                TextProtection.containsSecretLikeContent(input),
                "\(input) must remain non-secret prose"
            )
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(input),
                "\(input) must not trigger Level 0 protection"
            )
        }
    }
}
