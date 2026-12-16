# ProviderProfilesViewModel

`ProviderProfilesViewModel` is the `@MainActor` settings state owner for provider profile editing.

## Responsibilities

- Load provider profiles from `ProviderProfileStore`, seeding default profiles only when `isUninitializedEmpty` (`revision == 0 && profiles.isEmpty`) and preserving explicitly emptied stores (`revision > 0 && profiles.isEmpty`) across reload, reopen, and conflict refresh.
- Apply the provider-layer revision-aware retired-template model migration before publishing loaded profiles.
- Use `KnowTypeProviders.ProviderProfileTemplates` so settings defaults match IMK runtime defaults.
- Delegate draft validation, save-plan construction, stable secret naming, and transient connection-test configuration to `ProviderProfileEditingPolicy`.
- Manage full provider lifecycle: select, create, edit (including custom HTTP headers via `setDraftHeader`/`removeDraftHeader`), save, set default, explicitly clear API key (`clearAPIKey()`), delete (`deleteProfile(id:)` / `deleteSelectedProfile()`), and recover from load errors (`reloadProfiles()` / `resetToDefaultProfiles()`).
- Run strictly read-only connection tests for both draft and saved default profiles.

## Persistence Notes

- Load failures set `isPersistenceBlocked = true` and prevent mutations until recovered. Unlike the previous deadlock, the user can recover in-app via `reloadProfiles()` (after repairing the file) or `resetToDefaultProfiles()` (which passes `minimumRevision: file.revision` into `backupCorruptFileAndReset`, backs up any corrupt `providers.v2.json` to `providers.v2.json.corrupt.<timestamp>.bak` with `0600` permissions, and writes defaults at a strictly monotonic revision).
- Optimistic revision checks (`transactProfiles(expectedRevision:)`) run on mutating operations (`saveDraft`, `setDefaultProfile`, `deleteProfile`, `clearAPIKey`). UI navigation (`selectProfile`, `createProfile`) and read-only connection tests (`testDraftConnection`, `testSavedProfileConnection`) never abort or discard results due to background baseline changes.
- On revision conflict during mutation, the ViewModel refreshes saved profiles from disk while preserving the user's current draft and surfacing a localized conflict message.
- Saving a new API key executes baseline verification, reads the previous value at the stable per-profile Keychain account `knowtype.provider.<profileID>.apiKey`, writes the new value, and commits `providers.v2.json` inside `profileStore.transactProfiles(expectedRevision:_:onCommitFailure:)` (serialized under `FileProviderProfileStore`'s exclusive `flock`). If metadata commit fails, `onCommitFailure` restores the previous Keychain value (or deletes the newly written key if none existed) before the lock is released. Unreferenced secret cleanup (`saveDraft` legacy-key migration, `clearAPIKey()`, `deleteProfile(id:)`) delegates to `profileStore.deleteSecretIfUnreferenced(_:from:)`, which re-checks the latest persisted profiles under the same exclusive lock so a concurrent replacement key write is never deleted.
- `clearAPIKey()` explicitly removes `secretName` from the saved profile and deletes the Keychain item if unreferenced by other profiles.
- `deleteProfile(id:)` removes a saved profile (or discards an unsaved draft), promotes the first remaining profile to default if the deleted profile was default, handles empty lists cleanly, and deletes its Keychain secret if unreferenced.
- `testSavedProfileConnection` is strictly read-only: it acquires `profileStore.withSharedLock` to read the latest persisted profile and resolve its Keychain credential via `ProviderProfileResolver` under the same shared lock without writing `providers.v2.json` or mutating Keychain (failing cleanly if the target profile was deleted externally).
- `testDraftConnection` resolves stored Keychain secrets (when `draft.apiKey` is blank) inside `profileStore.withSharedLock` and verifies that the persisted profile still exists, owns the same `secretName`, has a compatible protocol kind, and keeps the same `scheme://host:port` origin as loaded — preventing a concurrently replaced endpoint's Keychain credential from being sent to a stale endpoint while still allowing unrelated edits to other profiles.
- `changeDraftKind(_:)` preserves base URL, model, timeout, headers, and saved secret when switching between compatible OpenAI kinds (`openAIChat` ↔ `openAIResponses`), restores the saved profile's fields when toggling back to `existingProfile.kind`, and resets to template defaults with `secretName = nil` for incompatible kinds without deleting Keychain items.
- Draft and saved connection statuses (`draftConnectionStatus`, `savedConnectionStatus`) are tracked independently with generation guards to ignore superseded async responses.
