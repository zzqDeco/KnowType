# LexicalContext

## Responsibility

`LexicalContextBuilder` creates the bounded lexical and tone summary that can
be attached to real-time AI recommendation requests after the input-method
schedule policy says the request is eligible.

## Boundaries

- It summarizes recent commits, recent selection history, accepted-AI summaries,
  and Rime userdb terms. It does not read the active Rime session, AppKit host
  state, provider credentials, or candidate panel state.
- Input-method callers should not construct lexical context for schedule-skip
  paths such as short raw input, disabled cloud continuation, partial
  composition, or no provider.

## Behavior Notes

- Sanitization (`sanitizedProfileText` and `sanitizedAcceptedProfileText`)
  filters secrets (`TextProtection.containsSecretLikeContent`), pure numbers,
  emails, URLs/file paths, and protected prefixes while retaining valid English
  words and technical tokens such as `Swift`, `FastAPI`, `macOS`, `KnowType`,
  `JSON`, `API`, `camelCase`, and `snake_case`.
- Repeated sanitization checks use cached regular expressions rather than
  compiling regexes on every key event.
- Accepted-AI summary terms are canonical when the same text also appears in
  current recent commits.
- `LexicalContextSnapshot.renderMarkdown` enforces a hard UTF-8 byte cap of
  `AIRequestBudget.lexical` (6,144 bytes), trimming lower-priority items and
  truncating oversized entries on Swift grapheme cluster boundaries so
  multi-byte Chinese and emoji context never trips provider request budget
  rejection.

## Tests

- `LexicalProfileStoreTests`
- `InputAIRecommendationRuntimeTests`
- `InputControllerCoordinatorTests`
- `InputHotPathPerformanceTests`
- `swift test`
