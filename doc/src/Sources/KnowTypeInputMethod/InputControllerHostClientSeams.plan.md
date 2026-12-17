# InputControllerHostClientSeams

`InputControllerHostClientSeams` defines the internal protocols that make the IMK controller boundary unit-testable.

Current seams:

- `InputClientMarkedText` preserves the carrier type for IMK marked writes.
  Inline composition and compatibility placeholders are forwarded as
  `NSAttributedString` values with marked-text attributes; plain strings remain
  available only as an explicit carrier for tests or future narrow uses.
- `InputControllerClient` covers the host text client operations used by the
  input method: bundle id and optional client `processIdentifier` lookup (used
  to target client-PID Accessibility anchor queries before falling back to
  `frontmostApplication`), selected/marked ranges, geometry probes, marked text
  writes, commit insertion, and an optional character-before-caret query (including `characterBeforeCaret(at:)` so callers can reuse an already-read `selectedRange`).
- `InputControllerHost` covers operations owned by the IMK wrapper or AppKit host: current client lookup, fallback composition updates, ordered candidate-panel frame application, delayed main-queue candidate re-anchor scheduling, and immediate post-insert caret verification scheduling.
- Candidate-panel visibility uses a single `applyCandidatePanelFrame(_:locale:)`
  seam. Visible, hidden, layout-impossible, and stale-update frames keep their
  presentation generation across the host/AppKit boundary so the window layer
  can drop old frames that arrive after a newer hide.
- Candidate re-anchor and post-insert caret verification are intentionally separate host operations. Re-anchor may be delayed and stale-gated for panel placement; AI accepted-feedback verification must run on the next main-queue turn so a fast Delete after accepting AI text is not dropped as `delete_before_verified`.
- `IMKInputControllerClientAdapter` is the production adapter from
  `IMKTextInput` to `InputControllerClient`; it caches `bundleIdentifier` lazily
  per adapter instance under `NSLock`, forwards attributed marked
  payloads as attributed objects instead of flattening them to plain strings and
  validates `markedRange` via `NSRange.safeEndLocation`.
  For a collapsed known caret, `characterBeforeCaret()` keeps the single-call
  1-UTF16-unit read for BMP characters, performs a 2-unit read when the trailing
  UTF-16 code unit is a low surrogate (`0xDC00...0xDFFF`) so emoji and CJK
  Extension B characters decode intact, and rejects unpaired lead surrogates
  (`0xD800...0xDBFF`). The coordinator invokes this only for quote keys; period
  and ordinary keys never read document context.

The context seam returns only a `Character?`; diagnostics retain only its
privacy-safe classification and source. Raw surrounding text must not cross
into logs.

Provider adapters and product logic must not depend on these seams. They are only for the input-method host/client boundary.
