---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S032"
date:          "2026-07-14"            # completed (migration 20260714); rulings 2026-07-13
slug:          "settlement-inflight-gathering-terminal-guard"
parent_session: "RS031"
status:        "DONE"
task_domain:   "payment_rails"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "none"
touches_dormant_capability: "none"
model:         "opus-4.8"
closes:        "RS031 Next-build in-flight hole; RS031-F1 (comment); RS031 innovation #1 (drift assert)"
---

# ZUKA — Session S032 · in-flight guard: no ISSUE into a dead Gathering

**Sibling of S031, not a copy.** Closes the **in-flight `PAYMENT_PENDING→ISSUED`
hole** (RS031's *"Next build: S032"* item / the S031-diff `zuka-security` MED —
**not** RS031-F4, which is the separate MISMATCH go-live carry). The normal
purchase path transitioned a verified-successful payment straight to `ISSUED`
with **no `gathering.status` read at all**. A gathering that ENDs or is CANCELLED
while a MoMo confirm is in flight issued a **paid ticket into a dead gathering,
unflagged** — on the path **every purchase** travels, not S031's rare TTL-swept
recovery path.

---

## 1 · The two differences from S031 (why this was its own session)

1. **The reserved slot.** On S031's EXPIRED-recovery path the sweep had already
   released the capacity slot. On **this** `PAYMENT_PENDING` path the ticket
   **still holds its reserved slot** — so terminal-routing had to make a capacity
   decision S031 never faced (ruling Q1).
2. **No shared refund block to fall into.** S031's terminal route reused an
   existing shared emitter. This path had none — the refund emitters lived inside
   the EXPIRED branch — so S032 had to *add* refund-routing to a path that had
   none (ruling Q2).

Both gates independently converged on the same answer, and `zuka-security` made
the load-bearing point: the release-vs-not divergence is itself **why two
separate inline emitters are correct** — a hoisted shared block would get
capacity wrong for one of the two callers. *"The byte-preservation argument is
secondary; the correctness argument is primary."*

---

## 2 · Plan-gate rulings (founder, 2026-07-13)

| # | Ruling | Note |
|---|---|---|
| **Q1** | **RELEASE** the still-held slot — bare `GREATEST(tickets_sold-1,0)` UPDATE, byte-mirroring the failed branch | Both gates: **required** for capacity honesty, not merely defensible. A held slot on a dead tier is a phantom counting a `REFUND_QUEUED`, not `ISSUED`, ticket. |
| **Q2** | **Two inline emitters, no hoist** | Security's correctness argument primary (capacity divergence). Emit byte-identical to the EXPIRED refund emit; **no `TicketPurchased`**. |
| **Q3** | `reason='gathering_terminal_at_payment'` | Distinct from S031's `_at_recovery`; ADR-015 clean (Ch15 registers types, not reasons). |
| **Q4** | Precedence **unchanged**: `MISMATCH > gathering-terminal > issue` | A wrong-amount payment into a dead gathering still flags MISMATCH — we do not queue a refund for a sum we do not trust (RS031-F4 posture). |
| **Q5** | **Bundle** the RS031-F1 comment repair | Condition: must land in the **prosrc body**, not just the header — the exact RS031-F1 defect. |
| **Q6** | **Fold in** the drift assert, **own commit** | Condition: ships with **teeth** (proven RED on simulated drift) or defers. Teeth proven → folded in. |
| **PIN** | Guard fires on `p_status='successful'` **only** | A FAILED payment into a terminal gathering still goes FAILED + releases — no refund owed on a failed payment. Failed branch byte-unchanged. |

---

## 3 · What shipped

**Money commit (`1038dbb`) —**
`supabase/migrations/20260714090000_fn_confirm_ticket_payment_inflight_gathering_terminal_guard.sql`
+ `s027` sections `[21]`–`[25]`. **Byte-preservation (trap-9 corollary applied):**
body generated programmatically from `prosrc` of the LIVE (S031) function; the
complete diff is **exactly two anchored hunks** —
1. the new in-flight guard inside `IF p_status = 'successful'`, and
2. the RS031-F1 comment repair (comment-only, EXPIRED branch).
Reproducible `md5(prosrc)`: `f080eccf…` (S031) → `125d5c04…` (this). The refund
emitter was **extracted verbatim** from the EXPIRED path (not retyped), reason
differing only via `v_refund_reason`. `v_gathering_status`/`v_refund_reason` were
already declared (S031) → **no new DECLARE**. ACL re-verified
`anon=f/auth=f/service_role=t`.

