# KnowType

[![CI](https://github.com/zzqDeco/KnowType/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/zzqDeco/KnowType/actions/workflows/ci.yml)

[中文](README_CN.md)

KnowType, Chinese name 知键, is a macOS Chinese/English input method with
AI-assisted continuation. It is written in Swift and built around a strict
product rule: correction may improve the prefix you are typing, but
continuation must not rewrite the locked prefix you have already accepted.

| Area | Current state |
|---|---|
| Language | Swift 6 (`swift-tools-version: 6.0`) |
| Platform | macOS 13+ (Universal 2: `arm64` + `x86_64`) |
| Core package | Swift Package Manager |
| Input method host | AppKit + InputMethodKit |
| Settings UI | SwiftUI (in-process `KnowType 设置...`) |
| Distribution | Developer ID signed & Apple notarized `.pkg` installer |
| Development branch | `main` |

## Why KnowType

KnowType separates "make what I typed correct" from "continue after what I
accepted".

```text
raw input -> correction -> locked prefix -> continuation -> commit
```

Example:

```text
raw input:        wo jue de zhege fagnan
locked prefix:    我觉得这个方案
continuation:     还有进一步优化空间
Tab commit:       我觉得这个方案还有进一步优化空间
```

The AI continuation is only `还有进一步优化空间`. It is not allowed to turn
the locked prefix into another sentence.

## Features

- Chinese input first: the production IMK hot path uses bundled `librime` for
  synchronous pinyin conversion, Space commit, number selection, and paging.
- Local candidate learning: recent prefix selections stay in memory for the
  active session and feed summarized lexical context without being sent raw to
  providers.
- Prefix-locked AI recommendation: the first candidate stays Rime conversion,
  the second slot is reserved for AI, and locked prefixes are never rewritten.
- macOS input method flow: marked text, candidate selection, paging,
  punctuation handling, and a compact native-style AppKit candidate panel that
  stays above Spotlight/search overlays.
- Provider compatibility: OpenAI-compatible chat, OpenAI Responses, Anthropic
  Messages, Gemini native, Ollama native, and custom HTTP profiles normalize
  into one provider interface.
- Privacy guardrails: correction protects URLs, emails, paths, commands,
  code-like text, and protected app contexts from rewrite; real-time AI is hard
  disabled only for suspected secrets and filters secret-like candidate hints.
- Rime schemas and dictionaries: prepared via
  `scripts/prepare-rime-artifacts.sh` (including pinned `rime-prelude` and
  `rime-pinyin-simp`); the earlier clean-room seed lexicon and
  `knowtype-lexicon-tool` have been retired.

## Status

KnowType includes a Swift 6 core package, unit tests, a Universal 2 (`arm64` +
`x86_64`) InputMethodKit bundle with embedded `librime` and input-source helper,
an in-process SwiftUI settings window (`KnowType 设置...`), transactional
provider profile storage, Keychain-backed API keys, and a signed & notarized
macOS `.pkg` release pipeline.

GitHub Releases publish a Developer ID signed and Apple notarized Universal 2
installer named `KnowType-vX.Y.Z-macos.pkg` (installing to
`/Library/Input Methods/KnowType.app`) together with
`KnowType-vX.Y.Z-macos.pkg.sha256`, a stapled app archive
`KnowType-vX.Y.Z-macos-app.zip` (+ `.sha256`), and sidecar manifests
`release-manifest-pkg.json` and `release-manifest-zip.json`.

It does not currently include an auto-updater or Mac App Store distribution.

## Installation

### Standard macOS Installer (Recommended)

1. Download `KnowType-vX.Y.Z-macos.pkg` (and optionally
   `KnowType-vX.Y.Z-macos.pkg.sha256`) from GitHub Releases.
2. Verify the download checksum (optional):

```bash
cd ~/Downloads
shasum -a 256 -c KnowType-vX.Y.Z-macos.pkg.sha256
```

3. Open `KnowType-vX.Y.Z-macos.pkg` and complete the standard macOS Installer.
   KnowType installs cleanly to `/Library/Input Methods/KnowType.app`
   (non-relocatable), automatically migrates any legacy user-level
   `~/Library/Input Methods/KnowType.app`, and registers the input source via
   official Carbon TIS APIs.
4. If KnowType is not yet enabled, open **System Settings > Keyboard > Input
   Sources**, add **知键 / KnowType**, and select it from the macOS input menu.
5. Open **KnowType 设置...** from the macOS input menu to configure your AI
   provider, inspect runtime and optional Accessibility status, edit `ENV.md` or
   `CORRECTION.md`, or rebuild/clear accepted-AI learning data.

To uninstall a system-level or local install while preserving all user data
under `~/Library/Application Support/KnowType/` and Keychain secrets:

```bash
./scripts/uninstall-inputmethod.sh
```

Or remove `/Library/Input Methods/KnowType.app` and forget its receipt manually:

```bash
sudo rm -rf "/Library/Input Methods/KnowType.app"
sudo pkgutil --forget com.knowtype.inputmethod.KnowType.pkg
```

## Quick Start

Requirements:

- macOS 13 or newer
- Swift 6 toolchain (`swift-tools-version: 6.0`, Xcode 16+ / Swift 6.2 supported)

Build and test:

```bash
swift build
swift test
```

## Local Development Install

Build and install a local development bundle into `~/Library/Input Methods`:

```bash
./scripts/prepare-rime-artifacts.sh
./scripts/build-inputmethod-bundle.sh --configuration release
./scripts/install-inputmethod.sh
./scripts/diagnose-inputmethod.sh
```

Pass `--universal` to `./scripts/build-inputmethod-bundle.sh` to build a
Universal 2 (`arm64` + `x86_64`) bundle locally, or build an unsigned `.pkg`
locally with `./scripts/package-pkg.sh --version X.Y.Z --skip-sign`.

The local installer refreshes the traditional InputMethodKit app registration,
purges stale `.Mode` development state, registers and enables the KnowType
parent input method plus the visible `.Hans` input mode from the installed app
context, and repairs history without moving KnowType ahead of the retained
current source. It does not rewrite selected preferences during install.
It does not launch the installed input-method host, does not auto-select
KnowType, and does not initialize Rime user data during install.
Use `./scripts/install-inputmethod.sh --configuration release` for local typing
tests and do not register `dist/KnowType.app` directly. The installer copies the
source bundle to `~/Library/Input Methods/KnowType.app`, unregisters stale
LaunchServices records for source, temporary, and backup paths, then registers
only that canonical installed target.
If macOS prelaunches the host while refreshing TIS or LaunchServices state, the
controller cold start still keeps Rime sessions, provider profiles, AI learning
and profile files, `ENV.md`, and `CORRECTION.md` lazy until real input, an AI
request, or explicit maintenance.
Before replacement, the installer switches away from KnowType, disables existing
KnowType input-source rows, restarts text-input menu agents, and asks a running
`KnowTypeInputMethodApp` to exit with `TERM`. If the host still does not exit,
quit it manually or rerun the installer with `--force-stop-host` for local
development.
KnowType uses the mature macOS IMK shape: `com.knowtype.inputmethod.KnowType`
is the non-selectable parent input method, and
`com.knowtype.inputmethod.KnowType.Hans` is the only user-selectable visible
mode. Old `.Mode` records and parent-only selected/history rows are treated as
legacy cache entries and cleaned by the repair scripts. System Settings and the
menu bar should show exactly one user-selectable `KnowType` item.

`scripts/install-inputmethod.sh` defaults to a release build so local typing
tests exercise the optimized hot path. Rime runtime files are packaged inside
`KnowType.app`; if they are missing or fail to load, KnowType keeps raw input
usable and reports degraded conversion state instead of falling back to the
retired clean-room converter.

Overwrite installs create a best-effort app-level rollback backup under
`~/Library/Application Support/KnowType/Backups/` (`KnowType.app.zip` plus a
compact `manifest.json`) and record the active install in
`~/Library/Application Support/KnowType/install-state.json`. The backup contains `KnowType.app` only; it does not copy, restore, or mutate
Rime userdb, provider profiles, Keychain secrets, or AI context documents.
If an existing installed `KnowType.app` has a broken signature,
backup is skipped with a warning so reinstall or uninstall can always recover.
Rollback verifies the backup bundle with `codesign --verify --deep --strict`
and checks manifest version/build metadata before atomic replacement.

KnowType-specific settings follow the native IMK input-method pattern used by
McBopomofo and OpenVanilla: choose KnowType from the macOS input menu and select
`KnowType 设置...`. It opens a macOS-native Simplified Chinese sidebar and
grouped settings window that defaults to a user-facing Overview for
input-method, AI continuation, Rime user data, and privacy status. Core AI provider
settings (protocol, Base URL, model, API Key, delete profile, explicit API key
clear, read-only connection test, and corrupt-config reload/reset recovery) are
available directly on the AI page, while timeout, custom HTTP headers, and
Custom HTTP templates sit under a collapsible advanced-parameters group. The
Input Experience page shows optional Accessibility status (with a shortcut to
macOS Accessibility settings) and lets **Restore Defaults** reset only
punctuation and character-width preferences without changing AI continuation or
candidate settings. The Privacy & Data page provides self-contained controls to
open/edit `ENV.md` and `CORRECTION.md`, rebuild accepted-AI learning summaries,
or clear accepted-AI learning and feedback history. Logs and local diagnostics
live on the Advanced troubleshooting page.
KnowType does not ship a standalone settings app or System Settings
PreferencePane (`KnowTypeDemo`, `KnowTypeSettingsApp`, and
`KnowTypePreferencePane` are retired; installers and uninstall scripts safely
clean up any leftover non-symlink `com.knowtype.preferencepane` bundle in
`~/Library/PreferencePanes`).

After the first install or a mode-id migration, macOS may still require the
System Settings input-source approval path. Open System Settings > Keyboard >
Input Sources, remove stale KnowType rows, add `知键` / `KnowType` again, and
click Allow if macOS asks. If the menu still shows stale entries, log out and
back in to clear the Text Input Source cache. This follows the same boundary
used by mature IMK input methods: installation uses TIS registration and
enablement, while System Settings writes the protected third-party input-source
approval rows.

After install, activate the target app, select KnowType from the macOS input
menu, or run the selection helper while that target app is active:

```bash
./scripts/select-inputmethod.sh --require-selected
```

Manual acceptance requires the real macOS input menu to show the `K` icon and a
`知键` / `KnowType` entry. Helper selection alone is not sufficient.

Remove the local bundle:

```bash
./scripts/uninstall-inputmethod.sh
```

List or restore local rollback points:

```bash
./scripts/rollback-inputmethod.sh --list
./scripts/rollback-inputmethod.sh --latest
```

Rollback preserves profile values and Keychain secrets. If the selected backup
predates provider storage generation 2, the current app converts the latest
profile metadata to the compatible numeric schema before the old app is
published; an unsafe conversion fails closed.

Local IME behavior must still be verified by typing in real host apps.

A stapled app archive zip from GitHub Releases can also be installed into
`~/Library/Input Methods` for local development/debugging:

```bash
./scripts/install-inputmethod.sh --from-release-zip ~/Downloads/KnowType-vX.Y.Z-macos-app.zip
```

## Configuration

All user-owned KnowType data lives under one unified Application Support
directory (while API keys stay in macOS Keychain):

```text
~/Library/Application Support/KnowType/
  providers.v2.json              Transactional provider profile metadata (0600)
  Rime/                          Native librime user dictionary and state
  AI/
    ENV.md                       Local context memory and User Notes
    CORRECTION.md                User-editable AI correction instructions
    LEXICAL_PROFILE.md           Mirrored top-K local lexical profile
    lexical-profile.json         Canonical local lexical profile
    accepted-ai-learning.jsonl   Bounded accepted-AI learning window
    accepted-ai-feedback.jsonl   Bounded post-accept edit feedback window
    events/                      Pending & processed Context Digest batches
  Backups/                       Local dev overwrite rollback archives
  install-state.json             Local dev install metadata
```

Provider profiles are stored as JSON metadata (`0600`); API keys are stored
separately in macOS Keychain under stable per-profile account names
(`knowtype.provider.<profileID>.apiKey`, while remaining backward-compatible
with legacy credential references). The profile file uses a revisioned
transactional format so concurrent settings windows cannot silently overwrite
each other. Base URLs may contain runtime query parameters, but not
userinfo or fragments; diagnostics omit userinfo, query, and fragment.
The running input-method host observes committed profile revisions. The next
eligible recommendation or context digest uses the new provider without a host
restart. Older in-flight operations are cancelled and results are
generation-fenced; cancellation-resistant transports remain tracked on their
gate lane until they actually finish. A caller-visible hard timeout returns
immediately, and the ordinary key path never polls provider files. Runtime
profile loading stays strictly read-only (any retired default-model migration
is applied in memory; `KnowTypeSettingsUI` runs transactional retired-model
migration when loading profiles or on save).

```text
~/Library/Application Support/KnowType/providers.v2.json
```

Fresh installs write only `providers.v2.json` and do not create a legacy
`providers.json` tombstone. Deleting `providers.v2.json` resets provider
configuration cleanly. When upgrading from an older v1 `providers.json`, the
original payload is preserved as `providers.legacy.json` (`0600`) and migrated
forward to `providers.v2.json`. If `providers.v2.json` becomes unreadable, the
AI settings page provides explicit reload and backup-and-reset recovery
(`.corrupt.<timestamp>.bak`).

Rime user data directory (managed by native `librime`; third-party bulk
dictionary data is not committed to this repository):

```text
~/Library/Application Support/KnowType/Rime
```

When `providers.v2.json` is uninitialized (`isUninitializedEmpty`, i.e. missing or `revision == 0 && profiles.isEmpty`), KnowType seeds a local
OpenAI-compatible profile at `http://127.0.0.1:8317/v1` with no embedded API
key. Remote OpenAI-compatible profiles require an explicit model ID; local
OpenAI-compatible profiles may leave the model blank for `/v1/models`
discovery.

New Anthropic and Gemini profiles use `claude-haiku-4-5-20251001` and
`gemini-3.5-flash`. Saved profiles using the exact retired template IDs are
updated once only on the matching official API endpoint (Anthropic root and `/v1`;
Gemini root, `/v1`, and `/v1beta`); custom proxy endpoints
keep their configured model. Custom HTTP body placeholders are expanded in one
pass, so placeholder-like text inside user input is preserved. Unknown or
unclosed `{{...}}` placeholders fail the connection request as an invalid
template.

Versioned provider base URLs ending in an API version segment (such as
Volcengine Ark `/api/v3` or `/api/plan/v3`, or `/api/paas/v4`) are resolved
directly without appending a duplicate `/v1/`, while non-versioned paths such as
`/api/plan` for Anthropic Messages still append `/v1/messages`. For direct
Volcengine Ark / BytePlus ModelArk endpoints (`ark.*.volces.com`,
`ark.*.volcengine.com`, `ark.*.bytepluses.com`), OpenAI Chat, OpenAI Responses,
and Anthropic Messages adapters send `thinking: { type: "disabled" }` by default
to keep real-time IME latency low, and automatically fall back (with
session-cached detection) if a specific model rejects disabling thinking.

AI context files live under `~/Library/Application Support/KnowType/AI/` (if
`ENV.md` or `CORRECTION.md` exists under legacy `~/.knowtype/`, KnowType
performs a one-time non-destructive copy on first load when the new target is
absent). `ENV.md` stores local context
memory for the AI recommendation slot, `CORRECTION.md` stores user-editable AI
correction instructions, and `LEXICAL_PROFILE.md` mirrors the local top-K
lexical profile built from Rime userdb frequency plus recent KnowType commits
and selections plus bounded summaries of AI recommendations the user explicitly
accepted. Both `ENV.md` and `CORRECTION.md` fail open on oversized user notes:
content exceeding the 4 KiB UTF-8 budget is truncated cleanly on a UTF-8 scalar
boundary in memory instead of disabling AI, and reads are cached by file `stat`
metadata without changing file permissions on read. Verified edits made
immediately after accepting AI recommendations are summarized separately as
local AI feedback; ordinary Backspace is ignored unless the cursor range proves
the edit is inside the just-accepted AI span.
Accepted-AI and feedback histories retain sliding windows of the latest 500
records, initialize lazily without blocking IMK startup, serve lock-free
stat-cached snapshot reads, and fail open on corrupted JSONL rows by skipping
undecodable lines with a privacy-safe warning count and self-healing on
compaction or rebuild.
Learning and feedback history stay local under Application Support and are not
injected directly into provider requests. Canonical lexical profile JSON lives
under `~/Library/Application Support/KnowType/AI/`; traditional input does not
depend on these files. Use `./scripts/accepted-learning.sh status`, `rebuild`, or
`clear --yes` (supporting `--app-support-dir PATH` or `KNOWTYPE_APP_SUPPORT_DIR`)
to inspect, rebuild, or delete accepted-AI learning and feedback
data. `rebuild` skips corrupt JSONL rows, rewrites bounded valid rows, removes
stale derived lexical profile cache files (`lexical-profile.json` and
`LEXICAL_PROFILE.md`), and
reports skipped-line warnings; confirmed `clear --yes` removes accepted-AI
learning and feedback files along with the derived lexical profile cache files
(`lexical-profile.json` and `LEXICAL_PROFILE.md`, which regenerate from Rime
userdb on subsequent typing) so no retained or previously evicted accepted-AI
commits survive, without touching Rime, provider profiles, Keychain, ENV, or
CORRECTION.
Committed Context Digest events are queued locally as JSONL under
`~/Library/Application Support/KnowType/AI/events/`. Event text fields are limited to 2,048 Unicode scalars;
raw input and locked prefixes over 4 KiB UTF-8 skip an AI request without
semantic truncation. Pending data keeps at most 500 events or 1 MiB by dropping
the oldest derived events after overflow. Each provider digest processes at most
the oldest 50 events or 48 KiB. Production sends a digest only after 50 pending
events or 24 hours of pending age, at most once every 6 hours and at most four
successful digests in any rolling 24 hours. The schedule state
(`ENV.digest-schedule.json`) is persisted best-effort across restarts and fails
open if corrupt or clock-skewed (logging `context_schedule_reset` and resetting
without blocking event recording).
`ENV.md` updates only its managed generated section while preserving `User Notes`;
user-edited marker or heading variations are extracted gracefully on read and
normalized cleanly on the next digest write, while invalid digest candidates are
rejected before writing or archiving.
Processed event batches move to `events/processed/`; its retention targets are
7 days, 100 files, and 10 MiB. Every successful local archive is followed by
best-effort cleanup protecting the newly written archive; startup and install
never clean up or write history.
Recommendation and digest requests use separate logical/body budgets and
separate single-flight lanes (`.interactive` vs `.background`) on one hashed
provider gate, so background context digests never block live typing
recommendations. Rate-limit (429) and authentication (401/403) cooldowns remain
shared per provider identity. A valid 429 `Retry-After` header takes precedence
over bounded numeric recovery fields in a small structured JSON error body;
hints are clamped to 1 second through 30 minutes. A 429 without a hint backs
off through 15s, 30s, 60s, 180s, and a 300s (5-minute) cap and resets once the
cooldown expires. Retryable failures (timeout, 5xx, transport) require 3
consecutive failures before entering a 15s-to-180s per-lane cooldown; invalid
model output is diagnostic-only and never triggers global cooldown; auth
failures require 2 consecutive failures for a 60s shared cooldown cleared on
configuration change. Raw error bodies are not logged or propagated into
diagnostics. The digest success budget does not limit realtime recommendations.
The local gate cache (`provider-request-gate.json`) is best-effort and
fail-open: if the file becomes corrupt or unreadable, KnowType logs a
privacy-safe reset diagnostic (`provider_gate_persistence_reset`), clears the
corrupt cache file, and continues normally without locking out AI. Context and
gate diagnostics contain counts, durations, and shortened hashes only, not
typed text, provider output, configuration, or keys.
Real-time AI recommendations use a task-specific suffix-generation prompt, have
a 10-second runtime timeout, prefer provider-level structured JSON schema output
when available, and emit privacy-preserving substate diagnostics through macOS
unified logging. While Rime is composing, the current page of Rime candidates is
not sent to the realtime AI request and unselected candidates are not treated as
the locked prefix. If no locked prefix exists yet, the AI response is a full
commit-ready recommendation based on raw input, context documents, and the
persistent lexical profile rather than a suffix attached to the first Rime
candidate. The logs distinguish schema fallback, structured decode failures,
prefix-lock sanitizer rejections, and too-short prefixes without recording raw
text. To inspect them, run
`log stream --predicate 'subsystem == "com.knowtype.inputmethod.KnowType" && category == "ai"' --style compact`.

## Debug Diagnostics

Debug output is off by default. When enabled, diagnostics use privacy-safe
key/value fields only: ids, lengths, revisions, generations, reasons, elapsed
times, bundle ids, write modes, anchor sources, and handled/pass-through state.
They do not log raw input, preedit, candidate text, committed text, prompts,
provider output, context bodies, or API keys.

Use `KNOWTYPE_PERF_DEBUG=1` for a broad performance trace, or combine narrower
switches such as `KNOWTYPE_AI_DEBUG=1`, `KNOWTYPE_PANEL_DEBUG=1`,
`KNOWTYPE_TURN_DEBUG=1`, `KNOWTYPE_CLIENT_WRITE_DEBUG=1`, and
`KNOWTYPE_ANCHOR_DEBUG=1`.

```bash
launchctl setenv KNOWTYPE_PERF_DEBUG 1
log stream --predicate 'subsystem == "com.knowtype.inputmethod.KnowType"' --style compact
```

For AI cancellation and token-cost checks, summarize a captured log with
`python3 scripts/summarize-ai-debug-log.py /tmp/knowtype-ai-debug.log`.

Clear debug variables after testing:

```bash
launchctl unsetenv KNOWTYPE_PERF_DEBUG
launchctl unsetenv KNOWTYPE_AI_DEBUG
launchctl unsetenv KNOWTYPE_PANEL_DEBUG
launchctl unsetenv KNOWTYPE_TURN_DEBUG
launchctl unsetenv KNOWTYPE_CLIENT_WRITE_DEBUG
launchctl unsetenv KNOWTYPE_ANCHOR_DEBUG
```

## Input Behavior

| Shortcut | Behavior |
|---|---|
| `Space` | Commit the highlighted/current Rime candidate during composition; with no active composition, produce a normal space, U+3000 in full-width mode, or pass it through in compatibility hosts. |
| `1...9` | Select Rime current-page candidates during native composition, even if the custom panel is hidden; with no active composition, produce ordinary or full-width digits according to character width. |
| Arrow keys, `PageUp` / `PageDown`, `-` / `=`, `,` / `.` | Move within the current Rime page, page at candidate-list edges when another page is available, and otherwise let punctuation fall back to the normal commit path. Left/up from the first row lands on the previous page's last row. |
| `Return` / `Enter` | Commit the original raw composition. |
| `Tab` | Commit the AI recommendation when the second slot is ready; pending or unavailable AI keeps the composition active. |
| `0` | Commit the raw composition when correction candidates are visible; with no active composition, produce `0` or pass it through in compatibility hosts. |
| Plain punctuation | Let Rime handle composing schema keys first, then resolve one final direct output or an ordered symbol-candidate list. Host compatibility decides whether idle half-width ASCII is inserted by KnowType or passed through; passthrough never opens a symbol session. |
| `/` and other ambiguous symbols | In Chinese punctuation mode, start a symbol composition. Inline hosts preview the selected symbol as marked text; commit-only hosts show it above the candidates while retaining their placeholder. `Space`, Return, valid visible numbers, or mouse selection commit; `Escape` and Backspace cancel; pressing the same trigger advances selection. Arrow and paging commands are consumed, including at list boundaries. Other printable input commits the selected symbol and is then processed once normally. |
| Command/Control host shortcuts | Commit active raw text composition (or cancel an open symbol composition) before passing the shortcut to the focused host, while harmless ignored/function keys leave active compositions intact. |
| `Option + .` | In Chinese text mode, manually toggle Chinese/English punctuation until the next text-mode switch. In ASCII mode it leaves punctuation English and only repeats the mode status. |
| `Option + /` | Toggle the process-wide Chinese/ASCII text mode. The switch also restores linked Chinese/English punctuation and is shared across apps. |
| `Shift + Space` | Toggle process-wide half-width/full-width characters without changing text or punctuation mode. Full width maps ASCII `!` through `~` and normal space; controls, Tab, and newline are unchanged. |
| `Option + 1` | Commit the ready AI recommendation explicitly. |
| `Option + 2...9` | Commit legacy continuation rows when they are present. |

Text mode, punctuation language, and symbol width remain separate state
dimensions, but text and punctuation now follow a predictable global linkage:
Chinese input starts with Chinese punctuation, ASCII input always uses English
punctuation, and `Option + /` restores that link. A manual `Option + .`
override is available only while Chinese input is active and lasts until the
next text-mode switch. Symbol width remains independent. All apps share the
current state for the lifetime of the input-method host; a host restart begins
again in linked Chinese mode with the saved global width. The active native Rime
session receives the same `ascii_mode`, `ascii_punct`, and `full_shape` values
after creation and on each process-mode generation change. A period immediately
after an ASCII digit stays `.` for decimals and numbered lists, even in Chinese
punctuation or full-width mode; comma and unknown/selected caret contexts keep
the normal punctuation policy. Chinese quotes use caret context: whitespace or
opening punctuation opens, while text, digits, or closing punctuation closes;
unknown context falls back to session alternation. External delete, focus or
selection movement, and mode changes reset that fallback. Mode changes briefly
show a status row such as `中 · 中文标点 · 半角`.

Host compatibility is conservative. Standard AppKit-style text fields, browsers,
editors, IDEs, Electron shells, and unknown clients use inline composition with
attributed marked text by default, so raw preedit appears in the focused text
field. Host identity no longer changes the global text or punctuation mode.
KnowType registers only key-down events with InputMethodKit, preserving IMK's
default behavior of committing active composition when the user clicks outside
its marked range. Shortcut modifiers continue to come from key-down flags.
InputMethodKit responder navigation commands are handled separately only while
symbol candidates are active, preventing the same arrow from moving the host
caret or selection. Text composition is fully committed before a symbol session
opens; cancelling the symbol does not restore or delete that committed text.
Explicit composition commit confirms the selected symbol. Click-outside and
deactivate confirm it only when host focus identity (`hostIdentity` and
bundle identifier) still matches the host context captured when the symbol
session opened; changed or missing host context cancels without writing. Reset,
close, host shortcuts, and input-mode changes also cancel it. Symbol sessions do not start AI or Rime learning and do
not reach Provider context. Inline hosts show the selected symbol as marked
text; terminal-style or override commit-only hosts retain the U+3000 carrier
and show the same current symbol in the panel preedit row. Selection changes
update that preview, while clamped boundary navigation does not rewrite an
unchanged mark. An open symbol session keeps its captured page size across
preference refreshes so panel paging and numeric selection agree.
Focus lifecycle synchronizes shared input mode first, so a mode change cancels
instead of committing an old symbol. Compatibility-passthrough punctuation is
returned before document-context reads or quote-state changes.
Terminal, iTerm, MacVim, and Emacs-style hosts therefore also begin in Chinese
mode, but use a full-width-space attributed
marked-text placeholder to keep the host composition and candidate anchor alive;
the real raw/preedit or selected symbol is shown in KnowType's candidate panel
above the candidates, then committed with `insertText`. When the global mode is switched
to ASCII, idle half-width printable input is passed back to the focused host;
full-width printable input is transformed and inserted by KnowType. A UserDefaults override can force
any bundle back to `commitOnlyComposition` when a host proves incompatible with
inline marked text.

The candidate panel shows Rime prefix candidates, a fixed AI recommendation
state row, terminal/override commit-only preedit when the host receives a
placeholder carrier, and raw input only when no suggestion is available. The
preedit row has no shortcut, selection, or commit action, and inline hosts do
not render it because the focused text field already shows preedit. The panel is
a compact AppKit panel using macOS material, system highlight colors,
mouse hover/click selection, one-page-per-trackpad-gesture scroll paging, and
VoiceOver press for enabled candidate rows. Disabled status rows remain readable
but cannot commit. When a
provider is configured, Rime prefix candidates appear immediately and
provider-backed AI recommendations update
asynchronously. Provider failures do not show fixed local fallback text as if it
were AI output.

The first candidate slot is reserved for Rime conversion. The second slot is
reserved for AI recommendation state, so async provider results update that slot
without reordering the Rime candidate list. Ready AI uses Tab or explicit
Option-number rather than ordinary digit shortcuts. Pending, unavailable, or
ineligible AI states are shown as muted status rows without numeric shortcuts or
click commit behavior.

## Privacy

Level 0 correction protects text that should usually commit unchanged. It
prevents correction from rewriting protected content such as URLs, paths,
commands, code-like text, and protected app contexts.

Correction-protected examples include:

- URLs, `www.` addresses, explicit path/port endpoints, and known bare domains
  (such as `github.com`, `openai.com`, `go.dev`, `nic.bar`). Unknown bare dotted
  pairs and code-prefixed short-TLD tokens such as `Mr.Smith`, `ok.thanks`,
  `v1.beta`, `account.id`, `user.io`, `data.ai`, `config.dev`, `item.to`,
  `foo.bar`, and `self.coordinator` remain excluded from URL classification;
  dotted calls remain code-protected. Explicit schemes, `www.`, paths, and ports
  take URL precedence. This is a lexical rule, not DNS validation; inner
  `camelCase`/`snake_case` protection is unchanged.
- email-like input
- multi-segment, extension, dotfile, home-relative (`~/`), and relative
  (`./`, `../`) file paths (single-segment slash commands such as `/help` and
  `/今天` are not treated as file paths)
- command-like input such as `swift test` or `git status`
- code-like snippets containing braces, `=>`, code-style semicolons, or callable
  expressions such as `console.log("x")` (mid-sentence prose semicolons such as
  `I agree; however, we should wait` remain editable)
- Terminal, iTerm, and Xcode sessions by bundle identifier

Real-time AI recommendation uses a narrower cloud privacy gate: `AI 已禁用`
appears only when raw input or confirmed prefix looks like a credential, such as
API keys, bearer tokens, JWTs, private keys, or credential assignments/query
parameters (non-credential token metrics like `max_token: 4096`, prose/schema
labels like `password: required` or `token: 数量太多`, and benign `?key=...`
queries do not disable AI).
Secret-like Rime candidate hints are filtered without disabling the whole
request.
Accepted AI learning and local lexical profiles use the same secret-like hard
block: credential-shaped text is filtered, while ordinary English words,
technical tokens (`Swift`, `FastAPI`, `macOS`, `KnowType`, `JSON`, `camelCase`,
`snake_case`), and developer sentences can be summarized locally for future
recommendations. AI feedback learning follows the same secret-only block and
records only verified post-accept edits.

Technical tokens such as `API`, `JSON`, `FastAPI`, `iOS`, `macOS`,
`InputMethodKit`, `snake_case`, and `camelCase` are preserved or canonicalized.

## Development

Repository layout:

```text
Sources/KnowTypeCore/           Product models, protection, correction, continuation
Sources/KnowTypeDesignSystem/   Shared Design Tokens and CandidatePanelTheme (AppKit/SwiftUI)
Sources/KnowTypeProviders/      Provider profiles, runtime loading, adapters
Sources/KnowTypeAI/             AI recommendation, context memory, correction instructions
Sources/KnowTypeInputMethod/    IMK controller, session actions, modular AppKit candidate panel (UI/)
Sources/KnowTypeInputMethodApp/ Local macOS input-method app entry point
Sources/KnowTypeSettingsUI/     Shared SwiftUI settings UI and reusable Components/
Tests/                          Unit tests
Resources/                      macOS bundle resources
```

Branch workflow:

- `main`: the only ongoing development branch (`dev` is retired)
- topic branches: `feat/<desc>` (or `feature/<desc>`), `fix/<desc>`,
  `docs/<desc>`, `refactor/<desc>`, `test/<desc>`, `chore/<desc>`
- `release/vX.Y.Z`: permanent, immutable release archive cut directly from
  `main` (pushing a new `release/vX.Y.Z` branch runs `.github/workflows/release.yml`,
  creates the permanent annotated `vX.Y.Z` tag, and publishes the GitHub Release;
  never delete or rewrite a published release branch or tag)

Use Conventional Commits and open topic PRs directly into `main` (merged via
squash or rebase after `Swift build and test` passes on `macos-latest`). For
code changes, run `swift test`; for input-method hot-path changes also run
`./scripts/perf-input-hotpath.sh`. For documentation-only changes, run at least
`git diff --check`.

### Release Pipeline Secrets

Automated Developer ID signing and Apple notarization in
`.github/workflows/release.yml` requires the following GitHub Actions
repository secrets:

| Secret | Purpose |
|---|---|
| `MACOS_DEV_ID_APP_P12_BASE64` | Base64-encoded `.p12` containing the `Developer ID Application` certificate and private key |
| `MACOS_DEV_ID_APP_P12_PASSWORD` | Password for the `Developer ID Application` `.p12` |
| `MACOS_DEV_ID_INSTALLER_P12_BASE64` | Base64-encoded `.p12` containing the `Developer ID Installer` certificate and private key |
| `MACOS_DEV_ID_INSTALLER_P12_PASSWORD` | Password for the `Developer ID Installer` `.p12` |
| `APPLE_TEAM_ID` | 10-character Apple Developer Team ID |
| `APPLE_NOTARY_KEY_P8_BASE64` | *(Recommended auth)* Base64-encoded App Store Connect API `.p8` key for `notarytool` |
| `APPLE_NOTARY_KEY_ID` | *(Recommended auth)* App Store Connect API Key ID |
| `APPLE_NOTARY_ISSUER_ID` | *(Recommended auth)* App Store Connect API Issuer ID |
| `APPLE_ID` | *(Alternative auth)* Apple ID email when not using an API key |
| `APPLE_APP_SPECIFIC_PASSWORD` | *(Alternative auth)* App-specific password paired with `APPLE_ID` |

## Roadmap / Non-Goals

Current non-goals:

- auto-update or Mac App Store distribution
- complete real-world pinyin dictionary coverage beyond the bundled pinned Rime schemas
- universal compatibility claims for every macOS host app
- using local fallback continuation as fake configured-provider output
- rewriting locked prefixes

## License

Released under the [MIT License](LICENSE).
