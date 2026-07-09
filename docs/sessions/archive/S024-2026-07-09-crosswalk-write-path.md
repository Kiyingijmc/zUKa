---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S024"
date:          "2026-07-09"
slug:          "crosswalk-write-path"
parent_session: "S023"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"         # vendor marketplace (Route A, Phase 1) — the
                                   # organiser's in-app "designate a vendor tier"
                                   # write-path. Closes the S020-logged SEEDED-tier
                                   # backlog item so the vendor chain is self-serve.
touches_money: false               # NO money moves. It DEFINES a vendor tier's
                                   # price (the Route-A commission-bearing fee), which
                                   # later flows through the EXISTING Flutterwave rail
                                   # unchanged. Setting a price ≠ moving money. BUT the
                                   # PRICE-AUTHORITY question (RS020-F1, Ch 3H) is the
                                   # central plan-gate — treat pricing with money-care.
touches_trust_or_identity: false   # organiser-owns-gathering guard only; no trust dim.
drl_impact:    "none"              # sets configuration data; no intelligence/prediction
touches_dormant_capability: "none" # Route-A Phase-1 marketplace, not an Appendix J cap
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S024 · 2026-07-09 · "crosswalk-write-path" (Vendor **Session G**)

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **S023** (vendor-feed-and-console, DONE). This is
> the next fixed link in the founder-fixed vendor chain (S020 confirmation,
> 2026-07-06): **S021 harness [done] → S022 Session E [done] → S023 Session F
> [done] → S024 crosswalk write-path → S025 order-fulfilment.** Do not re-litigate
> the order.
>
> **Why this, now.** Every vendor session so far has issued credentials against a
> **SEEDED** vendor tier — a `gathering_tier` row whose `vendor_category_id`
> crosswalk (S020) was set by a direct INSERT in a test, never by an organiser
> in-app. `register_vendor_credential()` (S020) *requires* that crosswalk to be
> non-null (its organiser-gate), but **no RPC sets it**. This session builds the
> organiser's "I want vendors of category X, at this fee, at my gathering" write —
> the last configuration seam before Phase-2 ordering (S025). It writes **no
> money**; it defines the vendor tier that the already-built Flutterwave rail
> prices.
>
> **Framework (reach-for):** **SOLVE** at the §2 plan-gate (the price-authority
> reconciliation is a genuine constrained problem — RS020-F1), then **RACE** for
> the build. `schema_change`/`ticketing` domain.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, red lines, locked terminology (Gathering not
   Event; Person not User; **money posture red line 4 — ZUKA is not an aggregator;
   vendor money is vendor-direct**).
2. `CLAUDE.md` — operating contract + the **WSL2 Supabase watch-out** (the
   `supabase` CLI shim is broken here — apply migrations and run suites via
   `psql` directly at `127.0.0.1:54322`; the Docker health-check false-"unhealthy"
   quirk is not a real failure; **gate every psql run on a reachability probe** —
   R017-F2).
3. `docs/concepts/DESIGN_Vendor_Marketplace.md` — **§4** (money posture — the
   listing fee is ZUKA's own B2B charge via the existing rail; Route A commission
   is baked into the vendor-ticket **price**), **§5** (NEW/EXTENDED RPCs list
   names *"`create_vendor_tier()` / extend `create_tier()`"* as the un-built
   crosswalk write), **§7 SESSION D** (the crosswalk `gathering_tier.vendor_category_id`
   was ADDED by S020 but only the READ side — register — was wired).
4. `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` — **Ch 3F** (the
   organiser designates categories + accepts vendors at a fee), **Ch 3H** (the
   **trackability-tiered pricing** — this is the price-authority source that
   RS020-F1 says S024 must honour: the platform's `vendor_credential_fee`
   (category × trackability_tier → amount_ugx), not an organiser free-typing a
   number), **Ch 9** (commission structure — rates are DATA, not hardcoded).
