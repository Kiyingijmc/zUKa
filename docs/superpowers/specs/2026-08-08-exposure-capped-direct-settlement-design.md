# Exposure-Capped Direct Settlement — Design

> **Status:** founder-approved direction (2026-08-08, this brainstorm); spec pending
> founder review. **Domain:** `payment_rails` (careful) — `zuka-security` +
> `zuka-legal` LEAD any build session. **Authority:** ADR-026 Alt A (locked) ·
> SOUL red line 4 · refund-engine spec `2026-07-26-zuka-refund-engine-design.md`
> (posture X, locked) · S084 (fail-closed split, planned) · CLAUDE.md §5.
> **Flow chart:** published artifact 2026-08-08 (four phases); mermaid mirrors below.
> **Supersedes nothing** — this is the answer to "Flutterwave has no payout hold,"
> not a change to any locked decision.

---

## 1 · Problem

The founder wanted organisers paid **after the event**, not at Flutterwave's fixed
T+1 — so that if a gathering is cancelled or fraudulent, the buyers' refund money
has not already left. Flutterwave provides no such hold:

- Verified 2026-07-31: **no per-subaccount settlement control** exists anywhere in
  the public v3 surface; the UG cycle is fixed T+1 local / T+5 intl.
- 2026-08-07 tier-1 reply: *"Flutterwave for Business does not currently offer an
  escrow service."* The enterprise-arrangement ask (question **C4**,
  `docs/ops/FLUTTERWAVE_QUESTION_PACK.md`) is escalated and still open — treat as
  unavailable.
- The two non-FW ways to get a hold are both rejected: ZUKA holding the money is
  ADR-026 **Alt B** (custody, NPS Act 2020, rejected on the record — adjudication
  spec §4.1), and FW's "Manual settlements" toggle is Alt B in one click.

**Reframe (the decision of this design):** the hold was a *mechanism*; the *purpose*
is buyer refund protection and scam-organiser containment across the exposure
window **go-live → event completion**. This design serves that purpose with money
that is either the organiser's (settled organiser-direct) or ZUKA's own (fronted
refunds) — never held third-party funds.

### Alternatives considered (2026-08-08 brainstorm)

- **A — this design**: T+1 organiser-direct stands; refund safety = posture X
  fronting bounded by exposure caps. **Chosen.**
- **B — STANDARD payout dormant behind C4**: costs nothing, runs in parallel; a
  written FW enterprise yes adds an optional rail-side hold *on top of* A,
  replacing none of it. Cannot be the plan of record alone (weak-negative signal).
- **C — second rail (licensed escrow/trustee partner)**: only compliant true-hold
  shape if FW never provides one. New dependency ⇒ formal ADR + counsel + months.
  **Unfiled** unless A proves insufficient *and* C4 dies in writing.

---

## 2 · The rail (unchanged) and the exposure quantity

Collection is exactly ADR-026 Alt A: split at capture; organiser leg → the
organiser's own FW subaccount (T+1, organiser-direct); ZUKA fee leg → ZUKA's own
revenue; **fail-closed** if no verified subaccount (S084). The §5 vendor exclusion
and its S065 collection-side mirror stand untouched.

The quantity this design controls:

```
exposure(gathering) = gross paid ticket sales           (ISSUED, price_ugx > 0)
                      − amounts already recovered
excluding: ticket_type = 'vendor' (ADR-026 §5 — ZUKA B2B revenue, no organiser
           refund exposure) and price_ugx = 0 (nothing to refund)
```

Worst case per gathering: organiser sells out, empties their subaccount, event
cancels → FW's subaccount debit finds nothing → ZUKA fronts every refund from its
own funds (posture X). The caps bound that worst case to a number ZUKA can absorb.

```mermaid
flowchart LR
  B[Buyer pays\nMoMo via FW] --> P[initiate_ticket_purchase\nFOR UPDATE · cap backstop]
  P -->|cap reached| STOP[sales stop\nstructured error]
  P --> FW[Flutterwave\nsplit at capture]
  FW -->|organiser leg · settles T+1 direct| ORG[Organiser's OWN\nFW subaccount]
  FW -->|fee leg| FEE[ZUKA platform fee\nZUKA's own revenue]
  FW -.signed webhook.-> C[confirm_ticket_payment] --> I[Ticket ISSUED]
```

