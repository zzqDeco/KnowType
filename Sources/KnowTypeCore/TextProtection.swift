import Foundation

private struct TextProtectionRegexPattern: @unchecked Sendable {
    let regex: NSRegularExpression
    let reason: String

    init(_ pattern: String, reason: String) {
        self.regex = try! NSRegularExpression(pattern: pattern, options: [])
        self.reason = reason
    }
}

public enum TextProtection {
    private static let protectedAppBundleIDs: Set<String> = [
        "com.apple.Terminal",
        "com.apple.dt.Xcode"
    ]
    private static let protectedAppBundleIDPrefixes = [
        "com.googlecode.iterm2"
    ]
    private static let commandSubcommands: [String: Set<String>] = [
        "brew": ["bundle", "cleanup", "doctor", "info", "install", "list", "search", "services", "tap", "uninstall", "update", "upgrade"],
        "bun": ["add", "build", "create", "install", "remove", "run", "test"],
        "cargo": ["add", "build", "check", "clean", "doc", "fmt", "install", "new", "run", "test", "update"],
        "docker": ["build", "compose", "exec", "images", "inspect", "login", "logs", "ps", "pull", "push", "rm", "run", "start", "stop"],
        "git": ["add", "branch", "checkout", "clone", "commit", "config", "diff", "fetch", "log", "merge", "pull", "push", "rebase", "restore", "stash", "status", "switch"],
        "go": ["build", "clean", "doc", "env", "fmt", "generate", "get", "install", "list", "mod", "run", "test", "tool", "vet", "version", "work"],
        "kubectl": ["apply", "config", "create", "delete", "describe", "edit", "exec", "get", "logs", "port-forward", "rollout", "scale"],
        "make": ["build", "check", "clean", "install", "lint", "release", "run", "test"],
        "node": ["--check", "--eval", "--print"],
        "npm": ["add", "audit", "build", "ci", "create", "exec", "install", "link", "publish", "remove", "run", "test", "update"],
        "pnpm": ["add", "audit", "build", "create", "exec", "install", "link", "publish", "remove", "run", "test", "update"],
        "swift": ["build", "format", "package", "run", "test"],
        "yarn": ["add", "build", "create", "install", "remove", "run", "test", "upgrade"]
    ]
    private static let shellBuiltins: Set<String> = [
        "cd", "echo", "env", "export", "pwd", "source", "unset"
    ]
    private static let pathCommandNames: Set<String> = [
        "cat", "chmod", "chown", "cp", "grep", "ls", "mkdir", "mv", "rg", "rm", "touch", "vim"
    ]
    private static let networkCommandNames: Set<String> = [
        "curl", "ssh"
    ]
    private static let executableCommandNames: Set<String> = [
        "node", "python", "python3", "sudo", "zsh"
    ]
    private static let shellFilterCommandNames: Set<String> = [
        "awk", "cat", "cut", "echo", "find", "grep", "head", "jq", "ls",
        "printf", "ps", "rg", "sed", "sort", "tail", "tee", "tr", "uniq", "wc", "xargs"
    ]
    private static let scriptFileExtensions: Set<String> = [
        "js", "mjs", "py", "rb", "sh", "swift", "ts"
    ]
    private static let protectedTokens: [String: String] = [
        "api": "API",
        "css": "CSS",
        "json": "JSON",
        "fastapi": "FastAPI",
        "gpt": "GPT",
        "llm": "LLM",
        "ios": "iOS",
        "macos": "macOS",
        "npm": "npm",
        "sdk": "SDK",
        "ssh": "SSH",
        "inputmethodkit": "InputMethodKit"
    ]
    private static let unambiguousBareDomainTLDs: Set<String> = [
        "com", "cn", "org", "net", "edu", "gov", "mil", "int", "arpa",
        "io", "co", "ai", "dev", "me", "tv", "gg", "fm", "ly",
        "to", "gl", "xyz", "top", "tech", "online", "site", "store", "cloud",
        "eu", "uk", "de", "jp", "fr", "ru", "br", "au", "ca",
        "hk", "tw", "mo", "sg", "kr", "us", "nz", "it", "es", "nl", "ch", "se",
        "no", "dk", "fi", "pl", "be", "at", "cz", "gr", "pt", "ie", "hu", "ro",
        "tr", "il", "za", "mx", "ar", "cl", "my", "ph", "th", "vn",
        "aero", "asia", "biz", "cat", "coop", "jobs", "mobi", "museum",
        "post", "pro", "tel", "travel", "xxx",
        "lan", "internal", "example", "invalid", "localhost", "onion"
    ]
    private static let likelyCodeIdentifierPrefixes: Set<String> = [
        "self", "this", "super", "user", "users", "item", "items", "elem", "element",
        "node", "object", "obj", "model", "view", "controller", "state", "props",
        "context", "ctx", "req", "res", "request", "response", "err", "error",
        "result", "data", "config", "cfg", "settings", "options", "opts", "params",
        "args", "env", "process", "system", "window", "document", "console", "math",
        "json", "file", "path", "bundle", "foo", "bar", "baz", "qux", "hello",
        "my", "current", "next", "prev", "previous", "first", "last"
    ]
    private static let likelyCodeIdentifierSuffixes: Set<String> = [
        "baz", "qux", "coordinator", "delegate", "manager", "controller",
        "handler", "listener", "observer", "provider", "runtime", "engine", "store",
        "builder", "factory", "helper", "service", "client", "server", "out", "err",
        "println", "print", "printf", "read", "write", "append", "remove", "delete",
        "insert", "update", "get", "set", "init", "deinit", "main", "value", "values",
        "key", "keys", "count", "length", "size", "first", "last", "next", "prev",
        "shared", "default", "current", "body", "text", "title", "type", "kind",
        "state", "status", "result", "error", "code", "path", "url", "uri",
        "json", "yaml", "yml", "toml", "xml", "csv", "md", "txt", "log", "lock",
        "conf", "ini", "swift", "py", "js", "ts", "jsx", "tsx", "rs", "go", "rb",
        "php", "java", "kt", "c", "cc", "cpp", "h", "hpp", "cs", "m", "mm", "sh", "zsh",
        "bash", "fish", "html", "htm", "css", "scss", "less", "sql", "wasm", "proto",
        "app", "info",
        "xcode", "textedit", "iterm2", "terminal", "vscode"
    ]
    private static let bareDomainURLPattern =
        #"(?<![a-z0-9_@/-]|\.[a-z0-9_-])(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:xn--[a-z0-9-]{2,59}|[a-z]{2,63})\b(?![a-z0-9_-]|\.[a-z0-9_-])(?::\d+)?(?:/[^\s]*)?"#
    private static let protectedRangePatterns: [TextProtectionRegexPattern] = [
        TextProtectionRegexPattern(#"(?i)\b(?:[a-z][a-z0-9+.-]*://|www\.)[^\s]+"#, reason: "url"),
        TextProtectionRegexPattern(#"(?i)"# + bareDomainURLPattern, reason: "url"),
        TextProtectionRegexPattern(#"(?i)\blocalhost(?::\d+)?(?:/[^\s]*)?"#, reason: "url"),
        TextProtectionRegexPattern(#"\b(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?::\d+)?(?:/[^\s]*)?"#, reason: "url"),
        TextProtectionRegexPattern(#"(?i)[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, reason: "email"),
        TextProtectionRegexPattern(#"(?<!\S)(?:~?/|\./|\.\./)[^\s]+"#, reason: "file_path"),
        TextProtectionRegexPattern(#"\b[A-Za-z]:[\\/][^\s]+"#, reason: "file_path"),
        TextProtectionRegexPattern(#"\b[A-Z]{2,}\b"#, reason: "acronym"),
        TextProtectionRegexPattern(#"\b[a-z]+_[a-zA-Z0-9_]+\b"#, reason: "snake_case"),
        TextProtectionRegexPattern(#"\b[a-z]+[A-Z][a-zA-Z0-9]*\b"#, reason: "camelCase"),
        TextProtectionRegexPattern(#"\b(?:FastAPI|InputMethodKit|macOS|iOS)\b"#, reason: "technical_term")
    ]
    private static let secretLikePatterns: [TextProtectionRegexPattern] = [
        TextProtectionRegexPattern(
            #"(?:-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----|---- BEGIN SSH2 (?:ENCRYPTED )?PRIVATE KEY ----)"#,
            reason: "secret_private_key"
        ),
        TextProtectionRegexPattern(
            #"(?i)(?:^|[^A-Za-z0-9_])['"]?Authorization['"]?\s*:\s*['"]?\s*(?:Bearer|Basic|Token)\s+[A-Za-z0-9._~+/=-]{8,}"#,
            reason: "secret_authorization_header"
        ),
        TextProtectionRegexPattern(
            #"(?i)\b[a-z][a-z0-9+.-]*://[^/\s:@]*:[^/\s@]{1,}@[^\s/]+"#,
            reason: "secret_url_userinfo"
        ),
        TextProtectionRegexPattern(#"\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{16,}\b"#, reason: "secret_openai_key"),
        TextProtectionRegexPattern(#"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9_]{20,}\b"#, reason: "secret_github_token"),
        TextProtectionRegexPattern(#"\bgithub_pat_[A-Za-z0-9_]{20,}\b"#, reason: "secret_github_token"),
        TextProtectionRegexPattern(#"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, reason: "secret_aws_key"),
        TextProtectionRegexPattern(
            #"(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{12,}={0,2}\.(?:[A-Za-z0-9_-]*={0,2}\.[A-Za-z0-9_-]{8,}={0,2}\.[A-Za-z0-9_-]{2,}={0,2}\.[A-Za-z0-9_-]{8,}={0,2}|[A-Za-z0-9_-]{2,}={0,2}\.[A-Za-z0-9_-]{8,}={0,2})(?![A-Za-z0-9_-])"#,
            reason: "secret_jwt"
        ),
        TextProtectionRegexPattern(
            #"(?i)(?:^|[^A-Za-z0-9_-])['"]?[A-Za-z0-9_-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|auth[_-]?token|client[_-]?secret|private[_-]?key|token|password|passwd|secret)['"]?\s*(?::=|:(?!=)|=(?!=))\s*(?:"(?=[^"\r\n]*\S)(?:[^"\\\r\n]|\\.){4,}"?|'(?=[^'\r\n]*\S)(?:[^'\\\r\n]|\\.){4,}'?|(?!(?:true|false|null|none|nil)(?:$|[\s,;}\])]))[^'"\s]{4,})"#,
            reason: "secret_assignment"
        ),
        TextProtectionRegexPattern(
            #"(?i)[?&](?:key|[A-Za-z0-9_-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|auth[_-]?token|client[_-]?secret|private[_-]?key|token|password|passwd|secret))=(?!(?:true|false|null|none|nil)(?:$|[&#\s]))[^&#\s]{4,}"#,
            reason: "secret_url_query"
        )
    ]

    public static func canonicalTechnicalToken(_ token: String) -> String? {
        protectedTokens[token.lowercased()]
    }

    public static func requiresNoCorrection(_ text: String, appBundleID: String? = nil) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return true
        }
        if isProtectedAppBundleID(appBundleID) {
            return true
        }
        if containsSecretLikeContent(trimmed) {
            return true
        }
        if containsLevelZeroProtectedRange(in: trimmed) {
            return true
        }
        if isURL(trimmed) {
            return true
        }
        if isEmail(trimmed) {
            return true
        }
        if isFilePath(trimmed) {
            return true
        }
        if isCommand(trimmed) {
            return true
        }
        if isCodeLike(trimmed) {
            return true
        }
        return false
    }

    public static func detectProtectedRanges(in text: String) -> [ProtectedRange] {
        struct RangeKey: Hashable {
            let start: Int
            let length: Int
            let reason: String
        }

        let rawRanges = protectedRangePatterns.flatMap { pattern in
            ranges(matching: pattern, in: text)
        }
        var seen = Set<RangeKey>()
        let uniqueRanges = rawRanges.filter { range in
            seen.insert(RangeKey(start: range.start, length: range.length, reason: range.reason)).inserted
        }
        let filtered = uniqueRanges.filter { candidate in
            guard candidate.reason == "url" else {
                return true
            }
            let candidateEnd = candidate.start + candidate.length
            return !uniqueRanges.contains { container in
                guard container != candidate else {
                    return false
                }
                let containerEnd = container.start + container.length
                guard container.start <= candidate.start && containerEnd >= candidateEnd else {
                    return false
                }
                if container.reason == "email" || container.reason == "file_path" {
                    return true
                }
                if container.reason == "url" {
                    return container.length > candidate.length
                }
                return false
            }
        }
        return filtered.sorted { lhs, rhs in
            if lhs.start == rhs.start {
                if lhs.length == rhs.length {
                    return lhs.reason < rhs.reason
                }
                return lhs.length > rhs.length
            }
            return lhs.start < rhs.start
        }
    }

    public static func containsSecretLikeContent(_ text: String) -> Bool {
        !detectSecretLikeRanges(in: text).isEmpty
    }

    public static func detectSecretLikeRanges(in text: String) -> [ProtectedRange] {
        secretLikePatterns.flatMap { pattern in
            ranges(matching: pattern, in: text)
        }.sorted { lhs, rhs in
            if lhs.start == rhs.start {
                return lhs.length > rhs.length
            }
            return lhs.start < rhs.start
        }
    }

    private static func isProtectedAppBundleID(_ appBundleID: String?) -> Bool {
        guard let appBundleID else {
            return false
        }
        if protectedAppBundleIDs.contains(appBundleID) {
            return true
        }
        return protectedAppBundleIDPrefixes.contains { appBundleID.hasPrefix($0) }
    }

    private static func containsLevelZeroProtectedRange(in text: String) -> Bool {
        let levelZeroReasons: Set<String> = ["url", "email", "file_path"]
        return detectProtectedRanges(in: text).contains { levelZeroReasons.contains($0.reason) }
    }

    private static func isURL(_ text: String) -> Bool {
        if text.range(of: #"(?i)^(?:[a-z][a-z0-9+.-]*://|www\.)\S+$"#, options: .regularExpression) != nil
            || text.range(
                of: #"(?i)^localhost(?::\d+)?(?:/[^\s]*)?$"#,
                options: .regularExpression
            ) != nil
            || text.range(
                of: #"^(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?::\d+)?(?:/[^\s]*)?$"#,
                options: .regularExpression
            ) != nil {
            return true
        }
        guard text.range(
            of: #"(?i)^"# + bareDomainURLPattern + #"$"#,
            options: .regularExpression
        ) != nil else {
            return false
        }
        return !isLikelyDottedIdentifierOrProseToken(text)
    }

    private static func isEmail(_ text: String) -> Bool {
        text.range(
            of: #"^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    private static func isFilePath(_ text: String) -> Bool {
        text.hasPrefix("/")
            || text.hasPrefix("~/")
            || text.hasPrefix("./")
            || text.hasPrefix("../")
            || text.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
            || text.hasPrefix("file://")
    }

    private static func isCommand(_ text: String) -> Bool {
        if text.hasPrefix("$ ") {
            return isCommandShape(String(text.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if text.hasPrefix("> ") {
            return isCommandShape(String(text.dropFirst(2)).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return isCommandShape(text)
    }

    private static func isCommandShape(_ text: String) -> Bool {
        if hasCommandOperator(in: text) {
            return true
        }
        let tokens = commandTokens(from: text)
        guard let firstToken = tokens.first else {
            return false
        }
        return isCommandInvocation(firstToken: firstToken, tokens: tokens)
    }

    private static func isCodeLike(_ text: String) -> Bool {
        if text.contains(";") || text.contains("{") || text.contains("}") || text.contains("=>") {
            return true
        }
        if text.range(
            of: #"^(?:\s*)?(?:let|var)\s+[A-Za-z_][A-Za-z0-9_]*\s*(?::|=)"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        if text.range(
            of: #"^(?:\s*)?(?:func|class|struct|enum)\s+[A-Za-z_][A-Za-z0-9_]*(?:\s*[({:]|\s*$)"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        if text.range(
            of: #"^(?:\s*)?import\s+(?:[A-Z][A-Za-z0-9_]*|[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z0-9_.]+)(?:\s*$|;)"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        if text.range(
            of: #"^[A-Za-z_][A-Za-z0-9_.]*\s*(?:=|\+=|-=|\*=|/=|==|!=|<=|>=)\s*\S+"#,
            options: .regularExpression
        ) != nil {
            return true
        }
        if text.range(of: #"^[A-Za-z_][A-Za-z0-9_]*\("#, options: .regularExpression) != nil {
            return true
        }
        if text.range(of: #"\b[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+\s*\("#, options: .regularExpression) != nil {
            return true
        }
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        if tokens.count == 1 {
            return text.range(of: #"^[a-z]+_[A-Za-z0-9_]+$"#, options: .regularExpression) != nil
                || text.range(of: #"^[a-z]+[A-Z][A-Za-z0-9]*$"#, options: .regularExpression) != nil
        }
        return false
    }

    private static func hasCommandOperator(in text: String) -> Bool {
        guard let operatorRange = text.range(
            of: #"(?:&&|\|\||&>>|&>|[0-9]?>>|[0-9]?>|<<|<|\|)"#,
            options: .regularExpression
        ) else {
            return false
        }

        let op = String(text[operatorRange])
        let lhs = text[..<operatorRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let rhs = text[operatorRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lhs.isEmpty, !rhs.isEmpty else {
            return false
        }

        if op == "|" {
            return isOperatorCommandSegment(lhs)
                && (isOperatorCommandSegment(rhs) || hasCommandOperator(in: rhs))
        }

        if op == "&&" || op == "||" {
            if isCommandShape(lhs) {
                return true
            }
            return isOperatorCommandSegment(lhs)
                && (isOperatorCommandSegment(rhs) || hasCommandOperator(in: rhs))
        }

        guard isOperatorCommandSegment(lhs) else {
            return false
        }
        let targetToken = firstRedirectionTargetToken(from: rhs)
        return isRedirectionTarget(targetToken, isHereDoc: op == "<<")
    }

    private static func isOperatorCommandSegment(_ segment: String) -> Bool {
        let trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        let tokens = commandTokens(from: trimmed)
        guard let firstToken = tokens.first else {
            return false
        }
        if isCommandInvocation(firstToken: firstToken, tokens: tokens) {
            return true
        }
        let stripped = firstToken.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        if stripped == "sudo" {
            let sudoArguments = argumentsAfterSudoOptions(Array(tokens.dropFirst()))
            guard let wrapped = sudoArguments.first else {
                return false
            }
            let wrappedName = wrapped.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
            return shellFilterCommandNames.contains(wrappedName)
        }
        return shellFilterCommandNames.contains(stripped)
    }

    private static func firstRedirectionTargetToken(from rhs: String) -> String {
        let trimmed = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fdMatch = trimmed.range(of: #"^&(?:[0-9]+|-)(?=$|[\s|&<>;])"#, options: .regularExpression) {
            return String(trimmed[fdMatch])
        }
        var end = trimmed.startIndex
        while end < trimmed.endIndex {
            let character = trimmed[end]
            if character.isWhitespace || character == "|" || character == "<" || character == ">" || character == ";" || character == "&" {
                break
            }
            end = trimmed.index(after: end)
        }
        return String(trimmed[..<end])
    }

    private static func isRedirectionTarget(_ argument: String, isHereDoc: Bool) -> Bool {
        let trimmed = argument.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        guard !trimmed.isEmpty else {
            return false
        }
        if isHereDoc {
            return trimmed.range(of: #"^-?[A-Za-z_][A-Za-z0-9_-]*$"#, options: .regularExpression) != nil
        }
        if trimmed.range(of: #"^&(?:[0-9]+|-)$"#, options: .regularExpression) != nil {
            return true
        }
        if trimmed.hasPrefix("$") {
            return true
        }
        if isCommandPathArgument(trimmed) || isDotfileArgument(trimmed) {
            return true
        }
        if isBasenameFileArgument(trimmed),
           trimmed.range(of: #"[A-Za-z]"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    private static func isCommandInvocation(firstToken: String, tokens: [String]) -> Bool {
        let command = normalizedCommandName(firstToken)
        guard let command else {
            return false
        }

        if tokens.count == 1 {
            return command == "cd" || command == "env" || command == "pwd"
        }

        let arguments = Array(tokens.dropFirst())
        if command == "sudo" {
            let sudoArguments = argumentsAfterSudoOptions(arguments)
            guard let wrappedCommand = sudoArguments.first else {
                return false
            }
            return isCommandInvocation(firstToken: wrappedCommand, tokens: sudoArguments)
        }
        if shellBuiltins.contains(command) {
            return isShellBuiltinInvocation(command: command, arguments: arguments)
        }
        if arguments.contains(where: isCommandFlagOrAssignment) {
            return true
        }
        if let subcommands = commandSubcommands[command],
           subcommands.contains(arguments[0].lowercased()) {
            return true
        }
        if pathCommandNames.contains(command) {
            return arguments.contains { argument in
                isCommandPathArgument(argument) || isBasenameFileArgument(argument)
            }
        }
        if networkCommandNames.contains(command) {
            return arguments.contains(where: isURLLikeArgument)
                || arguments.contains(where: isCommandPathArgument)
                || arguments.contains(where: isHostLikeArgument)
        }
        if executableCommandNames.contains(command) {
            if let wrappedCommand = arguments.first,
               isCommandInvocation(firstToken: wrappedCommand, tokens: arguments) {
                return true
            }
            return arguments.contains(where: isCommandPathArgument)
                || arguments.contains(where: isScriptFileArgument)
                || commandSubcommands[arguments[0].lowercased()] != nil
        }
        return false
    }

    private static func commandTokens(from text: String) -> [String] {
        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return Array(tokens.drop(while: isEnvironmentAssignment))
    }

    private static func normalizedCommandName(_ token: String) -> String? {
        let stripped = token.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        let knownCommands = Set(commandSubcommands.keys)
            .union(shellBuiltins)
            .union(pathCommandNames)
            .union(networkCommandNames)
            .union(executableCommandNames)
        guard knownCommands.contains(stripped) else {
            return nil
        }
        return stripped
    }

    private static func isEnvironmentAssignment(_ token: String) -> Bool {
        let stripped = token.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        return stripped.range(
            of: #"^[A-Za-z_][A-Za-z0-9_]*=.+"#,
            options: .regularExpression
        ) != nil
    }

    private static func argumentsAfterSudoOptions(_ arguments: [String]) -> [String] {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index].trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
            if argument == "--" {
                index += 1
                break
            }
            guard argument.hasPrefix("-"), argument.count > 1 else {
                break
            }

            index += 1
            if sudoOptionTakesValue(argument), index < arguments.count {
                index += 1
            }
        }
        return Array(arguments.dropFirst(index))
    }

    private static func sudoOptionTakesValue(_ option: String) -> Bool {
        let optionName = option.split(separator: "=", maxSplits: 1).first.map(String.init) ?? option
        let optionsWithValue: Set<String> = [
            "-C", "--close-from",
            "-D", "--chdir",
            "-g", "--group",
            "-h", "--host",
            "-p", "--prompt",
            "-R", "--chroot",
            "-r", "--role",
            "-t", "--type",
            "-u", "--user"
        ]
        return optionsWithValue.contains(optionName) && !option.contains("=")
    }

    private static func isCommandFlagOrAssignment(_ argument: String) -> Bool {
        argument.hasPrefix("-")
            || argument.range(of: #"^[A-Za-z_][A-Za-z0-9_]*="#, options: .regularExpression) != nil
    }

    private static func isShellBuiltinInvocation(command: String, arguments: [String]) -> Bool {
        switch command {
        case "cd", "pwd":
            return true
        case "echo":
            return arguments.contains { argument in
                argument.hasPrefix("$") || argument.contains("$")
            }
        case "env":
            return arguments.isEmpty || arguments.contains(where: isCommandFlagOrAssignment)
        case "export":
            return arguments.contains(where: isCommandFlagOrAssignment)
        case "source":
            return arguments.contains(where: isCommandPathArgument)
                || arguments.contains(where: isScriptFileArgument)
                || arguments.contains(where: isDotfileArgument)
        case "unset":
            return arguments.contains { argument in
                argument.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil
            }
        default:
            return false
        }
    }

    private static func isCommandPathArgument(_ argument: String) -> Bool {
        argument.hasPrefix("/")
            || argument.hasPrefix("~/")
            || argument.hasPrefix("./")
            || argument.hasPrefix("../")
            || argument.hasPrefix("file://")
            || argument.contains("/")
            || argument.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil
    }

    private static func isURLLikeArgument(_ argument: String) -> Bool {
        argument.range(of: #"(?i)^(?:[a-z][a-z0-9+.-]*://|www\.)\S+$"#, options: .regularExpression) != nil
    }

    private static func isHostLikeArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        return trimmed.range(
            of: #"^(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?(?:localhost|[A-Za-z0-9][A-Za-z0-9-]*|[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+|\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?$"#,
            options: .regularExpression
        ) != nil
    }

    private static func isBasenameFileArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        if isDotfileArgument(trimmed) {
            return true
        }
        guard trimmed.range(of: #"[A-Za-z]"#, options: .regularExpression) != nil else {
            return false
        }
        return trimmed.range(
            of: #"^[A-Za-z0-9][A-Za-z0-9_-]*(?:\.[A-Za-z0-9][A-Za-z0-9_-]*)+$"#,
            options: .regularExpression
        ) != nil
    }

    private static func isScriptFileArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        guard let extensionStart = trimmed.lastIndex(of: "."),
              extensionStart != trimmed.startIndex else {
            return false
        }
        let fileExtension = String(trimmed[trimmed.index(after: extensionStart)...]).lowercased()
        guard scriptFileExtensions.contains(fileExtension) else {
            return false
        }
        return trimmed.range(of: #"^(?:(?:~|\.|\.\.)/)?[A-Za-z0-9][A-Za-z0-9_.-]*\.[A-Za-z0-9]+$"#, options: .regularExpression) != nil
    }

    private static func isDotfileArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        return trimmed.range(of: #"^(?:(?:~|\.|\.\.)/)?\.[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*$"#, options: .regularExpression) != nil
    }

    private static func isLikelyDottedIdentifierOrProseToken(
        _ token: String,
        followingText: Substring = ""
    ) -> Bool {
        let lowercased = token.lowercased()
        if lowercased == "localhost"
            || !token.contains(".")
            || lowercased.contains("://")
            || lowercased.hasPrefix("www.")
            || token.contains(":")
            || token.contains("/") {
            return false
        }

        let labels = lowercased.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.count >= 2,
              let firstLabel = labels.first,
              let lastLabel = labels.last else {
            return true
        }

        if unambiguousBareDomainTLDs.contains(lastLabel) || lastLabel.hasPrefix("xn--") {
            return false
        }

        if likelyCodeIdentifierPrefixes.contains(firstLabel) {
            return true
        }

        // .bar is a delegated TLD; only code prefixes or an argument list disambiguate it here.
        if lastLabel == "bar" {
            return followingText.drop(while: { $0.isWhitespace }).first == "("
        }

        if likelyCodeIdentifierSuffixes.contains(lastLabel) {
            return true
        }

        return false
    }

    private static func isLikelyJWT(_ token: String) -> Bool {
        let segments = token.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3 || segments.count == 5 else {
            return false
        }
        guard let headerData = decodeBase64URL(segments[0]),
              let headerObject = try? JSONSerialization.jsonObject(with: headerData, options: []),
              let header = headerObject as? [String: Any] else {
            return false
        }
        if let alg = header["alg"] as? String,
           !alg.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        if let typ = header["typ"] as? String,
           typ.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare("JWT") == .orderedSame {
            return true
        }
        return false
    }

    private static func decodeBase64URL(_ segment: Substring) -> Data? {
        guard !segment.isEmpty else {
            return nil
        }
        var base64 = segment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 {
            return nil
        }
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: base64)
    }

    private static func ranges(matching pattern: TextProtectionRegexPattern, in text: String) -> [ProtectedRange] {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return pattern.regex.matches(in: text, options: [], range: nsRange).compactMap { match in
            guard let range = Range(match.range, in: text) else {
                return nil
            }
            if pattern.reason == "url",
               isLikelyDottedIdentifierOrProseToken(
                String(text[range]),
                followingText: text[range.upperBound...]
               ) {
                return nil
            }
            if pattern.reason == "secret_jwt",
               !isLikelyJWT(String(text[range])) {
                return nil
            }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let length = text.distance(from: range.lowerBound, to: range.upperBound)
            return ProtectedRange(start: start, length: length, reason: pattern.reason)
        }
    }
}
