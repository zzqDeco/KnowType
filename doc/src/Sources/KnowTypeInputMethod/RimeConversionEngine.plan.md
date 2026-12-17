# RimeConversionEngine

## Responsibility

Owns KnowType's conversion-engine boundary for mature IME-style basic Chinese
input.

## Boundaries

- `RimeConversionEngine` owns the production base conversion path through a native `librime` session. When Rime is unavailable it reports a degraded raw-input snapshot without candidates.
- Engine initialization is cold-start read-only. It stores the native Rime
  configuration but does not create the `NativeRimeSession`, user data
  directory, or log directory until the first real `process(_:)` call.
- `RimeConversionEngine.prewarmNativeSession(configuration:)` is the explicit
  exception used after the IMK controller is live. It prewarms and caches a
  `NativeRimeSession` for the configuration so the first matching foreground
  `createForeground(configuration:...)` or `NativeRimeSession(configuration:)`
  claims and reuses the prewarmed session without calling `ktb_rime_session_create`
  again, while normal engine construction, `snapshot`, `activeSchemaID`,
  `isNativeActive`, and `reset()` remain read-only.
- Source-tree artifacts under `Vendor/Rime` require explicit `KNOWTYPE_RIME_ENABLED=1`; installed app bundles use bundled Frameworks/Resources automatically.
- xctest processes use temporary Rime user/log directories to avoid locking the user's live Rime DB.
- Explicit Rime environment paths expand leading `~` before URL conversion, so
  shell-friendly overrides resolve to the same filesystem locations as absolute
  paths; empty `KNOWTYPE_RIME_USER_DATA_DIR` / `KNOWTYPE_RIME_LOG_DIR` values
  are treated as `nil` and fall back to defaults.
- AI continuation, context memory, and prefix-lock behavior stay outside the
  base conversion session.

## Behavior Notes

- The native bridge follows the mature Squirrel pattern: process a key, consume
  commit text, then read context/candidates.
- `snapshot`, `activeSchemaID`, `isNativeActive`, and `reset()` must not force
  native session creation. This lets macOS prelaunch the IMK host without
  initializing Rime user data.
- With `KNOWTYPE_STARTUP_DEBUG=1`, first native session creation logs elapsed
  time, schema id, and success state without logging input text.
- With `KNOWTYPE_STARTUP_DEBUG=1`, native prewarm logs start/done events with
  elapsed time, schema id, and success state without logging input text.
- With `KNOWTYPE_PERF_DEBUG=1`, each native Rime `process(_:)` call logs a
  privacy-safe `native_rime_process` timing line with key kind, engine state,
  raw length, and handled state. It never logs the actual typed character,
  preedit text, candidate text, or commit text.
- Native session creation serializes entry into the C bridge because librime
  setup and the cached API handle are process-global, and `KnowTypeRimeBridge.c`
  serializes initialization, `sync_user_data`, and all `librime` session/context
  API calls (`create_session`, `destroy_session`, `process_key`, `copy_context`,
  `clear_composition`, selection/paging, options, and directory/schema queries)
  behind a single process-wide recursive POSIX mutex (`ktb_rime_api_mutex`
  initialized via `pthread_once`), so background `syncUserData()` cannot race
  with active typing on the main thread. The background prewarm returns `Bool`,
  uses a speculative creation slot, skips prewarm when foreground creation is
  already in progress, and stores the created session pointer in a single-owner
  `PrewarmedSessionBox` accessed only under the creation condition lock so every
  native session pointer (`private let session: OpaquePointer`) is destroyed at
  most once. Foreground lazy creation claims a cached prewarmed session when
  configurations match without calling `ktb_rime_session_create` again, and does
  not wait behind an active speculative prewarm for text/delete keys; if a first
  text key collides with prewarm it records `prewarm_busy`, keeps
  `canPreemptPendingNativePrewarm == true`, and falls back to raw input for that
  key. Commit and navigation keys (including Space via
  `InputCommitDecisionRuntime` and `commitComposition` when
  `canPreemptPendingNativePrewarm && !rawBuffer.isEmpty`) with existing raw input preempt and block for a
  native retry, claim the newly prewarmed session when configurations match, and
  replay the mirrored printable ASCII raw input—returning any accumulated
  non-empty `commitText` through `ensureNativeSession` and prepending it to
  `result.commitText` in `processWithoutTracing` (clearing the mirror when the
  replayed snapshot has no composition)—so real Chinese candidates commit
  instead of raw ASCII pinyin or dropped early commits (such as cold-start
  `ni1hao`). Directory creation for `userDataURL`/`logURL` runs only after
  `acquireCreationSlot` returns `.acquired`, and `releaseCreationSlot` clears
  `foregroundCreationRequested` when `.speculative` prewarm finishes so future
  prewarms are never stuck. Transient `createForeground` failures only suppress
  repeated retries within the current composition (`nativeSessionCreationFailedUntilReset`)
  and clear on `reset()`, so a transient failure never permanently bricks Rime
  for the rest of the controller lifetime.
