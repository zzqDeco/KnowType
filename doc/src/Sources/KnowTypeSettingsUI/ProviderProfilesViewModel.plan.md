# ProviderProfilesViewModel

`ProviderProfilesViewModel` is the `@MainActor` settings state owner for provider profile editing.

## Responsibilities

- Load provider profiles from `ProviderProfileStore`, seeding default profiles when the store is empty.
- Apply the provider-layer revision-aware retired-template model migration before publishing loaded profiles.
- Use `KnowTypeProviders.ProviderProfileTemplates` so settings defaults match IMK runtime defaults.
- Delegate draft validation, save-plan construction, stable secret naming, and transient connection-test configuration to `ProviderProfileEditingPolicy`.
- Manage full provider lifecycle: select, create, edit (including custom HTTP headers via `setDraftHeader`/`removeDraftHeader`), save, set default, explicitly clear API key (`clearAPIKey()`), delete (`deleteProfile(id:)` / `deleteSelectedProfile()`), and recover from load errors (`reloadProfiles()` / `resetToDefaultProfiles()`).
- Run strictly read-only connection tests for both draft and saved default profiles.

## Persistence Notes

- Load failures set `isPersistenceBlocked = true` and prevent mutations until recovered. Unlike the previous deadlock, the user can recover in-app via `reloadProfiles()` (after repairing the file) or `resetToDefaultProfiles()` (which backs up any corrupt `providers.v2.json` to `providers.v2.json.corrupt.<timestamp>.bak` with `0600` permissions before writing defaults).
- Optimistic revision checks (`transactProfiles(expectedRevision:)`) run on mutating operations (`saveDraft`, `setDefaultProfile`, `deleteProfile`, `clearAPIKey`). UI navigation (`selectProfile`, `createProfile`) and read-only connection tests (`testDraftConnection`, `testSavedProfileConnection`) never abort or discard results due to background baseline changes.
- On revision conflict during mutation, the ViewModel refreshes saved profiles from disk while preserving the user's current draft and surfacing a localized conflict message.
- Saving a new API key verifies baseline freshness, writes to the stable per-profile Keychain account `knowtype.provider.<profileID>.apiKey`, commits `providers.v2.json`, and best-effort deletes any superseded unreferenced legacy secret name (such as `.credential.<UUID>`).
- `clearAPIKey()` explicitly removes `secretName` from the saved profile and deletes the Keychain item if unreferenced by other profiles.
- `deleteProfile(id:)` removes a saved profile (or discards an unsaved draft), promotes the first remaining profile to default if the deleted profile was default, handles empty lists cleanly, and deletes its Keychain secret if unreferenced.
- `testSavedProfileConnection` is strictly read-only: it validates and tests the saved profile without writing `providers.v2.json` or mutating Keychain.
- `changeDraftKind(_:)` preserves base URL, model, timeout, headers, and saved secret when switching between compatible OpenAI kinds (`openAIChat` ↔ `openAIResponses`), restores the saved profile's fields when toggling back to `existingProfile.kind`, and resets to template defaults with `secretName = nil` for incompatible kinds without deleting Keychain items.
- Draft and saved connection statuses (`draftConnectionStatus`, `savedConnectionStatus`) are tracked independently with generation guards to ignore superseded async responses.
