# ProviderProfileEditingPolicy

## Responsibility

`ProviderProfileEditingPolicy` owns provider-profile editing rules that are not
SwiftUI state:

- Draft validation for display name, HTTP(S) base URL, model requirements,
  timeout, and custom HTTP template fields.
- Save-plan construction for updated profiles, default-provider exclusivity,
  stable per-profile Keychain secret names, and post-save draft state.
- Secret reuse rules across compatible protocol families (`openAIChat` ↔
  `openAIResponses`) and endpoint edits without silent Keychain deletion.
- Transient connection-test `ProviderConfiguration` construction without saving
  draft secrets.
- Identifying superseded legacy secret references so the ViewModel can clean up
  unreferenced old keys best-effort after a key update.

## Boundaries

- The policy does not own SwiftUI `@Published` state, profile selection,
  connection-test generation counters, or async stale-result gates; those remain
  in `ProviderProfilesViewModel`.
- The policy does not read or write provider JSON files directly. It returns a
  save plan and lets the ViewModel call `ProviderProfileStore`.
- The policy does not own Keychain implementation details. It only consumes the
  `SecretStore` protocol and a minimal secret resolver closure.
- Provider adapter request/response behavior belongs to `KnowTypeProviders`.

## Behavior Notes

- New or updated API keys use the stable per-profile account name
  `knowtype.provider.<profileID>.apiKey`.
- Existing saved profiles referencing legacy `.credential.<UUID>` or shared
  legacy secret names continue reading seamlessly on blank-key saves and
  connection tests. Updating the API key migrates the profile to
  `knowtype.provider.<profileID>.apiKey` and marks the superseded legacy
  reference for best-effort cleanup if unreferenced by other profiles.
- `canReuseExistingSecret` requires `requiresSecret(profile) || acceptsOptionalSecret(profile)` (skipping `.ollamaNative`) and permits retaining an existing saved secret across
  host, port, path, and compatible OpenAI protocol changes (`openAIChat` ↔
  `openAIResponses`) when the draft API key box is left blank.
- Switching to an incompatible protocol kind (for example OpenAI → Anthropic)
  does not reuse the old provider's key, and saving with a blank API key never
  silently deletes a Keychain secret. Keychain deletion happens only via explicit
  `clearAPIKey()`, `deleteProfile(id:)`, or post-update cleanup of a superseded
  legacy reference.
- Local OpenAI-compatible and Custom HTTP secrets are optional.
- `validate(_:)` enforces finite timeouts within `1...120` seconds, rejects
  placeholder Custom HTTP base URLs (`example.com` and `*.example.com`)
  uniformly, and validates custom HTTP headers (`validateHeaderRows` /
  `validateHeaders`) to reject blank keys with non-empty values, exact or
  case-insensitive duplicate keys, and CR/LF scalars in keys or values.
- At least one provider must remain default when saving an edit. Save-plan
  construction keeps only the saved profile marked default when the draft is
  default.

## Tests

- `ProviderProfileEditingPolicyTests`
- `ProviderProfilesViewModelTests`
