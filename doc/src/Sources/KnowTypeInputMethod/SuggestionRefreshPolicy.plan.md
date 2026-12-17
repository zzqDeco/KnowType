# SuggestionRefreshPolicy

## Responsibility

`SuggestionRefreshPolicy` decides when the input method should refresh
suggestions in response to input, settings, or async runtime changes.

## Boundaries

- It chooses refresh timing; Rime conversion and prefix-locked continuation
  behavior stay in their dedicated engines.

## Behavior Notes

- Pending provider-backed suggestions should not block local marked-text
  publication.

## Tests

- `SuggestionRefreshPolicyTests`
- `InputControllerCoordinatorTests`
