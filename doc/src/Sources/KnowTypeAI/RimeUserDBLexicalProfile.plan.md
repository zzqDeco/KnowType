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
- Stages JSON/Markdown writes and rollback backups as private `0600` temporary
  files via `AIStoragePrimitives`; conditional commits serialize `shouldCommit`,
  `publish`, `atomicRename` rollback, and in-memory `profile` updates under
  `withLexicalProfileFileLock` -> `LexicalProfileStore.lock`, while `init` and
  `reloadFromDisk()` use read-only `withExistingLexicalProfileFileLock`.
- Carries the Rime schema id with the persisted profile; the input method merges
  persisted terms into AI requests only when it matches the active schema.
- Filters protected text, technical-only tokens, paths, URLs, and numeric-only
  rows before terms can enter provider context.

## Tests

- `LexicalProfileStoreTests`
- `AIRecommendationRuntimeTests`
- `InputControllerCoordinatorTests`