5. The **S020** `vendor_organiser_setup` migration + functions
   (`20260706100000_vendor_organiser_setup.sql`, `..100001_fn_...`) — read the
   REAL shapes: `vendor_category` (name, trackability_level, active),
   `vendor_credential_fee` (vendor_category_id, trackability_tier, amount_ugx),
   the `gathering_tier.vendor_category_id` crosswalk column, and how
   `register_vendor_credential()` READS it as its organiser-gate (`gt.vendor_category_id
   IS NOT NULL`). The **S008** `create_tier()` (`20260630180000/1`) — the existing
   attendee-tier write (organiser-only, 8-tier cap, `auth.uid()`-bound) you either
   extend or mirror. The **S023** `register_vendor_credential` category-stamp
   (`ticket.vendor_category_id`) — your new tier is what makes that stamp meaningful.
   The S020/S022/S023 RPC posture (SECURITY DEFINER, REVOKE PUBLIC/anon,
   `auth.uid()`-bound, ownership-guarded) is the pattern to copy — do not reinvent.
6. `docs/session-reviews/RS020.md` — **F1** (the price-authority finding this
   session is chartered to close): a vendor tier's `price_ugx` must derive from
   the platform's Ch-3H `vendor_credential_fee`, not be an organiser free-number,
   or the platform loses control of its own commission.

Confirm in one line that context is live + state ZUKA's identity in your own
words. Then PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — report a pass/fail table)

- Real repo at root (not `migmatNails/zukabible`); nine `.claude/agents/`;
  `docs/sessions/_INDEX.md` present.
- **DB reachable** (gate every psql run on this — R017-F2):
```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" || echo "DB DOWN — start it first"
```
- **Task-specific ground truth** (what S024 depends on / must not collide with):
```bash
P(){ PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres "$@"; }
# The crosswalk column exists (S020) and register READS it:
P -c "SELECT column_name,is_nullable,data_type FROM information_schema.columns WHERE table_schema='public' AND table_name='gathering_tier' AND column_name='vendor_category_id';"
# The pricing source of truth (Ch 3H) — the shape create_vendor_tier must price FROM:
P -c "\d public.vendor_credential_fee"
# The existing attendee-tier write you extend or mirror:
grep -n "FUNCTION public.create_tier" supabase/migrations/*.sql
# create_tier's tier cap + guards (read the body, don't assume):
sed -n '/FUNCTION public.create_tier/,/^\$\$/p' supabase/migrations/20260630180001_fn_create_tier.sql 2>/dev/null | head -60
# The RPC S024 creates must NOT already exist:
P -c "SELECT proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND proname IN ('create_vendor_tier');"
# Highest suite FILE → you write the next one. s019 is TAKEN (S023). Next is s020:
ls supabase/tests/s0*.sql
```
Report the table + a one-paragraph ground-truth summary. Continue only on
all-pass (or explicit waiver).

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Build the **organiser crosswalk write-path** — an in-app RPC that
**designates a vendor tier** on a gathering (sets `gathering_tier.vendor_category_id`
+ the platform-authoritative fee), so an organiser can invite vendors of a category
without a seeded row. Route A, Phase 1. **No money moves.**

**Why it matters / what it unblocks:** it closes the S020-logged "vendor tier is
still SEEDED" backlog item — the last configuration seam that makes the whole
Route-A vendor chain (Sessions B–F) usable by a real organiser end-to-end, without
a hand-seeded tier. It is the direct dependency of S025 order-fulfilment (a real
vendor tier must be organiser-creatable before order fees accrue against it).

**Mandatory plan-gate items — state findings + a recommendation, get the founder's
ruling, before building (do not silently pick):**

1. **Price authority (RS020-F1 — the central decision, Ch 3H).** A vendor tier's
   `price_ugx` carries the Route-A commission (Design §4). Does `create_vendor_tier()`
   (a) **derive** the price from the platform's `vendor_credential_fee`
   (category × trackability_tier → amount_ugx) so the organiser designates the
   *category* and the platform sets the *fee* (Ch 3H's intent — recommended, and
   what RS020-F1 asks for); (b) let the organiser free-type `price_ugx` (rejected —
   the platform loses control of its own commission); or (c) a floor/split model
   you argue for (organiser adds a markup ABOVE the platform fee)? **Read the real
   `vendor_credential_fee` rows/shape first.** Decide how a missing fee row for the
   (category, trackability_tier) is handled (reject vs a default). Recommend one.
