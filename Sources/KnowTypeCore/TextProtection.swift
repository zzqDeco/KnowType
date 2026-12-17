import Foundation

private struct CompiledRegex: @unchecked Sendable {
    let regex: NSRegularExpression

    init(_ pattern: String, options: NSRegularExpression.Options = []) {
        self.regex = try! NSRegularExpression(pattern: pattern, options: options)
    }

    func matches(_ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    func firstMatchRange(in text: String) -> Range<String.Index>? {
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: nsRange) else {
            return nil
        }
        return Range(match.range, in: text)
    }
}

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
    private static let knownCommandNames: Set<String> = Set(commandSubcommands.keys)
        .union(shellBuiltins)
        .union(pathCommandNames)
        .union(networkCommandNames)
        .union(executableCommandNames)
    private static let shellFilterCommandNames: Set<String> = [
        "awk", "cat", "cut", "echo", "find", "grep", "head", "jq", "ls",
        "printf", "ps", "rg", "sed", "sort", "tail", "tee", "tr", "uniq", "wc", "xargs"
    ]
    private static let scriptFileExtensions: Set<String> = [
        "js", "mjs", "py", "rb", "sh", "swift", "ts"
    ]
    private static let levelZeroProtectedReasons: Set<String> = [
        "url", "email", "file_path"
    ]
    private static let sudoOptionsWithValue: Set<String> = [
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
    private static let quoteTrimCharacters = CharacterSet(charactersIn: "`'\"")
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
        "xyz", "top", "online", "site", "store", "cloud",
        "eu", "uk", "de", "jp", "fr", "ru", "br", "au", "ca",
        "hk", "tw", "mo", "sg", "kr", "nz", "es", "nl", "ch", "se",
        "dk", "fi", "pl", "cz", "gr", "pt", "ie", "hu", "ro",
        "tr", "il", "za", "mx", "ar", "cl", "ph", "th", "vn",
        "aero", "asia", "biz", "coop", "jobs", "mobi", "museum",
        "post", "tel", "travel", "xxx",
        "lan", "internal", "example", "invalid", "localhost", "onion"
    ]
    private static let codeAmbiguousBareDomainTLDs: Set<String> = [
        "io", "co", "ai", "dev", "me", "tv", "gg", "fm", "ly",
        "to", "gl", "tech", "pro", "cat", "local", "bar",
        "at", "be", "it", "my", "no", "us"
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
    private static let nonCredentialTokenPrefixWords: Set<String> = [
        "max", "min", "input", "output", "prompt", "completion", "total",
        "cached", "cache", "reasoning", "thinking", "context", "num", "used",
        "remaining", "limit", "budget", "count", "avg", "mean", "median",
        "billed", "consumed", "estimated", "window", "chunk", "batch", "vocab",
        "design", "color", "style", "theme", "font", "spacing", "ui", "css",
        "pad", "eos", "bos", "unk", "sep", "cls", "mask", "stop", "special",
        "next", "prev", "first", "last", "per", "target", "current", "available",
        "peak", "length", "len", "size"
    ]
    private static let nonSecretAssignmentValues: Set<String> = [
        "true", "false", "null", "none", "nil", "undefined", "nan",
        "string", "number", "boolean", "bool", "object", "array", "integer",
        "int", "float", "double", "text", "bytes", "any", "void", "never",
        "required", "optional", "expired", "invalid", "valid", "missing",
        "empty", "unknown", "disabled", "enabled", "reset", "changed",
        "updated", "pending", "active", "inactive", "revoked", "refreshed",
        "verified", "unverified", "hidden", "masked", "default", "auto",
        "manual", "custom", "placeholder", "example"
    ]
    private static let bareCredentialKeyNames: Set<String> = [
        "token", "password", "passwd", "secret"
    ]
    private static let explicitAuthTokenSuffixes: [String] = [
        "access_token", "accesstoken", "access-token",
        "refresh_token", "refreshtoken", "refresh-token",
        "auth_token", "authtoken", "auth-token",
        "api_token", "apitoken", "api-token",
        "bearer_token", "bearertoken", "bearer-token",
        "session_token", "sessiontoken", "session-token",
        "oauth_token", "oauthtoken", "oauth-token",
        "id_token", "idtoken", "id-token",
        "csrf_token", "csrftoken", "csrf-token",
        "xsrf_token", "xsrftoken", "xsrf-token"
    ]
    private static let bareDomainURLPattern =
        #"(?<![a-z0-9_@/-]|\.[a-z0-9_-])(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:xn--[a-z0-9-]{2,59}|[a-z]{2,63})\b(?![a-z0-9_-]|\.[a-z0-9_-])(?::\d+)?(?:/[^\s]*)?"#
    private static let schemeOrWWWURLRegex = CompiledRegex(#"(?i)^(?:[a-z][a-z0-9+.-]*://|www\.)\S+$"#)
    private static let localhostURLRegex = CompiledRegex(#"(?i)^localhost(?::\d+)?(?:/[^\s]*)?$"#)
    private static let ipv4URLRegex = CompiledRegex(
        #"^(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?::\d+)?(?:/[^\s]*)?$"#
    )
    private static let bareDomainExactURLRegex = CompiledRegex(#"(?i)^"# + bareDomainURLPattern + #"$"#)
    private static let emailExactRegex = CompiledRegex(
        #"^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$"#,
        options: .caseInsensitive
    )
    private static let filePathExactRegex = CompiledRegex(
        #"^(?:(?:file://|~/|\./|\.\./|[A-Za-z]:[\\/])\S.*|/(?:[^\s/]+/.*|[^\s/]+\.[A-Za-z0-9]{1,10}|\.[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*))$"#
    )
    private static let windowsDrivePathPrefixRegex = CompiledRegex(#"^[A-Za-z]:[\\/]"#)
    private static let codeTightSemicolonRegex = CompiledRegex(#";[A-Za-z0-9_($]"#)
    private static let codeSemicolonOperatorRegex = CompiledRegex(
        #"(?:=|::|->|\+\+|--|\(\s*\)|[A-Za-z_][A-Za-z0-9_]*\([^)]*\))"#
    )
    private static let codeSemicolonStatementPrefixRegex = CompiledRegex(
        #"^(?:\s*)?(?:return|break|continue|throw|yield|const|let|var|import|export|package|using|typedef|delete|raise|pass|int|char|void|bool|float|double|string|auto|static|public|private|protected|final)\b"#
    )
    private static let codeTrailingSemicolonTokenRegex = CompiledRegex(
        #"(?:[A-Za-z0-9_]\.[A-Za-z_]|[a-z]+_[A-Za-z0-9_]+|[a-z]+[A-Z][A-Za-z0-9]*|^\S+;$)"#
    )
    private static let codeLetVarRegex = CompiledRegex(
        #"^(?:\s*)?(?:let|var)\s+[A-Za-z_][A-Za-z0-9_]*\s*(?::|=)"#
    )
    private static let codeTypeDeclRegex = CompiledRegex(
        #"^(?:\s*)?(?:func|class|struct|enum)\s+[A-Za-z_][A-Za-z0-9_]*(?:\s*[({:]|\s*$)"#
    )
    private static let codeImportRegex = CompiledRegex(
        #"^(?:\s*)?import\s+(?:[A-Z][A-Za-z0-9_]*|[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z0-9_.]+)(?:\s*$|;)"#
    )
    private static let codeAssignmentOrComparisonRegex = CompiledRegex(
        #"^[A-Za-z_][A-Za-z0-9_.]*\s*(?:=|\+=|-=|\*=|/=|==|!=|<=|>=)\s*\S+"#
    )
    private static let codeFunctionCallRegex = CompiledRegex(#"^[A-Za-z_][A-Za-z0-9_]*\("#)
    private static let codeDottedCallRegex = CompiledRegex(
        #"\b[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)+\s*\("#
    )
    private static let snakeCaseExactRegex = CompiledRegex(#"^[a-z]+_[A-Za-z0-9_]+$"#)
    private static let camelCaseExactRegex = CompiledRegex(#"^[a-z]+[A-Z][A-Za-z0-9]*$"#)
    private static let commandOperatorRegex = CompiledRegex(#"(?:&&|\|\||&>>|&>|[0-9]?>>|[0-9]?>|<<|<|\|)"#)
    private static let redirectionFDPrefixRegex = CompiledRegex(#"^&(?:[0-9]+|-)(?=$|[\s|&<>;])"#)
    private static let hereDocDelimiterRegex = CompiledRegex(#"^-?[A-Za-z_][A-Za-z0-9_-]*$"#)
    private static let redirectionFDExactRegex = CompiledRegex(#"^&(?:[0-9]+|-)$"#)
    private static let asciiLetterRegex = CompiledRegex(#"[A-Za-z]"#)
    private static let hanRegex = CompiledRegex(#"\p{Han}"#)
    private static let pureNumberRegex = CompiledRegex(#"^\d+(?:\.\d+)?$"#)
    private static let environmentAssignmentRegex = CompiledRegex(#"^[A-Za-z_][A-Za-z0-9_]*=.+"#)
    private static let commandAssignmentPrefixRegex = CompiledRegex(#"^[A-Za-z_][A-Za-z0-9_]*="#)
    private static let shellIdentifierExactRegex = CompiledRegex(#"^[A-Za-z_][A-Za-z0-9_]*$"#)
    private static let hostLikeArgumentRegex = CompiledRegex(
        #"^(?:[A-Za-z0-9_][A-Za-z0-9_.-]*@)?(?:localhost|[A-Za-z0-9][A-Za-z0-9-]*|[A-Za-z0-9][A-Za-z0-9-]*(?:\.[A-Za-z0-9][A-Za-z0-9-]*)+|\d{1,3}(?:\.\d{1,3}){3})(?::\d+)?$"#
    )
    private static let basenameFileArgumentRegex = CompiledRegex(
        #"^[A-Za-z0-9][A-Za-z0-9_-]*(?:\.[A-Za-z0-9][A-Za-z0-9_-]*)+$"#
    )
    private static let scriptFileArgumentRegex = CompiledRegex(
        #"^(?:(?:~|\.|\.\.)/)?[A-Za-z0-9][A-Za-z0-9_.-]*\.[A-Za-z0-9]+$"#
    )
    private static let dotfileArgumentRegex = CompiledRegex(
        #"^(?:(?:~|\.|\.\.)/)?\.[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*$"#
    )
    private static let protectedRangePatterns: [TextProtectionRegexPattern] = [
        TextProtectionRegexPattern(#"(?i)\b(?:[a-z][a-z0-9+.-]*://|www\.)[^\s]+"#, reason: "url"),
        TextProtectionRegexPattern(#"(?i)"# + bareDomainURLPattern, reason: "url"),
        TextProtectionRegexPattern(#"(?i)\blocalhost(?::\d+)?(?:/[^\s]*)?"#, reason: "url"),
        TextProtectionRegexPattern(#"\b(?:25[0-5]|2[0-4]\d|1?\d?\d)(?:\.(?:25[0-5]|2[0-4]\d|1?\d?\d)){3}(?::\d+)?(?:/[^\s]*)?"#, reason: "url"),
        TextProtectionRegexPattern(#"(?i)[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, reason: "email"),
        TextProtectionRegexPattern(
            #"(?<!\S)(?:(?:~/|\./|\.\./)[^\s]+|/(?:[^\s/]+/[^\s]*|[^\s/]+\.[A-Za-z0-9]{1,10}(?=$|[\s,;:)}\]])|\.[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*(?=$|[\s,;:)}\]])))"#,
            reason: "file_path"
        ),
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
            #"(?i)(?<![A-Za-z0-9+.-])[a-z][a-z0-9+.-]*://[^/\s:@]*:[^/\s@]{1,}@[^\s/]+"#,
            reason: "secret_url_userinfo"
        ),
        TextProtectionRegexPattern(
            #"(?<![A-Za-z0-9_-])sk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{16,}(?![A-Za-z0-9_-])"#,
            reason: "secret_openai_key"
        ),
        TextProtectionRegexPattern(
            #"(?<![A-Za-z0-9_-])(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9_]{20,}(?![A-Za-z0-9_-])"#,
            reason: "secret_github_token"
        ),
        TextProtectionRegexPattern(
            #"(?<![A-Za-z0-9_-])github_pat_[A-Za-z0-9_]{20,}(?![A-Za-z0-9_-])"#,
            reason: "secret_github_token"
        ),
        TextProtectionRegexPattern(
            #"(?<![A-Za-z0-9_-])(?:AKIA|ASIA)[0-9A-Z]{16}(?![A-Za-z0-9_-])"#,
            reason: "secret_aws_key"
        ),
        TextProtectionRegexPattern(
            #"(?<![A-Za-z0-9_-])AIza[0-9A-Za-z_-]{35}(?![A-Za-z0-9_-])"#,
            reason: "secret_google_api_key"
        ),
        TextProtectionRegexPattern(
            #"(?<![A-Za-z0-9_-])[A-Za-z0-9_-]{12,}={0,2}\.(?:[A-Za-z0-9_-]*={0,2}\.[A-Za-z0-9_-]{8,}={0,2}\.[A-Za-z0-9_-]{2,}={0,2}\.[A-Za-z0-9_-]{8,}={0,2}|[A-Za-z0-9_-]{2,}={0,2}\.[A-Za-z0-9_-]{8,}={0,2})(?![A-Za-z0-9_-])"#,
            reason: "secret_jwt"
        ),
        TextProtectionRegexPattern(
            #"(?i)(?:^|[^A-Za-z0-9_-])(['"]?)([A-Za-z0-9_-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|auth[_-]?token|client[_-]?secret|private[_-]?key|token|password|passwd|secret))\1\s*(:=|:(?!=)|=(?!=))\s*("(?:(?=[^"\r\n]*\S)(?:[^"\\\r\n]|\\.){4,}"?)|'(?:(?=[^'\r\n]*\S)(?:[^'\\\r\n]|\\.){4,}'?)|[^\s'",;}\])，。！？；：、]{4,})"#,
            reason: "secret_assignment"
        ),
        TextProtectionRegexPattern(
            #"(?i)[?&]([A-Za-z0-9_-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|auth[_-]?token|client[_-]?secret|private[_-]?key|token|password|passwd|secret))=([\x21-\x22\x24-\x25\x27-\x7E]{4,})"#,
            reason: "secret_url_query"
        )
    ]

    public static func canonicalTechnicalToken(_ token: String) -> String? {
        protectedTokens[token.lowercased()]
    }

    public static func isProtectedAppBundleID(_ bundleID: String?) -> Bool {
        guard let bundleID else {
            return false
        }
        if protectedAppBundleIDs.contains(bundleID) {
            return true
        }
        return protectedAppBundleIDPrefixes.contains { bundleID.hasPrefix($0) }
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

    private static func containsLevelZeroProtectedRange(in text: String) -> Bool {
        detectProtectedRanges(in: text).contains { levelZeroProtectedReasons.contains($0.reason) }
    }

    private static func isURL(_ text: String) -> Bool {
        if schemeOrWWWURLRegex.matches(text)
            || localhostURLRegex.matches(text)
            || ipv4URLRegex.matches(text) {
            return true
        }
        guard bareDomainExactURLRegex.matches(text) else {
            return false
        }
        return !isLikelyDottedIdentifierOrProseToken(text)
    }

    private static func isEmail(_ text: String) -> Bool {
        emailExactRegex.matches(text)
    }

    private static func isFilePath(_ text: String) -> Bool {
        filePathExactRegex.matches(text)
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
        if text.contains("{") || text.contains("}") || text.contains("=>") {
            return true
        }
        if hasCodeLikeSemicolon(text) {
            return true
        }
        if codeLetVarRegex.matches(text) {
            return true
        }
        if codeTypeDeclRegex.matches(text) {
            return true
        }
        if codeImportRegex.matches(text) {
            return true
        }
        if codeAssignmentOrComparisonRegex.matches(text) {
            return true
        }
        if codeFunctionCallRegex.matches(text) {
            return true
        }
        if codeDottedCallRegex.matches(text) {
            return true
        }
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        if tokens.count == 1 {
            return snakeCaseExactRegex.matches(text) || camelCaseExactRegex.matches(text)
        }
        return false
    }

    private static func hasCodeLikeSemicolon(_ text: String) -> Bool {
        guard text.contains(";") else {
            return false
        }
        if codeTightSemicolonRegex.matches(text) {
            return true
        }
        if codeSemicolonOperatorRegex.matches(text) {
            return true
        }
        if text.hasSuffix(";") {
            return codeSemicolonStatementPrefixRegex.matches(text)
                || codeTrailingSemicolonTokenRegex.matches(text)
        }
        return false
    }

    private static func hasCommandOperator(in text: String) -> Bool {
        guard let operatorRange = commandOperatorRegex.firstMatchRange(in: text) else {
            return false
        }

        let op = String(text[operatorRange])
        let lhs = text[..<operatorRange.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let rhs = text[operatorRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lhs.isEmpty else {
            return false
        }

        if isCommandShape(lhs) {
            return true
        }

        guard !rhs.isEmpty else {
            return false
        }

        if op == "|" || op == "&&" || op == "||" {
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
        let stripped = firstToken.trimmingCharacters(in: quoteTrimCharacters)
        if stripped == "sudo" {
            let sudoArguments = argumentsAfterSudoOptions(Array(tokens.dropFirst()))
            guard let wrapped = sudoArguments.first else {
                return false
            }
            let wrappedName = wrapped.trimmingCharacters(in: quoteTrimCharacters)
            return shellFilterCommandNames.contains(wrappedName)
        }
        return shellFilterCommandNames.contains(stripped)
    }

    private static func firstRedirectionTargetToken(from rhs: String) -> String {
        let trimmed = rhs.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fdMatch = redirectionFDPrefixRegex.firstMatchRange(in: trimmed) {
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
        let trimmed = argument.trimmingCharacters(in: quoteTrimCharacters)
        guard !trimmed.isEmpty else {
            return false
        }
        if isHereDoc {
            return hereDocDelimiterRegex.matches(trimmed)
        }
        if redirectionFDExactRegex.matches(trimmed) {
            return true
        }
        if trimmed.hasPrefix("$") {
            return true
        }
        if isCommandPathArgument(trimmed) || isDotfileArgument(trimmed) {
            return true
        }
        if isBasenameFileArgument(trimmed),
           asciiLetterRegex.matches(trimmed) {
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
        let stripped = token.trimmingCharacters(in: quoteTrimCharacters)
        guard knownCommandNames.contains(stripped) else {
            return nil
        }
        return stripped
    }

    private static func isEnvironmentAssignment(_ token: String) -> Bool {
        let stripped = token.trimmingCharacters(in: quoteTrimCharacters)
        return environmentAssignmentRegex.matches(stripped)
    }

    private static func argumentsAfterSudoOptions(_ arguments: [String]) -> [String] {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index].trimmingCharacters(in: quoteTrimCharacters)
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
        return sudoOptionsWithValue.contains(optionName) && !option.contains("=")
    }

    private static func isCommandFlagOrAssignment(_ argument: String) -> Bool {
        argument.hasPrefix("-")
            || commandAssignmentPrefixRegex.matches(argument)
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
                shellIdentifierExactRegex.matches(argument)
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
            || windowsDrivePathPrefixRegex.matches(argument)
    }

    private static func isURLLikeArgument(_ argument: String) -> Bool {
        schemeOrWWWURLRegex.matches(argument)
    }

    private static func isHostLikeArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: quoteTrimCharacters)
        return hostLikeArgumentRegex.matches(trimmed)
    }

    private static func isBasenameFileArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: quoteTrimCharacters)
        if isDotfileArgument(trimmed) {
            return true
        }
        guard asciiLetterRegex.matches(trimmed) else {
            return false
        }
        return basenameFileArgumentRegex.matches(trimmed)
    }

    private static func isScriptFileArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: quoteTrimCharacters)
        guard let extensionStart = trimmed.lastIndex(of: "."),
              extensionStart != trimmed.startIndex else {
            return false
        }
        let fileExtension = String(trimmed[trimmed.index(after: extensionStart)...]).lowercased()
        guard scriptFileExtensions.contains(fileExtension) else {
            return false
        }
        return scriptFileArgumentRegex.matches(trimmed)
    }

    private static func isDotfileArgument(_ argument: String) -> Bool {
        let trimmed = argument.trimmingCharacters(in: quoteTrimCharacters)
        return dotfileArgumentRegex.matches(trimmed)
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
            || token.contains("/")
            || ipv4URLRegex.matches(token) {
            return false
        }

        if followingText.drop(while: { $0.isWhitespace }).first == "(" {
            return true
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

        if likelyCodeIdentifierSuffixes.contains(lastLabel) {
            return true
        }

        if codeAmbiguousBareDomainTLDs.contains(lastLabel) {
            return false
        }

        return true
    }

    private static func splitIdentifierWords(_ key: String) -> [String] {
        let chars = Array(key)
        var words: [String] = []
        var current = ""
        for index in chars.indices {
            let char = chars[index]
            if char == "_" || char == "-" {
                if !current.isEmpty {
                    words.append(current.lowercased())
                    current = ""
                }
                continue
            }
            if !current.isEmpty, char.isUppercase {
                let prev = chars[index - 1]
                let nextIsLower = index + 1 < chars.count && chars[index + 1].isLowercase
                if prev.isLowercase || (prev.isUppercase && nextIsLower) {
                    words.append(current.lowercased())
                    current = ""
                }
            }
            current.append(char)
        }
        if !current.isEmpty {
            words.append(current.lowercased())
        }
        return words
    }

    private static func isNonCredentialTokenMetricKey(_ key: String) -> Bool {
        let lower = key.lowercased()
        guard lower.hasSuffix("token") else {
            return false
        }
        if explicitAuthTokenSuffixes.contains(where: { lower.hasSuffix($0) }) {
            return false
        }
        let words = splitIdentifierWords(key)
        guard words.count >= 2, words.last == "token" else {
            return false
        }
        return words.dropLast().contains { nonCredentialTokenPrefixWords.contains($0) }
    }

    private static func trimTrailingAssignmentDelimiters(_ value: String) -> String {
        var end = value.endIndex
        while end > value.startIndex {
            let prev = value.index(before: end)
            let char = value[prev]
            if char == "." || char == "," || char == ";" || char == ")" || char == "}" || char == "]" {
                end = prev
            } else {
                break
            }
        }
        return String(value[..<end])
    }

    private static func looksLikeCredentialASCIIValue(_ value: String) -> Bool {
        guard value.count >= 4 else {
            return false
        }
        guard value.unicodeScalars.allSatisfy({ $0.value >= 0x21 && $0.value <= 0x7E }) else {
            return false
        }
        if nonSecretAssignmentValues.contains(value.lowercased()) {
            return false
        }
        let hasDigit = value.unicodeScalars.contains { $0.value >= 48 && $0.value <= 57 }
        if hasDigit {
            return true
        }
        let hasNonAlphaSymbol = value.unicodeScalars.contains { scalar in
            let v = scalar.value
            let isUpper = v >= 65 && v <= 90
            let isLower = v >= 97 && v <= 122
            let isDigit = v >= 48 && v <= 57
            return !isUpper && !isLower && !isDigit
        }
        if hasNonAlphaSymbol {
            return true
        }
        let hasUpper = value.unicodeScalars.contains { $0.value >= 65 && $0.value <= 90 }
        let hasLower = value.unicodeScalars.contains { $0.value >= 97 && $0.value <= 122 }
        if hasUpper && hasLower {
            let isTitleCase = (value.unicodeScalars.first.map { $0.value >= 65 && $0.value <= 90 } ?? false)
                && value.unicodeScalars.dropFirst().allSatisfy { $0.value >= 97 && $0.value <= 122 }
            if !isTitleCase {
                return true
            }
        }
        return value.count >= 16
    }

    private static func hasMixedScriptCredentialMaterial(
        _ value: String,
        isTokenCountKey: Bool
    ) -> Bool {
        var hasASCIILetter = false
        var digitCount = 0
        var hasASCIICredentialSymbol = false

        for scalar in value.unicodeScalars {
            let v = scalar.value
            if (v >= 65 && v <= 90) || (v >= 97 && v <= 122) {
                hasASCIILetter = true
            } else if v >= 48 && v <= 57 {
                digitCount += 1
            } else if v >= 0x21 && v <= 0x7E {
                // Exclude ordinary sentence/delimiter punctuation that can appear around CJK prose.
                if scalar != "." && scalar != "," && scalar != ";" && scalar != ":"
                    && scalar != "(" && scalar != ")" && scalar != "[" && scalar != "]"
                    && scalar != "{" && scalar != "}" {
                    hasASCIICredentialSymbol = true
                }
            }
        }

        if hasASCIILetter && (digitCount > 0 || hasASCIICredentialSymbol) {
            return true
        }
        if !isTokenCountKey && digitCount >= 4 {
            return true
        }
        return false
    }

    private static func isLikelySecretAssignment(
        match: NSTextCheckingResult,
        in text: String
    ) -> Bool {
        guard match.numberOfRanges >= 5,
              let keyQuoteRange = Range(match.range(at: 1), in: text),
              let keyRange = Range(match.range(at: 2), in: text),
              let operatorRange = Range(match.range(at: 3), in: text),
              let rawValueRange = Range(match.range(at: 4), in: text) else {
            return false
        }
        let isKeyQuoted = !text[keyQuoteRange].isEmpty
        let keyName = String(text[keyRange])
        let lowerKey = keyName.lowercased()
        let op = String(text[operatorRange])
        let rawValue = String(text[rawValueRange])

        if isNonCredentialTokenMetricKey(keyName) {
            return false
        }

        let isBareKey = bareCredentialKeyNames.contains(lowerKey)
        let isTokenCountKey = lowerKey.hasSuffix("token")
            && !explicitAuthTokenSuffixes.contains(where: { lowerKey.hasSuffix($0) })
        let isQuoted = rawValue.hasPrefix("\"") || rawValue.hasPrefix("'")

        if isQuoted {
            let quote = rawValue.first!
            var inner = rawValue.dropFirst()
            if inner.last == quote {
                inner = inner.dropLast()
            }
            let trimmedInner = inner.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmedInner.count >= 4 else {
                return false
            }
            if nonSecretAssignmentValues.contains(trimmedInner.lowercased()) {
                return false
            }
            if isBareKey && op == ":" {
                if hanRegex.matches(trimmedInner) {
                    return hasMixedScriptCredentialMaterial(
                        trimmedInner,
                        isTokenCountKey: isTokenCountKey
                    )
                }
                if isKeyQuoted {
                    return true
                }
                if !trimmedInner.contains(where: \.isWhitespace) {
                    return looksLikeCredentialASCIIValue(trimmedInner)
                }
            }
            return true
        }

        let trimmedValue = trimTrailingAssignmentDelimiters(rawValue)
        guard trimmedValue.count >= 4 else {
            return false
        }
        if nonSecretAssignmentValues.contains(trimmedValue.lowercased()) {
            return false
        }
        if hanRegex.matches(trimmedValue) {
            let leadingASCII = trimTrailingAssignmentDelimiters(
                String(trimmedValue.unicodeScalars.prefix { $0.value >= 0x21 && $0.value <= 0x7E })
            )
            if leadingASCII.count >= 4,
               !(isTokenCountKey && pureNumberRegex.matches(leadingASCII)),
               looksLikeCredentialASCIIValue(leadingASCII) {
                return true
            }
            return hasMixedScriptCredentialMaterial(
                trimmedValue,
                isTokenCountKey: isTokenCountKey
            )
        }
        if isTokenCountKey, pureNumberRegex.matches(trimmedValue) {
            return false
        }
        if isBareKey && op == ":" {
            return looksLikeCredentialASCIIValue(trimmedValue)
        }
        return true
    }

    private static func isLikelySecretURLQuery(
        match: NSTextCheckingResult,
        in text: String
    ) -> Bool {
        guard match.numberOfRanges >= 3,
              let paramRange = Range(match.range(at: 1), in: text),
              let valueRange = Range(match.range(at: 2), in: text) else {
            return false
        }
        let paramName = String(text[paramRange])
        let value = String(text[valueRange])

        if isNonCredentialTokenMetricKey(paramName) {
            return false
        }
        let lowerParam = paramName.lowercased()
        if lowerParam.hasSuffix("token"),
           !explicitAuthTokenSuffixes.contains(where: { lowerParam.hasSuffix($0) }),
           pureNumberRegex.matches(value) {
            return false
        }
        return looksLikeCredentialASCIIValue(value)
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
            if pattern.reason == "secret_assignment",
               !isLikelySecretAssignment(match: match, in: text) {
                return nil
            }
            if pattern.reason == "secret_url_query",
               !isLikelySecretURLQuery(match: match, in: text) {
                return nil
            }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let length = text.distance(from: range.lowerBound, to: range.upperBound)
            return ProtectedRange(start: start, length: length, reason: pattern.reason)
        }
    }
}
