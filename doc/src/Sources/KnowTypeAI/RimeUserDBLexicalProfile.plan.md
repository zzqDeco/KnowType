# RimeUserDBLexicalProfile

## Responsibility

Maintains the AI lexical profile boundary between Rime's persisted user
frequency data and provider context documents.

## Boundaries

- Parses Rime sync text exports shaped as standard
  `code<TAB>text<TAB>c=... d=... t=...` rows and keeps compatibility with the
  older `text<TAB>code<TAB>frequency` fixture format used by tests. Rejects
  non-finite or non-positive frequencies, trims only `\r`/`\n` (never `\t`)
  before TSV splitting, and applies the `looksLikeRimeCode` penalty only to
  column 0 so lowercase English phrases in column 1 are retained.
- Metadata rows select the lexical text column by identifying ASCII Rime code
  columns, avoiding code strings in `LEXICAL_PROFILE.md` when row order differs.
- Does not read Rime `.ldb` files or retain complete userdb exports.
- Persists canonical profile JSON under Application Support and a readable
  `~/.knowtype/LEXICAL_PROFILE.md` mirror.
- `LexicalProfileStore` initializes lazily (zero `flock` or disk I/O on startup),
  serves lock-free `FileStatStamp`-validated reads (`currentProfile()`,
  `currentSnapshot()`, `reloadFromDisk()`) bounded by `readBoundedData` (8 MiB)
  so external edits or deletions invalidate the cached profile and a monotonic
  `stateGeneration: UInt64` prevents stale reads from overwriting newer saves,
  and publishes updates through simple atomic `0600` writes
  (`secureAtomicWrite` temp file -> POSIX `rename(2)`) inside
  `saveIfCurrent(_:shouldCommit:)` without two-phase `.bak` staging/rollback
  transactions.
- Carries the Rime schema id with the persisted profile; the input method merges
  persisted terms into AI requests only when it matches the active schema.
- Filters protected text, technical-only tokens, paths, URLs, and numeric-only
  rows before terms can enter provider context.

## Tests

- `LexicalProfileStoreTests`
- `AIRecommendationRuntimeTests`
- `InputControllerCoordinatorTests`