2. **New RPC vs extend `create_tier()` (Design §5 names both).** Does this land as
   a **separate `create_vendor_tier(p_gathering_id, p_vendor_category_id, …)`** (clean
   separation — a vendor tier is priced from the fee table, not free-typed, so it has
   a genuinely different signature and guard set — recommended) or as **new optional
   params on `create_tier()`**? Read `create_tier()`'s real body first (its 8-tier
   cap, its `auth.uid()` organiser-ownership guard, its event). Whichever you choose:
   preserve `create_tier()`'s attendee-tier behaviour byte-for-byte (regression
   discipline — it's on the 3-tap-ticket path). State whether vendor tiers count
   against the same 8-tier cap or get their own bound.
3. **Guards + event.** Organiser-only (caller owns the gathering, `auth.uid()`-bound,
   the `create_tier` ownership pattern); the `vendor_category` must exist + be
   `active`; forward-only; ENABLE+FORCE-RLS/REVOKE already hold on `gathering_tier`
   (confirm, don't re-add wrongly). Emit an event — decide **`GatheringTierCreated`
   (already registered Vol 14 Ch15, carrying the vendor_category_id) vs a new
   vendor-specific type** — register any new type same-commit (ADR-015).

**Once ruled on, exact scope:**
1. **`create_vendor_tier(...)`** (or the extended `create_tier()` per the ruling) —
   SECURITY DEFINER, `auth.uid()`-bound, organiser-ownership-guarded; sets
   `gathering_tier.vendor_category_id` + the **platform-authoritative** `price_ugx`
   (per the item-1 ruling); REVOKE PUBLIC/anon + GRANT authenticated; respects the
   tier-cap ruling. Emits the ruled-on event.
2. **Any new/changed enum/column** — forward-only; the auto-grant-trap REVOKE
   convention on anything new; writes only via the RPC.
3. **Test suite `s020_*.sql`** (next free suite **file** number is `s020`). Hard-fail
   (`RAISE EXCEPTION`) assertions: an organiser designates a vendor tier and its
   `vendor_category_id` + fee-derived `price_ugx` land correctly; **`register_vendor_credential()`
   now succeeds end-to-end against this organiser-created tier with NO seeded row**
   (the whole point — an in-app-created tier is indistinguishable from today's seed
   to the downstream); a non-organiser is denied; anon denied; an inactive/absent
   category is rejected; a missing fee row is handled per the item-1 ruling; the
   attendee `create_tier()` path is unregressed; direct-write denial on `gathering_tier`
   holds. Prove teeth (deliberate break → non-zero), then full **s004–s019 sweep**
   (+ the new s020) stays green; the s018 concurrency bash suite still green if the
   shape it touches is unchanged.

**Explicitly OUT of scope (do NOT touch this session):**
- **Ordering, order state, payment-for-goods, order-fee accrual** — **S025**. No
  `VendorOrder`, no `commission_debt_ledger` write, no fulfilment scan.
- **The vendor-feed / status console / reactivation** — **S023, DONE.** Do not
  rework them.
- **The Flutterwave payment rail** — unchanged; `register_vendor_credential()`
  already wraps it. Do NOT add a second payment path.
- **Commission-RATE authorship UI / zuka-growth's rate-setting** — the fee VALUES
  live in `vendor_credential_fee` as data (seeded); this session READS them, it does
  not build the organiser's rate-authoring screen.
- **Route B**, reviews/ratings/analytics — later phases.
- Reworking S019–S023 vendor code this doesn't need; the anon `discovery_feed()` path.

**Relevant Bible / ADRs:** Vol 14 (Ticketing/Commerce — Ch15 registry, `gathering_tier`),
Ch 3F/3H/9 (organiser designation + trackability pricing + commission-as-data),
ADR-015 (append-only — register any new event same-commit), forward-only migrations,
RLS scoping. Known traps still apply: **#1** (explicit `REVOKE` on every new SECURITY
DEFINER function), **#2** (`auth.uid()`/JWT claim, never `current_user`), **#3**
(don't INSERT an event then RAISE in the same tx), **#4** (RETURNS TABLE ambiguous
column — alias-qualify).

> Scope discipline: the deliverable is **one crosswalk-write RPC + one test suite**
> (plus at most a small column/event if the plan-gate rules for it). If it tempts
> you toward "while I'm here, wire an order hook" (S025) or "a rate-authoring
> screen" — resist and log it. One session, one task.

---

## 3 · EXECUTION RULES

