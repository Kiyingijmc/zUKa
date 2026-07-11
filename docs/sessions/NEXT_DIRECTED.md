---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
pointer_for:    "NDS-track (founder-directed)"
last_session:   "NDS001"            # project-audit-and-ci-hardening — the FIRST NDS
                                    # session to actually run + finalize.
last_status:    "DONE"
date:           "2026-07-11"
next_mode:      "founder-directed"  # NDS §6 — the next directed session is NOT auto-
                                    # chained; it awaits the founder naming a target.
review_owed:    "RNDS001"           # independent zuka-reviewer + zuka-security pass on
                                    # 6faedad's RLS/grant changes (gates were inline this
                                    # session, not independent subagents).
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Founder-Directed Track · NEXT pointer

> The NDS-track pointer. NDS is its **own independent numbering line** (`NDS0--`,
> reviews `RNDS0--`), separate from the backend `S0--` chain (`NEXT.md`) and the
> Flutter `F0--` chain (`FLUTTER_NEXT.md`). Its defining property: the next
> session is **not** auto-chained — **it awaits founder direction**. Paste the
> founder's directive as the first message of a fresh session, or ask the founder
> which directed task is next; then analyze → recommend → (on approval) generate.

## State of the NDS-track (newest first)

- **NDS001** · project-audit-and-ci-hardening · **DONE** (2026-07-10/11) — the
  first NDS session to run + finalize. Deep full-project audit → state report
  (headline: CI had never once been green; the dev DB's out-of-band grants masked
  a chain of clean-apply failures), then the remediation that produced the
  **first-ever green CI** (hygiene migration `20260710130000`, three anon-denial
  test fixes, flutter CI job, concurrency harness in CI, the s018 `[1c]` teeth
  fix, runner count fixes, and E1a "red CI = stop-the-line"). 9 commits, pushed;
  CI green confirmed on the runner. Record:
  `archive/NDS001-2026-07-10-project-audit-and-ci-hardening.md`.
  **Review owed: RNDS001.**

## Retired pointer

- The original **NDS001 prompt (`vendor-menu-templates`, Vendor Session E)** that
  used to live in this file was **never run on the NDS track** — that work shipped
  on the backend chain as **S018** (`vendor_menu_templates`, `s018_vendor_menu_templates.sql`).
  It is retired here (full text in git history) so this pointer stops presenting a
  spent prompt as runnable. NDS001 is now the audit/CI-hardening session above.

## Candidate next directed task (founder picks)

- **RNDS001** — an independent `zuka-reviewer` + `zuka-security` pass over NDS001's
  RLS/grant migration (`6faedad`), since this session's gates were inline/live-
  verified rather than independent subagents. This is the standing review debt.
- Otherwise: whatever the founder directs. The backend `S0--` chain's next link is
  **S028** (free-ticket path, `NEXT.md`); the Flutter `F0--` track is founder-
  directed (`FLUTTER_NEXT.md`).
