---
session_id:    "—"
status:        "AWAITING_FOUNDER_DIRECTION"
next_prompt_mode: "founder-directed"
prev_session:  "S032"
---

# ZUKA — NEXT session (founder-directed)

**S032 is DONE** (`settlement-inflight-gathering-terminal-guard`, `payment_rails`)
— archived at
`docs/sessions/archive/S032-2026-07-14-settlement-inflight-gathering-terminal-guard.md`,
`_INDEX` build row added, RS031-F1 closed, the in-flight hole closed, the drift
guard shipped. **The next session is founder-directed** — this slot intentionally
holds no promoted prompt. The founder analyses / audits / evaluates, decides the
next task, and a prompt is generated here on approval.

## Open items the founder may want to direct next (oldest-/highest-value-first)

- **RS032** — the independent review of S032 (`touches_money` ⇒ independent
  sitting). S-track review debt is otherwise clear (RS001–RS031 done).
- **[GO-LIVE-BLOCKING ×3]** the refund-queue operations surface — **named human
  owner + turnaround window N + queue-depth alert**, the **same owner covering the
  MISMATCH `PaymentIntentFailed` stream** (RS031-F4), and **SMS-first buyer
  notification** on `REFUND_QUEUED`. Now the oldest unpaid item on the money
  ledger; urgency rose when S032 put refund-routing on the every-purchase path.
  Operational + a small build; needs a founder decision on owner + N before real
  buyers.
- **[S033 candidate]** `initiate_ticket_purchase` has **no `gathering.status`
  gate** — a ticket can be *initiated* for an already-ENDED gathering. S031/S032
  guard the *confirm* side; the *initiate* side is unguarded. `payment_rails`/
  `ticketing`, its own money gates.
- **Standing carries** (not blocking): Appendix D event-registry reconcile · the
  `_TEMPLATE`/capsule dual trap-numbering fix (RS031-F2 — cite traps by name) ·
  RS030-F2 refund-amount attestation (DRL-gated) · RS031-F1's sibling capsule
  trap ("a hard-fail assert whose anchor is not unique proves nothing").

*(Founder-directed mode: NDS/directed variant per `NEXT_DIRECTED.md`. Do not
auto-promote — wait for direction.)*
