---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S019"
date:          "2026-07-05"
slug:          "vendor-credential-activation"
parent_session: "S018"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"         # vendor credential + scan-time activation — BUT it
                                   # re-touches check_in_ticket() (smart_bucket_qr scan
                                   # path) → zuka-security is MANDATORY (S013-F0 throttle)
touches_money: false               # READS vendor_company.fee_cleared (a boolean cache);
                                   # moves/records NO money — writes no ledger entry.
                                   # Money-posture-adjacent: it ENFORCES the C fee-lock.
touches_trust_or_identity: false   # but the scan path is security-critical; the S013-F0
                                   # per-RPC PIN throttle is a load-bearing invariant.
drl_impact:    "none"              # a presence record + a boolean-gated branch; no intelligence
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S019 · 2026-07-05 · "vendor-credential-activation"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **S018** (commission-lock). S018 built the
> `fee_cleared` derivation this session **reads**; **B was blocked on C — now
> unblocked.**
>
> **This session re-touches `check_in_ticket()` — the Crown-Jewel scan path.**
> That function carries the **S013-F0 (CRITICAL, R013)** per-RPC PIN throttle
> whose *placement is load-bearing*. A `CREATE OR REPLACE` that reproduces the body
> incorrectly re-opens a venue-wide door-DoS. So §3's **plan-gate is mandatory**
> (security-critical scan-path change), and the **`zuka-security` gate is not
> optional**.
>
> **Framework (reach-for):** **RACE** (new feature: credential → activation) for the
> build shape; **PACT** for the throttle-preservation / fee-lock trade-off reasoning.

---

## 0 · IDENTITY & CONTEXT LOAD

Loaded SOUL.md (red lines 4/5/6: non-aggregator, zero-login discovery sacred,
Africa-first no-added-latency), CLAUDE.md, Bible Vol 14 Ch6/7/15 + Vol 10 Ch11,
`DESIGN_Vendor_Marketplace.md` §1/§2/§5/§7, `S018_review.md` (R018), `_INDEX.md`.
ZUKA is Human Participation Infrastructure — Kampala's zero-login discovery +
3-tap ticketing MVP, dormant continent-scale architecture underneath.

---

## 1 · PREFLIGHT — PASS

Real project repo at root (remote `Kiyingijmc/zUKa`), 9 `.claude/agents/`
present, `docs/sessions/_INDEX.md` present, Postgres reachable directly via
`psql` (WSL2 `supabase` CLI shim broken, per project memory — used `psql`
direct throughout). Ground truth confirmed: current `check_in_ticket()`
located (`20260704100002_pin_hardening_functions.sql:160`, S013-F0 throttle
present, crypt-first, keyed on `gathering_id`, 10/10min); `commission_debt_ledger`
+ `fee_cleared` derivation real (S018); `vendor_presence` absent; `vendor_team`
present; next free suite = `s016`. Full **S004–S015 sweep: 12/12 green** before
starting.

---

## 2 · THE ONE TASK — delivered as scoped

**Task title:** Vendor Session B — credential + scan-time activation (Route A
only): define the vendor credential, create the `vendor_presence` lifecycle
table, and extend `check_in_ticket()` in place so that scanning a
**vendor-class** credential reads `vendor_company.fee_cleared` off the
already-locked scan path and either **activates** the listing
(`VendorPresenceActivated`) or **blocks** it with a gate-visible message
(`VendorPresenceBlocked`).

