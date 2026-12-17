# InputSelectionHistoryRuntime

## Responsibility

`InputSelectionHistoryRuntime` owns the input-method session boundary for local
prefix-selection learning.

It trims selected candidate text, applies `TextProtection` guards to the selected
text and raw input, constructs the `candidateSelected` runtime event payload, and
keeps the in-process recent selection cache used by lexical profile refresh.
`InputLexicalCommitRuntime` composes this runtime with lexical profile refresh
and recent commit tracking.

## Boundaries

- Rime candidate selection, candidate-panel ordering, commit policy, and host
  marked-text writes stay in `InputControllerCoordinator` and adjacent input
  runtimes.
- Provider adapters must never receive the full selection log. They can receive
  only bounded lexical summaries produced by the AI lexical profile layer.

## Behavior Notes

- The runtime tracks only in-process `recentSelectionHistory` for lexical
  profile refreshes; the retired disk-backed `UserSelectionHistoryStore` and
  `flush()` hook have been removed.
- Protected selections and protected raw input are skipped before event
  construction or recent-cache updates.

## Tests

- `InputSelectionHistoryRuntimeTests`
- `InputControllerCoordinatorTests`
- `swift test`
