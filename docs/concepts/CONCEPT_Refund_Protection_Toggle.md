# CONCEPT / ADR-CANDIDATE — Buyer Refund-Protection Toggle

> **Status:** ADR-candidate (proposal). Design space — does NOT amend the Bible; feeds it via a
> future ADR once counsel + the Flutterwave fact resolve.
> **Origin:** founder scratch note, `docs/NOTES.md` (2026-07-27) + Quicket competitive audit
> (`docs/competitive/QUICKET_AUDIT.md` §12). Reviewed by `zuka-legal` + `zuka-security`, 2026-07-27.
> **Domain:** payment_rails → leads: `zuka-security` + `zuka-legal`. Money/trust — build-gated.
> **Cross-refs:** `ADR-026` (subaccount split) · refund-engine spec
> `docs/superpowers/specs/2026-07-26-zuka-refund-engine-design.md` · migrations
> `supabase/migrations/20260713100000–20260713100003` · `SOUL.md` red line 4 · Vol 14 / Vol 23.

---

## 1. Context — why this exists

The founder noted a product idea: *"when creating a Gathering, a toggleable refund button, on by
default; money from ticket sales is held by ZUKA for 48 hours after the event."* It came out of the
Quicket audit — Quicket offers per-event refunds and holds attendee funds through the event.

The **buyer-protection intent is good product**. The **mechanism as worded is not buildable**: "ZUKA
holds the money" is the payment-aggregator posture ZUKA's constitution already rejected in writing.
This brief separates the promise (keep) from the mechanism (reframe) and records the decision so the
scratch note doesn't quietly harden into a build assumption.

## 2. The decision

**Keep** the per-Gathering refund toggle, default-on, at the UX layer. **Reject** ZUKA custody of
funds. **Deliver the same buyer protection through a non-custodial mechanism**, selected by one
unresolved fact (see §4).

## 2b. Founder direction (2026-07-31)

Recorded from the founder, extending §2 — the product shape this concept should resolve into:

- **Per-Gathering payout mode chosen by the organiser:** **EXPRESS** (instant split at
  settlement — today's ADR-026 Alt-A path) vs **STANDARD** (payout released only after the
  Gathering ends and the refund window closes).
- **STANDARD is the default**, and **mandatory whenever `refund_protection_enabled` = true**.
- **Anti-fraud rationale:** an organiser must not be able to collect ticket money through ZUKA
  and then cancel the Gathering — un-released funds refund buyers gracefully and ZUKA's
  reputation is protected. This is the strongest argument for the hold and it is fully
  delivered by a **PSP-side** hold; ZUKA custody adds nothing to it.
- **Monetisation note:** EXPRESS payout is priceable as a ZUKA-direct pro fee (own leg,
  no custody) — disclosed upfront per anti-drain #3.
- **Mechanism constraint unchanged:** the hold is mechanism **(b)** — rail-level settlement
  delay, float rests at Flutterwave — **never** a ZUKA-held balance (option (a) stays
  BLOCKED as ADR-026 Alt B). If FW confirms no rail-level hold exists, fall to (c) posture X,
  never (a). The far-future "ZUKA becomes BoU-licensed and holds" scenario (compelled
  reclassification, or expansion into a weak-PSP country with no licensed hold partner) is a
  **paper contingency** under CL-STRAT-01 Q8 — a deliberate Immutable-Zone amendment at a
  named trigger, not a pre-built dual architecture.

## 3. Options assessed

