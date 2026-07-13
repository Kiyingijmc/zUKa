---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S031"
date:          "2026-07-13"
slug:          "settlement-recovery-gathering-terminal-guard"
parent_session: "RS030"
status:        "DONE"
task_domain:   "payment_rails"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"
touches_dormant_capability: "none"
model:         "opus-4.8"
closes:        "RS030-F1"
---

# ZUKA — Session S031 · recovery guard: no resurrection into a dead Gathering

**One task, one branch, one reason string.** Closes **RS030-F1** (MED): the S030
EXPIRED-recovery branch checked tier capacity but never read `gathering.status`,
so a verified-successful late webhook resurrected a paid ticket to `ISSUED` even
when the Gathering was **ENDED / CLOSED / CANCELLED**. Buyer paid, ticket
conferred nothing, **no human was flagged** — pre-S030 that delivery RAISEd loud;
S030 turned it into a silent success into a useless state. The `REFUND_QUEUED`
machinery S030 itself built was the correct route and was simply not taken.
**S031 takes it.**

---

## 1 · Plan-gate rulings (founder, 2026-07-13 — verbatim intent)

**① Guard placement & precedence — CONFIRMED, with a corrected rationale.**
Guard sits in the EXPIRED+successful path **after** the HIGH-1 replay guard and
the MISMATCH integrity guard (both byte-unchanged, both still take precedence),
**before** the tier-capacity block. `gathering.status IN ('ENDED','CLOSED',
'CANCELLED')` → `REFUND_QUEUED` with `reason='gathering_terminal_at_recovery'`;
capacity untouched; **no tier lock taken**.

The gathering row is read **unlocked**, deliberately. The founder corrected the
reasoning the security gate offered: there is **no lock cycle today** (`go_live`/
`publish_gathering` lock gathering alone — `fn_go_live.sql:34`,
`fn_publish_gathering.sql:34`; `create_tier` goes gathering→tier —
`fn_create_tier.sql:86`; `confirm` goes ticket→tier). The real reason to leave it
unlocked is that **the guard has no serialization semantics to protect** — even a
locked read cannot stop a gathering ENDing 1 ms after resurrection. Locking would
buy **zero invariant** and put a row lock on a hot row in the money path. That is
the rationale recorded in the migration (RS028-F4 advisory-class TOCTOU;
locking is not merely deadlock-risky, it is *semantically pointless*).

**IMPLEMENTATION CONSTRAINT (load-bearing).** Do **not** write a second refund
emitter. Set the routing decision, then **fall into the existing shared refund
block** byte-unchanged:

```
IF v_gathering_status IN ('ENDED','CLOSED','CANCELLED') THEN
    v_has_room      := false;
    v_refund_reason := 'gathering_terminal_at_recovery';
ELSIF v_tier_id IS NULL THEN   -- existing A1 branch, byte-unchanged
ELSE                           -- existing tier FOR UPDATE block, byte-unchanged
END IF;
```

This earns zuka-security's **C4 for free**: the terminal route *inherits* the
shared block's `PaymentIntentVerified` emit, so the HIGH-1 replay guard is armed
automatically and **cannot drift** from the tier-full route. No tier lock on the
terminal path. Diff stays minimal.

**② Event grammar — CONFIRMED.** No new event type, no Vol 14 Ch15 edit.
`PaidTicketRefundQueued` already carries `reason` as a payload field; this adds a
third value. Evidence: **Ch15 (`14_Ticketing_Commerce.md:236-241`) registers event
TYPES only and never enumerates reason values** — a payload-value addition is not
a registry change. ADR-015 clean.

**③ Concurrency scope — CONFIRMED.** No new `s018` scenario. `s018_12` stays green
as the non-regression. *(See §5 — the harness itself needed a correctness fix; no
new scenario was added.)*

**④ `_TEMPLATE §4a` bundling — AMENDED.** Neither "bundle into the money commit"
nor "hold separate": bundle the trap-9 corollary **in this session but in the
FINALIZE/DOCS commit**, so the money-migration commit stays pure money code and
the security/legal DIFF gate reviews money and nothing else.

