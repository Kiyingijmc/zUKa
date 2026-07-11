---
session_id:    "S029"              # was S027→S028 (collision with the vendor
                                   # offline-manifest), then S028→S029 (2026-07-10):
                                   # the free-path M0 (claim_free_ticket) was split
                                   # out and given the lower number S028 (it runs
                                   # first); this remaining prereqs bundle is now S029.
date:          "2026-07-10"
slug:          "purchase-ui-backend-prereqs"
parent_session: "FDES-01"           # the design pass that surfaced these gaps
status:        "DONE"               # S029 shipped 2026-07-11 (deliverables 2–5;
                                    # claim_free_ticket was S028). Frozen record:
                                    # archive/S029-2026-07-11-purchase-ui-backend-prereqs.md
                                    # Next is founder-directed — founder promotes NEXT.md.
task_domain:   "ticketing"
touches_money: true                  # free tickets consume PAID-adjacent capacity
                                     # + a new issuance path; no funds move
touches_trust_or_identity: false
drl_impact:    "none"
touches_dormant_capability: "none"
model_intent:  "opus-4.8"            # new issuance state machine + race + new
                                     # anon read surface (fable-bible 06 §1)
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S029 · purchase-UI backend prerequisites
> **⚠ SCOPE SPLIT (2026-07-10, per RFDES01-F3 + founder):** `claim_free_ticket`
> — deliverable 1, plan-gate item 1, and its free-tier concurrency proof — has
> been **carved out into its own single-task session S028**
> (`NEXT_FREE_TICKET_PATH.md`), because it is the **M0 launch blocker** and must
> run FIRST (it owns the lower number by founder ruling). **This session (S029)
> no longer builds `claim_free_ticket`.** Its live scope is now deliverables
> **2–5** (`gathering_detail` · `my_tickets` · ADR-030 · ZK410), which may
> **assume `claim_free_ticket` already exists** (S028 lands before S029). ZK410
> (deliverable 5) retrofits the sold-out code onto BOTH
> `initiate_ticket_purchase` **and** the now-existing `claim_free_ticket`. The TTL
> ruling (plan-gate item 3) stays here — it is a paid-path (PENDING) concern; free
> tickets have no hold. Ignore the struck items below; treat them as moved.
>
> Paste into a fresh session. One session, one task.
> **§0:** Load `docs/sessions/_CONTEXT_CAPSULE.md`. Then living-doc
> **§6.11 / §7.7 / §8.7** (FDES-01's dependency lists — this session exists to
> close them) and `docs/fable-bible/03_API_CONSTITUTION.md` (the 13 laws;
> laws 3, 7, 9, 10 all bind here).
> **WORKTREE (mandatory, _TEMPLATE §1a):** other tracks are active in this
> repo — `git worktree add .claude/worktrees/S029 -b session/S029` before
> touching anything; ff-only merge back at the gate.