- **Plan-gate first** (price authority + RPC shape + event): findings +
  recommendation, then wait for the founder's go-ahead before building.
- **Research before building** — read the real `vendor_credential_fee` rows, the
  real `create_tier()` body, and how `register_vendor_credential()` reads the
  crosswalk, rather than assuming a surface.
- **Gates (CLAUDE.md routing — schema_change + ticketing):** `zuka-reviewer` +
  `zuka-backend` **lead** (crosswalk schema, RLS, forward-only); `zuka-tester`
  (prove the end-to-end register-against-organiser-created-tier + guards hard-fail);
  `zuka-security` (organiser-ownership boundary; REVOKE hygiene; a non-organiser must
  not designate a tier on someone else's gathering) — **note S023 owed this gate an
  independent pass (R023) after a weekly-limit outage; confirm the account has
  capacity before relying on it**; `zuka-legal` light (the fee is ZUKA's own B2B
  charge — confirm the non-aggregator posture is unchanged, SOUL red line 4);
  `zuka-growth` light (Ch 3H price authority — sanity-check the fee-derivation model
  matches the intended commission structure); `zuka-reality-checker` (no S025/ordering
  creep).
- **Honour the constitution** — forward-only, append-only events, RLS scoping,
  **zero-login discovery untouched**, no locked-stack drift, no secrets, Africa-first.
- **Own uncertainty** — if a plan-gate choice is genuinely 50/50, say so and make
  the case; don't ship a guess. The price-authority ruling in particular is a
  founder decision (it defines ZUKA's own commission control).

---

## 4 · DEFINITION OF DONE (fill in; do not claim done with unchecked boxes)

- [ ] **Plan-gate ruled + founder-confirmed** — price authority (RS020-F1) + RPC
      shape + event chosen with reasoning; no S025/ordering creep; `create_tier()`
      attendee path preserved.
- [ ] **Crosswalk-write RPC** — organiser designates a vendor tier in-app
      (`vendor_category_id` + platform-authoritative `price_ugx`); SECURITY DEFINER,
      `auth.uid()`-bound, organiser-ownership-guarded, REVOKE PUBLIC/anon + GRANT
      authenticated; tier-cap ruling honoured; ruled-on event emitted (registered
      same-commit if new).
- [ ] **End-to-end proof** — `register_vendor_credential()` succeeds against a tier
      created by this RPC with **no seeded row** (closes the S020 SEEDED-tier
      backlog item).
- [ ] **Tests green with teeth** — new `s020_*.sql` hard-fails on regression;
      designate/register-end-to-end/non-organiser-denied/anon-denied/inactive-category-
      rejected/missing-fee-handled/create_tier-unregressed/direct-write-denial all
      asserted; teeth shown.
- [ ] **Full suite sweep green** — state the file count (s004–s019 + the new s020)
      and that nothing regressed; s018 concurrency suite still green if unchanged.
- [ ] **No out-of-scope files** — no ordering/S025/Route-B/analytics creep; no new
      payment path; `discovery_feed()` + S023 RPCs untouched.
- [ ] Forward-only, committed (no AI trailer). No locked-stack drift. No secrets.

### 4a · Standing DoD (apply what this task triggers)
- [ ] **Gates ran** — name each + verdict (`zuka-reviewer`/`zuka-backend` lead;
      `zuka-tester`, `zuka-security`, `zuka-reality-checker`; `zuka-legal` +
      `zuka-growth` light), or founder-waived by name. **Carry R023: give S023 its
      owed independent `zuka-security` pass if capacity allows.**
- [ ] **Tests enforce, not narrate** — every claim hard-fails (`RAISE EXCEPTION`).
- [ ] **Privileged functions locked** — the new RPC REVOKEs from PUBLIC/anon, binds
      `auth.uid()` not `current_user`, ships an anon-denied + non-organiser-denied test.
- [ ] **Anon surface untouched** — `discovery_feed()` (zero-login) NOT modified; this
      RPC is authenticated + organiser-guarded.
- [ ] **Money posture confirmed (fee-defining, non-aggregator)** — the vendor tier's
      price is the platform's own B2B fee collected via the EXISTING Flutterwave rail;
      no funds move in this session; ZUKA stays out of NPS-Act aggregator status
      (vendor order money remains vendor-direct — that's S025's concern, not here).
- [ ] **No raw PII in the immutable store** — the tier-creation event carries
      gathering/category/price references, not personal data.

---

## 5 · CONCLUSION GATE

0. **Finalize-or-it-didn't-happen (blocking):** (a) committed forward-only, no AI
   trailer, atomic (migration + RPC + any registry edit + test); (b) recorded —
   this file `status: DONE` + filled §4/§4a + §7 appended, archived; (c) indexed —
   a build row in `_INDEX.md`.
1. Show the filled §4/§4a.
2. 4–6 line summary: the RPC, the price-authority model + RPC shape chosen, event
   registered, what an organiser can now do that they couldn't (designate a vendor
   tier in-app).
3. **Ask the founder to confirm explicitly.** Wait for "confirmed". Do not write
   the next prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm) — THE ORDER IS FIXED

