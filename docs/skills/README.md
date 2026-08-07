# docs/skills — RETIRED (ADR-038, 2026-08-07)

**The ZUKA domain skills moved to `.claude/skills/zuka-<domain>/SKILL.md`.**
They are now real, loadable skills, invocable through the Skill tool.

| Was (inert) | Now (loadable) |
|---|---|
| `docs/skills/schema-contracts.md` | `.claude/skills/zuka-schema-contracts/` |
| `docs/skills/payments.md` | `.claude/skills/zuka-payments/` |
| `docs/skills/ticketing.md` | `.claude/skills/zuka-ticketing/` |
| `docs/skills/trust-os.md` | `.claude/skills/zuka-trust-os/` |
| `docs/skills/event-discovery.md` | `.claude/skills/zuka-event-discovery/` |
| `docs/skills/smart-bucket-qr.md` | `.claude/skills/zuka-smart-bucket-qr/` |
| `docs/skills/offline-sync.md` | `.claude/skills/zuka-offline-sync/` |

## Why

Verified 2026-08-07: `docs/skills/` was referenced by **zero files** in the
repository. Nothing loaded it. Six of the seven files were 3-line stubs; the
seventh held real content on Bloom filter parameters and sync conflict
resolution that **had never been read by anything**, and whose build status had
gone stale — it still claimed "NOT YET BUILT" after S090 merged the backend and
ADR-023 Addendum A was ratified.

Loadable skills cost one description line per session and load their body only
when the domain is actually in play. That is the progressive disclosure ADR-024
wanted and never got from this layer.

The old files are deleted, not archived — they are recoverable from git history,
and the one file with real content was carried forward and corrected rather than
copied.

**Do not add new files here.** New domain skills go to `.claude/skills/`, and
adding one requires an ADR amendment (ADR-024 §1). See
`docs/architecture/ADR-038-project-skill-layer-and-reliability-agent.md`.
