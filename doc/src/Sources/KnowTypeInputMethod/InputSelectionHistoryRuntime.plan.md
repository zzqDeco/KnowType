# InputSelectionHistoryRuntime

## Responsibility

`InputSelectionHistoryRuntime` owns the input-method session boundary for local
prefix-selection learning.

It trims selected candidate text, applies `TextProtection` guards to the selected
text and raw input, constructs the `candidateSelected` runtime event payload,
keeps the in-process recent selection cache used by lexical profile refresh, and
forwards accepted selections asynchronously to an optional
`InputControllerUserSelectionHistoryPersisting` boundary when configured.
`InputLexicalCommitRuntime` composes this runtime with lexical profile refresh
and recent commit tracking.

## Boundaries

- File format, directory creation, merge-with-disk behavior, and serial write
  ordering stay in `UserSelectionHistoryStore` and `UserSelectionHistoryPersistence`.
- Rime candidate selection, candidate-panel ordering, commit policy, and host
  marked-text writes stay in `InputControllerCoordinator` and adjacent input
  runtimes.
- Provider adapters must never receive the full selection log. They can receive
  only bounded lexical summaries produced by the AI lexical profile layer.

## Behavior Notes

- The runtime tracks only in-process `recentSelectionHistory` for lexical
  profile refreshes; it does not perform synchronous `loadHistory` disk reads on
  initialization.
- Protected selections and protected raw input are skipped before event
  construction, recent-cache updates, or optional persistence writes.
- `flush()` is a non-blocking no-op so controller deactivation and close hooks
  never stall the main thread on disk I/O for unused selection logs.

## Tests

- `InputSelectionHistoryRuntimeTests`
- `InputControllerCoordinatorTests`
- `swift test`
