# CandidateAnchorResolver

`CandidateAnchorResolver` owns candidate-window geometry resolution for IMK clients.

Current behavior:

- validates candidate anchor rects before the panel consumes them
- accepts zero-width caret rects when height and screen intersection are valid
- accepts valid on-screen zero-height caret rects by supplying a fallback caret
  height (`18` pt), while still rejecting the `CGRect.zero` sentinel,
  non-finite rects, and offscreen rects
- normalizes negative-width or negative-height rects before validation
- resolves anchors in this order: at most four marked/selected `firstRect`
  requests, same-composition/app/screen cache whenever that cached screen is
  currently attached (including multi-monitor setups), at most four strategic
  IMK-inline line-height requests, throttled Accessibility focused range
  (querying client PID first, then matching bundle-identifier running app PIDs,
  before falling back to `frontmostApplication`), an otherwise valid deferred
  scoped cache, and safe screen fallback
- in `CandidateAnchorCoordinateConverter.appKitRect(fromAccessibilityRect:screens:)`, standardizes the incoming Accessibility rect and rejects `CGRect.zero` sentinel rects (plus null/infinite/non-finite rects) before Y-flipping against the menu-bar screen top, preventing `.zero` from snapping the panel to the top-left corner
- sets a `0.05` s `AXUIElementSetMessagingTimeout` on both `appElement` and `focusedAXElement`, snapshots `screens` once per `resolve()` (computing `client.processIdentifier` lazily only when AX fallback is reached), caches `perfDebugEnabled` alongside `traceEnabled`, and evaluates `rejectionReason` once per candidate rect
- clamps marked and selection endpoints to valid IMK inline-session indexes and
  does not perform per-character backtracking
- scopes the last usable anchor to the same composition id, bundle id, screen id, and short age window
- attempts Accessibility at most once per resolve and throttles the same
  composition/app scope for 100 ms from a monotonic timestamp captured at the
  actual Accessibility gate
- uses a stable safe point inside the screen visible frame when host geometry is temporarily unavailable
- uses `KNOWTYPE_ANCHOR_DEBUG=1` to trace accepted and rejected anchor sources
  through `InputDebugDiagnostics`, including probe count, source, composition
  id, bundle id, handled state, and rejection reason without logging raw
  geometry or user text

Accessibility fallback is optional. It only runs when macOS already trusts the process for accessibility access; it does not request permissions during typing.