| | Mechanism | ZUKA custodies funds? | Verdict |
|---|---|---|---|
| **(a)** | ZUKA holds ticket funds 48h post-event | **Yes** | ❌ **BLOCK.** This is ADR-026 **Alt B (rejected)** — unfreezes the wallet, recreates the NPS-Act money-transmission posture, and manufactures a new payment-ledger honeypot (a `service_role` compromise would move real pooled money, not just flip a status). Violates `SOUL.md` red line 4 + `CLAUDE.md §5`. |
| **(b)** | PSP-side hold / delayed split-settlement; refund = reversal **before** settlement release; float rests at Flutterwave | No (if the float truly rests at FW) | ⚠️ **Safest IF buildable.** `zuka-security`'s #1: structurally eliminates the refund-after-payout race (window = "funds still at PSP"). **Load-bearing unknown:** does Flutterwave support a genuine per-subaccount rail-level hold? Existing refund-engine research suggests **no** — only merchant-level Manual Settlement, which parks funds in a ZUKA balance = collapses to (a). **Verify in writing before relying on it.** |
| **(c)** | Vendor-direct settlement (normal) + ZUKA-orchestrated **reversal**; if the subaccount is empty ZUKA **fronts** the buyer refund and recovers from the organiser (receivable on the VS commission-debt rails) — "posture X" | No custody; but ZUKA **fronts** short-term | ✅ **The already-locked refund engine.** `zuka-legal`'s recommendation; `zuka-security`'s fallback. Defining risk = refund-after-payout race / **unfunded clawback**; the fronting is custody-adjacent and needs an explicit counsel answer to "who eats an unfunded clawback" (must **not** be a standing ZUKA balance). |

## 4. Recommendation

1. **Do NOT build (a).** Close it on the record — it is ADR-026 Alt B, already rejected. Get counsel
   to confirm the "no" explicitly (see §6, item 5) so it cannot be reopened as a scratch note again.
2. **Selection gate — resolve the Flutterwave fact first.** Get Flutterwave to confirm **in writing**
   whether a per-subaccount, rail-level settlement hold exists where funds rest at FW (not in a
   ZUKA-controlled payout balance). (The written ask: `docs/ops/FLUTTERWAVE_QUESTION_PACK.md`
   question **C4**.)
   - **If yes → mechanism (b)** (safest; race structurally prevented).
   - **If no → mechanism (c)**, the already-specced reversal engine, gated on a counsel-blessed,
     non-ZUKA answer to unfunded clawbacks. **Never fall back to (a).**
3. **Reframe the promise, not the protection.** UX/marketing says "refundable within the window,"
   never "ZUKA holds your money." The buyer sees identical protection; ZUKA never becomes an
   aggregator.
4. **Stays dark behind the paid flag** on the same gates as ADR-026 / S084 until counsel clears it.

## 4b. Selection-gate status (2026-07-31 desk finding)

Founder-supplied desk research, then **verified against Flutterwave's primary v3 docs
2026-07-31** (four pages fetched: `docs/split-payments` · `reference/create-a-sub-account` ·
`docs/settlements` · support `settlement-schedule` + `manual-settlements`):

- **No per-subaccount settlement control exists anywhere in the public v3 surface.** The
  create-subaccount API has ZERO settlement-related parameters (only bank, split_type/value,
  contact fields, meta); the split-payments page says only "settled … based on your settlement
  cycle"; the settlements docs expose `subaccount_id` as a *filter*, not a control.
- **Uganda settlement cycle is fixed: T+1 local / T+5 international**, not documented as
  merchant-configurable. (Side-fact: T+1 means even the natural delay provides no pre-event
  hold for tickets sold more than a day out.)
- **"Manual settlements" is CONFIRMED as the custody trap:** a merchant-wide dashboard toggle
  ("Settle to my payout balance") that parks ALL incoming funds in ZUKA's payout balance for
  ZUKA-triggered transfers — enabling it for ticket money would be mechanism (a) / ADR-026
  Alt B in one click. **Never enable it on the ticket-collecting account.**
- **Split-transaction refund behaviour is ABSENT from all four pages** — spec §14's refund
  questions remain answerable only by FW support.
- The founder's pasted claim that custom holds exist "via enterprise account management" is
  NOT in these pages — the docs are silent, not negative, on an enterprise arrangement. It
  stays an unverified ask, not an established fact.

Consequences while awaiting the written answer:
- **Default expectation is now mechanism (c) — posture X** (reversal; ZUKA fronts and recovers
  via the organiser receivable). Mechanism (b) survives only as an **enterprise ask**: "is a
  per-subaccount settlement-hold arrangement available to ZUKA, at what volume/terms?" — that
  ask is now written as `docs/ops/FLUTTERWAVE_QUESTION_PACK.md` question **C4** (ranked #3
  priority in that pack). Never (a).
