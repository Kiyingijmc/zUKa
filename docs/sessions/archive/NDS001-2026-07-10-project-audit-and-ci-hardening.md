---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "NDS001"            # First FOUNDER-DIRECTED (NDS) session to actually
                                   # run + finalize. The NDS track had a pointer prompt
                                   # (vendor-menu-templates) that was never executed — its
                                   # work shipped on the S-track (S018) — so no NDS row was
                                   # ever recorded; this session cleanly claims NDS001.
date:          "2026-07-10"        # ran 2026-07-10 → finalized 2026-07-11
slug:          "project-audit-and-ci-hardening"
parent_session: "none"            # founder-directed root of the NDS track. Review → RNDS001.
status:        "DONE"              # DRAFT → PLANNED → IN_PROGRESS → DONE | BLOCKED  (finalized 2026-07-11)
task_domain:   "infra"             # full-project audit + CI/test-infra + governance-doc sync
touches_money: false               # migration = grants/RLS/REVOKE hygiene only; NO payment,
                                   # settlement, or funds-movement logic changed
touches_trust_or_identity: true    # FORCE ROW LEVEL SECURITY backfilled onto trust_profile +
                                   # person (defense-in-depth; postgres bypasses via
                                   # rolbypassrls → no behaviour change, re-verified anon-denied)
drl_impact:    "none"              # no intelligence/prediction/reputation touched
touches_dormant_capability: "none"
next_prompt_mode: "founder-directed"  # NDS §6 — the next directed session awaits founder
                                   # direction; not auto-chained.
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Founder-Directed Session Record
### NDS001 · 2026-07-10/11 · "project-audit-and-ci-hardening"

> Not spawned from a template prompt — a founder-directed conversational session.
> Directive: *"carry out a deeper and comprehensive review, analysis and audit of
> this entire project and give me a detailed report of the current state,"* then,
> on the report, *"execute items 1–3 and follow your recommended order,"* followed
> by the fix/hardening follow-ons below. One session, start to finish.

---

## 1 · What the founder directed
1. A deep audit of the whole project → a state-of-the-project report.
2. Execute the report's items 1–3 in the recommended order.
3. Fix the s018 concurrency `[1c]` teeth.
4. Add the concurrency harness to CI.
5. Add the "stop-the-line" discipline to the corrections register.
6. Fold the s018 concurrency proof-count fix into the runner.

## 2 · What was delivered

**Audit (read from source + live DB + CI).** Verified the fable-bible's claims
against the code rather than trusting them: full SQL sweep + concurrency green,
`flutter analyze`/`test` clean, crown-jewel invariants (trust non-exposure,
anon-denied write RPCs) probed live. **Headline finding: CI had never once been
green** — every run since the workflow's creation (2026-07-05) failed, and the
local dev DB's out-of-band grants had masked a whole chain of clean-apply
failures. Reported N1–N6 with evidence.

**Remediation (9 commits, all pushed, CI green on the runner):**
| Commit | Concern |
|---|---|
| `6faedad` | Hygiene migration `20260710130000` — `service_role` EXECUTE on the discovery feeds (the s014 CI failure), FORCE-RLS backfill on the 10 pre-S012 foundation tables, R004-F1 anon REVOKE on `create_gathering`/`publish_gathering`/`go_live` |
| `c8fcc54` | CI `flutter-checks` job (analyze + unit tests, pinned 3.41.9) |
| `2839457` | Runner counts the `[N] PASS` assertion dialect (s023/s024 no longer read "0 assertions") |
| `f0a1c05` | Docs sweep — NEXT.md → S028, corrections B1/E1 corrected, roadmap M0 boxes checked, state-doc annotated |
| `30726a2` | Three clean-apply test fixes (s015/s017/s018) — assert anon **denied at the privilege level** on vendor/money tables (not a granted "residual") |
| `13dc6f6` | s018 `[1c]` teeth fix — re-grant `authenticated` on the lock-stripped twin (REVOKE-FROM-PUBLIC had stripped it) |
| `b9c2714` | Run the two-session concurrency harness in CI |
| `254a7ad` | Ratify **E1a** — a red CI is a stop-the-line signal |
| `fa2131c` | Runner counts all 9 concurrency proofs (F003 row was missed) |

## 3 · Verification (evidence, not assertion)
- **First green CI run in the project's history: 2026-07-10.** Confirmed on the
  runner: `check-and-test` + `flutter-checks` both success; the concurrency step
  ran (not skipped).
