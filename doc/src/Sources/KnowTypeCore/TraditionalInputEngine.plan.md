# TraditionalInputEngine

`TraditionalInputEngine` is the clean-room local Chinese input path for KnowType MVP.

- It decodes a license-clean bundled MVP lexicon through pinyin tokenization, compact pinyin segmentation, light typo normalization, and candidate scoring.
- Compact input now uses a pinyin lattice rather than a single hard-coded path, so inputs such as `nishi`, `nishishei`, `xianz`, `niw`, `wsm`, `xiansh`, `zhongguoren`, and `woxiangqukan` can resolve without spaces.
- It supports standalone syllable candidates such as `ni -> 你/尼/呢/...` and trailing partial syllables such as `nih -> 你好` while still keeping `ni` character alternatives in the candidate pool.
- Complete syllables are not split into initial-only partial paths during compact segmentation; `fang` stays a current syllable candidate instead of becoming unrelated phrase fragments.
- It preserves technical and code-like tokens through `TextProtection` instead of forcing them into Chinese.
- Its capitalized-pinyin passthrough is configurable so English-name preservation can remain on for English and mixed contexts while `zh-CN` composition can decode sentence-initial pinyin such as `Wo`. When `preserveCapitalizedPinyin` is enabled, capitalized ASCII words (such as `Shanghai`, `Alice`, `Nina`, or `Xiang`) stay unsplit as whole passthrough tokens rather than being compact-segmented into partial pinyin fragments.
- It exposes a table-driven scheme hook; v1 includes a minimal Xiaohe double-pinyin mapping for the supported smoke tests.
- It returns multiple prefix candidates for ambiguous entries such as `fangan`, so the candidate panel can behave like a traditional input method before AI continuation appears.
- It attaches raw input ranges and candidate segments to outputs, allowing the input-method frontend to apply only `ni -> 你` inside `nishishei` while keeping the rest of the raw buffer composing.
- `segmentCandidates(for:activeRange:)` preserves untrimmed `rawInput` offsets (including leading whitespace) and strictly requires `activeRange.contains(rawRange)` so candidates cannot escape the active span.
- It includes deterministic seed entries for common initial abbreviations such as `sm -> 什么`, `zmb -> 怎么办`, and `wsm -> 为什么`; these remain local engine behavior rather than cloud fallback.
- Spaced multi-component input runs compact segmentation per component (accepting lexicon-decodable full-syllable splits, lexicon-decodable final-component trailing partials, and lexicon-backed all-initial abbreviations) with single-token fallback (and a whole-input single-token retry if compact paths yield no candidates) so mixed sentences like `zhege API latency youdian gao`, `wo like`, `wo line`, `wo linux`, `ni xianz`, and `wo nishishei` all decode cleanly.
- It routes lexicon lookup through a private `LexiconIndex` that owns exact phrase lookup, duplicate-key merging, length buckets, confidence-sorted first-token and first-character buckets, known input tokens, max phrase length, and partial-match caps.
- Interactive callers can pass `TraditionalInputQueryOptions.interactive` to cap tokenization paths, recursive parse states, emitted candidates, segment candidates, and partial-match fanout.
- Partial first-token lookup uses pre-sorted first-character buckets ordered by descending entry confidence instead of alphabetical key traversal, preventing high-confidence candidates from being truncated behind lower-priority buckets.
- It accepts public `TraditionalInputLexiconEntry` values at initialization time, normalizes their pinyin tokens, ignores malformed empty rows, and folds them into the same private index as the bundled seed lexicon.
- Injected lexicon entries affect both spaced input and compact segmentation because known input tokens are resolved per engine instance.
- It exposes `PinyinInputAnalysis` so correction policy can ask the engine whether an input is pinyin-shaped, already covered locally, or only suitable for provider fallback.
- Recursive `parse` checks terminal boundaries and `memo[index]` hits before consuming parse budget, hoists `tails` recursion per `(index, length)` outside output loops, and avoids caching partial results into `memo` if budget is exhausted or the task is cancelled.