- **The §2b collect-and-cancel shield weakens under (c)**: the organiser holds funds pre-event,
  so fraud protection shifts to non-custodial levers — organiser vetting before paid ticketing,
  buyer-refund guarantee backed by posture X fronting, the organiser receivable on the VS debt
  rails, and human revocation (ADR-014). Buyer stays whole; the credit risk of a fraudulent
  cancel lands on ZUKA's receivable — making CL-NPS-06's "who eats an unfunded clawback /
  max carry period" the load-bearing counsel question for the whole §2b product.
- **EXPRESS vs STANDARD as a *rail* distinction collapses under (c)** (all settlement is
  express); the toggle's buyer-facing promise ("refundable within the window") is unchanged.
  STANDARD as a rail mode returns only if the enterprise hold materialises.

**2026-08-07 — tier-1 support reply, question still open.** A first-line Flutterwave
support reply (Instagram Business Chat) confirmed no *escrow* product exists but did not
engage with the enterprise-arrangement ask specifically — not the "written answer" this
gate is waiting on. An escalation reply asking for account/enterprise management and a
written email confirmation has been sent; full exchange logged in
`docs/ops/FLUTTERWAVE_QUESTION_PACK.md` under **C4**. **No change** to the above
consequences or the default-(c) posture while this is pending.

## 5. Reuse — what already exists (do not reinvent)

- **Refund state machine:** `ticket.status` → `REFUND_QUEUED`, `REFUNDED`
  (`supabase/migrations/20260713100000_ticket_status_refund_queued.sql`). Sanctioned dequeue =
  `mark_ticket_refund_executed(p_ticket_id, p_refund_ref)` — `service_role`-only, `FOR UPDATE`,
  **requires a non-empty PSP refund reference**, idempotent no-op on already-`REFUNDED`, emits
  `TicketRefundExecuted v1`. Human executes on Flutterwave; the RPC only *records* (ADR-014).
- **Replay/double-refund template:** `settle_commission_debt(uuid,text,bigint)` — globally UNIQUE
  `payment_ref` (one PSP movement clears one obligation exactly once), under-payment fail-loud,
  idempotent on same ref. Copy this pattern for the refund-execute RPC.
- **Money posture:** ADR-026 Alt A = organiser-direct subaccount split; ZUKA takes only its
  platform-fee leg, never holds organiser funds. `FLW_SECRET_KEY` confined to the webhook Edge Fn.
- **Registered events:** `PaidTicketRefundQueued`, `TicketRefundExecuted`, `TicketRefunded` (Vol 14).
- **Refund-engine design spec** (posture X, FW research, fronting decision):
  `docs/superpowers/specs/2026-07-26-zuka-refund-engine-design.md`.

## 6. Open gates — must clear before any ADR is ratified / build starts

**Flutterwave fact (verify in writing — all tracked in `docs/ops/FLUTTERWAVE_QUESTION_PACK.md`):**
1. Is there a per-subaccount, **rail-level** settlement hold where the float rests at FW (not a
   ZUKA-controlled balance)? If the only knob is merchant-level Manual Settlement, confirm that = custody.
   (Pack question **C4**.)
2. On a split-transaction refund: the auto-fallback debit to ZUKA's main wallet, which leg bears the
   un-returned ~3% processing fee, and refund/chargeback webhook behaviour. (Pack questions **D1, D2,
   B2, B3**.)

**Qualified Ugandan counsel (dossier matter IDs already tracked):**
3. **CL-NPS-01** — does the organiser-direct split keep ZUKA outside PSP/aggregator licensing, and
   does that turn on *custody* or on *facilitation + per-transaction fee* (which could trigger
   obligations even without custody — applies to **all** mechanisms)?
4. **CL-NPS-06** — is ZUKA **fronting** a buyer refund and recovering from the organiser defensible
   as short-term credit (not custody)? Is there a max period ZUKA may carry the receivable?