- Full `run_all_tests.sh` sweep green against a **`supabase db reset` clean DB**
  (the authoritative clean-apply state, not the drifted dev DB): 21 SQL suites +
  **9 concurrency proofs**, exit 0.
- Live probes post-migration: anon still denied on `trust_profile`; anon lost
  EXECUTE on the three organiser write RPCs; `authenticated` retained them;
  `service_role` has the feeds; FORCE flags set on the 10 tables.

## 4 · Root-cause lessons (now in memory + the register)
- **The dev DB drifts from clean-apply and masks failures.** The reliable oracle
  is a `supabase db reset` clean DB (env `SUPABASE_GO_BINARY=…/supabase-go`; the
  `storage container unhealthy` exit=1 is the WSL2 false alarm — migrations still
  applied), then `run_all_tests.sh` (it continues past failures, unlike CI's
  fail-fast loop).
- **The auto-grant trap is subtler than "anon+auth always get a direct grant."**
  On a clean DB a fresh function has only the PG default EXECUTE-to-PUBLIC, so a
  role's access can run *through* PUBLIC — a `REVOKE FROM PUBLIC` then quietly
  strips a role you meant to keep (the [1c] bug; the same shape as the three
  vendor-table test fixes).

## 5 · Carries → RNDS001 (review owed)
- **Review owed: RNDS001.** Gates were **not** run as independent subagents this
  session — the changes were live-DB-verified inline and the founder was in the
  loop at each step. The hygiene migration touches the trust/identity RLS surface
  (FORCE RLS on `trust_profile`/`person`) and grant hygiene on money-adjacent
  paths, so an independent `zuka-reviewer` + `zuka-security` pass is the
  convention (routing: schema_change → zuka-reviewer + zuka-backend; trust →
  zuka-security). Behaviour was re-verified anon-denied, but independence is the
  backstop.
- **Non-blocking, still open (recorded in the register + memory):** "a red CI is
  a stop-the-line signal" is now ratified (E1a) but not yet wired as an automated
  reminder; the concurrency-in-CI addition is new and has only two green runs of
  history.
- **Superseded pointer cleaned:** the never-run NDS001 vendor-menu-templates
  prompt (its work shipped as S018) is retired from `NEXT_DIRECTED.md`; the next
  directed session awaits founder direction.

## §7 · HAND-OFF SUMMARY
```
SESSION NDS001 — DONE (founder-directed)
Did:        Deep full-project audit → state report; then executed the remediation:
            turned CI from never-green to green (first time in project history),
            fixed a chain of clean-apply drift failures the dev DB had masked,
            fixed the s018[1c] concurrency teeth, put the concurrency harness in CI,
            ratified the "red CI = stop-the-line" discipline, and synced the
            register / roadmap M0 / NEXT pointer with landed truth.
Changed:    supabase/migrations/20260710130000_hygiene_grants_force_rls.sql (NEW)
            supabase/tests/{s015,s017,s018_vendor_menu_templates}.sql (anon-denial fixes)
            supabase/tests/s018_concurrency/s018_01_s010_velocity.sh (teeth re-grant)
            supabase/tests/run_all_tests.sh (assertion + proof-count fixes)
            .github/workflows/supabase-checks.yml (flutter job + concurrency step)
            docs/fable-bible/{01,02,05}.md (register/roadmap/state sync + E1a)
            docs/sessions/NEXT.md (S028 promoted) · this record · _INDEX row
Commits:    6faedad c8fcc54 2839457 f0a1c05 30726a2 13dc6f6 b9c2714 254a7ad fa2131c
            (explicit-path staged, no AI trailer; all pushed to origin/main)
Verify:     First-ever GREEN CI (2026-07-10), confirmed on the runner (both jobs +
            concurrency step ran). Clean-DB sweep 21 SQL + 9 concurrency proofs, exit 0.
Next:       Founder-directed — the NDS track awaits direction. Standing candidate:
            RNDS001 (independent zuka-reviewer + zuka-security pass on 6faedad's
            RLS/grant changes). Backend S-track NEXT.md = S028 (free-ticket path).
Audit:      _INDEX.md NDS001 row added · NEXT_DIRECTED.md pointer refreshed ·
            RNDS001 owed · memory: ci-never-green-s014-drift (RESOLVED + lessons).
Watch-outs: the dev DB drifts from clean-apply (reset to reproduce CI truth);
            REVOKE-FROM-PUBLIC can strip a role that only had access via PUBLIC;
            a red CI now blocks finalize (E1a).
```

Then stop. Do not begin the next task in this session.
