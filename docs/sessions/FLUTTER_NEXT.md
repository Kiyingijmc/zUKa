---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
pointer:       "FLUTTER_NEXT"       # the F-track "next prompt to run" pointer
last_shipped:  "F005"              # app-shell-two-doors (DONE 2026-07-13)
next_prompt_mode: "founder-directed"  # no F prompt is queued — the founder
                                      # directs the next F session (analyze →
                                      # recommend → approve → generate)
---

# ZUKA — F-track pointer (next Flutter session)

> This file holds the **next Flutter session prompt to run**. It is currently a
> pointer, not a prompt: the next F session is **founder-directed**. When the
> founder rules on what to build next, author the full prompt here (frontmatter
> provenance + §0–§6, per `_TEMPLATE.md`), then run it as a fresh session.

## F-track state (for the record)
- **F001** shell + City Pulse · **F002** go-live flow · **F003/F003B** organiser
  identity (RF003B CLEARED) · **F004** discovery-cheap-wins (⚠ unfinalized) ·
  **F005** app-shell-two-doors (**DONE 2026-07-13** — the §9 "Two Doors" shell;
  RF005 owed). *F005 was authored in this file as "F004" and renumbered at its
  close gate — F004 was already held by the never-archived discovery-cheap-wins
  draft + its RF004 review (founder ruling 2026-07-13).*

## Open F-track carries (oldest-first — fold into the next prompt or its own session)
1. **RF004 finalize + RF004-F1 (open on `main`)** — the F004 "discovery-cheap-wins"
   work merged to `main` (`f186019`/`e1c40e7`) but was never finalized (no build
   row, draft still PLANNED: `F004-DRAFT-discovery-cheap-wins.md`). **RF004-F1 is
   a live defect:** the sacred zero-login offline path can wait the full 10s on a
   half-down backend because `discovery_repository.dart:59` `Future.wait` lacks
   `eagerError: true` (the `:54-58` comment's "coherent state beats half-feed"
   rationale is the non-sequitur RF004 flagged). Client-only fix, no ADR;
   add the offline-fast-fail + `toLocal()` tests RF004 named.
2. **RF003B-F2** — wire `s018_07` onto the s018 `run_all.sh` master runner once
   S025 has landed it; commit living-doc §5D if still uncommitted.
3. **RF003B-F3** — the consent-recovery screen (personless+no-consent dead-end),
   founder-de-scoped while the affected population is empty; build before hosted
   email-confirmation launch.
4. **RF005** — review of the F005 app-shell build (owed). Independent gates
   already ran green in-session (`zuka-reviewer` PASS · `zuka-tester` PASS ·
   `zuka-reality-checker` CLEAN); a formal review record is still owed per the
   F-track discipline.

---
*One session, one task. Subordinate to SOUL.md and ZukaBibleV4.*