The post-harness chain is fixed. Write **S025 = order-fulfilment (Phase 2)** next;
do not re-litigate the order:

```
S024  crosswalk write-path — create_vendor_tier() / extend create_tier()   ← THIS session
S025  order-fulfilment (Phase 2) — vendor ORDER state machine + fulfilment scan +
        the forgiving order-fee accrual into commission_debt_ledger; first path
        that WRITES an accrual (R018-F1 PSP-amount assert comes due). Prove the
        accrual under the S021 concurrency harness (project memory: reuse it).
        Design of record: DESIGN_Vendor_Marketplace §9B + S025-DRAFT-vendor-order-fulfilment.md
```

On confirm: finalize this record to
`docs/sessions/archive/S024-2026-07-09-crosswalk-write-path.md`; append a build row
+ carry any discovered work to `_INDEX.md`; write the **S025 (order-fulfilment)**
prompt from `_TEMPLATE.md` (`session_id`=S025, `parent_session`=S024, `date`=today);
refresh `docs/sessions/NEXT.md`; commit.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S024 — <status>
Did:        <one line>
Changed:    <files/areas>
Commit:     <sha>
Next:       SESSION S025 — "order-fulfilment" (Phase 2 accrual)  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · RS024 owed (+ carry R023 zuka-security)
Watch-outs: <price-authority model chosen (fee-derived vs free-type); new-RPC-vs-
            extend-create_tier; vendor tier now organiser-creatable in-app, no seed;
            register_vendor_credential works end-to-end against it; no money moved>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---

# ════════════════ COMPLETION (filled at conclusion — S024 DONE) ════════════════

**Commit (code):** `cba53ba` — atomic: migration + s020 suite + s018_06 concurrency
proof + 1-line run_all.sh registry add. Forward-only, no AI trailer.
**Id crosswalk (one body of work, three ids):** S024 build → test suites
`s020_crosswalk_write_path.sql` + `s018_concurrency/s018_06_finding_f1_cap_race.sh`
→ **discharges RS020-F1 (price authority), R020-F3 (SEEDED-tier backlog), and
plan-gate F-① (shared-cap cross-function race).** (Suite file number s020 ≠ session
S024 — the repo convention is one suite file per feature session, next-free-number;
see R017-F1.)

## Plan-gate rulings (founder-confirmed 2026-07-09)
- **D1 — derive price, fail loud.** `create_vendor_tier` resolves the active
  `vendor_credential_fee` for `(category_id, category.trackability_level)` and sets
  `price_ugx := amount_ugx`. No `p_price_ugx` arg. Missing active fee → `RAISE`
  (no default, no zero). The platform sets the fee; the organiser picks the category.
- **D2 — separate function, shared 8-cap.** `create_tier` left byte-for-byte
  unchanged; vendor tiers count toward the same 8-tier ceiling (counts ALL
  `gathering_tier` rows).
- **F-① — cross-function cap race CLOSED by construction.** Both create paths take
  the same `gathering ... FOR UPDATE` before the count, serializing them. Proven
  under contention in `s018_06` (6a serialize, 6b loser cap-aborts, 6c teeth).
