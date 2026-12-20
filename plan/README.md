# KnowType Plan Index

`plan/` stores active implementation plans and short records for recently
delivered work. Current system behavior belongs in [doc/](../doc/README.md);
plans should stay implementation-oriented and retire once stable behavior is
absorbed into current-state documentation.

Use [the implementation plan template](templates/implementation-plan.template.md)
for new work and [the delivered plan template](templates/delivered-plan.template.md)
when converting a shipped plan into a short record.

## Status Definitions

- `Active`: work is still being designed, implemented, or used as a live
  decision source.
- `Delivered`: work has shipped, and the short record is still useful for
  release notes, review context, or recent branch archaeology.
- `Absorbed`: stable behavior has moved into `doc/`; the plan can usually be
  removed in a docs cleanup.
- `Retire Candidate`: old or duplicated plan that should be deleted once links
  and docs are checked.

## Active Plans

None currently active. Add new design plans here using
[implementation-plan.template.md](templates/implementation-plan.template.md).

## Recently Delivered Records

| Document | Purpose | Status |
|---|---|---|
| [release-0.2.14.plan.md](release-0.2.14.plan.md) | KnowType v0.2.14 Developer Preview release scope (Volcengine Ark #254, Epic #255, Epic #269, and anchor fix #278) | Delivered |
| [epic-255-defensive-remediation.plan.md](epic-255-defensive-remediation.plan.md) | Epic #255 (`#256`–`#261`): fail-open AI/provider/IMK hardening, retired local Pinyin engine/PreferencePane/lexicon removal, unified Swift diagnostics, test refactoring, and docs cleanup | Delivered |
| [settings-ui-and-packaging-scripts-hardening.plan.md](settings-ui-and-packaging-scripts-hardening.plan.md) | Settings UI main-thread/Keychain safety and install/rollback/uninstall/Rime/diagnostic script hardening (#244) | Delivered |
| [ai-concurrency-gate-and-storage.plan.md](ai-concurrency-gate-and-storage.plan.md) | `AIContextMemoryRuntime` reentrancy, `ProviderRequestGate` generation adoption, bounded LRU cache, and `AIStoragePrimitives` lock/JSONL resilience (#243) | Delivered |
| [imk-rime-panel-and-feedback-fixes.plan.md](imk-rime-panel-and-feedback-fixes.plan.md) | IMK `markedRange` offsets, AI feedback tracking, candidate panel paging/lifecycle, and Rime C-bridge concurrency (#242) | Delivered |
| [providers-protocol-http-and-storage.plan.md](providers-protocol-http-and-storage.plan.md) | Gemini/Anthropic native protocols, 3-tier structured fallback, HTTP redirect/error security, model discovery TTL, and provider storage (#241) | Delivered |
| [privacy-core-and-preference-safety.plan.md](privacy-core-and-preference-safety.plan.md) | Secret privacy guardrails, prefix-locked sanitization, and fail-closed system preference plist/TIS handling (#240) | Delivered |
| [imk-idle-deactivate-and-archived-backups.plan.md](imk-idle-deactivate-and-archived-backups.plan.md) | Avoid idle IMK lifecycle reverse-XPC deadlocks and archive install backups as `ditto` zip files | Delivered |
| [text-protection-bare-url-regex.plan.md](text-protection-bare-url-regex.plan.md) | Tighten bare-domain URL matching to recognized TLDs so dotted code identifiers do not trigger Level 0 protection | Delivered |

## Maintenance Rules

- Add or update a plan before implementing feature, fix, refactor, or behavior
  changes that need design review.
- Every plan file must carry a top-level `Status: <Active|Delivered|Absorbed|Retire Candidate>` header line immediately below its title.
- Update this index in the same change that adds, absorbs, or retires a plan.
- Move stable behavior summaries into `doc/` and source notes after a plan
  ships, then retire obsolete records during cleanup.
- Do not duplicate long architecture explanations here; link to the relevant
  current-state document instead.
