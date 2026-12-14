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
  These rules keep correction, local lexical profiling, and selection history
  from rewriting or storing sensitive or non-prose text.
- Unschemed bare-domain URL detection retains coverage across general ASCII TLDs
  (such as `.eu`, `.name`, `.aero`), Punycode IDN suffixes (`xn--...`), and
  local/reserved suffixes (`lan`, `internal`, `example`, `invalid`, `localhost`,
  `onion`, plus non-code-prefixed `.local`/`.test` hosts such as `printer.local`
  and port/path forms such as `api.local:8080`, `example.sh/install`,
  `https://knowtype.app`), while excluding ambiguous unschemed file/code suffixes
  (`.app`, `.sh`, `.cc`, `.info`) and code-prefixed dotted identifiers such as
  `KnowType.app`, `install.sh`, `main.cc`, `self.info`, `config.local`,
  `foo.test`, `foo.bar`, `user.name`, `self.coordinator`, `System.out.println`,
  `com.apple.Xcode`, and `hello.world` from `reason: "url"` and Level 0
  protection (inner `camelCase` and `snake_case` segments still keep normal
  token protection, while callable dotted expressions such as `console.log("x")`
  and `System.out.println()` remain under Level 0 code-like protection).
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
- `.bar` is a delegated TLD, not a blanket code suffix. Bare hosts such as
  `nic.bar`, `cocktail.bar`, and their subdomains match `reason: "url"` and
  trigger Level 0 both alone and in prose. Matching is case-insensitive;
  existing path, query-after-path, and port coverage is unchanged.
- Ambiguous, unschemed, pathless, portless `.bar` inputs retain the existing
  first-label code-prefix filter: `foo.bar`, `self.bar`, and `user.bar` are
  not URL ranges. A following `(`, including after whitespace, also keeps
  `nic.bar()` and `cocktail.bar ()` under code-like rather than URL protection.
  Explicit schemes, `www.`, paths, and ports retain their existing URL
  precedence, including `https://foo.bar` and `foo.bar/menu?lang=en`.
- This is a lexical policy, not a DNS or intent check. It favors a domain
  interpretation for an otherwise unrecognized `venue.bar` property, but a
  code interpretation for real hosts with known code prefixes or prose such
  as `nic.bar (details)`. No host-specific exception, runtime network lookup,
  or exhaustive TLD registry is used.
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
  keys, prefixed env/camelCase credential assignments (including quoted values
  with spaces and unclosed quotes while typing, excluding unquoted literals
  `true`/`false`/`null`/`none`/`nil`), and sensitive URL query parameters
  (with prefixed parameter names except bare `key`, avoiding `?sort_key=...`).
- Protection and secret-like pattern matching uses cached
  `NSRegularExpression` objects so hot-path privacy gates do not repeatedly
  compile the same expressions.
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
