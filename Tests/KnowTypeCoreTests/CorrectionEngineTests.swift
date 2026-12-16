import XCTest
@testable import KnowTypeCore

private actor RecordingProvider: LLMProvider {
    nonisolated let providerName = "recording"
    private let responseCandidates: [LLMCandidate]
    private var recordedRequests: [LLMRequest] = []

    init(
        responseCandidates: [LLMCandidate] = [
            LLMCandidate(text: "cloud should not be used", confidence: 1.0)
        ]
    ) {
        self.responseCandidates = responseCandidates
    }

    func complete(_ request: LLMRequest) async throws -> LLMResponse {
        recordedRequests.append(request)
        return LLMResponse(candidates: responseCandidates)
    }

    var requests: [LLMRequest] {
        recordedRequests
    }
}

final class CorrectionEngineTests: XCTestCase {
    func testPinyinCorrectionProducesAccuratePrefixCandidates() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "wo jue de zhege fagnan", locale: .zhCN)
        )

        XCTAssertEqual(candidates.first?.text, "我觉得这个方案")
        XCTAssertTrue(candidates.map(\.text).contains("我觉得这个方法"))
        XCTAssertTrue(candidates.map(\.text).contains("我觉得这个方向"))
        XCTAssertGreaterThanOrEqual(candidates.count, 5)
    }

    func testUserSelectionHistoryBoostsLocalPrefixRanking() async {
        let engine = CorrectionEngine()

        let defaultCandidates = await engine.correct(
            InputContext(rawInput: "fangan", locale: .zhCN)
        )
        let boostedCandidates = await engine.correct(
            InputContext(
                rawInput: "fangan",
                locale: .zhCN,
                userSelectionHistory: ["方法"]
            )
        )

        XCTAssertEqual(defaultCandidates.first?.text, "方案")
        XCTAssertEqual(boostedCandidates.first?.text, "方法")
        XCTAssertTrue(boostedCandidates.map(\.text).contains("方案"))
    }

    func testProviderCorrectionDoesNotApplySelectionHistoryTwice() async {
        let provider = RecordingProvider(responseCandidates: [])
        let engine = CorrectionEngine(cloudProvider: provider)

        let candidates = await engine.correct(
            InputContext(
                rawInput: "fangan",
                locale: .zhCN,
                userSelectionHistory: ["思路"]
            )
        )

        XCTAssertEqual(candidates.first?.text, "方案")
        XCTAssertTrue(candidates.map(\.text).contains("思路"))
    }

    func testChinesePinyinCorrectionDecodesCapitalizedInitialToken() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "Wo jue de zhege fagnan", locale: .zhCN)
        )

        XCTAssertEqual(candidates.first?.text, "我觉得这个方案")
    }

    func testCaseOnlyNormalizedPinyinKeepsSegmentMetadata() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "NiSh", locale: .zhCN)
        )

        let segmentCandidate = candidates.first { $0.text == "你" }

        XCTAssertEqual(segmentCandidate?.rawRange, TextRange(start: 0, length: 2))
        XCTAssertEqual(segmentCandidate?.segments.first?.rawRange, TextRange(start: 0, length: 2))
    }

    func testCompactPinyinCorrectionHandlesTypingWithoutSpaces() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "wojuedezhegefagnan", locale: .zhCN)
        )

        XCTAssertEqual(candidates.first?.text, "我觉得这个方案")
    }

    func testCompactPinyinCorrectionStillAsksConfiguredProvider() async {
        let provider = RecordingProvider()
        let engine = CorrectionEngine(cloudProvider: provider)

        _ = await engine.correct(
            InputContext(rawInput: "wojuedezhegefagnan", locale: .zhCN)
        )

        let requests = await provider.requests
        XCTAssertEqual(requests.first?.task, .correction)
        XCTAssertEqual(requests.first?.rawInput, "wojuedezhegefagnan")
    }

    func testShortInitialAbbreviationsStayLocalAndDoNotCallProvider() async {
        let examples = [
            ("wsm", "为什么"),
            ("sm", "什么"),
            ("zmb", "怎么办")
        ]

        for (raw, expected) in examples {
            let provider = RecordingProvider()
            let engine = CorrectionEngine(cloudProvider: provider)
            let candidates = await engine.correct(InputContext(rawInput: raw, locale: .zhCN))
            let requests = await provider.requests

            XCTAssertEqual(candidates.first?.text, expected)
            XCTAssertTrue(requests.isEmpty, "\(raw) should not use cloud correction")
        }
    }

    func testUnknownPinyinInitialCompositionCanAskProvider() async {
        let provider = RecordingProvider()
        let engine = CorrectionEngine(cloudProvider: provider)

        _ = await engine.correct(InputContext(rawInput: "wzm", locale: .zhCN))

        let requests = await provider.requests
        XCTAssertEqual(requests.first?.task, .correction)
        XCTAssertEqual(requests.first?.rawInput, "wzm")
    }

    func testUnknownPinyinInitialCompositionWithYCanAskProvider() async {
        let examples = ["wym", "wyx"]

        for raw in examples {
            let provider = RecordingProvider()
            let engine = CorrectionEngine(cloudProvider: provider)

            _ = await engine.correct(InputContext(rawInput: raw, locale: .zhCN))

            let requests = await provider.requests
            XCTAssertEqual(requests.first?.task, .correction, "\(raw) should use pinyin cloud fallback")
            XCTAssertEqual(requests.first?.rawInput, raw)
        }
    }

    func testPinyinCompletionProviderCandidateRanksAheadOfRawIdentity() async {
        let provider = RecordingProvider(responseCandidates: [
            LLMCandidate(text: "我怎么", confidence: 0.72)
        ])
        let engine = CorrectionEngine(cloudProvider: provider)

        let candidates = await engine.correct(InputContext(rawInput: "wzm", locale: .zhCN))

        XCTAssertEqual(candidates.first?.text, "我怎么")
        XCTAssertEqual(candidates.first?.source, "recording")
        XCTAssertTrue(candidates.map(\.text).contains("wzm"))
    }

    func testAdditionalLocalLexiconCandidateDoesNotTriggerPinyinProviderFallback() async {
        let provider = RecordingProvider()
        let traditionalInputEngine = TraditionalInputEngine(additionalLexiconEntries: [
            TraditionalInputLexiconEntry(
                pinyin: ["ce", "shi", "ci"],
                outputs: [TraditionalInputLexiconOutput(text: "测试词", confidence: 0.995)]
            )
        ])
        let engine = CorrectionEngine(
            cloudProvider: provider,
            traditionalInputEngine: traditionalInputEngine
        )

        let candidates = await engine.correct(InputContext(rawInput: "ceshici", locale: .zhCN))
        let requests = await provider.requests

        XCTAssertEqual(candidates.first?.text, "测试词")
        XCTAssertTrue(requests.isEmpty)
    }

    func testTechnicalTokensAndEnglishWordsDoNotTriggerPinyinProviderFallback() async {
        let examples = [
            "css",
            "CDN",
            "gpt",
            "HTTP",
            "llm",
            "npm",
            "PDF",
            "ssh",
            "TCP",
            "by",
            "cry",
            "dry",
            "fly",
            "gym",
            "my",
            "sky",
            "spy",
            "sync",
            "try",
            "why",
            "change",
            "shopping",
            "testing",
            "engineering",
            "going",
            "sharing",
            "english"
        ]

        for raw in examples {
            let provider = RecordingProvider()
            let engine = CorrectionEngine(cloudProvider: provider)

            _ = await engine.correct(InputContext(rawInput: raw, locale: .zhCN))

            let requests = await provider.requests
            XCTAssertTrue(requests.isEmpty, "\(raw) should not use cloud correction")
        }
    }

    func testEnglishCorrectionPreservesSentenceShape() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "I thikn this approch", locale: .enUS)
        )

        XCTAssertEqual(candidates.first?.text, "I think this approach")
    }

    func testEnglishCorrectionChecksCapitalizedSentenceInitialTypo() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "Thikn this approch", locale: .enUS)
        )

        XCTAssertEqual(candidates.first?.text, "Think this approach")
    }

    func testEnglishLocaleDoesNotDecodeLowercasePinyinBeforeSpellcheck() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "I thikn xiang", locale: .enUS)
        )

        XCTAssertEqual(candidates.first?.text, "I think xiang")
        XCTAssertEqual(candidates.first?.source, "local-spellcheck")
        XCTAssertFalse(candidates.map(\.text).contains { $0.contains("想") })
    }

    func testEnglishNameLikePinyinIsNotTranslatedBeforeSpellcheck() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "I thikn Xiang", locale: .enUS)
        )

        XCTAssertEqual(candidates.first?.text, "I think Xiang")
    }

    func testMixedInputProtectsTechnicalTokens() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "zhege api latnecy youdian gao", locale: .mixed)
        )

        XCTAssertEqual(candidates.first?.text, "这个 API latency 有点高")
    }

    func testNormalizedMixedInputDoesNotExposeShiftedRawRanges() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "zhege api latnecy youdian gao", locale: .mixed)
        )

        let candidate = candidates.first { $0.text == "这个 API latency 有点高" }

        XCTAssertNotNil(candidate)
        XCTAssertNil(candidate?.rawRange)
        XCTAssertEqual(candidate?.segments, [])
    }

    func testTechnicalTokensArePreserved() async {
        let raw = "API JSON CSS GPT LLM npm SDK SSH macOS InputMethodKit snake_case camelCase"
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: raw, locale: .enUS)
        )

        XCTAssertEqual(candidates.first?.text, raw)
    }

    func testLevelZeroInputsAreNotCorrected() async {
        let engine = CorrectionEngine()
        let path = "/Users/zq/project/KnowType"
        let candidates = await engine.correct(InputContext(rawInput: path, locale: .mixed))

        XCTAssertEqual(candidates.first?.text, path)
        XCTAssertEqual(candidates.first?.source, "local-protection")
        XCTAssertEqual(candidates.first?.correctionLevel, CorrectionLevel.none)
    }

    func testLevelZeroContentClassesRequireNoCorrection() {
        let protectedInputs = [
            "https://example.com/search?q=KnowType",
            "example.com/path?q=token",
            "go.dev/doc",
            "visit example.com",
            "send to go.dev",
            "192.168.1.1",
            "localhost:3000",
            "127.0.0.1:8080",
            "api.local:8080",
            "service.internal",
            "example.sh/install",
            "open https://example.com/search?q=KnowType",
            "open api.local:8080",
            "support@example.com",
            "send this to support@example.com",
            "/Users/zq/project/KnowType",
            "open /Users/zq/project/KnowType",
            "~/Library/Input Methods",
            "git status --short",
            "git config user.email",
            "git stash",
            "docker ps",
            "docker login",
            "kubectl get pods",
            "brew install foo",
            "pnpm install",
            "npm install",
            "curl https://example.com",
            "curl example.com",
            "curl staging",
            "ssh production-box",
            "ssh prod",
            "ssh user@prod",
            "> docker ps",
            "$ docker ps",
            "cat ./Package.swift",
            "cat Package.swift",
            "vim secrets.txt",
            "rm README.md",
            "sudo rm README.md",
            "sudo -E rm README.md",
            "sudo -u deploy git pull",
            "cp .env backup.env",
            "touch /tmp/knowtype",
            "docker ps | rg api",
            "git status&&echo ok",
            "docker ps|rg api",
            "swift test>test.log",
            "swift test > test.log",
            "swift test",
            "go test ./...",
            "make build",
            "pwd",
            "echo $GITHUB_TOKEN",
            "unset API_KEY",
            "env",
            "export PATH=/usr/local/bin:$PATH",
            "source .env",
            "source .env.local",
            "source .env.production",
            "source ./scripts/env.sh",
            "python main.py",
            "python my-script.py",
            "node server.js",
            "node build-prod.js",
            "GITHUB_TOKEN=secret npm publish",
            "API_KEY=secret curl example.com",
            "let appBundleID = context.appBundleID",
            "import Foundation",
            "snake_case",
            "camelCase"
        ]

        for input in protectedInputs {
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(input),
                "\(input) should be Level 0"
            )
        }
    }

    func testProseThatLooksCommandAdjacentStillCorrects() async {
        let proseInputs = [
            "go to market plan",
            "make this easier",
            "make sure this works",
            "make changes later",
            "> I thikn this",
            "$ I thikn this",
            "cat is cute",
            "touch base later",
            "brew coffee",
            "I thikn A > B",
            "price is < expected",
            "I thikn we should import data",
            "let me know the plan",
            "import data",
            "export data later",
            "source material",
            "I thikn camelCase naming works",
            "I thikn snake_case naming works"
        ]

        for input in proseInputs {
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(input),
                "\(input) should not be Level 0"
            )
        }

        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "I thikn A > B", locale: .enUS)
        )

        XCTAssertEqual(candidates.first?.text, "I think a > b")
        XCTAssertNotEqual(candidates.first?.source, "local-protection")
    }

    func testProseWithCodeTokensStillCorrectsWhilePreservingTokens() async {
        let engine = CorrectionEngine()
        let camelCandidates = await engine.correct(
            InputContext(rawInput: "I thikn camelCase naming works", locale: .enUS)
        )
        let snakeCandidates = await engine.correct(
            InputContext(rawInput: "I thikn snake_case naming works", locale: .enUS)
        )

        XCTAssertEqual(camelCandidates.first?.text, "I think camelCase naming works")
        XCTAssertNotEqual(camelCandidates.first?.source, "local-protection")
        XCTAssertEqual(camelCandidates.first?.protectedRanges.first?.reason, "camelCase")
        XCTAssertEqual(snakeCandidates.first?.text, "I think snake_case naming works")
        XCTAssertNotEqual(snakeCandidates.first?.source, "local-protection")
        XCTAssertEqual(snakeCandidates.first?.protectedRanges.first?.reason, "snake_case")
    }

    func testSecretLikeContentDetectionCoversCredentialShapes() {
        let protectedInputs = [
            "sk-abcdefghijklmnopqrstuvwxyz123456",
            "ghp_abcdefghijklmnopqrstuvwxyz123456",
            "github_pat_abcdefghijklmnopqrstuvwxyz123456",
            "AKIA1234567890ABCDEF",
            "Authorization: Bearer abcdefghijklmnopqrstuvwxyz",
            #"{"Authorization":"Bearer abcdefghijklmnopqrstuvwxyz"}"#,
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            "-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----",
            "API_KEY=sk-abcdefghijklmnopqrstuvwxyz",
            #"{"api_key":"sk-abcdefghijklmnopqrstuvwxyz"}"#,
            #"{"token":"abcd1234"}"#,
            #"{"password":"swordfish"}"#,
            #"{"secret":"mysecret"}"#,
            #"{"token":"mysecrettoken"}"#,
            "password=hunter2",
            "password=mySecret123",
            #"password="mima密码123""#,
            "password=mima密码123",
            "password='mima密码123'",
            #"password: "mima密码123""#,
            "password: mima密码123",
            #"DB_PASSWORD="my pass 123""#,
            "api_key=abcdef1234",
            "access_token=abcdef123456",
            "client_secret=mySecretValue123",
            "private_key=abc123def456",
            "token=eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            "https://example.com/callback?token=abcdef123456",
            "https://example.com/callback?api_key=abcd1234efgh",
            "https://example.com/callback?token=secret123456",
            "max_token=2000;api_key=abcdef1234",
            "密码是 password=hunter2，请保密"
        ]

        for input in protectedInputs {
            XCTAssertTrue(
                TextProtection.containsSecretLikeContent(input),
                "\(input) should be secret-like"
            )
        }
    }

    func testSecretLikeContentDetectionAllowsNormalTechnicalText() {
        let allowedInputs = [
            "ijust",
            "InputMethodKit",
            "iOS",
            "JSON",
            "API",
            "git status",
            "/Users/zq/project",
            "https://example.com/path",
            "example.com",
            "snake_case",
            "camelCase"
        ]

        for input in allowedInputs {
            XCTAssertFalse(
                TextProtection.containsSecretLikeContent(input),
                "\(input) should not be secret-like"
            )
        }
    }

    func testProtectedAppBundleIDsRequireNoCorrection() {
        let protectedApps = [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "com.googlecode.iterm2.beta",
            "com.apple.dt.Xcode"
        ]

        for bundleID in protectedApps {
            XCTAssertTrue(
                TextProtection.requiresNoCorrection("wo jue de zhege fagnan", appBundleID: bundleID),
                "\(bundleID) should be Level 0"
            )
        }
    }

    func testLevelZeroCorrectionDoesNotCallProvider() async {
        let provider = RecordingProvider()
        let engine = CorrectionEngine(cloudProvider: provider)

        let candidates = await engine.correct(
            InputContext(rawInput: "git status --short", locale: .mixed)
        )
        let requests = await provider.requests

        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(candidates.first?.text, "git status --short")
        XCTAssertEqual(candidates.first?.source, "local-protection")
    }

    func testEmbeddedProtectedContentDoesNotCallProvider() async {
        let provider = RecordingProvider()
        let engine = CorrectionEngine(cloudProvider: provider)

        let candidates = await engine.correct(
            InputContext(rawInput: "open https://example.com/path?q=KnowType", locale: .mixed)
        )
        let requests = await provider.requests

        XCTAssertTrue(requests.isEmpty)
        XCTAssertEqual(candidates.first?.text, "open https://example.com/path?q=KnowType")
        XCTAssertEqual(candidates.first?.source, "local-protection")
        XCTAssertEqual(candidates.first?.protectedRanges.first?.reason, "url")
    }

    func testBareDomainsAndLocalEndpointsAreProtectedRanges() {
        let examples = [
            ("visit example.com", "example.com"),
            ("send to go.dev", "go.dev"),
            ("open localhost:3000", "localhost:3000"),
            ("connect 127.0.0.1:8080", "127.0.0.1:8080"),
            ("router 192.168.1.1", "192.168.1.1"),
            ("open api.local:8080", "api.local:8080"),
            ("check service.internal", "service.internal"),
            ("run example.sh/install", "example.sh/install")
        ]

        for (input, protectedText) in examples {
            let ranges = TextProtection.detectProtectedRanges(in: input)
            let protectedRanges = ranges.filter { $0.reason == "url" }
            let matchedTexts = protectedRanges.map { range in
                let start = input.index(input.startIndex, offsetBy: range.start)
                let end = input.index(start, offsetBy: range.length)
                return String(input[start..<end])
            }

            XCTAssertTrue(
                matchedTexts.contains(protectedText),
                "\(input) should protect \(protectedText) as a URL-like range"
            )
        }
    }

    func testSecretsRequireNoCorrectionAndDoNotCallCloudProvider() async {
        let secretInputs = [
            "sk-abcdefghijklmnopqrstuvwxyz123456",
            "AKIA1234567890ABCDEF",
            "Authorization: Bearer abcdefghijklmnopqrstuvwxyz",
            "Authorization: Token ghp_abcdefghijklmnopqrstuvwxyz123456",
            "-----BEGIN PGP PRIVATE KEY BLOCK-----\nabc\n-----END PGP PRIVATE KEY BLOCK-----",
            "---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----\nabc",
            "DB_PASSWORD=hunter2",
            "OPENAI_API_KEY=abcd1234",
            #"userPassword="my secret pass phrase""#,
            #"DB_PASSWORD="unclosed secret while typing"#,
            "password='single quoted secret value'",
            "password='unclosed single quoted secret",
            "postgres://admin:supersecret@db.internal:5432/app",
            "redis://:secretpass@127.0.0.1:6379",
            "https://example.com/callback?openai_api_key=abcd1234",
            // Compact JWT header: {"alg":"HS256"}
            "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            // Whitespace-padded JWT header: { "alg": "HS256", "typ": "JWT" } (starts with eyAi)
            "eyAiYWxnIjogIkhTMjU2IiwgInR5cCI6ICJKV1QiIH0.eyJzdWIiOiIxMjM0NTYifQ.signature-12",
            // Multi-line JWT header: {\n  "alg": "RS256"\n} (starts with ewog)
            "ewogICJhbGciOiAiUlMyNTYiCn0.e30.signature12",
            // Space-newline JWT header: { \n "alg": "RS256" } (starts with eyAK)
            "eyAKICJhbGciOiAiUlMyNTYiIH0.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            // Leading-space JWT header:   { "alg": "ES256", "kid": "k1" } (starts with ICB7)
            "ICB7ICJhbGciOiAiRVMyNTYiLCAia2lkIjogImsxIiB9.eyJzdWIiOiIxIn0.signature12"
        ]

        for secret in secretInputs {
            XCTAssertTrue(
                TextProtection.containsSecretLikeContent(secret),
                "\(secret) should be detected as secret-like"
            )
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(secret),
                "\(secret) should trigger Level 0 no-correction"
            )

            let provider = RecordingProvider()
            let engine = CorrectionEngine(cloudProvider: provider)
            let candidates = await engine.correct(InputContext(rawInput: secret, locale: .mixed))
            let requests = await provider.requests

            XCTAssertTrue(requests.isEmpty, "\(secret) must never call cloud provider")
            XCTAssertEqual(candidates.first?.source, "local-protection")
            XCTAssertEqual(candidates.first?.text, secret)
        }
    }

    func testSecretDetectionAvoidsJWTQueryAndLiteralFalsePositives() {
        let nonSecretInputs = [
            "controller.configuration.defaultValue",
            "com.mycompanyapp.application",
            "production.microservices.internalhost",
            // Base64url JSON without JOSE header fields ("alg"/"typ"): { "hello": "world" }
            "eyAiaGVsbG8iOiAid29ybGQiIH0.eyJzdWIiOiIxMjM0NTYifQ.signature12",
            "com.knowtype.inputmethod.KnowType",
            "service-prod.internal-net.example-host",
            "ssh://git@github.com/zzqDeco/KnowType",
            "https://example.com/users/alice@example.com",
            "https://example.com/items?sort_key=ascending",
            "https://example.com/search?key=knowtype",
            "https://example.com/items?key=title",
            "https://example.com/docs?key=value",
            "?key=knowtype",
            "?key=title",
            "?key=value",
            "?token=expired",
            "?token=数量太多",
            "?password=reset",
            "?max_token=4096",
            "max_token: 4096",
            "input_token=2000",
            "output_token: 512",
            "prompt_token: 1000",
            "total_token: 4096",
            "cached_token: 128",
            "reasoning_token: 0",
            "reasoning_token: 2048",
            "token: expired",
            "token: 数量太多",
            "token: JSON格式",
            "token: 4096个",
            "password: required",
            "password: string",
            #"{"password":"string"}"#,
            #"{"password":"required"}"#,
            #"{"password":"placeholder"}"#,
            #"{"password":"至少八位"}"#,
            "password: 至少八位",
            #"password: "至少八位""#,
            "password: reset",
            "secret: Santa",
            "secret: 秘密通道",
            "password=true",
            "password=false",
            "token=null",
            "secret=none",
            "api_key=nil",
            #"{"token": null}"#,
            #"{"has_password": false}"#,
            "if token == someExpectedValue"
        ]

        for input in nonSecretInputs {
            XCTAssertFalse(
                TextProtection.containsSecretLikeContent(input),
                "\(input) should not be detected as secret-like"
            )
        }
    }

    func testAmbiguousBareTLDsDisambiguateFilesAndDomains() {
        let nonURLs = [
            "KnowType.app",
            "install.sh",
            "example.sh",
            "main.cc",
            "self.info",
            "config.local",
            "foo.test",
            "user.io",
            "data.ai",
            "config.dev",
            "item.to",
            "this.dev",
            "super.ai",
            "Mr.Smith",
            "Dr.Zhang",
            "ok.thanks",
            "v1.beta",
            "account.id"
        ]
        for input in nonURLs {
            XCTAssertFalse(
                TextProtection.detectProtectedRanges(in: input).contains { $0.reason == "url" },
                "\(input) should not match url"
            )
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(input),
                "\(input) should not trigger Level 0"
            )
        }

        let urls = [
            "https://knowtype.app",
            "knowtype.app/download",
            "example.sh/install",
            "api.local:8080",
            "printer.local",
            "self.com",
            "github.com",
            "openai.com",
            "ark.cn-beijing.volces.com",
            "https://this.dev",
            "super.ai/app",
            "nic.bar"
        ]
        for input in urls {
            XCTAssertTrue(
                TextProtection.detectProtectedRanges(in: input).contains { $0.reason == "url" },
                "\(input) should match url"
            )
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(input),
                "\(input) should trigger Level 0"
            )
        }
    }

    func testEmailAndFilePathAndWiderURLSuppressDuplicateSubURLRanges() {
        let emailRanges = TextProtection.detectProtectedRanges(in: "send to support@example.com")
        XCTAssertEqual(emailRanges.filter { $0.reason == "email" }.count, 1)
        XCTAssertTrue(emailRanges.filter { $0.reason == "url" }.isEmpty)

        let pathRanges = TextProtection.detectProtectedRanges(in: "/Users/zq/example.com/config")
        XCTAssertEqual(pathRanges.filter { $0.reason == "file_path" }.count, 1)
        XCTAssertTrue(pathRanges.filter { $0.reason == "url" }.isEmpty)

        let ipURLRanges = TextProtection.detectProtectedRanges(in: "https://127.0.0.1:8080/health")
        let urlRanges = ipURLRanges.filter { $0.reason == "url" }
        XCTAssertEqual(urlRanges, [ProtectedRange(start: 0, length: 29, reason: "url")])
    }

    func testShellPipesAndRedirectionsAreProtectedWithoutOvermatchingProse() async {
        let shellCommands = [
            "ls | grep foo",
            "ls|wc -l",
            "pwd|more",
            "git diff|more",
            "git diff|less",
            "git diff|customtool",
            "pwd|",
            "git diff |",
            "cat README.md | head -n 5",
            "ps aux | awk '{print $1}' | sort | uniq",
            "echo hi > out.txt",
            "echo hi >> app.log",
            "ls 2>&1",
            "ls &> all.log",
            "ls &>> all.log",
            "grep foo < input.txt",
            "cat <<EOF"
        ]
        for command in shellCommands {
            XCTAssertTrue(
                TextProtection.requiresNoCorrection(command),
                "\(command) should be protected as a shell command"
            )
        }

        let provider = RecordingProvider()
        let engine = CorrectionEngine(cloudProvider: provider)
        let candidates = await engine.correct(InputContext(rawInput: "pwd|more", locale: .mixed))
        let requests = await provider.requests
        XCTAssertTrue(requests.isEmpty, "pwd|more must stay Level 0 and not call cloud provider")
        XCTAssertEqual(candidates.first?.source, "local-protection")
        XCTAssertEqual(candidates.first?.text, "pwd|more")

        let prose = [
            "find a way",
            "head home",
            "sort it out",
            "echo hello world",
            "cat > dog",
            "cat is cute > 10.5",
            "cat is cute | dog",
            "I thikn A > B",
            "price is < expected"
        ]
        for text in prose {
            XCTAssertFalse(
                TextProtection.requiresNoCorrection(text),
                "\(text) should remain prose"
            )
        }
    }

    func testSpellcheckNormalizationRecomputesProtectedRangesAndPreservesPunctuatedTechnicalTokens() async {
        let engine = CorrectionEngine()
        let candidates = await engine.correct(
            InputContext(rawInput: "I  thikn  api,  camelCase,  HTTP,  and  System.out.", locale: .enUS)
        )

        let top = candidates.first
        XCTAssertEqual(top?.text, "I think API, camelCase, HTTP, and System.out.")
        let text = top?.text ?? ""
        let matched = (top?.protectedRanges ?? []).map { range -> (String, String) in
            let start = text.index(text.startIndex, offsetBy: range.start)
            let end = text.index(start, offsetBy: range.length)
            return (String(text[start..<end]), range.reason)
        }
        XCTAssertTrue(matched.contains { $0.0 == "API" && $0.1 == "acronym" })
        XCTAssertTrue(matched.contains { $0.0 == "camelCase" && $0.1 == "camelCase" })
        XCTAssertTrue(matched.contains { $0.0 == "HTTP" && $0.1 == "acronym" })
    }

    func testCloudCorrectionSanitizesEmptyAndNonFiniteCandidates() async {
        let provider = RecordingProvider(responseCandidates: [
            LLMCandidate(text: "   \n  ", confidence: 0.99),
            LLMCandidate(text: "  有效候选  ", confidence: .nan),
            LLMCandidate(text: "极高置信度", confidence: .infinity),
            LLMCandidate(text: "负置信度", confidence: -2.0)
        ])
        let engine = CorrectionEngine(cloudProvider: provider)
        let candidates = await engine.correct(
            InputContext(rawInput: "wzm", locale: .zhCN)
        )

        XCTAssertFalse(candidates.contains { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        let valid = candidates.first { $0.text == "有效候选" }
        XCTAssertNotNil(valid)
        XCTAssertTrue(valid?.confidence.isFinite == true)
        XCTAssertGreaterThanOrEqual(valid?.confidence ?? -1, 0)
        XCTAssertLessThanOrEqual(valid?.confidence ?? 2, 1)

        let infCandidate = candidates.first { $0.text == "极高置信度" }
        XCTAssertEqual(infCandidate?.confidence ?? -1, 0.64, accuracy: 0.0001)
    }
}
