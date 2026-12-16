# TextProtection

## Responsibility

`TextProtection` owns Level 0 correction-protection detection and secret-like
credential detection for cloud AI hard blocks.

## Boundaries

- It returns protection policy; it does not build candidate panel rows or send
  provider requests.
- Host-app integration details stay in `KnowTypeInputMethod`.

## Behavior Notes

- Level 0 correction-protection inputs (`requiresNoCorrection`) include
  secret-like credentials (`containsSecretLikeContent`), URLs, emails, paths,
  command-like text (including shell pipes and redirections), code-like
  snippets, and protected app contexts such as Terminal, iTerm, and Xcode.
  App-bundle checks are also exposed directly via
  `isProtectedAppBundleID(_:)` so callers do not need dummy text probes.
  These rules keep correction, local lexical profiling, and selection history
  from rewriting or storing sensitive or non-prose text.
- Unschemed bare-domain URL detection uses explicit TLD allowlists instead of
  defaulting unknown dotted pairs to URLs:
  - Unambiguous classic/institutional/regional/reserved TLDs (such as `.com`,
    `.cn`, `.org`, `.net`, `.eu`, `.aero`, `.internal`, `.localhost`, and
    Punycode `xn--...` labels) plus IPv4 endpoints (`192.168.1.1`) match
    `reason: "url"` and trigger Level 0.
  - Code-ambiguous short/tech TLDs (such as `.io`, `.ai`, `.dev`, `.to`,
    `.local`, `.bar`) still match bare domains like `go.dev`, `knowtype.ai`,
    `printer.local`, `nic.bar`, and `cocktail.bar`, while code-prefixed pairs
    such as `user.io`, `data.ai`, `config.dev`, `item.to`, `this.dev`,
    `super.ai`, `config.local`, `foo.bar`, `self.bar`, and `user.bar` stay
    excluded from `reason: "url"` and Level 0.
  - Unknown bare dotted pairs and prose/file tokens without scheme, `www.`,
    port, or path (such as `Mr.Smith`, `Dr.Zhang`, `hello.world`, `ok.thanks`,
    `v1.beta`, `account.id`, `KnowType.app`, `install.sh`, `main.cc`,
    `self.info`, `foo.test`, `user.name`, `self.coordinator`,
    `System.out.println`, `com.apple.Xcode`) default to non-URL (inner
    `camelCase` and `snake_case` segments keep normal token protection, while
    callable dotted expressions such as `console.log("x")`, `nic.bar()`, and
    `System.out.println()` remain under Level 0 code-like protection).
  - Explicit schemes (`https://...`), `www.`, paths (`example.com/path`,
    `knowtype.app/download`, `example.sh/install`), and ports (`api.local:8080`,
    `foo.bar:443`) retain URL precedence.
- File-path detection (`file_path` and `isFilePath`) requires explicit relative
  or home prefixes (`~/`, `./`, `../`), Windows drive paths, `file://`, or
  multi-segment/extension/dotfile absolute paths (`/usr/bin`,
  `/Users/zq/project`, `/README.md`, `/.env`) so single-segment slash commands
  such as `/help` and `/今天` are not treated as file paths.
- Code-like semicolon detection inspects code syntax (tight `;identifier`,
  code operators/calls, or trailing `;` on code statements) rather than
  treating every semicolon as code, so English prose like
  `I agree; however, we should wait` remains editable.
- `detectProtectedRanges` deduplicates matches and suppresses sub-`url` ranges
  covered by `email`, `file_path`, or a strictly wider `url` range so addresses
  like `support@example.com` or `https://127.0.0.1:8080/health` do not emit
  redundant inner URL spans.
- Shell command detection matches multi-character operators longest-first
  (`&&`, `||`, `&>>`, `&>`, `[0-9]?>>`, `[0-9]?>`, `<<`, `<`, `|`), immediately
  protects inputs whose left-hand side already satisfies `isCommandShape` (such
  as `pwd|more`, `git diff|less`, or `git diff|customtool`), and otherwise
  validates both sides of pipes/lists using operator-scoped filter command names
  (`ls`, `cat`, `awk`, `head`, `wc`, etc.) without treating standalone prose
  such as `find a way` as commands, and validates redirection file/FD targets
  (such as `out.txt` and `2>&1`) while rejecting bare prose or decimal numbers
  (`10.5`).
- This is a lexical policy, not a DNS or intent check. No host-specific
  exception, runtime network lookup, or exhaustive TLD registry is used.
- URL classification preserves the unchanged local-correction fallback and
  its protected-range metadata for context consumers. It does not establish
  that any cloud request occurred or alter the real-time AI gate.
- Real-time cloud AI recommendation uses `containsSecretLikeContent` as its
  only hard block. Normal technical text, commands, paths, URLs, and protected
  app contexts do not directly produce `AI 已禁用`.
- Secret-like detection covers credential-shaped tokens, `Bearer`/`Basic`/`Token`
  authorization headers, URL userinfo credentials (`scheme://user:pass@host`,
  allowing passwordless `ssh://git@host` and `@` in paths), compact 3-segment
  JWS and 5-segment JWE tokens verified by base64url-decoding the JOSE header
  into a JSON object with a non-empty `alg` or `typ: "JWT"` (handling
  whitespace-padded JSON headers such as `eyAi...` and `ewog...` while avoiding
  dotted code/bundle ID false positives), PEM/OpenSSH/PGP/SSH2 private
  keys, explicit credential assignments (excluding LLM/metric `*_token` counts
  like `max_token: 4096` / `input_token=2000`, pure CJK prose explanations like
  `token: 数量太多` / `password: 至少八位` / `secret: 秘密通道`, schema/status
  words like `password: required` / `password: string` / `token: expired` /
  `password: reset`, and plain Title-Case prose after bare colons like
  `secret: Santa`, while preserving real secrets including quoted-key JSON
  credentials such as `{"password":"swordfish"}` / `{"token":"abcd1234"}`,
  quoted or mixed-script passwords such as `password="mima密码123"` /
  `password=mima密码123`, `password=mySecret123`, `DB_PASSWORD="my pass 123"`,
  and `api_key=abcdef1234`),
  and explicit credential URL query parameters (`api_key`, `apikey`,
  `access_token`, `auth_token`, `token`, `secret`, `password`, `passwd`,
  `private_key` with credential-like ASCII values, excluding bare `?key=...`,
  `?sort_key=...`, CJK values, and short prose words).
- All pattern matching and keyword/command lookups use precompiled `static let`
  `NSRegularExpression` objects and `Set` constants so hot-path privacy gates do
  not repeatedly compile regexes or rebuild command sets.
- Technical-token preservation is separate from Level 0 routing; mixed prose may
  preserve tokens while still being provider-eligible.

## Tests

- `KnowTypeCoreTests`
  - Bare `.bar` hosts, URL-range offsets, standalone/prose Level 0 routing,
    local-candidate metadata, explicit URL precedence, and dotted-call
    disambiguation are covered in `KnowTypeCoreTests.swift`.
- `CorrectionEngineTests`
- `PrefixContinuationEngineTests`
- `MVPAcceptanceTests`
