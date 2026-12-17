# CandidatePanelWindowController

`CandidatePanelWindowController` owns the candidate panel lifecycle used by the macOS input method bundle.
The default implementation creates an AppKit non-activating popup-level panel, and the controller routes rendering,
window operations, sizing, placement, and screen geometry through small internal seams so geometry behavior can
be tested without opening real AppKit windows.

Current behavior:

- renders `CandidatePanelState` through `CandidatePanelRenderer`, reusing
  `state.cachedRowList` built once during `CandidatePanelState.update` instead
  of rebuilding candidate rows again on every render pass
- measures and lays out rendered rows through `CandidatePanelLayoutEngine` before touching AppKit views
- updates content through `CandidatePanelContentRendering`; the AppKit implementation consumes `CandidatePanelLayoutPlan`
- creates and drives windows through `CandidatePanelWindowOperating`; the default implementation adapts `NSPanel`
- measures shortcut/text widths through `CandidatePanelTextMeasuring` using the same font choices as rendering
- centralizes candidate-panel visual metrics in `CandidatePanelAppearance`
- caches measured text widths in `CachingCandidatePanelTextMeasurer` using
  direct `String` / role keys bounded to 256 text / 64 shortcut entries (avoiding
  per-keystroke SHA-256 hashing overhead) and skips identical panel presentations
  to avoid repeated AppKit layout work during rapid async state updates
- includes current screen geometry in the presentation cache key and only uses the fast path while the panel is still ordered visible
- chooses horizontal layout for complete 4-6 candidate rows when they fit, otherwise switches to vertical layout
- computes final panel size, per-row text limits, visual-above/visual-below placement, and the screen-edge-avoiding origin before rendering rows
- consumes the rect chosen by `CandidateAnchorResolver`, including the safe screen fallback when host caret geometry is unavailable
- treats hidden candidate rows as non-selectable so arrow keys and numeric shortcuts do not act on invisible candidates
- clamps the panel to the visible frame of the caret's validated screen, compressing vertical row height and spacing on constrained screens without dropping selectable rows
- positions and sizes the panel atomically via `setFrame(_:display: false)` (instead of separate `setContentSize` + `setFrameOrigin` calls) before asking the content view to lay out fixed measured row constraints; row containers and labels opt into Auto Layout so candidate text remains visible in real windows
- resolves dynamic `NSColor`s (including `panelBorderColor()`'s `.withAlphaComponent`) and `.cgColor` strictly inside `effectiveAppearance.performAsCurrentDrawingAppearance` and refreshes border and selected-row layer colors in `viewDidChangeEffectiveAppearance()` and `viewDidMoveToWindow()`
- hides from composition reset, `hidePalettes`, input-controller close lifecycle, and layout-impossible states by calling `contentView.prepareForHide()` (incrementing `accessibilityRenderGeneration`, stopping active `NSProgressIndicator` animations, removing `stackView.arrangedSubviews`, and clearing `rowContainers`, `rowHitTargets`, `accessibilityRows`, hover, mouse-down, and scroll-paging state) and clearing both AppKit visibility and cached presentation state; `update` also resets stale `mouseDownSelection` and invalid `hoverSelection`
- receives candidate-panel changes as ordered `CandidatePanelFrame` values and records the latest applied presentation generation
- drops stale frames whose presentation generation is older than the latest applied frame, so an old visible frame cannot be replayed after a newer hidden frame
- emits privacy-safe panel diagnostics through `InputDebugDiagnostics`, including
  frame generation, visibility reason, anchor source, handled state, and
  window/layout elapsed timing, without logging candidate text or raw input
- uses a borderless non-activating AppKit panel at `.popUpMenu` window level, with all-spaces/full-screen auxiliary behavior, `isFloatingPanel`, `worksWhenModal`, and `hidesOnDeactivate = false`
- uses `NSVisualEffectView` `hudWindow` material, compact row sizing, system highlight selection, 0.5 pt separator border, continuous corners, and muted continuation/AI-status styling to stay close to macOS native input method candidate windows
- uses placement preference rather than elevated private window levels to keep Spotlight candidates above the search results overlay; ordinary apps keep automatic visual-below placement
- hit-tests visible rows so hover updates selection, mouse up commits the same selection as keyboard shortcuts, and disabled AI status rows do not react
- renders pending AI status rows with a fixed small indeterminate spinner
  accessory and no visible status text, reserving width in layout while keeping
  the row disabled, non-selectable, and accessible as `AI 状态，AI 推荐中`
- accumulates trackpad deltas and emits at most one PageUp/PageDown action from
  began through ended, ignores momentum, and applies a 120 ms cooldown to
  phase-less mouse-wheel paging (guarding `elapsed >= 0 && elapsed < wheelCooldown`
  so backward timestamp jumps do not suppress paging); non-precise line wheels page on any nonzero
  tick while precise phase-less deltas retain the jitter threshold
- exposes each visible row as an accessibility element; enabled candidates
  retain their real selection and forward VoiceOver press through the same
  commit handler as mouse-up only while their render generation is current,
  stale rows and disabled/status rows do not press, and selection notifications
  are posted (via `didOrderFront()` and subsequent updates) only when the panel
  is visible in a window and the selected row actually changed
- avoids preview text, section headers, and raw-input rows once correction candidates are available

Selection shortcuts:

- `1...9` commit visible prefix candidates
- `Tab` commits the first continuation for the locked first prefix
- `Option+1...9` commits continuation candidates for the locked first prefix

Screenshot QA:

- `CandidatePanelSnapshotTests` renders fixed AppKit examples for light horizontal, dark vertical, and AI-status layouts.
- Baselines are stored in `Tests/KnowTypeInputMethodTests/__Snapshots__/`.
- `KNOWTYPE_RECORD_SNAPSHOTS=1` refreshes baselines; default test runs compare PNG output and write actual/diff files only under a temporary directory on mismatch.
- `KNOWTYPE_PANEL_DEBUG=1` logs privacy-safe panel frame, window apply,
  layout, and stale-frame-drop metadata. Use `KNOWTYPE_PERF_DEBUG=1` to include
  panel timing in broad hot-path traces.
