# KnowTypeInputSourceTool

`KnowTypeInputSourceTool` builds the `knowtype-inputsource-tool` executable used by diagnostics, install/rollback registration, provider-storage maintenance, and scoped Text Input Source cleanup.

The current registration model is a mode-enabled input method with one visible user mode:

- parent input method / IMK server identity: `com.knowtype.inputmethod.KnowType`
- active user-selectable input mode: `com.knowtype.inputmethod.KnowType.Hans`
- legacy cleanup mode: `com.knowtype.inputmethod.KnowType.Mode`

The helper owns explicit debug TIS calls for:

- `status`: emit read-only key/value TIS status and persisted HIToolbox selected/enabled preference status for diagnostics, reading `com.apple.HIToolbox` and `com.apple.inputsources` once per invocation via `InputSourcePreferenceSnapshot`. `inputSource.*` describes the visible `.Hans` mode; parent fields describe the non-selectable anchor, and `legacy.mode.count` reports stale `.Mode` session-cache rows separately.
- `switch-away`: moves the active input source away from KnowType before app bundle replacement without starting the installed host, waits for the fallback source to settle when `TISSelectInputSource` succeeds, synchronizes `cfprefsd`, and safely removes KnowType rows from HIToolbox `AppleSelectedInputSources` via `KnowTypePreferencePlistSupport` so stale selected preferences do not relaunch the host and `AppleSelectedInputSources` is never written empty (`[]`).
- `inspect-preferences`: read local Text Input Source preference arrays and report duplicate KnowType rows without mutating protected system preference domains.
- `repair-preferences`: explicit local development fallback used by install, rollback, uninstall, and `scripts/repair-inputmethod-selection.sh`. Before writing, it synchronizes `cfprefsd` and loads existing plists fail-closed through `KnowTypePreferencePlistSupport`, refusing to overwrite unreadable/corrupt plists, refusing to synthesize a missing `com.apple.HIToolbox.plist` from an empty dictionary (`com.apple.inputsources` may still be created when absent), and refusing to write an empty `AppleSelectedInputSources`. It removes stale `.Mode` and parent-only selected/history rows, restores enabled parent anchor plus `.Hans` mode when `--add-active` is used, and keeps selected/history pointed only at `.Hans`. `--remove-parent-anchor` is retained for uninstall cleanup after the bundle has been removed.
- `bootstrap --path ... [--legacy-mode-id ...] [--select] [--require-selected]`: registers the installed bundle URL, enables the best parent anchor and visible `.Hans` records through TIS, disables any passed legacy modes (`bootstrap.legacy.disabled`), skips direct enabled-preference writes, and optionally requests helper-local selection of the best select-capable `.Hans` record. Selection remains best-effort unless `--require-selected` is explicit.
- `purge-legacy --path ...`: disables all enabled matching stale `.Mode` TIS records, posts `kTISNotifyEnabledKeyboardInputSourcesChanged` when any source is disabled, and unregisters stale LaunchServices records outside the installed path. `disable` likewise disables only currently enabled bundle records (`kTISPropertyInputSourceIsEnabled`) and posts `kTISNotifyEnabledKeyboardInputSourcesChanged` when `disabledCount > 0`.
- `register --path ... [--select]`: compatibility alias for the bootstrap path.
- `select [--require-selected]`: debug-only helper-local selection. Failures exit with `ExitCode.failure.rawValue` (`1`) instead of raw 8-bit-truncated `OSStatus` codes.
- `migrate-provider-profiles`: run the generation-2 provider profile migration.
- `rollback-provider-profile-migration --expected-revision ...`: roll back only
  the exact migration revision recorded by the installer.
- `downgrade-provider-profiles`: transactionally publish schema-v1 metadata
  before restoring a pre-v2 input-method bundle.

Low-level TIS source lookup, source property reads, source dedupe, activation/selection ordering, notification posting, wait helpers, and LaunchServices stale-record cleanup are delegated to `KnowTypeInputSourceSupport`. This executable owns command parsing, stdout/stderr key/value compatibility, scoped preference repair, and command exit semantics; it should not reimplement the shared TIS or LaunchServices primitives locally.

Scripts should call this helper instead of inline `swift -` snippets or the
installed app's main executable for diagnostics, registration, provider-storage
maintenance, and scoped preference cleanup. Install, rollback, and repair are
helper-only so they cannot be terminated by IMK launch policy.
Manual selection still goes through `scripts/select-inputmethod.sh`, which
resolves this helper and runs `bootstrap --select`. The helper
deliberately labels selection verification as helper-local because another app
or the menu bar can keep its own current input source until the user activates
that app and selects KnowType.

The implementation follows the mature IMK boundary that registration and enablement go through `TISRegisterInputSource` and `TISEnableInputSource`, while user-facing selection remains an explicit preflight before real typing. The helper reads protected input-source preference arrays for diagnostics, and only explicit repair commands write scoped KnowType rows.

This executable is install/debug plumbing only. It may call the shared
provider-storage command surface, but it must not contain correction, candidate
ranking, provider transport, or AI continuation logic.