## 1 · PREFLIGHT
- Worktree entered; DB reachable (capsule env; warm-up `SELECT 1`).
- Ground truth (read, don't recall): `initiate_ticket_purchase` rate-limit
  variant (20260702110001) + S026 engine/wrapper split (20260709120000) —
  the zero-price rejection at `..110001:192` is the gap this session fills;
  `create_vendor_tier`'s shared `gathering FOR UPDATE` cap pattern (S024);
  the S010 velocity pattern; `ticket_select_own` RLS (20260630160002).
- Suite numbering: **re-derive at runtime** (`ls supabase/tests/s0*.sql`) —
  next-free-number convention (R017-F1). At authoring time that was `s024` /
  `s018_09`, but the S027 offline-manifest session may land first and claim
  them; take whatever is free when YOU run.
- Confirm no sibling landed any of the three RPCs out-of-band
  (`\df claim_free_ticket gathering_detail my_tickets`).

## 2 · THE ONE TASK — three RPCs + one dep ADR that unblock the purchase UI

**Plan-gate first (state findings + recommendation per item, wait for the
founder's ruling — items 1–3 are genuine design decisions):**
1. **Free-claim dedupe policy.** One free ticket per Person per gathering
   (recommended: partial UNIQUE on `(person_id, gathering_id)` for
   free-claim provenance, non-terminal statuses — the S021 double-issue
   pattern), or per tier? Groups/plus-ones are a later feature, not a reason
   to skip the guard now.
2. **Event type.** Reuse the existing issuance event with a
   `provenance:'free_claim'` payload vs a new `FreeTicketClaimed` type
   (registered Vol 14 Ch 15 same-commit either way, ADR-015). Recommend:
   whichever the registry's existing grammar favors — check, don't guess.
3. **TTL ruling (founder, queued by FDES-01):** raise the PENDING TTL
   30 → 60–90 min (R009-F2; one cron-arg migration). Execute here if ruled
   YES — it is a one-liner and this is the adjacent session.

**Once ruled, exact scope:**
1. **`claim_free_ticket(p_gathering_id, p_tier_id)`** — the M0 blocker
   (FDES-01: launch is free-first per ADR-026, yet no attendee free path
   exists). SECURITY DEFINER, `auth.uid()`-bound, REVOKE PUBLIC/anon +
   GRANT authenticated (law 1/2). Guards, in order: velocity (S010 pattern,
   ZK429) → gathering purchasable-state → tier belongs to gathering →
   **`price_ugx = 0` only** (the exact mirror of initiate's `:192` guard —
   the two paths must partition the price space, no tier claimable by both)
   → **vendor tier reject** (`vendor_category_id IS NOT NULL` →
   check_violation; S026) → capacity under the **shared `gathering FOR
   UPDATE`** (S024 serialization — free claims and paid intents contend for
   the same capacity) → dedupe per ruling → INSERT ISSUED with `qr_token`
   → event LAST (trap 3). Returns `(ticket_id, ticket_ref)`.
2. **`gathering_detail(p_gathering_id)`** — §6's one-round-trip read:
   gathering public fields + venue (name, geo) + **active, vendor-excluded
   tiers** (this is a NEW reader of `gathering_tier` → run the §4a
   reader-sweep PRE-build; the vendor filter is law 9 applied). Anon-callable
   (zero-login Detail — proof 2 extends to §6), REVOKE PUBLIC → GRANT
   anon+authenticated, every output bounded (tier list capped at the 8-tier
   cap; no unbounded params — law 3). Sold-out per tier = a derived boolean,
   not a leaked count (unless count ≤ 10, per §6.8's honesty rule — decide
   shape with `zuka-designer`'s §6 spec open).
3. **`my_tickets()`** — authenticated caller-scoped list serving §7's
   PendingMeter poll + §8's list: ticket_id, ticket_ref, status, qr_token,
   gathering (title, venue name, starts, ends, live-status), upcoming-first,
   LIMIT-capped (~100). Retires the client's direct `ticket_select_own` read
   (law 10 — the RLS stays as defense-in-depth; the client stops SELECTing).
4. **Draft `docs/architecture/ADR-030-purchase-ui-client-deps.md`** —
   the two client deps FDES-01 needs: `url_launcher` (open the hosted
   Flutterwave checkout externally — the anti-phishing posture REQUIRES an
   external browser, an embedded webview is rejected in §7.2) + a pure-Dart
   QR painter (§8 renders QRs offline, zero network). PROPOSED status,
   candidates + rationale + Africa-first cost notes; the founder disposes.
   (Numbering: 025 and 029 are reserved candidates — 030 is next free.)
5. **New ZK code for sold-out** (law 6): raise `ZK410` (or next free ZK) from
   both claim + initiate capacity failures, register it in the RPC-contract
   doc + a `ZukaRpcClient.mapPostgrestError` case same-commit — FDES-01 §7.3
   needs waitlist-honest copy, not the generic check_violation line.
6. **Tests — `s024_purchase_prereqs.sql`, hard-fail:** free claim happy path
   (ISSUED + qr_token + exactly one event) · zero-price-only partition (paid
   tier → claim rejects; free tier → initiate still rejects) · vendor-tier
   reject · dedupe (second claim rejects per ruling) · capacity exhaustion →
   ZK410 · anon DENIED on claim + my_tickets, anon ALLOWED + bounded on
   gathering_detail · vendor tier ABSENT from gathering_detail (fixture:
   vendor fee 500 < attendee 5000, the S026 visibility trick) · my_tickets
   caller-scoping (other person's ticket invisible). **Concurrency
   `s018_09`:** two concurrent claims on a capacity-1 free tier → exactly one
   ISSUED, loser aborts (S021 harness; teeth via lock strip). Prove teeth;
   full s004–s023 sweep + concurrency suite green.

**OUT of scope:** waitlist/notify (backend seam only — log it) · paid-gating
config · any Flutter code (the build pair follows) · gift/transfer · RSVP-as-
attendance-signal ("Going" ≠ a ticket; §3's RSVP action is a separate later
concern) · Realtime.

## 3 · EXECUTION RULES
Worktree + explicit-path staging (name foreign files). Gates: `zuka-backend`
leads; `zuka-security` (new anon read surface + new issuance path + the
price-space partition); `zuka-tester` (teeth + the concurrency proof);
`zuka-reviewer` (ADR-015 registry same-commit, law 9 reader-sweep evidence,
no drift); `zuka-reality-checker` (no waitlist/UI/Realtime creep);
`zuka-legal` light (free tickets: no money moves, no new PII in events).
Capsule traps 1–3, 5, 7, 8 all fire on this scope — sweep them in the DoD.

## 4 · DoD
- [ ] Plan-gate ruled (dedupe · event type · TTL) + founder-confirmed
- [ ] 3 RPCs live, ACL-verified (`has_function_privilege`), events registered
      same-commit, ZK410 mapped client-contract-side same-commit
- [ ] Reader-sweep evidence for `gathering_tier` + `ticket` (new readers)
- [ ] ADR-030 drafted (PROPOSED — founder disposes; no dep added yet)
- [ ] s024 green with teeth + s018_09 race proof + full sweep green
- [ ] Worktree merged ff-only; explicit-path commits; no AI trailer;
      finalized (DONE + archived + _INDEX row) — no limbo (R016-J1)

## 5 · CLOSE
Fill DoD → 4-line summary (the partition guard, the race proof, what the
build pair may now consume) → founder confirms DONE → **stop**
(founder-directed next: the F-track purchase build pair, which needs ADR-030
disposed + this session's RPCs). Hand-off per template §7 incl.
`context: <model> · <~% window> · escalations: <n>`.
