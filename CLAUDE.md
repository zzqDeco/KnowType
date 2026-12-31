# CLAUDE.md

Follow [AGENTS.md](AGENTS.md) as the authoritative repository guide.

Project-specific reminders:

- Do not turn continuation candidates into full-sentence rewrites.
- Keep provider-specific code inside `KnowTypeProviders`.
- Keep shared visual tokens and themes inside `KnowTypeDesignSystem` with zero business dependencies.
- Keep IMK host integration and candidate-window behavior inside `KnowTypeInputMethod`.
- Keep retired targets and scripts retired (`KnowTypeDemo`, `KnowTypeSettingsApp`, `KnowTypePreferencePane`, `scripts/package-dmg.sh`, `scripts/create-local-system-policy-profile.sh`); official distribution uses Universal 2 signed & notarized `.pkg` releases built via `scripts/package-pkg.sh` on `macos-latest` (`macos-26`).
- Keep user-visible Chinese product docs in `README_CN.md`.
- Keep code comments and identifiers in English unless existing source context requires otherwise.
- Keep `README.md` and `README_CN.md` as GitHub project entry pages, not design-history documents.
- Run `swift test` after code changes; for docs-only changes, run `git diff --check`.