**Plan-gate judgment call #1 (founder-directed):** the credential (`ticket.id`)
needed to resolve to a `vendor_team_id`, and nothing in S011 linked a ticket to
a vendor_team yet. Founder directed: add a nullable `ticket.vendor_team_id` FK
(RESTRICT), resolved off the already-`FOR UPDATE`-locked ticket row — zero
extra query, zero extra latency, NULL for the 99% non-vendor path. Session D's
`register_vendor_credential()` will populate it at issuance; this session's own
tests populate it directly via INSERT (S018's "insert directly to exercise the
branch" pattern).

**Delivered exactly as scoped — grounded in Design §7 SESSION B + §1 + §2:**
1. Credential shaping: `ticket_type` gains `'vendor'`, `provenance_origin` gains
   `'vendor_listing_fee'` (forward-only CHECK updates, no new ticket states).
2. `ticket.vendor_team_id` nullable FK → `vendor_team` (judgment call #1).
3. `vendor_presence` — mutable listing-lifecycle entity (NOT append-only):
   `vendor_team_id`/`gathering_id`/`credential_id` FKs, `status` CHECK
   (DORMANT|ACTIVATING|LIVE|PAUSED|CLOSED), CanonicalEntity metadata +
   `set_updated_at`. RLS: owner-or-team-member read (S011's
   `_vendor_company_ids_for_caller()`, team-visible — unlike the S018 ledger,
   correct here per Design §1 "shared accountability"); no client-role write.
4. `check_in_ticket()` extended in place (`DROP FUNCTION` + `CREATE FUNCTION` —
   **not** `CREATE OR REPLACE`: Postgres rejects a changed `RETURNS TABLE`
   column list under `OR REPLACE`, 42P13, verified against live PG 17.6 — a
   real finding not anticipated by the original prompt wording, documented in
   the migration and confirmed safe by every gate). Body reproduced
   **byte-identical** to the S013-hardened version (crypt-first PIN throttle,
   `gathering_id` key, 10/10min) apart from: two extra SELECT columns
   (`ticket_type`, `vendor_team_id`), the vendor branch after the existing
   event inserts, and the extended `RETURNS TABLE` (+1 nullable
   `vendor_lock_message TEXT`). `fee_cleared` read as a **plain SELECT, no
   `FOR UPDATE`** (R018 deadlock note honoured explicitly). A blocked listing
   is NOT a check-in failure — the Person stays CHECKED_IN; neither branch
   ever RAISEs after its event INSERT (trap #3).
5. Two new events — `VendorPresenceActivated` / `VendorPresenceBlocked` —
   registered in Vol 14 Ch15 same-commit.
6. `s016_vendor_credential_activation.sql` — 11 hard-fail assertions (7
   numbered cases incl. one bonus): fee-cleared activation, locked block +
   Person-still-CHECKED_IN, non-vendor regression, S013-F0 throttle
   preservation (mirrors s013 verbatim), RLS (owner/team/cross-company/anon/
   no-client-write), `RETURNS TABLE` shape, unlinked-team defensive block.
   Full **S004–s016 sweep: 13/13 green**. Teeth proven twice independently
   (this session's own mutation test + `zuka-tester`'s own from-scratch
   mutation test) — both aborted non-zero on a deliberate break, both
   discarded the scratch copy.

**Out-of-scope items — confirmed untouched by `zuka-reality-checker` via git
diff:** `register_vendor_credential()`, commission accrual writes (open
B-vs-D question, correctly left unsettled), `vendor_feed()`,
`vendor_status_toggle()`, the vendor console, `vendor_category`/
`vendor_credential_fee`/terms/menus, Route B/`attendance_presence`,
`vendor_company.reputation`, `discovery_feed()`.

---

## 3 · EXECUTION RULES — followed

Plan-gate stated and founder-confirmed before any code (reproduction plan,
`vendor_presence` schema/RLS, trap-#3 avoidance, DRL/CRL none). All named
gates ran (see §4a). Small reviewable steps; the `check_in_ticket` diff was
shown explicitly.

---

## 4 · DEFINITION OF DONE — FILLED, S019

- [x] **Credential CHECKs updated** — `ticket_type` accepts `'vendor'`,
      `provenance_origin` accepts `'vendor_listing_fee'`; migration forward-only.
- [x] **`vendor_presence` exists** — mutable lifecycle table (NOT append-only),
      FKs to `vendor_team`/`gathering`/`ticket`, `status` CHECK, RLS
      owner/team-read + no client write (test [5a-5e]).
- [x] **`check_in_ticket()` vendor branch correct** — vendor credential +
      `fee_cleared` true → `vendor_presence` LIVE + one
      `VendorPresenceActivated` (test [1]); `fee_cleared` false → one
      `VendorPresenceBlocked` + non-NULL `vendor_lock_message` **and the
      Person is still CHECKED_IN** (test [2]); non-vendor ticket unaffected
      (test [3]); unlinked-team defensive block (test [7], bonus coverage).
      All hard-fail.
- [x] **S013-F0 throttle preserved** — test [4] proves the PIN throttle
      behaves exactly as S013 shipped (correct PIN never gated; crypt-first
      ordering intact). Independently confirmed byte-identical by
      `zuka-security` + `zuka-backend` (diff of the assert line: identical
      key, params, placement) and by the founder's own line-by-line
      verification. **No CRITICAL regression of the door path.**
- [x] **`RETURNS TABLE` extended safely** — one nullable
      `vendor_lock_message TEXT` added (test [6], `pg_proc` introspection
      confirms 5 columns); trap #4 (column qualification) honoured; existing
      4 columns unchanged.
- [x] **Events append-only + registered** — `VendorPresenceActivated` /
      `VendorPresenceBlocked` emitted (block path emits *before* any raise —
      trap #3), both added to the Vol 14 Ch15 registry same-commit.
- [x] **Tests enforce, not narrate** — `s016` 11/11 hard-fail
      (`RAISE EXCEPTION`); full **S004–s016 sweep 13/13 green**; teeth proven
      twice independently (mutation test + `zuka-tester`'s own re-run).
- [x] **No out-of-scope files** — confirmed by `zuka-reality-checker` via git
      diff (SHIP verdict).
- [x] Forward-only, committed (no AI trailer) — `7fa1d39`. No locked-stack
      drift; no secrets. Bible edit + both migrations + the test landed in
      **one atomic commit** (R018 same-commit convention honoured).
- [x] Relevant Bible volumes accurate — Vol 14 Ch15 registry updated
      same-commit.

### 4a · Standing DoD — FILLED

- [x] **Gates ran** — `zuka-security` **PASS-WITH-FIXES** (1 MED fixed
      in-session: `vendor_presence` missing explicit REVOKE
      INSERT/UPDATE/DELETE/TRUNCATE from anon/authenticated, the Supabase
      auto-grant trap on this new table — closed; 2 LOW carried, see below)
      · `zuka-backend` **PASS** (faithful S013 reproduction confirmed by
      diff, vendor-branch logic correct, 3 non-blocking concerns carried) ·
      `zuka-tester` **PASS** (teeth independently re-verified via its own
      from-scratch mutation test; no NOTICE-only sinks, no `WHEN OTHERS`
      masking, coverage complete) · `zuka-reviewer` **PASS** (ADR-015/021/022/014
      conformance clean; 2 minor non-blocking observations) ·
      `zuka-reality-checker` **SHIP** (Route-A/Phase-1 scope held exactly, no
      D/E/F creep; the `vendor_team_id` FK judgment call confirmed correct) ·
      `zuka-legal` **PASS** (light pass — no DPPA/NPS concern; the gate
      message shows business/company debt, not natural-person personal data;
      B moves no money at all).
- [x] **Tests enforce, not narrate** — hard-fail, re-runnable; chain sweep
      green; teeth proven twice.
- [x] **Crown-Jewel scan path intact** — `check_in_ticket` reproduced with the
      S013-F0 throttle placement verbatim; a correct operator PIN is never
      gated (proven by test + 2 independent gate diffs + founder's own
      line-by-line check).
- [x] **No latency added to check-in** (Africa-first, ADR-021) — the vendor
      branch runs only for `ticket_type='vendor'`; the common LIVE path is a
      single plain SELECT (no aggregate); the balance aggregate only runs on
      the rare blocked path.
- [x] **No raw PII in the immutable store** — the two events carry
      `vendor_team_id`/`gathering_id`/`ticket_id`/`vendor_presence_id` by
      reference; no raw personal data.

Present this checklist filled in. **Do not claim done with unchecked boxes.**

---

## 5 · CONCLUSION GATE — CONFIRMED by founder

Founder independently verified (not just accepted the report): diffed the
S013-F0 throttle assert line byte-for-byte across old/new files, confirmed the
crypt-first placement and `gathering_id` key, confirmed the credential→team
plan-gate ruling (judgment call #1) was followed exactly including the
FOR-UPDATE-free `fee_cleared` read and the defensive NULL-team case, and
confirmed the in-session security REVOKE fix and test teeth are real.
**"Confirmed."**

Two carry-forward items flagged at confirmation time (neither a blocker):

1. **Commit atomically** — the Bible registry edit + both migrations + the
   `s016` test landed in one commit (`7fa1d39`), honouring the R018
   same-commit requirement.
2. **Sharpen the carried open question** (founder's exact framing, replacing
   the vaguer "no re-scan path" phrasing from the build session's own
   summary): *"A blocked vendor has no re-scan path back to LIVE" is a real
   tension with Ch 3G's "instant unlock, no appeal queue" — if a vendor is
   blocked at the gate (fee not cleared) and then settles, they're already
   CHECKED_IN and can't re-scan, so their listing never goes live —
   "instant unlock" silently isn't.* This is correctly not a B defect (B
   built activation-at-scan exactly per the design), but it needs an
   **explicit owner**: either **Session D** (`settle_commission_debt()`
   re-activates any blocked `vendor_presence` for that company in the same
   tx) or **Session F** (a console re-activate/toggle). Logged here with
   that framing, carried into `_INDEX.md` backlog and flagged prominently in
   the S020 prompt.

---

## 6 · NEXT SESSION PROMPT — written, see `docs/sessions/archive/S020-2026-07-05-vendor-organiser-setup.md`

`session_id`=S020, `parent_session`=S019, `date`=2026-07-05. Chosen: **Session
D** (organiser vendor setup — `register_vendor_credential()`, vendor
categories/fees/terms) — the natural next dependency (both S018's and S019's
own hand-offs named it default-next), and the session best positioned to
(a) close **R018-F1** (PSP-amount assert before any Flutterwave vendor-fee
webhook calls `settle_commission_debt()`), (b) resolve the **B-vs-D
accrual-write** open question, and (c) take explicit ownership of — or
consciously hand to Session F — the **blocked-vendor reactivation** gap the
founder sharpened at confirmation.

---

## 7 · HAND-OFF SUMMARY

```
SESSION S019 — DONE
Did:        Vendor credential + scan-time activation (Route A): 'vendor'
            ticket_type + 'vendor_listing_fee' provenance_origin,
            ticket.vendor_team_id link, vendor_presence lifecycle table
            (mutable, RLS owner/team-read), check_in_ticket() vendor branch
            (LIVE activation / blocked-with-message, S013-F0 throttle
            byte-preserved, fee_cleared read lock-free per R018),
            VendorPresenceActivated/Blocked registered Vol 14 Ch15.
Changed:    supabase/migrations/20260705110000_vendor_credential_presence.sql,
            supabase/migrations/20260705110001_fn_check_in_ticket_vendor_branch.sql,
            supabase/tests/s016_vendor_credential_activation.sql,
            supabase/tests/s011_vendor_marketplace_foundation.sql (test [10]
            forward-corrected),
            docs/architecture/bible-v4/14_Ticketing_Commerce.md
Commit:     7fa1d39
Next:       SESSION S020 — "vendor-organiser-setup" (Vendor Session D)
            → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated
Watch-outs: (1) S013-F0 throttle byte-preserved — independently re-verified
            twice (2 gates + founder line-by-line diff) — must stay that way
            through every future check_in_ticket() touch. (2) The
            credential→team link (ticket.vendor_team_id) is currently ONLY
            populated by direct test INSERT — Session D's
            register_vendor_credential() is what makes it real at issuance;
            until then, no real vendor credential exists in production.
            (3) SHARPENED (founder, at confirmation): a blocked vendor has NO
            re-scan path back to LIVE after settling — "instant unlock, no
            appeal queue" (Ch 3G) silently isn't true today. Needs an
            explicit owner (D's settle_commission_debt() re-activating
            in-tx, or F's console toggle) — do not let this drop silently.
            (4) zuka-security MED (pre-existing, NOT this session's to fix):
            vendor_company (S011) and commission_debt_ledger (S018) still
            lack the explicit write-REVOKE vendor_presence now has —
            candidate for a future hygiene session. (5) R018-F1 (Session D
            PSP-amount assert) and R018-F2 (concurrency harness) stand
            unchanged, both still owed.
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