---

## 3 · The safety engine underneath (exists; this design only bounds it)

Refund-engine posture X, locked 2026-07-26, R1 built dark + security-passed:
buyer always whole; FW debits the organiser subaccount **first**; ZUKA fronts only
the shortfall from its own funds; every fronted shilling opens an organiser→ZUKA
receivable; the ledger row balances to the penny or quarantines in `REFUND_HELD`;
the seven money-safety invariants (exactly-once, amount integrity, never-lost,
FW reconciliation, anomaly quarantine, fault-isolated mass refund, no client moves
money) all apply unchanged. This design adds **no new refund mechanics**.

```mermaid
flowchart LR
  T[Cancellation / trigger\nhuman-authorised · ADR-014] --> Q[per-ticket queue\nindependent · exactly-once]
  Q --> D[FW debits organiser\nsubaccount FIRST]
  D -->|covers face| W[Buyer refunded IN FULL]
  D -->|shortfall| F[ZUKA fronts from\nZUKA's OWN funds] --> W
  F --> R[organiser → ZUKA receivable\nappend-only ledger]
  D -.any anomaly.-> H[REFUND_HELD\nhuman resolves]
  R --> R1[settle now\ndirect charge, no subaccounts]
  R --> R2[split-leg offset\ncounsel-gated]
  R --> R3[go-live gate\nuntil cleared]
```

---

## 4 · The cap ladder

An organiser's cap is a **pure function of their delivery record** — the count of
*clean* completed paid gatherings.

**Clean** = the gathering reached its end un-cancelled **AND** the organiser has
zero outstanding receivable 7 days after event end. Both observed facts.

| Level | Clean paid events | Per-gathering cap (gross) | Concurrent live paid gatherings |
|---|---|---|---|
| L0 | 0 | UGX 5,000,000 | 1 |
| L1 | 1 | UGX 20,000,000 | 2 |
| L2 | 3 | UGX 50,000,000 | 3 |
| L3 | 5+ | UGX 150,000,000 | founder review to lift |

- Values live in **config** (`platform_money_config`, §8), not code. Changes append
  a domain event. The L0 figure is sized to what ZUKA can front in cash at launch —
  the "fronting pool" is honestly founder capital until fee revenue accumulates;
  the cap must never promise more than the pool.
- The concurrency column bounds an organiser's *aggregate* simultaneous exposure,
  not just per-gathering.
- A cap **lift** outside the ladder is a human decision (ADR-014): the system
  flags, the founder acts; the override is recorded (who/when/why, append-only).

### Enforcement — two points, both fail-closed

1. **Go-live / paid-tier creation (primary).** Σ(price × capacity) across the
   gathering's paid tiers must fit under the cap, else refuse with
   `organiser_cap_exceeded`. Known upfront — most violations die before any money
   moves. Re-checked on any tier edit (price/capacity change), same rule.
