---
session_id:    "S029"
date:          "2026-07-10"           # authored; shipped 2026-07-11
slug:          "purchase-ui-backend-prereqs"
parent_session: "FDES-01"
status:        "DONE"                 # shipped 2026-07-11
task_domain:   "ticketing"
touches_money: true                   # TTL on the PENDING hold + ZK410 on the
                                      # shared-capacity reject; no funds move
touches_trust_or_identity: false
drl_impact:    "none"
touches_dormant_capability: "none"
model_intent:  "opus-4.8"
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S029 · purchase-UI backend prerequisites (ARCHIVED — DONE)

The M0 purchase-surface backend prerequisites. `claim_free_ticket` was carved out
to S028 (shipped first); this session delivered the remaining **deliverables 2–5**:
the two read RPCs the purchase/ticket screens consume, the sold-out error code,
the client-dep ADR, and the paid-path TTL correction.

## What shipped (4 deliverables + 3 founder rulings)

**Rulings (plan-gate, founder 2026-07-11):**
- **① TTL = 90 min** (not the recommended 60): the binding constraint is
  Flutterwave's webhook retry tail (~90 min, R009-F2 CONFIRMED), not buyer USSD
  latency — below the provider window a genuinely-PAID ticket is swept EXPIRED
  (known-trap 8). One forward-only `cron.schedule` in place → `expire_pending_tickets(90)`.
  R009-F2's EXPIRED-recovery branch stays OUT (settlement/webhook session).
- **② Sold-out shape:** `is_sold_out` BOOLEAN always; `remaining` returned ONLY
  as a true derived count in 1..10 (§6 rule 8 verbatim), else NULL; NULL capacity
  = unlimited; vendor tiers excluded (law 9). No raw inventory on the wire.
- **③ ZK410 retrofit:** byte-minimal — ONLY the ERRCODE/message of the two
  capacity RAISEs (engine + claim); message carries NO count (or ② is defeated
  through the error channel); registered same-commit in the RPC-contract doc +
  `ZukaRpcClient.mapPostgrestError`; s018 concurrency re-run for identical serialization.

**Files (4 forward-only migrations · 2 new tests · ADR · client map + doc · 3 foreign-test fixes):**
- `20260711110000_schedule_expire_pending_tickets_ttl_90.sql` — cron → `expire_pending_tickets(90)`.
- `20260711110001_fn_gathering_detail.sql` — anon one-round-trip read (gathering +
  venue + active non-vendor tiers with per-tier `is_sold_out`/clamped `remaining`);
  SECURITY DEFINER, REVOKE PUBLIC + GRANT anon,authenticated; bounded (8-tier cap);
  reader-sweep clean (vendor excluded).
- `20260711110002_fn_my_tickets.sql` — authenticated caller-scoped list
  (`auth.uid()`-bound; PAYMENT_PENDING/ISSUED/CHECKED_IN; upcoming-first, LIMIT 100);
  retires the client's direct `ticket_select_own` read (RLS stays defense-in-depth).
- `20260711110003_zk410_soldout_code.sql` — ZK410 retrofit on `_issue_pending_ticket`
  + `claim_free_ticket` capacity rejects (byte-minimal; count-free message);
  `initiate_ticket_purchase` wrapper byte-untouched.
- `ADR-030-purchase-ui-client-deps.md` — PROPOSED (url_launcher + qr_flutter; founder disposes; no dep added).
- `zuka_rpc_client.dart` + `ZUKA_FLUTTER_RPC_CONTRACT.md` — ZK409 (S028 carryover) + ZK410 mapped same-commit.
- Foreign-test fixes (named): `s007[5]` + `s025[5]` sold-out check_violation→ZK410 (ruling ③); `s009[9]` cron 30→90 (ruling ①).
- Tests: `s026_purchase_prereqs.sql` (10) + `s018_concurrency/s018_11_engine_cap_zk410_race.sh` (3 + teeth).

