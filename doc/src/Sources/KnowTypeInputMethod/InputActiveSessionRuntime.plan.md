# InputActiveSessionRuntime

## Responsibility

`InputActiveSessionRuntime` is the sole owner of active text or symbol
composition state. It exposes immutable snapshots and value-only transition
plans for the coordinator.

## Boundaries

- `ActiveInputSession` is exactly one of `none`, `text`, or `symbol`.
- Text state delegates storage mechanics to `InputCompositionStateRuntime`.
- Symbol state owns trigger, immutable candidates, selection, monotonic id,
  revision, page size, captured host identity/ranges, and the latest successful
  presentation revision, carrier, and host snapshot.
- The runtime does not call Rime, host clients, marked-text writers, panels, AI,
  learning stores, preferences, or diagnostics.

## Behavior Notes

- A symbol session cannot begin until text composition has completed. Text
  mutation helpers defensively clear any stale `symbolComposition` (with a
  debug-only `assertionFailure` when enabled) instead of trapping with
  `precondition`, so unexpected IMK callback interleaving cannot crash the
  release input-method daemon.
- Arrow and page navigation clamp while still returning an update plan; revision
  advances only when the selected index changes.
- Presentation acknowledgements update state only when composition id,
  revision, and host focus identity (`hostIdentity` and `bundleIdentifier`)
  still match. They do not advance the symbol revision.
- Repeating the same trigger cycles selection. Visible numbers select and
  commit; invalid numbers and other printable intents commit the current symbol
  and request one replay.
- Host shortcuts cancel and remain unhandled. `.ignored` keys preserve the
  active symbol composition and remain unhandled. Escape and Backspace cancel
  and are handled.
- Explicit commit lifecycle events commit. Click/focus lifecycle events commit
  only when the current host focus identity (`hostIdentity` and
  `bundleIdentifier`, tolerating async `selectedRange`/`markedRange` drift in
  browsers/Electron/IDEs) matches the latest successful post-write presentation
  snapshot, or the creation snapshot before the first presentation. Changed or
  missing host context, reset, close, and input-mode generation changes cancel.
- No transition plan contains host text, Provider data, or AI output.

## Tests

- `InputActiveSessionRuntimeTests`
- `InputControllerCoordinatorTests`
