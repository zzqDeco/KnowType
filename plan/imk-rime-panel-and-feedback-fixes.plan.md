# IMK Marked-Range Offsets, Rime Session Safety, and Candidate Panel Paging Fixes (#242)

Status: Delivered (Part of #239)

## Delivered Behavior

- **Shared `NSRange` / `CGRect` safety and `markedRange`-aware offsets**:
  - Added [`NSRangeSafety.swift`](../Sources/KnowTypeInputMethod/NSRangeSafety.swift) (`isValidNonNegativeRange`, `isValidCollapsedRange`, `safeEndLocation`, `safeOffsetEndLocation`, `safeInsertionStartLocation`, `CGRect.hasAllFiniteGeometry`) and wired it across `CandidateAnchorPolicy`, `CandidateAnchorResolver`, `InputControllerHostClientSeams`, `InputPunctuationContextResolver`, and `AIAcceptedFeedbackTracker`.
  - Captured `markedRangeBeforeInsertion` only when `recordsPunctuationContext && clearsOwnedMarkedText` (preserving PR #238's zero-IPC idle lifecycle and raw commit invariants) and updated `InputPunctuationContextResolver` so quote pairing stays aligned after marked-text commits and during active compositions.
  - Updated `AIAcceptedFeedbackTracker` with lock-first eligibility checks, `markedRange`-aware replacement commit verification, stranded paused-span cleanup when commits fall outside the tracked span, and single-lock atomic `cancel` / `flushPending` transitions guarded by a monotonic `flushGeneration`.
  - Updated `InputAIAcceptanceRuntime.generatedContinuationSlice` to use Unicode-safe `String.Index` matching and `utf16.distance`.
  - Updated `IMKInputControllerClientAdapter.characterBeforeCaret()` to preserve the single-call BMP read while decoding UTF-16 surrogate pairs (emoji, CJK Extension B) via a 2-unit read and rejecting lone lead surrogates.
- **Candidate panel paging, selection, publication, and window controller**:
  - Added row-aware `CandidatePanelPagingState` helpers so an AI slot row on page 0 expands page 0 by 1 without evicting prefix candidates; expanded adaptive `effectivePageSize` up to 9 when native Rime is active so native pages never split; routed visible digit shortcuts WYSIWYG through `selectVisiblePrefixCandidate`.
  - Fixed `CandidatePanelState.selectionAfterUpdate` to validate `preferredSelection` against the newly built `CandidatePanelViewModel` and made `clearModeStatusText()` hide the panel when no rows remain.
  - Preserved pending async `panelUpdateTask` content updates (such as AI `.ready`) while carrying forward local selection overrides and cleared mode-status flags across hover, local navigation, shortcut selection, and `applyCurrentFrame` in `InputCandidatePanelPublicationRuntime` (cancelling only when clearing mode status leaves no visible rows).
  - Added `prepareForHide()` to `CandidatePanelContentRendering` / `CandidatePanelContentView` to stop `activeSpinners` and reset hover/mouseDown/scroll state on hide; switched `CachingCandidatePanelTextMeasurer` to SHA-256 hashed keys bounded to 256 text / 64 shortcut entries; cleared symbol row `accessibilityLabel` in `CandidatePanelRowBuilder` so `CandidatePanelRenderer` emits page-local VoiceOver shortcut labels.
- **IMK coordinator, controller, key mapper, lifecycle, and support runtimes**:
  - Fixed native Rime result handling in `appendComposition` and `.deleteBackward` (syncing `rawBuffer`, forcing `rawRevision` increments on partial undo, and handling `.nativeEnded`); switched `commitSymbol` to native `.commitComposition` concatenating incremental partial commits; excluded `"` from Rime forwarding while syncing local single-quote parity when Rime emits curly single quotes.
  - Fixed `cancelComposition` for active text compositions, `Option+/` mid-composition raw commit before `.ascii` toggle, `.keyDown` `.hostShortcut`/`.ignored` cancel-and-passthrough (keeping `.keyUp` as a pure no-op), `.modeStatusClear` cancellation during `hidePalettes`/`deactivateServer`/`inputControllerWillClose` with 0 IPC, IMK candidate callbacks during active `SymbolComposition`, and idle Chinese full-width digit handling via `.append`.
  - Guarded `.flagsChanged` before reading `NSEvent.characters` in `KnowTypeInputController`; made `KnowTypePreferencesWindowController` a process-shared `@MainActor static var shared`; added numpad digit keyCodes, exact `[.option]` matching, and `Shift+Tab` / `\u{19}` exclusion in `InputKeyCommandMapper`.
  - Unconditionally cleared `ownedMarkedText` in `InputClientCompositionWriter.finishLifecycle`; cleared `trailingWork` on transport cancellation and reset superseded `trailingWork` FSM state to `.idle` in `InputAIRecommendationRuntime`; required `isSelectableRecommendation` for AI selection and `consumeOnlyWhenSnapshotChanges: true` at native page boundaries in `InputNativeCandidateNavigationRuntime`; removed the contradictory branch in `InputCommitDecisionRuntime`.
  - Scoped `LexicalProfileRuntime` observers per provider with weak references and cancelled `refreshTask` in `deinit`; prevented `UserSelectionHistoryPersistence` from overwriting history on non-`ENOENT` read errors; rejected empty and intra-batch overlapping segments and preserved trailing whitespace after passthrough segments in `CompositionBuffer`.
- **Rime engine and C bridge concurrency**:
  - Replaced mutable prewarm pointer transfer in `RimeConversionEngine.swift` with single-owner `PrewarmedSessionBox` and immutable `private let session: OpaquePointer`; made `NativeRimeSession.prewarm` return `Bool`; enforced direct child indentation when parsing `translator/dictionary` and `translator/user_dict`.
  - Added non-nested `ktb_rime_init_mutex` and `ktb_rime_sync_mutex` (`<pthread.h>`) in `KnowTypeRimeBridge.c`.
  - Added single-flight `inFlightSync` coalescing in `RimeMaintenanceService.syncUserDataIfIdle`.

## Verification

- `swift test --skip CandidatePanelSnapshotTests` (all targets: `KnowTypeCoreTests`, `KnowTypeProvidersTests`, `KnowTypeAITests`, `KnowTypeSettingsAppTests`, `KnowTypeInputMethodTests`, including +45 new Batch 3 regression tests, PR #238 zero-IPC lifecycle guards, and `InputHotPathPerformanceTests` / `InputMethodBundleInfoTests`).
- `git diff --check` clean with zero whitespace or conflict issues.

## Docs Absorbed By

- [`doc/interfaces.plan.md`](../doc/interfaces.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/NSRangeSafety.plan.md`](../doc/src/Sources/KnowTypeInputMethod/NSRangeSafety.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/InputControllerCoordinator.plan.md`](../doc/src/Sources/KnowTypeInputMethod/InputControllerCoordinator.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/InputController.plan.md`](../doc/src/Sources/KnowTypeInputMethod/InputController.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/InputControllerHostClientSeams.plan.md`](../doc/src/Sources/KnowTypeInputMethod/InputControllerHostClientSeams.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/InputPunctuationContextResolver.plan.md`](../doc/src/Sources/KnowTypeInputMethod/InputPunctuationContextResolver.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/InputAIAcceptanceRuntime.plan.md`](../doc/src/Sources/KnowTypeInputMethod/InputAIAcceptanceRuntime.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/CandidatePanelState.plan.md`](../doc/src/Sources/KnowTypeInputMethod/CandidatePanelState.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/CandidatePanelWindowController.plan.md`](../doc/src/Sources/KnowTypeInputMethod/CandidatePanelWindowController.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/InputCandidatePanelPublicationRuntime.plan.md`](../doc/src/Sources/KnowTypeInputMethod/InputCandidatePanelPublicationRuntime.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/InputKeyCommandMapper.plan.md`](../doc/src/Sources/KnowTypeInputMethod/InputKeyCommandMapper.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/KnowTypePreferencesWindowController.plan.md`](../doc/src/Sources/KnowTypeInputMethod/KnowTypePreferencesWindowController.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/LexicalProfileRuntime.plan.md`](../doc/src/Sources/KnowTypeInputMethod/LexicalProfileRuntime.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/UserSelectionHistoryStore.plan.md`](../doc/src/Sources/KnowTypeInputMethod/UserSelectionHistoryStore.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/CompositionBuffer.plan.md`](../doc/src/Sources/KnowTypeInputMethod/CompositionBuffer.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/RimeConversionEngine.plan.md`](../doc/src/Sources/KnowTypeInputMethod/RimeConversionEngine.plan.md)
- [`doc/src/Sources/KnowTypeInputMethod/RimeMaintenanceService.plan.md`](../doc/src/Sources/KnowTypeInputMethod/RimeMaintenanceService.plan.md)

## Retirement Criteria

- Retire this delivered record once the Batch 3 fixes (#242) have landed on `main` and release notes for the cycle are published; all ongoing invariants now live in `doc/interfaces.plan.md` and `doc/src/`.
