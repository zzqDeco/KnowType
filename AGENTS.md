# AGENTS.md

Guidance for coding agents working in KnowType.

## Project Overview

KnowType is a macOS Chinese/English input method with AI-assisted continuation.

- Language: Swift 6 (`swift-tools-version: 6.0` for macOS 15 CI compatibility; local Xcode Swift 6.2 supported)
- Core package: Swift Package Manager
- Input method host: AppKit + InputMethodKit
- Candidate UI: custom AppKit panel
- Settings app: SwiftUI

The product rule is strict: correction may refine the prefix, but continuation must never rewrite the locked prefix. The input method does not provide a locked-prefix rewrite action.

## Commands

```bash
swift build
swift test
```

For documentation-only changes, run at least:

```bash
git diff --check
```

## Architecture

- `Sources/KnowTypeCore/`: product models, runtime/mode preferences, text protection, prefix-locked continuation.
- `Sources/KnowTypeProviders/`: provider configuration, HTTP client abstraction, structured response normalization, and protocol adapters.
- `Sources/KnowTypeAI/`: real-time AI recommendation runtime, context memory digest, accepted learning/feedback, lexical profiles, and unified read-only installation diagnostics (`InstallationDiagnosticsSnapshot`).
- `Sources/KnowTypeInputMethod/`: IMK controller, Rime conversion bridge, input actions, candidate state, candidate panel, and key behavior.
- `Sources/KnowTypeInputMethodApp/`: local input method app entry point.
- `Sources/KnowTypeSettingsUI/`: shared SwiftUI settings and provider profile editing.
- `Sources/KnowTypeSettingsApp/`: standalone settings app host.
- `Sources/KnowTypeDiagnosticsTool/`: read-only CLI wrapper for `InstallationDiagnosticsSnapshot`.
- `Sources/KnowTypeInputSourceTool/`: TIS registration, preference repair, and provider-storage migration CLI.
- `Sources/KnowTypeAcceptedLearningTool/`: CLI for accepted-learning status, rebuild, and clear operations.
- `Tests/`: unit tests for product behavior, providers, and input-method logic.

## Provider Rules

Every provider adapter must normalize into `LLMResponse`.

Do not leak provider-specific response shapes into `KnowTypeCore` or `KnowTypeInputMethod`.

Continuation prompts must ask for continuation text only. The client must still sanitize responses because providers may return full sentences.

## Branching

- `main` is the only ongoing development branch (`dev` is retired).
- Topic branches cut from `main` and merge into `main` via PR (squash or rebase, with required `Swift build and test` CI):
  - `feat/<desc>` (or `feature/<desc>`)
  - `fix/<desc>`
  - `docs/<desc>`
  - `refactor/<desc>`
  - `test/<desc>`
  - `chore/<desc>`
- `release/vX.Y.Z` branches are permanent, immutable release archives cut directly from `main` after bumping `CFBundleShortVersionString` in `Resources/InputMethod/Info.plist` via a PR to `main`. Pushing a new `release/vX.Y.Z` branch triggers `.github/workflows/release.yml`, which validates exact `main` and plist parity, builds/tests/packages, creates the permanent annotated `vX.Y.Z` tag, and publishes the GitHub Release. Never delete or rewrite a published release branch or tag; fixes require a new version.

## Commits

Use Conventional Commits:

```text
<type>(<scope>): <subject>
```

Common scopes:

- `core`
- `providers`
- `input-method`
- `settings`
- `docs`
- `build`
- `tests`

## Documentation

- `README.md` and `README_CN.md` are the only project documentation files (shaped as GitHub project entry pages: what the project is, current status, quick start, local install, configuration, privacy, development, and known non-goals).
- Do not create `plan/` or `doc/` directories or `.plan.md` files.
- Update `README.md` and `README_CN.md` when user-visible setup, CLI commands, or input behavior changes; keep prose concise and current-state focused rather than turning `README.md` into a design history.
- For documentation-only changes, run `git diff --check`; run `swift test` when Swift code or script behavior changes.

## Review Checklist

- Prefix candidates and continuation candidates remain separate.
- Continuation candidates do not repeat or rewrite the locked prefix.
- Cloud continuation and local AI learning/memory only block high-confidence secret-like content (`TextProtection.containsSecretLikeContent`); Level 0 text protection remains a local no-rewrite guard for URLs, emails, paths, commands, code-like snippets, and protected app contexts.
- Technical tokens such as `API`, `JSON`, `macOS`, `InputMethodKit`, `snake_case`, and `camelCase` are preserved.
- Adapter tests cover request mapping and response parsing when provider behavior changes.
- Input-method behavior tests cover shortcut, candidate, paging, or punctuation changes.
- `swift test` passes before finalizing code changes.
