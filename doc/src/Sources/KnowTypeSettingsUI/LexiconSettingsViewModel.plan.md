# LexiconSettingsViewModel

`LexiconSettingsViewModel` is the `@MainActor` SwiftUI settings model for local lexicon directory status.

- Initialization is completely lazy: `init` performs zero synchronous filesystem scanning or TSV/JSON parsing.
- `refresh()` and `refreshIfNeeded()` run directory scanning and `TraditionalInputLexiconFileSource` parsing off the main actor via `Task.detached(priority: .utility)`, with a generation counter and task cancellation handler to drop stale results (matching `InstallationDiagnosticsViewModel`).
- It reports directories resolved by `TraditionalInputLexiconDirectoryResolver`, loaded entry counts, resource file counts, installed `*.metadata.json` pack records, and typed diagnostics.
- Missing directories are shown as missing and are not treated as errors.
- `createMissingDirectories()`, `createSampleLexiconResource()`, and `installRecommendedLexiconPack(force:)` are async actions that perform the requested filesystem operation and refresh status afterward; `installRecommendedLexiconPack` includes a reentrancy guard (`guard !isInstallingRecommendedPack else { return false }`).

The model does not import the input-method frontend. It depends on `KnowTypeCore` so settings status uses the same JSON/TSV parser as the runtime input engine.
