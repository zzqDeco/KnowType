# PrefixContinuationEngine

## Responsibility

`PrefixContinuationEngine` owns continuation generation after a prefix has been
locked.

## Boundaries

- It may sanitize provider output, but it must not rewrite the locked prefix.
- No input action may request rewriting existing locked-prefix text.
- Provider protocol details stay in `KnowTypeProviders`.

## Behavior Notes

- Continuation prompts ask for continuation text only.
- Provider output is still sanitized because providers can return full
  sentences or repeat the prefix.
- Non-positive `maxCandidates` (`<= 0`) returns `[]` immediately before any
  provider call or `.prefix(_:)` slicing.
- Repeated-prefix repair removes the exact normalized prefix and trims leading
  protocol separators (`|` and `｜`) plus trailing whitespace, preserving
  legitimate trailing `|` characters (such as Markdown table rows). Chinese and
  English comma, period, semicolon, colon, exclamation, question, and
  ideographic comma (`！`, `!`, `？`, `?`, `、`) remain part of the suffix.
  When the remainder immediately after the removed prefix starts with horizontal
  whitespace (space or tab) and its first non-whitespace character is not a
  protocol separator (`|`/`｜`), a single leading space is preserved if
  `lockedPrefix` does not already end with whitespace (for example,
  `"KnowType"` + `"KnowType is fast"` -> `" is fast"` and `"I think,"` +
  `"I think, therefore I am"` -> `" therefore I am"`), matching suffix-only
  candidates.
- For suffix-only candidates, leading blank lines and trailing whitespace are
  trimmed, while a single leading space is preserved when the original
  candidate began with horizontal whitespace (space or tab) and `lockedPrefix`
  does not already end with whitespace (for example, `"Wait,"` + `" I think"`
  or `"KnowType"` + `" is fast"`), leaving tight suffixes such as `"KnowType"`
  + `"s"` unspaced.
- When the locked prefix already ends with the same boundary punctuation that
  begins the repaired suffix, exactly one duplicate punctuation character is
  removed, and any residual leading protocol separator (`|`/`｜`, even after
  whitespace) is stripped while preserving ordinary leading spaces such as
  `" therefore I am"`. Different punctuation is preserved.
- Direct repeated-prefix echoes (`candidate.hasPrefix(prefix)`) remain rejected
  for all prefixes except the short post-strip reduplication case
  (`<= 2` characters, such as `"哈哈"` + `"哈哈"` from `"哈哈哈哈"`), so longer
  single-word identifiers such as `InputMethodKit` still reject direct repeats
  like `InputMethodKitInputMethodKit is useful`.
- Boundary punctuation is ignored while checking whether a suffix repeats the
  locked prefix again only when the locked prefix meets the echo threshold
  (at least 4 non-whitespace characters for Han prefixes, or at least 8
  characters for non-Han prefixes, including single-word identifiers such as
  `InputMethodKit`). Short prefixes therefore allow natural continuations after
  punctuation (such as `"今天"` + `"，今天天气不错"` or `"the"` +
  `", the other one"`), while initial exact duplicates (`candidate == prefix`)
  and genuine longer-prefix echoes remain rejected.
- `sanitizeContinuationDetailed` reports normalized rejection and repair
  reasons such as `same_as_prefix`, `still_repeats_prefix`,
  `no_usable_suffix`, and `repeated_prefix_repaired` for AI diagnostics.
- When no provider is configured, local fallback continuation may be used.
- When a provider is configured but fails or returns unusable output,
  continuation rows stay empty instead of showing mock AI text.
- Provider-backed continuation is hard-blocked only by secret-like locked
  prefixes or raw input. Level 0 correction-protection input still clears local
  fallback continuation candidates when no provider is configured.

## Tests

- `PrefixContinuationEngineTests`
- `MVPAcceptanceTests`
- Provider failure and fallback tests in input-method coverage