- **F-② — event ordering (trap #3) CLOSED.** `create_vendor_tier` emits exactly one
  `GatheringTierCreated` as the **last mutation before `RETURN`**, with **no
  conditional `RAISE` after it** — so a successful create ALWAYS persists exactly one
  event, and no emitted event can be destroyed by a later same-tx exception. The
  no-spurious-event test [11] covers the rejection→no-event side; this closes the
  success-path side.
- **F-③ — money posture satisfied at THIS scope; zuka-legal lens DEFERRED ON RECORD
  (not closed).** No money moves in this function — it only sets `price_ugx`
  (configuration). The security lens was covered by zuka-security / R023. **But F-③
  named the zuka-legal money-routing lens, and a security sign-off does not stand in
  for it.** The "the credential fee is ZUKA-direct B2B revenue, non-aggregator" posture
  is the **reviewer's reading, pending qualified counsel / zuka-legal** — it is NOT a
  legal ruling. **Standing owed item (trap #9):** a zuka-legal money-routing / NPS-Act
  aggregator review of the credential-fee **collection path**
  (`register_vendor_credential` → Flutterwave) is deferred to the S025-adjacent
  collection/settlement session.
- **F-④ — in-DRL scope.** Priced vendor slots are MVP-scope organiser capability, not
  marketplace/settlement. This ships tier DEFINITION only — no onboarding, catalogue,
  payout, or settlement (DESIGN §9B governs those; untouched).
  [cite: DESIGN_Vendor_Marketplace.md §5 Phase-1 cut lines + founder S024 ruling D1/F-4.]

## §4 · Definition of Done — FILLED
- [x] Plan-gate ruled + founder-confirmed (D1/D2/F-①–④; create_tier preserved; no S025 creep).
- [x] Crosswalk-write RPC — `create_vendor_tier` sets `vendor_category_id` + platform-derived
      `price_ugx`; SECURITY DEFINER, `auth.uid()`-bound, organiser-owned, REVOKE PUBLIC/anon +
      GRANT authenticated; shared 8-cap; reused `GatheringTierCreated` (+ vendor_category_id/
      trackability_tier payload).
- [x] End-to-end proof — `register_vendor_credential()` succeeds against a tier this RPC
      created, NO seeded row (closes R020-F3) — s020 [2].
- [x] Tests green with teeth — s020 **13/13** hard-fail; teeth exit 3.
- [x] Full suite sweep green — s004–s020 **17/17** SQL suites; concurrency **6/6** proofs
      (incl. new s018_06); commit-free (domain_events held at 30).
- [x] No out-of-scope files — 4 files only; no ordering/S025/Route-B/payment-path;
      `discovery_feed()` + S023 RPCs untouched.
- [x] Forward-only, committed (no AI trailer). No locked-stack drift. No secrets.

## §4a · Standing DoD — FILLED
- [x] **Gates ran** — `zuka-reviewer` PASS (lead), `zuka-backend` PASS (lead), `zuka-security`
      PASS 0C/0H **+ independently re-confirmed S023 clean** (R023 was ALREADY discharged by
      RS023 2026-07-08; the prompt's "R023 owed" note was stale — this was a corroborating pass),
      `zuka-tester` DEFECTS→fixed (vacuous [4]
      replaced with a real `has_function_privilege` ACL assertion; [5]/[7]/[10] message-pinned;
      [11] no-spurious-event added; F3 covered by s017 [3]), `zuka-reality-checker` SHIP;
      `zuka-legal` light (money-routing lens DEFERRED — see F-③), `zuka-growth` light (fee-
      derivation matches Ch 3H).
- [x] **Tests enforce, not narrate** — every claim `RAISE EXCEPTION`; teeth proven.
- [x] **Privileged function locked** — REVOKE FROM anon (role-specific; `has_function_privilege`
      anon=f/auth=t verified in [4]); `auth.uid()` not `current_user`; non-organiser + anon tested.
- [x] **Anon surface untouched** — `discovery_feed()` not modified; RPC is authenticated + organiser-gated.
- [x] **Money posture** — tier price is ZUKA's own B2B fee collected later via the EXISTING
      Flutterwave rail; no funds move here; vendor order money stays vendor-direct (S025).
      (zuka-legal aggregator review of the collection path = standing owed item, F-③.)
- [x] **No raw PII in the immutable store** — event carries gathering/category/price/organiser
      UUIDs only.

## Gate verdicts (detail)
- **zuka-reviewer — PASS.** All 6 rulings + ADR-015/forward-only/RLS/auto-grant-trap hold;
  verified the `vendor_credential_fee` partial-unique index makes D1's `SELECT INTO` unambiguous.
  2 LOW (authz-ordering — since FIXED by the authorize-before-resolve reorder; suite naming) + 1 INFO.
- **zuka-backend — PASS (ship).** Trackability mapping sound (shared enum); no FOUND/ambiguous-col
  trap; event after all guards; F-① serialization holds; `create_tier` byte-identical (git-confirmed).
  LOW-1 (event-type reuse, no consumer), LOW-2 (fee-snapshot TOCTOU, intended), NIT-1/2 (non-issues).
- **zuka-security — PASS (0 Crit/0 High).** Runtime-verified ownership boundary, ACL (anon=f/auth=t),
  price authority (no organiser override), trap #2/#3, PII posture, no-UPDATE-policy tamper path.
  1 LOW (authz-ordering disclosure — FIXED by reorder). **R023 was already discharged by RS023
  (2026-07-08)** — the S024 prompt's "R023 owed" note was stale; this pass INDEPENDENTLY RE-CONFIRMED
  S023's three files clean (vendor_feed non-leaky attendance gate, reactivate-never-writes-ledger,
  toggle membership guard) — a corroborating second pass; 1 harmless LOW on `vendor_status_toggle`
  (no Person NOT-FOUND check).
- **zuka-tester — DEFECTS FOUND → fixed.** Caught vacuous [4] + coverage gaps; all addressed in-session.
- **zuka-reality-checker — SHIP / IN-SCOPE.** Zero creep (grep confirms no order/accrual code).
  Offcuts logged (below).

## Post-review hardening applied in-session (all re-verified green)
- Migration reordered to **authorize-before-resolve** (gathering lock + ownership guard now precede
  the category/fee lookup) — closes the marginal info-disclosure flagged by BOTH zuka-security and
  zuka-reviewer. F-① serialization preserved (lock still before the cap count).
- s020 [4] → real `has_function_privilege` ACL assertion (teeth-bearing; catches a re-grant-to-anon);
  [5]/[7]/[10] message-pinned to the intended guard; [11] no-spurious-event added.

## Backlog offcuts (→ _INDEX)
- **Future session:** vendor **rate-authoring screen** — the in-app write for `vendor_credential_fee`,
  removing the manual superuser-seed dependency this RPC leans on.
- **Launch-checklist item (not a build session):** seed real `vendor_credential_fee` rows before any
  organiser is expected to create a vendor tier — until then this write-path is **inert by design**
  (fail-loud on missing fee). `vendor_credential_fee` is currently EMPTY.
- **Standing owed (F-③, trap #9):** zuka-legal money-routing / NPS-Act aggregator review of the
  credential-fee collection path (`register_vendor_credential` → Flutterwave) → S025-adjacent session.
- **Dev-store hygiene (not a violation):** 3 orphan `GatheringTierCreated` events from harness
  debugging remain in the LOCAL dev store; founder to `supabase db reset` at the next migration
  refresh. Not enshrined, not gating.

## §7 · HAND-OFF SUMMARY
```
SESSION S024 — DONE
Did:        create_vendor_tier() — organiser in-app crosswalk write-path; vendor tier is
            now organiser-creatable with a platform-derived price, no hand-seed.
Changed:    supabase/migrations/20260709100000_fn_create_vendor_tier.sql;
            supabase/tests/s020_crosswalk_write_path.sql;
            supabase/tests/s018_concurrency/s018_06_finding_f1_cap_race.sh (+ run_all.sh)
Commit:     cba53ba (code) + docs-finalize
Next:       SESSION S025 — "order-fulfilment" (Phase 2 accrual)  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · RS024 owed · R023 already discharged by RS023
            (2026-07-08); S024 zuka-security independently re-confirmed S023 clean (corroborating)
Watch-outs: price-authority = fee-DERIVED (no organiser number), fail-loud on missing fee;
            separate create_vendor_tier, shared 8-tier cap, create_tier byte-for-byte untouched;
            F-① serialization proven (s018_06); F-③ zuka-legal money-routing lens DEFERRED ON
            RECORD (not closed) → S025-adjacent collection session; vendor_credential_fee is EMPTY
            (write-path inert until fees seeded); no money moved this session.
```