2. **Purchase-time backstop.** `initiate_ticket_purchase` re-checks cumulative
   gross sold vs the cap **under the existing FOR UPDATE tier lock** (s018
   concurrency discipline), so concurrent purchases cannot race past the cap.
   Because per-gathering sums span tiers, the check takes a per-gathering advisory
   lock (same key family as the refund engine's) — proven by a new
   s018-registered harness (§10).

Hitting a cap mid-sale stops sales with a structured error, notifies the
organiser, and never partially issues.

### Go-live gate chain (full)

```mermaid
flowchart LR
  S[Organiser requests\npaid go-live] --> G1{verified FW\nsubaccount?}
  G1 -->|no| F1[organiser_not_onboarded]
  G1 -->|yes| G2{receivable clear or\nwithin 14-day grace?}
  G2 -->|no| F2[organiser_receivable_overdue]
  G2 -->|yes| G3{"Σ(price×capacity)\nwithin cap ladder?"}
  G3 -->|no| F3[organiser_cap_exceeded]
  G3 -->|yes| G4{platform ceiling\nhas headroom?}
  G4 -->|no| F4[platform_ceiling_reached]
  G4 -->|yes| L[GO LIVE\nexposure registered]
```

---

## 5 · The platform circuit breaker

Individual caps don't bound the platform: twenty L0 organisers at once is UGX 100M
of simultaneous exposure. One aggregate number:

```
live_exposure = Σ exposure(g) over all not-yet-completed paid gatherings
```

Two thresholds in the same config:

- **Soft line (default UGX 30,000,000):** alert the founder. Human judgment —
  ADR-014 posture.
- **Hard ceiling (default UGX 60,000,000):** no new paid go-lives
  (`platform_ceiling_reached`, fail-closed, automatic) until exposure retires.
  This is a capacity gate on *new* commitments, not revocation of anything live —
  gatherings already live keep selling under their own caps.

Exposure retires when a gathering completes; any receivable that survived it stays
individually tracked by the ledger (it is no longer "exposure" — it is a debt with
a name on it).

---

## 6 · Receivable recovery — three channels

1. **Settle now.** Organiser pays the receivable directly: an organiser-scoped
   twin of the VS Channel-A rail (`initiate_vendor_fee_settlement` pattern —
   intent row, owner-bound initiate, service-role complete, `HELD` state for
   anomalies, **no `subaccounts` key**: this is ZUKA collecting its own debt).
2. **Split-leg offset.** On the organiser's *future* paid sales, ZUKA's own split
   leg grows by a bounded recovery increment (default ≤ 20% of face per ticket,
   config) until the receivable clears. Mechanically ZUKA enlarges its own leg —
   but **counsel must answer whether debt-recovery-via-split recharacterises the
   fee** before this channel is built (§12 Q3). Design the seam; build after the
   answer.
3. **The gate.** Receivable outstanding past the 14-day grace → no new paid
   go-lives (gate 2, §4) and ladder progress frozen. Escalation beyond that —
   deactivation, collections, write-off — is human (ADR-014).

Ordering: channels 1–2 are the organiser's choice; channel 3 is automatic
pressure. A write-off is a founder decision recorded append-only; it does not
count the event as clean.

---

## 7 · The two honest surfaces (representation rule)

- **Organiser — an Earnings *record*, never a balance.** Settled legs rendered
  from `TicketRevenueSettled` events, receivable status, and the cap shown
  plainly: *"This gathering can sell up to UGX 5,000,000. Complete events cleanly
  to raise your limit."* **No balance figure, no Withdraw button** — there is
  nothing at ZUKA to withdraw, and a UI implying otherwise manufactures
  deposit-taking *appearance* over a non-deposit reality (regulators read
  substance over form; a late payout then lands on the party whose UI claimed the
  money). This rule is part of the design, binding on the future Flutter surface.
- **Buyer — a bounded promise.** *"Cancelled event → your money back."* The caps
  exist precisely so this promise is always honourable. Exact wording is
  **counsel-gated** before it ships anywhere (app, marketing, ToS) — §12 Q4.
- **Terminology:** this is a **cap ladder / delivery record** — never "trust
  tier," never a number shown as trust. Trust-state non-exposure (RLS invariant)
  is untouched; the ladder reads ordinary commerce tables, not trust dimensions.

---

## 8 · Schema sketch (build session refines; forward-only, four-grantee REVOKE)

- **`platform_money_config`** — single-row (or keyed) config: ladder levels
  (JSONB array of {clean_events, cap_ugx, concurrent}), clean-window days (7),
  grace days (14), soft/hard ceilings, offset increment bps. Founder-writable via
  a guarded RPC; every change appends a `PlatformMoneyConfigChanged` event.
  No client-role SELECT of raw config; clients learn *their own* cap via RPC.
- **Organiser delivery record — derived, not stored as truth.** Clean-event count
  computed from gathering terminal states + the receivable ledger (a view or
  memoised counter table maintained by the same transaction that retires
  exposure). Single source of truth stays the events/ledger.
- **Exposure register — derived view** over ISSUED paid non-vendor tickets of
  live gatherings, minus recoveries; materialised only if measured too slow.
- **Receivable** rides the commission-debt-ledger pattern (append-only, recompute
  on clear), organiser-scoped as refund spec §15 already directs.
- **Structured errors:** `organiser_not_onboarded` (S084, exists) ·
  `organiser_receivable_overdue` · `organiser_cap_exceeded` ·
  `platform_ceiling_reached`.

Money is `BIGINT` UGX minor units everywhere. New RPCs get the exact-signature
grant discipline (`zuka-schema-contracts`); signature changes to
`initiate_ticket_purchase` mean DROP+recreate blast radius — prefer an internal
helper call over changing its signature.

---

## 9 · Failure modes

| Failure | Behaviour |
|---|---|
| Concurrent purchases race the cap | FOR UPDATE + per-gathering advisory lock; loser sees cap error; proven by s018 harness |
| Tier edit after go-live pushes Σ over cap | Edit refused (`organiser_cap_exceeded`); already-sold tickets unaffected |
| Config change mid-flight (cap lowered) | Applies to *new* go-lives/purchases only; live gatherings keep the cap they registered with (recorded at go-live) |
| Organiser at cap disputes it | Human review path (ADR-014); override recorded append-only |
| FW refund/debit anomalies | Unchanged: `REFUND_HELD` quarantine, never silent (refund spec inv. 5) |
| Chargeback via buyer's bank | Unchanged: debits ZUKA main wallet, same ledger, opens receivable (refund spec §7.4); caps bound it identically |
| Circuit breaker flapping at the hard ceiling | Gate is on go-live only (a rare, human-paced action); no hysteresis needed at MVP — revisit on evidence |
| Clean-window edge (receivable cleared day 8) | Event counts clean at next recompute; ladder is monotonic, no clawback of an already-counted clean event |

---

## 10 · Testing proof-points (pgTAP + s018)

1. Each of the four go-live gates refuses with its structured error; no state row
   is created past a failed gate.
2. Purchase backstop: two concurrent purchases straddling the cap → exactly one
   succeeds (new s018 harness, **registered in `run_all.sh`'s explicit array**).
3. Vendor tickets and `price_ugx = 0` never enter exposure or cap math.
4. Clean-event derivation: cancelled ⇒ never clean; receivable at day 7 ⇒ not
   clean; cleared receivable ⇒ clean at recompute.
5. Circuit breaker: live_exposure at hard ceiling ⇒ go-live refused; retirement
   frees headroom.
6. Config change appends its event and does not retro-apply to live gatherings.
7. Settle-now twin inherits the s083-class teeth (double-pay ⇒ `HELD`, overpay
   refused, replay-safe).

---

## 11 · Out of scope

- Partial refunds, T4 change-of-mind refunds (refund spec §9 — unchanged).
- Trust-graded reserves / predictive exposure monitoring (DRL-dormant seams —
  refund spec §8; the ladder is arithmetic, not those).
- The organiser Earnings Flutter screen (separate `flutter_client` slice; §7's
  representation rule binds it when built).
- Any FW rail-side hold (that is C4/mode B — additive later, not designed here).
- Multi-currency (standing note 2026-07-28 — separate concern).

---

## 12 · Gates — what must clear before any of this is live

**Counsel (qualified Ugandan counsel; outputs here are inputs, never advice):**
1. The standing ADR-026 NPS-Act characterisation of the split itself (unchanged,
   still open).
2. The facilitation-fee limb — obligations that attach regardless of custody
   (zuka-legal standing position; unresolved by any architecture).
3. **New:** does split-leg-offset debt recovery (§6.2) recharacterise ZUKA's fee
   leg? Channel 2 does not get built before this answer.
4. **New:** buyer refund-promise wording (§7) — consumer-protection exposure.
5. **New:** confirm the cap/fronting framework itself creates no
   guarantee/insurance-regulation exposure (ZUKA promising refunds from own funds).

**Security:** `zuka-security` leads the build session (payment_rails, careful);
S084 must land first (the split is the substrate); the new advisory-lock ordering
is reviewed against the existing lock-order advisory from VS-2.

**Standing:** `paidTicketingEnabled` stays `const false` until counsel;
FW question pack C4/C1/C2/D1/D2 answers keep routing through
`docs/ops/FLUTTERWAVE_QUESTION_PACK.md`; a written C4 "yes" adds STANDARD mode as
an ADR-amendment on top of this framework.

**Build order (when cleared):** S084 split → cap config + go-live gates →
purchase backstop + exposure register → circuit breaker → settle-now twin →
(post-counsel) split-leg offset → earnings surface.

---

*Subordinate to SOUL.md and ZukaBibleV4. ZUKA is not a payment aggregator; this*
*design is how post-event buyer safety exists without anyone holding anyone*
*else's money.*