- Native sessions initially select the configured schema, but
  `activeSchemaID` is read back from the live Rime session through
  `get_current_schema`/status so runtime schema switches feed the correct
  lexical-profile refresh and merge gates.
- The engine caches the desired process `InputModeSnapshot` without creating a
  native session. After schema selection, every new native session receives
  `ascii_mode`, `ascii_punct`, and `full_shape`; later process-generation
  changes update those options on the live session.
- Raw-bypass state is checked before native session creation. If a composition
  entered non-ASCII bypass before a native session existed, later ASCII or
  navigation keys continue through the raw-bypass path until reset and still do
  not create Rime user/log directories.
- Numeric selection maps displayed rows to Rime's current-page index before calling `select_candidate_on_current_page`.
- Current-page highlight changes call Rime's `highlight_candidate_on_current_page` so arrow movement and hover keep the engine context authoritative.
- `commitComposition` is exposed for IMK lifecycle commits and uses Rime's native composition commit when available.
- Native snapshots include Rime raw input and preedit; the coordinator uses preedit as marked text and syncs raw input after partial commits.
- Native suggestion snapshots expose current-page Rime candidates as prefix
  candidates only; they do not set `lockedPrefix` from the first unselected
  candidate and pass `protectedRanges: []` instead of running `TextProtection`
  regexes per candidate on every keystroke.
- Native snapshots copy only the current Rime menu page on the synchronous key path; full candidate-list iteration is intentionally absent from the bridge. When empty-text candidates are skipped, `NativeRimeSession.mapSnapshotCandidates` remaps `highlightedIndex` to the filtered array index while preserving each candidate's native `index`.
- Default unsynced `RimeUserDBTextSnapshotProvider.userDBTextSnapshot(schemaID:)`
  reads resolve the user data/sync directories and schema dictionary name directly
  from disk (`installation.yaml` and `<schemaID>.schema.yaml`, matching only
  direct child `dictionary:`/`user_dict:` keys under `translator:` via tracked
  indentation) without creating or destroying a `NativeRimeSession`; `RimeUserDBSnapshotLocator.findUserDBTextSnapshot` returns immediately on the first direct regular-file match, prefetches resource keys (`isRegularFileKey`, `isDirectoryKey`, `contentModificationDateKey`), skips non-regular files and already-visited roots, and returns the best match after the first root containing candidates (also exposed via `RimeUserDBTextSnapshotLocating` for cache invalidation in `LexicalProfileRuntime`). It never
  parses `.ldb` files, and is not called from the synchronous key path. Only
  `syncedUserDBTextSnapshot(schemaID:)` (or injected test session factories)
  creates a session to invoke `sync_user_data`.
- `sync_user_data` is no longer part of the default snapshot read. Default
  userdb reads inspect existing exported `*.userdb.txt` snapshots without
  mutating Rime state.
- Explicit segment-candidate selection is retired from the production IMK path.
- The SwiftPM target does not link to librime at build time; `KnowTypeRimeBridge`
  loads `librime.1.dylib` dynamically.
- The bridge requires `rime_get_api_stdbool`; it does not fall back to the
  non-`stdbool` ABI because the local context/status structs use bool fields.
- Calls into versioned Rime API tail members, such as current-page candidate
  selection, highlight changes, composition commit, raw input, current schema,
  and page changes, must check `data_size` before reading the mirrored function
  pointer.
- Session option get/set bridge calls guard both `data_size` and null function
  pointers. Older librime APIs return unavailable without dereferencing missing
  `set_option` or `get_option` members.
- Sync/user-data directory bridge calls also guard versioned API members before
  dereferencing function pointers and return fallback errors when unavailable.
- The C bridge treats `commit_composition`, `highlight_candidate_on_current_page`,
  `select_candidate_on_current_page`, `get_input`, `get_current_schema`, and
  `change_page` as versioned API members; missing members must return
  `false`/empty snapshots or fall back to status/configured values instead of
  dereferencing beyond the runtime ABI.
- Reset clears the native composition instead of tearing down the process-global
  Rime runtime.
- Non-ASCII composition text bypasses the native session until reset and keeps raw input without producing local fallback candidates, preventing Rime's ASCII key API from silently diverging from the coordinator raw buffer.
- While native Rime is active, the Swift engine mirrors text/delete edits so a
  later non-ASCII bypass can preserve the existing raw preedit without invoking
  the retired local converter, and replays only printable ASCII scalars
  (`0x20...0x7e`) when a deferred session attaches.
- When a host librime ABI does not expose `get_input`, handled native actions
  that can change composition text (`Space`, candidate selection, and
  composition commit) rebuild the raw-input mirror from Rime preedit instead of
  reusing a stale mirror. Highlight and page-only actions preserve the existing
  mirror because they do not edit composition text.
- Runtime lexicon reload no longer initializes or replaces the production conversion engine.

## Tests

- `RimeConversionEngineTests`
- `InputControllerCoordinatorTests`
- `swift test`