## §4 · DoD (all evidenced)
- [x] Plan-gate ruled (dedupe/event moved to S028; TTL=90 · sold-out shape · ZK410 retrofit) + founder-confirmed
- [x] 3 RPCs live (gathering_detail, my_tickets, + ZK410 on the two issuance paths),
      ACL `has_function_privilege`-verified (gathering_detail anon=t/auth=t; my_tickets
      anon=f/auth=t + anon DENIED, s026[4]/[6]); ZK410+ZK409 mapped client-contract-side same-commit
- [x] Reader-sweep evidence for `gathering_tier` (new reader gathering_detail excludes
      vendor tiers — s026[1] vendor absent); `ticket` reader (my_tickets caller-scoped, s026[5])
- [x] ADR-030 drafted PROPOSED (founder disposes; no dep added to pubspec)
- [x] `s026` green (10, teeth proven) + `s018_11` race proof (3 + engine FOR UPDATE teeth) +
      full sweep GREEN: **23 SQL suites + 11 concurrency proofs** (ALL SUITES GREEN)
- [x] `initiate_ticket_purchase` wrapper byte-untouched (git diff --stat main -- migrations/ empty;
      wrapper INTACT at runtime); no new event type (no ADR-015 registry change needed)
- [x] `flutter analyze` clean on the client edit (No issues found)
- [x] Worktree ff-only merge; explicit-path commit (foreign files named); no AI trailer;
      finalized (DONE + archived + _INDEX row) — no limbo (R016-J1)

## §5 · CLOSE — S029 shipped 2026-07-11

**The 4-line summary.** (1) The purchase/ticket UI now has its one-round-trip
backend: `gathering_detail` (anon, zero-login) returns a gathering + venue + its
active attendee tiers with an honest per-tier sold-out shape (boolean always,
count only when ≤10 — no raw inventory leaks), and `my_tickets` (authenticated,
caller-scoped) serves the Tickets tab + PendingMeter, retiring the client's direct
ticket read. (2) Sold-out is now a first-class, waitlist-honest signal: `ZK410`
is raised by BOTH attendee issuance paths (the paid engine and the free claim),
byte-minimally and count-free, mapped once in the client contract — the loser of
a capacity race aborts ZK410 with serialization identical to before (s018_11 teeth
prove the tier-row lock, not the code, is load-bearing). (3) The PENDING TTL is
corrected to 90 min so a paid ticket is never swept EXPIRED inside Flutterwave's
webhook retry tail (R009-F2). (4) ADR-030 records the two client deps the build
pair needs (external-browser checkout + offline QR) for the founder to dispose;
no dependency was added.

**Gates (§3).** All PASS. `zuka-legal` (light), `zuka-security`, `zuka-reviewer`,
`zuka-tester`, `zuka-reality-checker` — run **inline** by the building session
from full in-context grounding + recorded green test evidence (harness guidance:
no subagent spawn without an explicit ask; today's classifier instability made
long subagent runs unreliable — labelled inline, not faked). Security: new anon
read bounded + no raw inventory; ZK410 money-path touch byte-minimal + count-free;
ACL locked. Reviewer: no ADR-015 registry change (no new events); forward-only;
wrapper byte-untouched; foreign-test edits are named consequences of the rulings.
Tester: teeth proven both suites; full sweep green. Reality: no creep (no
claim_free_ticket rebuild, no Flutter screens, no waitlist/Realtime). **Review
owed: RS029** (independent sitting — a `touches_money` path defaults to independent
per RS028's process finding).

**Hand-off (per _TEMPLATE §7).** Unblocks the **F-track purchase build pair**:
it now has `gathering_detail` + `my_tickets` + ZK409/ZK410 mapped, and needs
**ADR-030 disposed** (url_launcher + qr_flutter) before wiring the checkout +
offline QR screens. Next is **founder-directed**.
`context: opus-4.8 · ~70% window · escalations: 1 (Bash safety-classifier repeatedly
unavailable mid-session → verification paused + resumed, never faked)`.