5. **Explicit "no"** — confirm a ZUKA-held 48h post-event hold (Alt B / the founder's literal note)
   is impermissible without a licence.
6. **CL-CONSUMER-02 / -05, CL-LDS-03** — refund/cancellation policy, whose contract a ticket is, and
   chargeback loss-allocation between ZUKA / organiser / buyer.
7. **CL-TAX-04 + CL-DPPA-03/04** — tax-record retention of refund records vs the DPPA erasure right;
   PII-by-reference in an append-only ledger.

## 7. Guardrails (for whichever of b/c is built — from `zuka-security`)

- **Idempotency:** refund-execute RPC keyed on a **globally UNIQUE `refund_ref`** (partial unique
  index, `commission_debt_ledger_payment_ref_uq` pattern); same-ticket re-record = no-op; cross-ticket
  collision = fail-loud.
- **State machine:** `ISSUED → REFUND_QUEUED → REFUNDED` only; eligibility gated on
  `status NOT IN (CHECKED_IN, EXPIRED, REFUNDED, REVOKED)` **and** `REFUND_WINDOW_OPEN`; window closed
  by the settlement-release fact as a single-writer transition (defeats attend-then-refund + the
  payout race).
- **Human-action gate (ADR-014):** buyer/organiser *flag*; only `service_role` records execution
  against a real PSP `refund_ref`; no client role moves money or self-marks refunded.
- **Toggle integrity:** per-Gathering `refund_protection_enabled` stamped at creation via an
  organiser-only definer RPC, **immutable after first paid sale** (ADR-035 `tier_class` precedent).
  Default-on is a product choice; its write path is locked.
- **Event schema (append-only, ADR-015):** `RefundProtectionEnabled` · `BuyerRefundRequested` ·
  `RefundAuthorised` · `TicketRefundExecuted v1` (existing) · `RefundWindowClosed`
  (+ `RefundReversalFailed` for (c)). By-reference payloads, **no raw PII**, fixed reason-code enum
  that **cannot encode trust dimensions** (trust-state non-exposure).
- **Grants:** every new fn `REVOKE EXECUTE FROM PUBLIC, anon, authenticated` then narrow GRANT; every
  new table `REVOKE ALL … FROM anon, authenticated` + RLS default-deny; prove effective ACL via a
  `SET ROLE` `has_*_privilege` test (auto-grant trap).
- **Reconciliation:** held/refunded/settled in an append-only ledger reconciled against Smart Bucket
  check-in facts; **scanner scope not widened** (stays event+gate+window blind).

## 8. Readiness / posture implications

- **Three-axis:** this is paid-rails infrastructure — gated by DRL/BRL/CRL and the ADR-026
  compliance gate (still OPEN). No intelligence/prediction rides on it.
- **Manifestation:** dark behind the paid flag; ships no earlier than ADR-026 subaccount split.
- **Doc-hygiene follow-up** (`zuka-legal`): Vol 14 Ch 13 still carries legacy escrow language
  ("Sold → escrow → payout within 48h", "failed payouts held in Zuka balance") that **predates and
  is superseded by ADR-026 Alt A**. Reconcile Vol 14 Ch 13 to ADR-026 so this drift can't recur.

## 9. Status & next steps

- [ ] Founder decision: adopt this brief's direction (reject a; keep toggle; b-or-c gated on FW fact).
- [ ] Flutterwave written confirmation on the rail-level hold (§6.1–2, pack question C4) → selects (b) vs (c).
- [ ] Route/confirm counsel matters (§6.3–7) via the clearance dossier.
- [ ] On clearance: promote to a numbered ADR (amends Vol 14) + reconcile Vol 14 Ch 13.
- [ ] Reword the founder note in `docs/NOTES.md`? (left as-is; this brief supersedes its mechanism.)

---

*Proposal, not law. Money/trust — build-gated. Legal positions are inputs for qualified Ugandan
counsel, never final advice. Subordinate to SOUL.md, ADR-026, and ZukaBibleV4.*
