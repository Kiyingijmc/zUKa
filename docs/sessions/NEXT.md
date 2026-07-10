---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S028"               # the M0 free-path, SPLIT OUT of the purchase-prereqs
                                    # bundle per RFDES01-F3 into its own single-task
                                    # session, and given the LOWER number (founder ruling
                                    # 2026-07-10) because it RUNS FIRST. The remaining
                                    # prereqs (gathering_detail/my_tickets/ADR/ZK410) are
                                    # now S029 and assume this session already landed.
                                    # (S027 = vendor-offline-manifest, separate track link.)
date:          "2026-07-10"
slug:          "attendee-free-ticket-path"
parent_session: "FDES-01"           # the design pass that surfaced the gap;
                                    # sharpened into its own session by review RFDES01-F3
status:        "PLANNED"            # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"
touches_money: true                 # a NEW issuance path that consumes the SAME tier
                                    # capacity paid intents reserve — no funds move, but
                                    # it contends on money-adjacent state → PLAN-GATE
touches_trust_or_identity: false    # binds a ticket to an already-provisioned Person
drl_impact:    "none"               # a direct-issue state transition; no intelligence
touches_dormant_capability: "none"
model_intent:  "opus-4.8"           # new issuance path + a price-space partition
                                    # invariant + a capacity race — spend the judgment
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S028 · "attendee-free-ticket-path" (the M0 launch unblock)
> Paste this whole file as the first message of a fresh Claude Code session.
> **One session = one task: ship `claim_free_ticket`. Nothing else.**
>
> **Why this exists (RFDES01-F3, launch-critical):** ADR-026 makes the launch
> **free-first** (paid collection is gated on counsel + Vol 14 Ch 13 onboarding),
> yet there is **no attendee free path**: `initiate_ticket_purchase` hard-rejects
> zero-price tiers (`…rate_limit.sql:191-193`, "use comp/staff issuance") and
> `issue_ticket` is deprecated. Until this ships, a free-first launch cannot issue
> a single attendee ticket. This is the **M0 blocker** — it runs before the paid
> purchase prereqs (S029: `gathering_detail` + `my_tickets` + dep-ADR + ZK410).

> **PROMOTION ADDENDUM (2026-07-11, founder-directed — read before §1):**
> 1. **The free-claim UI spec now exists and cites THIS prompt by line:**
>    living-doc **§7.2b** (FDES-02; RFDES02 verified all 8 citations). If you
>    change any §2 semantics here, update §7.2b's citations same-commit.
> 2. **Your plan-gate item 1 (dedupe) has a UI consumer waiting:** §7.2b's
>    already-claimed copy is marked **CONTINGENT** on your ruling (global
>    Open-Questions row, 2026-07-10). Your close must report the ruling back —
>    update §7.2b's contingent copy + resolve that row same-session.
> 3. **Suite numbers moved:** S027 consumed `s024` and `s018_09` — the §1
>    runtime re-derive rule (R017-F1) already covers this; expect `s025` /
>    `s018_10` or later.
> 4. **New governance since authoring:** E1a — a red CI is a stop-the-line
>    signal (`254a7ad`); CI also runs flutter analyze + tests now (`c8fcc54`).

## §0 · IDENTITY & CONTEXT LOAD (do first, then confirm in one line)
Load, in order: `SOUL.md` · `CLAUDE.md` · `docs/sessions/_CONTEXT_CAPSULE.md` ·
`docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` (open **Vol 14 Ticketing**
+ the Ch 15 domain-event registry) · `docs/fable-bible/03_API_CONSTITUTION.md`
(laws 1, 2, 6, 9 bind here). Confirm ZUKA's identity in your own words.

## §1 · PREFLIGHT (hard gate — pass/fail table, stop on any fail)
- **WORKTREE ISOLATION IS MANDATORY** (_TEMPLATE §1a — other tracks are live in this
  tree; five shared-index collisions ratified this): before touching a file,
  `git worktree add .claude/worktrees/S028 -b session/S028 && cd .claude/worktrees/S028`.
  ff-only merge back at the gate; explicit-path staging; name every foreign file.