**Legal's HIGH (constructive knowledge) — disposition ACCEPTED.** Emitting a
dated, machine-readable record that ZUKA *knows* a buyer paid for nothing creates
constructive knowledge; unworked, that is worse evidence than ignorance. But the
posture is **S030's, not S031's** (the queue and emitter already exist with two
reason values); not emitting is the option legal condemns hardest ("manufactures a
record asserting the buyer got what they paid for"); and the queue is **empty —
no real buyers yet**. It therefore **binds go-live, not this merge**. The existing
carry named only a *number*; legal asked for both. Upgraded to a
**GO-LIVE-BLOCKING** carry: **named human owner + turnaround window N, both unset,
both binding before the first real buyer.**

---

## 2 · What shipped (code commit — money only)

**`supabase/migrations/20260713110000_fn_confirm_ticket_payment_gathering_terminal_guard.sql`**
— one forward-only `CREATE OR REPLACE`. The **entire** semantic change is two
hunks:

1. `DECLARE`: `+ v_gathering_status TEXT;`
2. The EXPIRED+successful capacity block gains a leading branch (ruling ①).

**Byte-preservation — the trap-9 corollary APPLIED, not merely proposed.** The new
body was generated **programmatically from `prosrc` of the LIVE function**, with
exactly two anchored edits — never retyped, never rebuilt from a historical
migration file. Proven twice:
- **pre-apply:** the LIVE `prosrc` was confirmed byte-identical to the S030
  migration file body (so the baseline was real ground truth, not a cited file);
- **post-apply:** `diff` of LIVE `prosrc` before vs after = **exactly 2 hunks**.

Everything else — `:97` catch-all RAISE, the idempotent set, HIGH-1, MISMATCH, A1
NULL-tier, tier-gone, both event grammars, the whole PAYMENT_PENDING path — is
byte-preserved **by construction**.

**Precedence chain (unchanged order, one insertion):**
`replay(HIGH-1)` → `MISMATCH` → **`gathering-terminal`** → `tier-full` /
`tier-missing`. MISMATCH deliberately stays *ahead* of the new guard: a mismatched
amount into a dead gathering must still flag MISMATCH and **not** transition — we
do not queue a refund for a sum we do not trust.

**ACL (trap 1, effective — `has_function_privilege`, never REVOKE text):**
`anon=f · authenticated=f · service_role=t`.

---

## 3 · Tests (`s027` extended — hard-fail only, `RAISE EXCEPTION`)

| § | Proof |
|---|---|
| `[16]` | ENDED + **room in tier** → `REFUND_QUEUED`, `reason='gathering_terminal_at_recovery'`; **not** resurrected (no `TicketResurrected`); capacity untouched; flag payload human-executable; **`PaymentIntentVerified` emitted** (C4 — arms the replay guard) |
| `[17]` | **CLOSED** and **CANCELLED** route identically (parameterized) |
| `[18]` | **PRECEDENCE:** ENDED **and** tier genuinely full → reason is `gathering_terminal_at_recovery`, **not** `tier_full_at_recovery`; capacity untouched. Made non-tautological: the sweep releases the last slot, a **real live buyer takes it (ISSUED)** while the webhook is in flight, so *both* conditions truly hold |
| `[19]` | Replay after terminal routing → no-op (`REFUND_QUEUED` already in the idempotent set), **zero** new events |
| `[20]` | **BOUNDARY:** a **PUBLISHED** (not-yet-live) gathering is **not** terminal → recovery still resurrects to `ISSUED` and re-reserves the slot. With `[1]` (LIVE), this **bounds the guard on both sides** — it proves the guard does not over-reach |

Fixtures use the **real sweep** (`expire_pending_tickets(90)`) to produce the
EXPIRED states — no hand-forged expiry — and the gatherings are flipped terminal
**after** the sweep, which *is* the scenario (the gathering ends while the webhook
rides the retry tail).

**TEETH (trap 5 — a green test proves nothing until it can fail).** Restoring the
pre-S031 (S030) body and re-running `s027` makes **`[16]` fail** with
`expected (REFUND_QUEUED,false), got (ISSUED,f)` — **exit 3**. This is
simultaneously an **independent live reproduction of RS030-F1 itself**: the bug
was real, and the test detects its return.

**Full sweep: ALL SUITES GREEN** — 24 SQL suites (`s027` = **21** assertions, up
from 16) + **12 concurrency proofs**. Non-regression canaries green:
`s012` (25 — the qr-rotation canary that caught S030's trap-9 slip), `s015` (17),
`s018_12` (5/5).

---

## 4 · No client surface changed

`my_tickets` already returns `REFUND_QUEUED` to its owner and the RPC-contract §5
copy already covers the "refund pending" render (S030). **Zero client diff, zero
Edge Function diff** — the webhook function branches only on `MISMATCH` and
already logs+200s a `REFUND_QUEUED` return.

---

## 5 · DEVIATION (founder-approved post-hoc): the `s018_12` harness was reverting this migration

Ruling ③ said "no new `s018` scenario; `s018_12` stays green as the
non-regression." **No new scenario was added.** But `s018_12` turned out to be
**unsound as a non-regression proof**, and the session's own DoD would have been a
lie without fixing it.

**The defect.** `s018_12`'s `[12d]` teeth case strips the tier `FOR UPDATE` from
the live function, then restored it by **re-applying a hard-coded historical
migration file** (`MIG=20260713100001`, S030's). That **silently reverted the S031
guard from the live DB on every run** — and the restore check only asked *"is
`FOR UPDATE` back?"*, which cannot detect a reverted migration. Observed
directly: after a green `s018_12` run, the live function had **`GUARD STRIPPED`**.

So `s018_12` was passing by **first destroying the thing under test** — and it
would have done the same to **S032** (the carry below), and to every future
session touching this function.

**The fix (the trap-9 corollary applied to the harness — the last place in the
repo still violating it).** The strip was already live-derived (`pg_get_functiondef`);
only the *restore* was file-derived. Now the harness **snapshots the LIVE function
before the strip and restores from that snapshot**, verified by **md5 equality**
(not a substring probe). The stale `MIG` pin was removed. Result: `s018_12` 5/5
green **and** the guard survives it (`md5 f080eccf4196…`). No race scenario was
touched; `[12a]`–`[12d]` are unchanged and the teeth remain load-bearing.

---

## 6 · Gates (payment_rails — plan AND diff, no waiver)

| Gate | Plan | Diff |
|---|---|---|
| `zuka-security` | **PASS-WITH-CONDITIONS** (C1–C6) | **PASS-WITH-CONDITIONS** — C1–C6 all independently re-verified live (it re-derived the byte-preservation chain itself rather than trusting the builder). 0 CRIT. |
| `zuka-legal` | **PASS-WITH-CONDITIONS** | **PASS (merge clear)** — merge-blocking form of the owner/SLA condition **withdrawn**; 3 GO-LIVE-BLOCKING carries (§7) |
| `zuka-reviewer` | — | **PASS-WITH-CONCERNS** — migration clean, byte-preservation verified region-by-region; 3 concerns, all in the harness, **all fixed** (below) |
| `zuka-reality-checker` | — | **SHIP** — diff = ruled scope exactly; no Rule-3 machinery, no auto-refund, no S032 work |

Security's plan LOW (NULL `gathering.status` → falls through to resurrection) is
**dead by evidence**: `ticket.gathering_id` is `NOT NULL REFERENCES gathering(id)
ON DELETE RESTRICT` (`20260630130003_ticket.sql:26`), so the row always exists and
the status can never be NULL. Recorded as a comment; **no dead defensive branch
added**.

### What the diff gates caught — and what was fixed before merge

**The harness bug was observed happening IN THE WILD.** Mid-review, a **concurrent
session ran the old `s018_12` from the main worktree and deleted the S031 guard
from the live database** — and *nothing alerted*. The security gate caught it by
hashing `prosrc` and finding it byte-identical to the S030 body. This is not a
hypothetical: it is the exact failure the harness fix exists to stop, and it is why
the migration and the harness fix **must land atomically** (they do — one ff-only
merge of both commits).

| Finding | Gate | Disposition |
|---|---|---|
| **Trap clobbered `harness_teardown; purge`** — my first crash-safety trap registered a *second* `EXIT` handler; **bash replaces traps, it does not chain**, so teardown+purge silently stopped running and this suite's committed fixtures leaked into the dev DB every run | reviewer (MED) | **FIXED** — restore is now *chained* into the existing trap (`restore_stripped_fn; harness_teardown; purge` on `EXIT INT TERM`), matching the house pattern (`s018_03` `restore_trigger`, `s018_08/09` `restore_policy`). Verified: **0 leaked fixtures** |
| **Crash-safety was EXIT-only** — `INT`/`TERM` still hit the old handler, so a Ctrl-C between strip and restore left the money function **lock-stripped** | reviewer (LOW) | **FIXED** — trap covers `EXIT INT TERM` |
| **Snapshot poisoning** — if a run died mid-teeth, the *next* run would snapshot the **stripped** body as its "known-good" baseline, restore it faithfully, and print `[12d-restore] … byte-identical` **PASS** — certifying a corrupt money function | security (MED) | **FIXED** — fail-fast `[12d-pre]` precondition refuses to snapshot an already-stripped body. **Proven by deliberate break** (strip → harness refuses, exit 1). *My first attempt at this assert was itself vacuous* (`position('FOR UPDATE')` is true even when the tier lock is gone — the function has **two** `FOR UPDATE` clauses; the same flaw the old check had). Now anchored on the exact tier-lock text the strip removes |
| **Evidence overclaim** — the migration header + `s027[16]` claimed the terminal route's `PaymentIntentVerified` "arms the HIGH-1 replay guard," citing `[19]` as proof | reviewer (LOW) | **FIXED.** The gates *disagreed* (security asserted `[19]` proves arming); I checked the code and **the reviewer is right**. Once routed the ticket is `REFUND_QUEUED` — in the idempotent no-op set — so a replay short-circuits and **never reaches HIGH-1**; no path returns a `REFUND_QUEUED`/`REFUNDED` ticket to `EXPIRED`. The PIV emit is still correct, for two *honest* reasons: **payment-layer truth** (Flutterwave really did verify it) and **single-emitter non-drift**. Comments now say exactly that, and explicitly warn RS031 **not** to record `[19]` as C4 proof |
| **Unreproducible hash in a byte-preservation proof** — header cited `md5 cb48e02c…` as a `prosrc` hash; it is actually `md5(pg_get_functiondef(…))` | security (LOW) | **FIXED** — header now cites reproducible `md5(prosrc)` **before → after** (`e896e70c…` → `f080eccf…`) with the one-line query to re-derive them. A proof whose hash a reviewer cannot reproduce is not a proof |
| **`[18]` filler used a `[1]`–`[15]` buyer**, spending its S010 rate budget while the comment claimed otherwise | reviewer (nit) | **FIXED** — dedicated **Buyer6** fixture |
| `::regproc` would raise on a future overload | security (LOW) | **FIXED** — `::regprocedure` with the full signature |

---

## 7 · Carries

**[GO-LIVE-BLOCKING × 3 — `zuka-legal`, HIGH].** None blocks this merge (the queue
is empty, ZUKA is pre-launch); **all three bind before the first real buyer.**

1. **Refund queue has no owner and no SLA.** Upgraded from RS030's number-only
   carry: the queue needs a **named human owner** *and* a **turnaround window N**
   — **both unset**. Unworked, `PaidTicketRefundQueued` is *documented, dated
   knowledge* of unrefunded consumer money, which is worse evidence than
   ignorance. Publish the window in buyer-facing refund terms; align it with the
   Flutterwave merchant refund SLA.
2. **Active buyer notification (SMS-first).** `my_tickets` surfacing
   `REFUND_QUEUED` is **passive** disclosure — it needs the buyer to reopen the
   app, which a buyer whose gathering already ended will not do. Africa-first:
   SMS (Africa's Talking) is the channel that lands.
3. **The same human must own the MISMATCH alert stream.** Surfaced by the legal
   DIFF gate: because MISMATCH takes precedence over the terminal guard, a
   **wrong-amount** payment into a dead gathering flags `PaymentIntentFailed` and
   **never enters the refund queue**. The precedence is right ("we do not queue a
   refund for a sum we do not trust") and a human *is* flagged — but by a
   **different signal**. If one owner does not cover both streams, a buyer whose
   money sits at the PSP has **no route home**.

> **Do not let this migration read as cancellation-refund coverage.** `CANCELLED`
> here handles **one late webhook**, not organiser-initiated cancellation refunds
> (Vol 14 Rule 3 — dormant, and still its own go-live obligation).

**[DPPA standing constraint, recorded]** The `PaidTicketRefundQueued` payload is
**pseudonymised personal data — still personal data**: `owner_id` re-identifies
trivially and `tx_ref`/`flw_transaction_id` are payment identifiers linkable to a
Person. Whoever builds the operator refund console: **operator-role RLS**, and
`owner_id`/`tx_ref`/`flw_transaction_id` must **never** enter a B2B aggregate.
Corollary: a later **erasure/withdrawal request must not delete the records needed
to execute a pending refund** — retention there rests on legal obligation, not
consent.
- **[S032 — the same hole on the path every purchase travels]** *(founder-recorded;
  deliberately NOT built here)*. The normal **`PAYMENT_PENDING` → `ISSUED`** path
  (`…_expired_recovery.sql:408-448`) has **no `gathering.status` check at all**. A
  gathering that ENDs or is CANCELLED while a MoMo confirm is in flight issues a
  paid ticket into a dead gathering, unflagged. **It is not the same guard:** there
  the ticket still **holds** its reserved slot from `initiate_ticket_purchase`, so
  terminal routing must also decide whether to **release capacity** (cf. the
  failed-branch release at `:456-460`). Different capacity semantics, different
  test matrix, own money gates → **S032
  (`settlement-inflight-gathering-terminal-guard`)**.
- **[Observation, S032 fodder — not built]** `initiate_ticket_purchase` gates on
  tier/vendor/capacity but **not on `gathering.status`** at all: a ticket can be
  purchased for an already-ENDED gathering. Adjacent to the S032 carry; recorded,
  not actioned.
- **[Observation — RS030-F4 appears to be mistaken; deliberately NOT "fixed"]**
  RS030-F4 says `s027:15`'s "trap 5 — no NOTICE-only sinks" cite is wrong and
  should be trap 6. But `_CONTEXT_CAPSULE.md` numbers **trap 5 = "NOTICE-only tests
  can't fail"** and trap 6 = raw-PII. **`s027` is already correct**; applying F4
  would have *introduced* an error. Left untouched.
- **[NEW — `zuka-security` LOW] No standing drift assertion that the live function
  matches its newest migration.** Today's in-the-wild revert is the *generalized*
  trap-9 failure: a money-path guard vanished from a running DB and **nothing
  detected it**. The `s018_12` fix stops one specific reverter; it does not detect
  the next one. Cheap fix, not built here (out of ruled scope): a CI/post-suite
  check comparing `md5(prosrc)` of `confirm_ticket_payment` against the body of the
  newest migration that defines it. **Would have caught this instantly.** Good
  candidate to bundle into S032.
- **[Unverified — `zuka-security`, worth one glance in S032]** the webhook Edge
  Function is unchanged by this diff, but `REFUND_QUEUED` is now returned on a path
  that previously returned `ISSUED`. Confirm it does not treat non-`ISSUED` as a
  5xx (which would trigger Flutterwave retries). Believed fine (it logs+200s), not
  re-proven this session.
- *(unchanged carries)* Appendix D event registry = stale pre-S009 snapshot ·
  revenue consumers must key off `TicketPurchased` · RS030-F2 refund-amount
  attestation (by-design gap, reconciliation surface later).

---

## 8 · Definition of Done

- [x] Plan-gate ruled (placement/precedence · event grammar · concurrency scope ·
      §4a bundling) + founder-confirmed **BEFORE** code
- [x] Guard live; **byte-preservation proven by diff vs `pg_get_functiondef` /
      `prosrc` of the LIVE fn** (recorded in the migration header); ACL re-verified
      (`anon=f/auth=f/service_role=t`)
- [x] `s027` extended (`[16]`–`[20]`) green + `[1]`–`[15]` non-regression +
      `s018_12` green + **full sweep green** (24 SQL + 12 concurrency)
- [x] **Teeth proven** — guard stripped ⇒ `[16]` fails, exit 3 (and RS030-F1
      independently reproduced)
- [x] `zuka-security` + `zuka-legal` sign-offs recorded (plan **and** diff)
- [x] RS030-F1 marked **CLOSED** in `docs/session-reviews/RS030.md`
- [x] Worktree merged ff-only; explicit-path commits; no AI trailer; finalized
      (DONE + archive + `_INDEX` row)

---

## 9 · Hand-off

```
SESSION S031 — DONE  (closes RS030-F1)
Shipped:    1 forward-only migration (gathering-terminal → REFUND_QUEUED routing);
            s027 +5 sections [16]-[20]; s018_12 restore-mechanism fix
Byte-pres:  proven vs LIVE prosrc, 2 hunks total (trap-9 corollary APPLIED)
Teeth:      guard stripped → [16] fails exit 3 = RS030-F1 reproduced live
Sweep:      ALL GREEN — 24 SQL suites + 12 concurrency proofs
Money:      no funds move; routes an already-verified payment to the existing
            human queue (ADR-014, wallet frozen, money stays at the PSP)
Deviation:  s018_12 was reverting this migration from a hard-coded S030 file —
            fixed to restore from a LIVE snapshot (md5-verified). No new scenario.
Carries:    [GO-LIVE-BLOCKING] refund queue: named owner + turnaround N, both unset
            [S032] same hole on the PAYMENT_PENDING→ISSUED path (holds its slot —
                   different capacity semantics; do not conflate)
Review:     RS031 owed (independent sitting — touches_money)
```
