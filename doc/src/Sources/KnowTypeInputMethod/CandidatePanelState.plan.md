# CandidatePanelState

## Responsibility

`CandidatePanelState` tracks selection, paging, and shortcut state for the
candidate panel.

## Boundaries

- It is UI state, not correction or provider logic.
- Candidate row ordering and selection identity come from
  `CandidatePanelRowBuilder`.
- Rendering, labels, layout, and AppKit drawing stay outside this type.

## Behavior Notes

- `CandidatePanelState.update` builds `CandidatePanelRowList` once and caches it
  as `cachedRowList` so navigation, shortcut lookup, publication traces, and
  `CandidatePanelRenderer.render` reuse the same built rows without rebuilding
  them multiple times per keystroke.
- Numeric shortcuts are page-local for visible rows.
- Page-local numeric shortcut eligibility is derived from the shared row model,
  not reimplemented in state.
- Commit-only preedit is stored in the view model and can make the panel
  visible, but it has no `CandidatePanelSelection`, no numeric shortcut, and no
  raw-input fallback selection. This includes the current symbol preview while
  a commit-only `SymbolComposition` owns the placeholder marked range.
- Mode-status rows are fixed disabled rows. They may make the panel visible
  while no composition is active, but they never become selection targets;
  clearing the mode-status text hides the panel when no other rows remain.
- Row-aware `CandidatePanelPagingState` helpers (`pageCount(in:)`,
  `visibleRange(in:)`, `pageIndex(forRowIndex:in:)`) expand page 0 by one slot
  when a leading AI recommendation row is present so prefix candidates are never
  evicted onto page 1.
- `selectionAfterUpdate` validates `preferredSelection` against the newly built
  `CandidatePanelViewModel` rather than the prior window state.
- Symbol-candidate rows are a render projection of `SymbolComposition`.
  Selection truth, revision, paging, and number-shortcut resolution stay in
  `InputActiveSessionRuntime`; panel state must not become a second owner.
- Disabled AI status rows are visible rows but have no selection identity, no
  numeric shortcut, and are skipped by keyboard and mouse selection.
- `selectVisibleRow` is the shared path for hover/click selection and only
  accepts enabled rows on the current page.
- PageDown and PageUp preserve the selected row's visible offset on the target
  page and clamp on short final pages.
- Adaptive horizontal mode caps the effective visible row count separately from
  vertical-list mode.

## Tests

- `CandidatePanelStateTests`
- `CandidatePanelRowBuilderTests`
- `CandidatePanelRendererTests`
- `InputKeyCommandMapperTests`