- **DB reachable** (capsule env; warm-up `SELECT 1` — WSL2 cold-connection hangs ~2min,
  not a failure). Gate every psql run on it (R017-F2).
- **Ground truth — read, do NOT recall (this is the spec you mirror):**
  - `initiate_ticket_purchase` rate-limit variant `20260702110001_…`:
    - the **`price_ugx <= 0` reject** at `:191` — your partition's other half;
    - the **tier-row lock**: `SELECT … FROM gathering_tier WHERE id = p_tier_id
      **FOR UPDATE**` at `:174-179` — **you must take the SAME lock on the SAME row**
      so free claims and paid intents serialize on one tier's capacity
      (NOTE: it locks the **tier row**, *not* the gathering — do not copy the earlier
      prereqs-bundle's "gathering FOR UPDATE" phrasing, it is wrong);
    - `tickets_sold = tickets_sold + 1` then `INSERT … ticket` (`:215,222`) — your
      capacity-consume + issue shape, except you insert **ISSUED**, not PAYMENT_PENDING;
    - the ticket-type derivation (`:202-208`) and the `provenance_origin` insert (`:228`).
  - The **S010 velocity** pattern (ZK429) inside the same file (`:124-153`).
  - **S026** engine/wrapper split (`20260709120000_…`) — the `vendor_category_id
    IS NOT NULL` reject predicate you reuse.
  - `qr_token` rotation (`20260703100000_…`): a ticket in `ISSUED` carries a
    non-null `qr_token`; `qr_token` is nullable since S012 → your INSERT sets
    `qr_token = gen_random_uuid()` (born ISSUED, there is no confirm step to rotate it).
  - `ticket` CHECKs (`20260630130003_ticket.sql:36,63`): the `ticket_type` and
    `provenance_origin` allow-lists — you extend `provenance_origin` only if the
    plan-gate rules a new value (below).
- **No sibling landed it:** `\df claim_free_ticket` returns nothing; if S027/S029
  landed first, re-check suite numbers (below).
- **Suite numbering — re-derive at runtime** (`ls supabase/tests/s0*.sql` +
  `ls supabase/tests/s018_concurrency/`): next-free was `s024` / `s018_09` at
  authoring; take whatever is free when YOU run (R017-F1).

## §2 · THE ONE TASK — `claim_free_ticket(p_gathering_id, p_tier_id)`

### Plan-gate FIRST (touches_money — state findings + a recommendation per item, then WAIT for the founder's ruling):
1. **Dedupe policy.** One free ticket **per Person per gathering** (recommended:
   partial UNIQUE index on `(person_id, gathering_id)` for free-claim provenance,
   non-terminal statuses — the S021 double-issue backstop behind a friendly
   pre-check) — **or** per `(person_id, tier_id)`? Groups/plus-ones are a later
   feature, not a reason to skip the guard. Recommend per-gathering (a person needs
   one free entry, not one-per-tier). The index is the race backstop; the pre-check
   is the friendly path.
2. **Event + provenance grammar.** Reuse the existing issuance event with a
   `provenance:'free_claim'` payload, **or** register a new `FreeTicketClaimed` type
   (Vol 14 Ch 15 same-commit, ADR-015, either way). And decide the
   `ticket.provenance_origin` value: reuse an existing one vs a forward-only add of
   `'free_claim'` (drop+recreate the CHECK). **Check the registry's existing grammar
   and the provenance allow-list — recommend whichever the established pattern favors;
   do not guess.**
3. **Capacity semantics on an unlimited tier.** A free tier with `capacity IS NULL`
   is unlimited — confirm the free path treats NULL capacity as "never sold out"
   exactly as initiate does (`:197` guards only when `capacity IS NOT NULL`). State it.

> **NOT in this plan-gate (deliberately):** the PENDING **TTL 30→60–90 min** ruling —
> free tickets are born `ISSUED` with **no PAYMENT_PENDING hold**, so TTL is irrelevant
> here. It stays with the paid path (S029). Do not touch the expiry cron.

### Once ruled — exact scope (ONE migration pair + tests):
- **`claim_free_ticket(p_gathering_id, p_tier_id)` → `(ticket_id, ticket_ref)`**,
  `SECURITY DEFINER`, `auth.uid()`-bound, **REVOKE EXECUTE FROM PUBLIC, anon** +
  **GRANT authenticated** (verify the effective ACL with `has_function_privilege`,
  anon=f/auth=t — not the REVOKE text, per the auto-grant trap). Guards, in order:
  1. **velocity** (S010 pattern, keyed on `person_id`, ZK429) — checked first, before
     any lookup, so a hot loop can't probe;
  2. **gathering purchasable-state** (`PUBLISHED / ACTIVE / LIVE`, mirror `:166`);
  3. **tier belongs to gathering + is_active** (mirror `:174-187`);
  4. **PRICE-SPACE PARTITION — `price_ugx = 0` ONLY.** Reject any payable tier
     (`price_ugx <> 0`) with the honest inverse of initiate's message ("this tier is
     paid — use the purchase flow"). Together with initiate's `<= 0` reject, the two
     paths **exactly partition** the price space (`price_ugx >= 0` is CHECK-guaranteed):
     **a tier is claimable XOR purchasable — never both, never neither.** This
     invariant is the heart of the session; a test must prove **both** directions.
  5. **vendor tier reject** (`vendor_category_id IS NOT NULL` → `USING ERRCODE =
     'check_violation'`; S026 — a vendor slot is never a free attendee ticket);
  6. **capacity under the SAME tier-row `FOR UPDATE` lock initiate takes** (`:179`) —
     re-read `tickets_sold`/`capacity` under the lock, reject when full
     (`check_violation`, mirror `:197`); NULL capacity = unlimited;
  7. **dedupe** per the plan-gate ruling (pre-check + the UNIQUE index backstop);
  8. `tickets_sold = tickets_sold + 1`, **INSERT ticket `status = 'ISSUED'`,
     `qr_token = gen_random_uuid()`**, ticket_type derived as initiate does,
     provenance per ruling;
  9. **emit the issuance event LAST** (trap #3 — a successful claim persists exactly
     one event; no conditional RAISE after the event; a rejected claim emits none).
  - **Money posture:** no funds move (a free ticket) — state it in the DoD; the only
    money-adjacency is shared tier capacity, handled by guard 6.
- **The dedupe UNIQUE index** (forward-only) if the plan-gate rules for one.

### Tests — `s0NN_free_ticket_claim.sql`, **hard-fail** (`RAISE EXCEPTION`, never NOTICE):
- happy path → `ISSUED` + `qr_token` non-null + **exactly one** issuance event;
- **partition, BOTH directions:** a paid tier → `claim_free_ticket` rejects; a free
  (`price_ugx = 0`) tier → `initiate_ticket_purchase` **still** rejects (non-regression
  guard on the boundary — prove neither path leaks into the other's half);
- vendor tier (`vendor_category_id` set) → claim rejects (`check_violation`);
- dedupe → second claim by the same Person rejects per ruling;
- capacity exhaustion on a `capacity = 1` free tier → sold-out (`check_violation`);
  NULL-capacity tier → many claims all succeed (unlimited);
- **grant hygiene:** `has_function_privilege` anon=f/auth=t (a real ACL assert, not a
  vacuous one — RS024-F2); an unauthenticated/`anon` call is DENIED;
- **no spurious event** on any rejection (trap #3);
- **Concurrency `s018_NN` (S021 harness, deterministic barrier, commit-free):**
  (a) two concurrent claims on a `capacity = 1` free tier → **exactly one ISSUED,
  loser aborts**; (b) a **mixed** race — one `claim_free_ticket` + one
  `initiate_ticket_purchase` contending on a `capacity = 1` tier that holds both a
  free and a paid tier row → prove they serialize on the shared tier-capacity lock
  and exactly one consumes the last seat. **Teeth**: strip the `FOR UPDATE` from the
  live function body (`pg_get_functiondef`) → the race reappears → revert.
- Prove teeth (deliberate break → exit 3 → revert); run the **full `s004`–`s0NN`
  SQL sweep** (state the file count, not the S-range) **+ the concurrency suite** green.

**Explicitly OUT of scope (resist — these are S029 or later):**
`gathering_detail()` · `my_tickets()` · the `url_launcher`/QR-painter dep **ADR-030** ·
the distinct sold-out **ZK410** code + its client-contract mapping (this session keeps
capacity-reject as `check_violation`, matching initiate today — ZK410 is S029's
cross-cutting client-contract change) · the **TTL** ruling · waitlist/notify · RSVP-as-
attendance ("Going" ≠ a ticket) · **any Flutter code** · gift/transfer · paid-gating
config · Realtime · comp/staff issuance (a separate organiser path).

**Bible / ADRs:** Vol 14 (Ticketing) + Ch 15 (event registry) · ADR-015 (append-only,
event-last) · ADR-026 (free-first launch posture) · the S010/S021/S026 patterns.

## §3 · EXECUTION RULES
`zuka-backend` **leads** (build). Gates (name each + verdict, or waive by name):
`zuka-security` (new authenticated issuance path + the price-space partition + grant
hygiene + capacity race) · `zuka-tester` (teeth + BOTH race proofs) · `zuka-reviewer`
(ADR-015 event-last + registry same-commit; forward-only; partition invariant; no
drift; `initiate` **byte-untouched** — git-confirm) · `zuka-reality-checker` (no
waitlist/UI/RSVP/Realtime creep; one RPC, one task) · `zuka-legal` light (free tickets:
no money moves, no new PII in the event payload — carry IDs by reference,
`CONCEPT_EventStore_PII_Erasure`). **Capsule traps 1, 2, 3, 6 fire on this scope —
sweep them in the DoD.** Plan before code (touches_money): state plan → wait for go.

## §4 · DoD (fill at close — no unchecked box may be called DONE)
- [ ] Plan-gate ruled (dedupe · event/provenance grammar · NULL-capacity) + founder-confirmed
- [ ] `claim_free_ticket` live; ACL `has_function_privilege`-verified (anon=f/auth=t);
      event registered Vol 14 Ch 15 **same-commit**; `initiate` byte-untouched (git diff)
- [ ] **Price-space partition proven BOTH ways** (paid→claim rejects; free→initiate rejects)
- [ ] Capacity serializes on the **same tier-row `FOR UPDATE`** as initiate — mixed
      claim/initiate race proves exactly one last seat; teeth exit 3
- [ ] `s0NN` green with teeth + `s018_NN` race proof + full `s004`–`s0NN` sweep (file count stated)
- [ ] §4a Standing DoD swept: gates ran · tests enforce · privileged-fn locked ·
      velocity is the anon-abuse control · **money: no funds move (stated)** · no raw PII in events
- [ ] Worktree merged ff-only; explicit-path commits (foreign files named); no AI trailer;
      finalized (status DONE + filled DoD/§7 appended + `_INDEX` row) — no limbo (R016-J1)

## §5 · CLOSE
Fill DoD → 4-line summary (the partition invariant, the shared-lock race proof, what
free-first launch can now issue) → founder confirms DONE → **stop** (founder-directed
next; the F-track purchase build pair still needs S029's `gathering_detail`/`my_tickets`
+ ADR-030 disposed). Hand-off per _TEMPLATE §7 incl. `context: <model> · <~% window> ·
escalations: <n>`. **Review owed: RS028.**