**Drift-guard commit (`4150ccb`, own commit — ruling ④/Q6) —**
`supabase/tests/fn_drift_guard.sh` + two CI steps. Snapshots a **body + posture**
fingerprint — `md5(prosrc)` **+ `prosecdef` + `proconfig` + `proacl`** — of all 55
public plpgsql/sql functions after `db reset`, asserts none drifted after the
sweep. Catches the s018_12 class (a test mutating a function without restoring)
**loud and automatic**, and — via the posture fields (the `zuka-security` diff-gate
LOW, folded in) — a `SECURITY DEFINER`/`search_path`/grant flip carrying an
identical body; no hand-maintained hashes.

**RS031-F1 repair (Q5, in the money commit's body):** the overclaim
*"…PaymentIntentVerified emit, which arms the HIGH-1 replay guard above…"* is
gone from the **body** (prosrc), replaced with the precise formulation
(payment-layer truth + single-emitter non-drift; HIGH-1 unreachable once
`REFUND_QUEUED` — idempotent no-op set). `s027[19]` retitled to
*"replay short-circuits in the idempotent set (NOT HIGH-1)"*.

---

## 4 · Tests (`s027` `[21]`–`[25]`, hard-fail; 26 assertions total)

| § | Proof |
|---|---|
| `[21]` | ENDED + in-flight successful → `REFUND_QUEUED` (`reason='gathering_terminal_at_payment'`); **slot RELEASED** (1→0, read back from the row); payload human-executable; `PaymentIntentVerified` emitted; **no `TicketPurchased`** |
| `[22]` | CLOSED and CANCELLED route identically (parameterized) |
| `[23]` | **PRECEDENCE:** wrong-amount into ENDED → `MISMATCH`, ticket stays PAYMENT_PENDING, **slot NOT released**, **no `PaidTicketRefundQueued`** (proves we did not over-route an untrusted sum) |
| `[24]` | **BOUNDARY:** PUBLISHED and ACTIVE are NOT terminal → still `ISSUED`, slot consumed, `TicketPurchased` fired (guard does not over-reach) |
| `[25]` | **CORRECTNESS PIN:** FAILED payment into ENDED → `FAILED` + slot released, **not `REFUND_QUEUED`** (guard fires on `successful` only) |

**TEETH (trap 5):** stripping the guard (restore the S031 body) makes `[21]` fail
with `got (ISSUED,f)`, exit 3 — an **independent reproduction of the in-flight
hole**. **Drift-guard teeth:** proven RED on a simulated `confirm_ticket_payment`
revert (`125d5c04` baseline vs `f080eccf`), GREEN when restored, and GREEN after
a real full sweep (no false positive from s018_12's legitimate strip/restore).

**Full sweep: ALL GREEN** — 24 SQL suites (`s027` = 26 assertions) + 12
concurrency proofs. The **S031 harness fix re-proved itself**: the S032 guard
survived the whole sweep (`s018_12` restores from a live snapshot, not a file).

---

## 5 · No client / no Edge change

The webhook returns `error`→500, `MISMATCH`→409, and **everything else (incl.
`REFUND_QUEUED`) falls through to `200 "ok"`** (`flutterwave-webhook/index.ts`) —
logged, no 5xx, so Flutterwave will not retry. Identical to how it already
handles S030/S031 `REFUND_QUEUED` returns. **Zero Edge change** (security
build-time condition — verified). `my_tickets` already surfaces `REFUND_QUEUED`.

---

## 6 · Gates (payment_rails — plan AND diff)

| Gate | Plan | Diff |
|---|---|---|
| `zuka-security` | PASS-WITH-CONDITIONS | **PASS** — 0 Crit / 0 High; all 8 conditions (C1–C8) independently re-verified against the live DB (byte-preservation 2 hunks, emit byte-identical `diff` exit-0, tier release mirrors the failed branch, trap-3, correctness pin, comment-only F1, ACL, Edge non-5xx). 1 LOW (below) — **folded in**. |
| `zuka-legal` | PASS-WITH-CONDITIONS | **PASS-WITH-CONDITIONS** — no new condition; the diff is S031's shape on the main path — a volume/urgency shift, not a posture shift. All conditions are the go-live carries (§7). |
| `zuka-reviewer` | — | **PASS-WITH-CONCERNS** — byte-preservation verified byte-by-byte (no drift); version-2 call = acceptable (envelope tag, not schema version); Q1 release sound; F1 repair lands in the body and is accurate; drift guard sound. One residual **fixed** (below). |
| `zuka-reality-checker` | — | **SHIP** — "a model bounded session"; nothing rode along silently; drift guard = authorized Q6 with met teeth-gate; `[24]`/`[25]` are the guard's teeth; 3-tap happy path byte-preserved. |

Plan-gate conditions (all met): byte-identical emit + tier release proofs, ACL
re-verify, trap-3 events-last, comment-repair-in-body, precedence, Edge non-5xx.

### What the diff gates caught — and what was fixed before merge

| Finding | Gate | Disposition |
|---|---|---|
| **`[16]` PASS banner still said "PaymentIntentVerified armed"** — the exact overclaim this session retires; the comment right above it (S031 fix) already said NOT armed, but the S031 `[16]` NOTICE string was missed | reviewer (concern) | **FIXED** — banner now "…emitted (payment-layer truth, NOT HIGH-1 arming — RS031-F1)" |
| **Drift guard fingerprinted body only** (`md5(prosrc)`) — a drift flipping `SECURITY DEFINER→INVOKER`, changing `search_path`, or altering grants with an identical body would slip through | security (LOW) | **FIXED** — fingerprint extended to `md5(prosrc)` **+ `prosecdef` + `proconfig` + `proacl`**. **Proven**: granting EXECUTE to `authenticated` with the body unchanged now goes RED on the `acl` field (a body-only hash would have missed it) |
| Confirm AFTER `md5(prosrc)=125d5c04…` against live (reviewer couldn't run psql) | reviewer | **CONFIRMED** — live `prosrc` md5 = `125d5c04…`, matches the header |
| `metadata.version=2` on the inline emit (byte-identity) while sibling emitters are `version=1` | reviewer/security | **Acceptable, no action** — `metadata.version` is an envelope/emitter-generation tag, not the ADR-015 `event_version` (which is `1` on every emitter); every `PaidTicketRefundQueued` is v2, so that event type stays internally consistent; no consumer keys off it. The byte-identity buys single-emitter non-drift. |

---

## 7 · Carries

**[GO-LIVE-BLOCKING × 3 — restated, `zuka-legal`; sharpened by main-path volume].**
None blocks this merge (queue empty, pre-launch). All bind before the first real
buyer, and the **main-path volume raises their urgency** (a popular gathering
ending mid-sale can produce a *burst* of refund items, vs S031's sparse path):
1. **Named human owner + turnaround window N** — pin **N as a concrete staffed
   number** *and* a **queue-depth alert threshold** before production traffic.
2. **The same owner covers the MISMATCH alert stream** (RS031-F4) — a wrong-amount
   payment into a dead gathering flags `PaymentIntentFailed`, never enters the
   refund queue; without one owner across both signals that buyer's money at the
   PSP has no route home.
3. **SMS-first buyer notification** on `REFUND_QUEUED` — `my_tickets` is *passive*
   disclosure; Africa-first, SMS is the channel that lands. **Load-bearing at
   volume.**

**[DPPA operational, `zuka-legal`]** the human executor's access to buyer contact
data (for the refund/SMS) must run through the existing **consent-gated,
access-logged** path — a processing-purpose obligation on the human step, not on
this schema/event change.

**[CORRECTED 2026-07-14 by RS032-F5 — the original carry here was FALSE.]** This
section previously claimed `initiate_ticket_purchase` "has no `gathering.status`
gate at all" and named an initiate-side guard as the S033 candidate. That is wrong,
and it was asserted without reading the function. The LIVE `initiate_ticket_purchase`
(`20260709120000_fn_vendor_tier_read_surface_isolation.sql:144-146`) **already**
rejects any Gathering `NOT IN ('PUBLISHED','ACTIVE','LIVE')` with a `RAISE EXCEPTION`
— so a purchase cannot be *initiated* against an ENDED/CLOSED/CANCELLED (or DRAFT)
Gathering, and has not been able to since the `20260702110001` revision. **The
dead-Gathering door is therefore fully closed:** initiate rejects terminal at the
door · S031 guards recovery-confirm · S032 guards in-flight-confirm. There is **no
initiate-side guard to build.** The real next candidate (per RS032) is closing the
`REFUND_QUEUED` → buyer loop (SMS-first notification) + pinning the operational
refund carries below — not this.

**[Done this session, was a carry]** RS031-F1 (comment repair) — closed. RS031
innovation #1 (drift assert) — implemented + teeth-proven in CI.

*(unchanged)* Appendix D event registry = stale pre-S009 snapshot · revenue
consumers key off `TicketPurchased` · RS030-F2 refund-amount attestation.

---

## 8 · Definition of Done

- [x] Plan-gate ruled (Q1–Q6 + correctness pin) + founder-confirmed BEFORE code
- [x] Guard live on the `PAYMENT_PENDING` path; byte-preservation proven vs
      `prosrc` of the LIVE fn with reproducible BEFORE/AFTER `md5(prosrc)` in the
      header; ACL re-verified (`anon=f/auth=f/service_role=t`)
- [x] RS031-F1 overclaim repaired in the LIVE **body** *and* the `s027[19]` title
- [x] `s027` `[21]`–`[25]` green + `[1]`–`[20]` non-regression + `s018_12` green +
      full sweep green (24 SQL suites + 12 concurrency proofs) — traps cited by name
- [x] Drift assert folded into CI **with proven teeth** (own commit) — now also
      catches posture drift (secdef/config/acl), proven by a grant-flip teeth case
- [x] `zuka-security` (PASS) + `zuka-legal` (PASS-WITH-CONDITIONS) sign-offs on the
      **DIFF** recorded; + `zuka-reviewer` PASS-WITH-CONCERNS (residual fixed) +
      `zuka-reality-checker` SHIP
- [x] The in-flight hole marked closed in `RS031.md` (RS031-F4 explicitly NOT
      closed — it stays the MISMATCH go-live carry)
- [x] Worktree; explicit-path commits; no AI trailer; finalized (DONE + archive +
      `_INDEX` row)

---

## 9 · Hand-off

```
SESSION S032 — DONE  (closes the RS031 "Next build" in-flight hole)
Shipped:    1 forward-only migration (PAYMENT_PENDING terminal → REFUND_QUEUED +
            slot release); s027 +5 sections [21]-[25]; RS031-F1 body repair;
            fn_drift_guard.sh + CI (own commit)
Byte-pres:  proven vs LIVE prosrc, 2 hunks (guard + comment repair);
            md5(prosrc) f080eccf… → 125d5c04…
Teeth:      guard stripped → [21] fails exit 3 (hole reproduced); drift guard
            proven RED on a simulated revert, GREEN after a real sweep
Sweep:      ALL GREEN — 24 SQL suites + 12 concurrency proofs; S032 guard
            survived the sweep (S031 harness fix re-proved held)
Money:      no funds move; routes an already-verified payment to the existing
            human queue (ADR-014, wallet frozen, funds at the PSP)
Gates:      plan + DIFF both cleared — security PASS (0 crit/high, C1-C8 live-verified,
            1 LOW folded in) · legal PASS-WITH-CONDITIONS (go-live carries) ·
            reviewer PASS-WITH-CONCERNS (residual fixed) · reality-checker SHIP
Carries:    [GO-LIVE-BLOCKING ×3] owner+window N + queue-depth alert · same owner
            covers MISMATCH stream · SMS-first notification (urgency ↑ on main path)
            [S033?] initiate_ticket_purchase has no gathering.status gate either
Commits:    1038dbb (money) · 4150ccb (drift guard) · <docs>
Review:     RS032 owed (independent sitting — touches_money)
```
