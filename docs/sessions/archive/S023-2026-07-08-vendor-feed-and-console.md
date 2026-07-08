---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S023"
date:          "2026-07-08"
slug:          "vendor-feed-and-console"
parent_session: "S022"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"         # vendor marketplace (Route A, Phase 1) — attendee
                                   # discovery + vendor live-status console. Last
                                   # Route-A Phase-1 seam before the crosswalk write-path.
touches_money: false               # NO money: status toggles + a gated read. Reactivation
                                   # READS the lock (fee_cleared); it never accrues/settles.
touches_trust_or_identity: false   # vendor_feed gates on ATTENDANCE (ticket CHECKED_IN),
                                   # not on any trust dimension. No trust surface.
drl_impact:    "none"              # display of existing data; no intelligence/prediction
touches_dormant_capability: "none" # Route-A Phase-1 marketplace, not an Appendix J cap
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S023 · 2026-07-08 · "vendor-feed-and-console" (Vendor **Session F**)

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **S022** (vendor-menu-templates, DONE). This is
> the next link in the founder-fixed vendor chain (S020 confirmation, 2026-07-06):
> **S021 harness [done] → S022 Session E [done] → S023 Session F → S024 crosswalk
> write-path → S025 order-fulfilment.** Do not re-litigate the order.
>
> **Why this, now.** Session F is the **attendee-facing face** of the vendor
> marketplace — the payoff that makes Sessions B/D/E visible to a real person at
> an event. Per DESIGN_Vendor_Marketplace §3/§7 it depends on **Session B**
> (`vendor_presence`, S019), **Session D** (`vendor_category`, S020), and
> **Session E** (`vendor_event_menu` snapshot, S022 — the importable menu) — **all
> three now built**. It also OWNS the **blocked-vendor reactivation** path that
> S020 deferred (item 2). It writes **no money logic**.
>
> **Framework (reach-for):** **RACE** (a well-scoped feature build) with a
> **SOLVE** at the §2 plan-gate (two genuine reconciliations: the `vendor_presence`
> status model vs the concept's OPEN/PAUSE/SOLD_OUT/DONE, and how a blocked vendor
> reactivates after settlement).

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, red lines, locked terminology (Gathering not
   Event; Person not User; **zero-login discovery is sacred — SOUL red line 5**).
2. `CLAUDE.md` — operating contract + the **WSL2 Supabase watch-out** (the
   `supabase` CLI shim is broken here — apply migrations and run suites via
   `psql` directly at `127.0.0.1:54322`; the Docker health-check false-"unhealthy"
   quirk is not a real failure).
3. `docs/concepts/DESIGN_Vendor_Marketplace.md` — **§3** (`vendor_feed()` vs
   `discovery_feed()` — **MUST be a separate RPC**, authenticated-only, gated on
   the caller being a proven attendee: `ticket.status='CHECKED_IN'` for the
   gathering, Route A; do NOT bolt attendance-gating onto the anon zero-login
   `discovery_feed()`), **§6** (Phase 1 alone, Route A), **§7 Session F** (deps:
   B + D + E, all built).
4. `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` — **Ch 3** (the vendor
   lifecycle + condition (e) attendee-gating), **Ch 3G** (the company lock:
   "cannot go live while locked"; **INSTANT UNLOCK on settlement — no appeal
   queue**), **Ch 5b** (the vendor detail/menu view F renders), **Ch 7** (entity
   registry — `VendorStatusChanged`; `VendorPresence` status lifecycle).
5. The **S019** `vendor_presence` migration (its status enum + owner-or-team RLS
   via `_vendor_company_ids_for_caller()`; the scan-time `VendorPresenceActivated`
   / `VendorPresenceBlocked` branch in the extended `check_in_ticket()`), the
   **S020** `vendor_organiser_setup` (the `fee_cleared` lock read + the deferred
   item-2 reactivation note), and the **S022** `vendor_event_menu` snapshot
   (keyed `(vendor_team_id, gathering_id)`, items frozen JSONB — what F reads to
   show a menu). The **S020 `register_vendor_credential` / S022 `import_menu_template`**
   posture (SECURITY DEFINER, REVOKE PUBLIC/anon, `auth.uid()`-bound, membership
   guard) is the pattern to copy — do not reinvent it.

Confirm in one line that context is live + state ZUKA's identity in your own
words. Then PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — report a pass/fail table)

- Real repo at root (not `migmatNails/zukabible`); nine `.claude/agents/`;
  `docs/sessions/_INDEX.md` present.
- **DB reachable** (gate every psql run on this — a non-zero suite exit on an
  unreachable DB is a DB problem, not a code regression, R017-F2):
```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" || echo "DB DOWN — start it first"
```
- **Task-specific ground truth** (what Session F depends on / must not collide with):
```bash
# The three dependencies exist (B: vendor_presence, D: vendor_category, E: vendor_event_menu):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c \
  "SELECT to_regclass('public.vendor_presence'), to_regclass('public.vendor_category'), to_regclass('public.vendor_event_menu');"
# vendor_presence status enum/domain — the reconciliation input for the plan-gate:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\d public.vendor_presence" | head -20
# Confirm the discovery_feed() surface F must NOT touch (separate-RPC discipline):
grep -rn "discovery_feed" supabase/migrations/*.sql | head -3
# Confirm F's RPCs do NOT already exist (this session creates them):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c \
  "SELECT p.proname FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('vendor_feed','vendor_status_toggle');"
# Highest suite FILE → you write the next one (s018 is TAKEN — s018_vendor_menu_templates.sql
# is a FILE; s018_concurrency/ is a DIRECTORY). Next free file number is s019:
ls supabase/tests/s0*.sql
```
Report the table + a one-paragraph ground-truth summary. Continue only on
all-pass (or explicit waiver).

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Build the **attendee-facing vendor discovery + vendor live-status
console** — `vendor_feed(p_gathering_id)` (attendance-gated read of the live
vendors at a gathering, with their imported menu) and `vendor_status_toggle()`
(a vendor sets OPEN / PAUSE / SOLD_OUT / DONE), emitting `VendorStatusChanged`;
**and OWN the blocked-vendor reactivation path** (the S020 item-2 deferral).
Route A, Phase 1. **No money, no ordering.**

**Why it matters / what it unblocks:** it is the visible payoff of the whole
Route-A marketplace — a checked-in attendee sees who's live and what's on the
menu; a vendor controls their own live status. It closes the last Route-A Phase-1
seam before the crosswalk write-path (S024). Depends on B + D + E (all built).

**Mandatory plan-gate items — state findings + a recommendation, get the founder's
ruling, before building (do not silently pick):**

1. **Status model reconciliation.** `vendor_presence.status` (S019) is
   `[DORMANT|ACTIVATING|LIVE|PAUSED|CLOSED]`; the concept's `VendorStatusChanged`
   is `(open/paused/soldout/done)`. Decide how `vendor_status_toggle()` maps: does
   it drive the existing enum (LIVE↔PAUSED, →CLOSED for "done") and represent
   **SOLD_OUT** as a new enum value / a separate boolean-or-substatus, or does it
   introduce a small display-status column distinct from the lifecycle status?
   Recommend one; keep the lifecycle enum's meaning intact (CLOSED is terminal,
   set at event close). **Read the real S019 enum first; don't assume it.**
   **This ruling defines `vendor_feed`'s visible set (item 3):** name explicitly
   which statuses are visible-in-feed (expected: LIVE + PAUSED + SOLD_OUT) vs
   hidden (DORMANT, CLOSED, blocked) — the feed predicate must match this, not a
   hard-coded "LIVE only".
2. **Blocked-vendor reactivation (the S020 item-2 deferral).** A locked company's
   team is turned away at the scan (`VendorPresenceBlocked`, no presence row). Ch
   3G promises **instant unlock on settlement, no appeal queue**. Decide the
   reactivation mechanism now: (a) a re-scan re-runs the `check_in_ticket()`
   vendor branch and, now that `fee_cleared=true`, creates the presence (simplest —
   **but VERIFY FIRST** whether `check_in_ticket()` re-fires on an already-
   `CHECKED_IN` ticket; if it early-returns on a used ticket, option (a) is **not
   viable** and this decides the choice); (b) a dedicated
   `reactivate_vendor_presence()` RPC that, post-settlement, creates the LIVE
   presence for a team with a valid checked-in credential; (c) something you
   argue for. It must **read** `fee_cleared`, never write the ledger. Recommend
   one and show it honours "told at the gate, then instantly unlocked."
3. **`vendor_feed` gating + shape (Route A only).** Confirm the feed is a
   **separate** authenticated SECURITY DEFINER RPC (never a `discovery_feed()`
   change — SOUL red line 5). It gates DISPLAY on **participation** — a
   `vendor_presence` for the gathering — **not** on mere `vendor_event_menu`
   existence (S022 security forward-note). **The visible set follows the item-1
   status ruling, not a hard-coded "LIVE only":** a vendor should appear while its
   presence is **non-terminal** (LIVE / PAUSED / SOLD_OUT — i.e. NOT DORMANT /
   CLOSED / blocked), carrying its **display status** so a PAUSED or SOLD_OUT
   vendor stays *visible-but-labelled* rather than vanishing (else the toggle this
   session builds has no attendee-visible effect for those states). Join to the
   imported menu (the one cheap `vendor_event_menu` row) and the category (D), and
   make it visible **only to a caller who is CHECKED_IN for that gathering** (Route
   A; Route B `AttendancePresence` is external/not built — do not build it).
   **Bound the read on BOTH axes — rows AND the per-vendor menu item count:** the
   S022 snapshot has **no item cap yet (RS022-F1)**, so `vendor_feed` must
   cap/paginate the items it returns rather than trust the snapshot to be small
   (S014 bounded-read discipline; authenticated, still bounded — the attendee hot
   path is 2 GB Android / 3G).

**Once ruled on, exact scope:**
1. **`vendor_feed(p_gathering_id UUID)`** — authenticated SECURITY DEFINER;
   attendance gate (caller has a `CHECKED_IN` ticket for the gathering) BEFORE any
   vendor row; returns the **visible** vendors (non-terminal presence per the
   item-1 ruling), each carrying its **display status** (company name/logo,
   category, LIVE/PAUSED/SOLD_OUT) + their imported menu items (from
   `vendor_event_menu`). REVOKE PUBLIC/anon + GRANT authenticated;
   `auth.uid()`-bound; **bounded on both axes — row count AND per-vendor menu items
   (RS022-F1: the snapshot is uncapped, so cap/paginate here)**.
2. **`vendor_status_toggle()`** — per the plan-gate ruling; membership-guarded
   (the vendor owner/team, `_vendor_company_ids_for_caller()`); emits
   `VendorStatusChanged` (register in Vol 14 Ch15 same-commit). Cannot toggle a
   CLOSED (terminal) presence.
3. **Blocked-vendor reactivation** — per the plan-gate ruling; reads `fee_cleared`,
   never writes the ledger; emits the appropriate event (reuse
   `VendorPresenceActivated` or add one — decide + register same-commit).
4. **Any new/changed table or enum value** — forward-only; ENABLE+FORCE RLS +
   explicit REVOKE on anything new (the S019/S020/S022 auto-grant-trap convention);
   writes only via the RPCs.
5. **Test suite `s019_*.sql`** (next free suite **file** number is `s019` — s018
   is taken by the S022 file). Hard-fail (`RAISE EXCEPTION`) assertions:
   `vendor_feed` returns live vendors + menu to a CHECKED_IN caller; a
   non-attendee (no CHECKED_IN ticket) gets **zero / denied**; anon denied;
   **a PAUSED / SOLD_OUT vendor STILL appears (visible-but-labelled) while a
   DORMANT / CLOSED / blocked one does NOT** (proves the visible-set matches the
   item-1 ruling, not "LIVE only"); **the feed caps rows AND per-vendor menu items
   — a large snapshot is truncated/paginated, not shipped whole (RS022-F1)**;
   toggle moves status + emits exactly one `VendorStatusChanged`; a non-member
   cannot toggle another company's presence; a CLOSED presence cannot be
   re-toggled; reactivation works only after settlement (locked → still blocked;
   settle → reactivates) and writes no ledger row; direct-write denial on any new
   table. Prove teeth (deliberate break → non-zero), then full **s004–s018 sweep**
   (+ the new s019) stays green.

**Explicitly OUT of scope (do NOT touch this session):**
- **The crosswalk write-path** (`create_vendor_tier` / extend `create_tier`) —
  **S024**. Today a vendor tier is still SEEDED; do not wire the organiser
  designate-a-vendor-tier flow here.
- **Ordering, order state, payment-for-goods, order-fee accrual** — **Phase 2**
  (S025). No `VendorOrder`, no `commission_debt_ledger` write, no order-tracking
  (the category checklist mentions trackability — do NOT build order-tracking from
  it; Design §3 warns of exactly this).
- **Reviews / ratings, richer analytics, paid analytics** — Phase 3, deferred.
- **Route B** (poster activation, `AttendancePresence`) — external concept, its
  own timeline; `vendor_feed` gates on Route-A `CHECKED_IN` only.
- Reworking S019/S020/S022 vendor code this doesn't need. Do NOT touch the anon
  `discovery_feed()` / zero-login path.

**Relevant Bible / ADRs:** Vol 14 (Ticketing/Commerce — event registry Ch15),
ADR-015 (append-only events — register any new event type same-commit, never
mutate history), forward-only migrations, RLS scoping, ADR-014 (revocation/lock
is human-flagged; settlement is the human act that unlocks). Known traps still
apply: **#1** (explicit `REVOKE` on every new SECURITY DEFINER function), **#2**
(`auth.uid()`/JWT claim, never `current_user`), **#3** (don't INSERT an event
then RAISE in the same tx).

> Scope discipline: the deliverable is **`vendor_feed` + `vendor_status_toggle` +
> reactivation + one test suite** (plus at most a small status column/enum value
> if the plan-gate rules for it). If it tempts you toward "while I'm here, wire the
> organiser vendor-tier flow" (S024) or "a tiny order hook" (S025) — resist and
> log it. One session, one task.

---

## 3 · EXECUTION RULES

- **Plan-gate first** (the two reconciliations + feed shape): findings +
  recommendation, then wait for the founder's go-ahead before building the RPCs.
- **Research before building** — read the real S019 `vendor_presence` status
  enum, the S019 `check_in_ticket()` vendor branch, and the S022
  `vendor_event_menu` shape rather than assuming a surface.
- **Gates (CLAUDE.md routing — event_discovery + ticketing + vendor product):**
  `zuka-backend` **leads** (RPCs, RLS, forward-only migrations); `zuka-tester`
  (prove the gating + toggle + reactivation invariants hard-fail); `zuka-security`
  (the attendance gate is a real boundary — a non-attendee must not read vendor
  data; reactivation must not bypass the lock; REVOKE hygiene on any new object);
  `zuka-reviewer` (ADR-015 event registry, RLS, separate-RPC discipline, no drift);
  `zuka-reality-checker` (no S024/S025/Route-B/ordering/analytics creep).
  `zuka-legal` light: vendor business data, low DPPA surface — confirm no new
  personal-data field lands in `domain_events`.
- **Honour the constitution** — forward-only migrations, append-only event store,
  RLS scoping, **zero-login discovery untouched (SOUL red line 5)**, no
  locked-stack drift, no secrets, Africa-first (the feed read must stay cheap —
  the S022 snapshot is one row per team/gathering with items inline exactly so F
  needs no heavy per-item join on the attendee hot path).
- **Own uncertainty** — if a plan-gate choice is genuinely 50/50, say so and make
  the case; don't ship a guess.

---

## 4 · DEFINITION OF DONE (fill in; do not claim done with unchecked boxes)

- [x] **Plan-gate ruled + founder-confirmed** — item 1 = one `status` column +
      `SOLD_OUT` (OPEN/PAUSE/SOLD_OUT/DONE → LIVE/PAUSED/SOLD_OUT/CLOSED); item 2 =
      dedicated `reactivate_vendor_presence()` RPC (re-scan VERIFIED not viable — a
      blocked scan leaves the ticket CHECKED_IN, and re-scan RAISES 23505); item 3 =
      feed category via a tiny `ticket.vendor_category_id` link (3a). Founder ruled
      "go as per your recommendations" 2026-07-08. No S024/S025/Route-B creep;
      `discovery_feed()` untouched.
- [x] **`vendor_feed()`** — separate authenticated SECURITY DEFINER RPC
      (`20260708110002`), attendance-gated (caller owns a CHECKED_IN ticket for the
      gathering) before any vendor row; returns the visible set `{LIVE,PAUSED,
      SOLD_OUT}` + display status + team label + company name/logo + category +
      imported menu; **bounded on rows (`p_limit`≤200) AND per-vendor items
      (`p_menu_item_limit`≤200, default 50) with a `menu_truncated` signal
      (RS022-F1)**; REVOKE PUBLIC/anon + GRANT authenticated; `auth.uid()`-bound.
- [x] **`vendor_status_toggle()`** — membership-guarded
      (`_vendor_company_ids_for_caller()`), drives the ruled-on mapping, emits
      exactly one `VendorStatusChanged` (registered Vol 14 Ch15 same-commit),
      refuses a terminal CLOSED presence + an unknown command.
- [x] **Blocked-vendor reactivation** — `reactivate_vendor_presence()` reads
      `fee_cleared` (plain SELECT, no FOR UPDATE), never writes the ledger; refuses
      while locked, reactivates instantly post-settlement; emits
      `VendorPresenceActivated` (reused, `reactivated=true`). The S020 item-2
      deferral is closed.
- [x] **Tests green with teeth** — `s019_vendor_feed_and_console.sql`: 12 assertion
      groups, all hard-fail (`RAISE EXCEPTION`). Covers feed visible-set (LIVE/
      PAUSED/SOLD_OUT appear; DORMANT/CLOSED/blocked hidden), category+menu display,
      both-axis caps, attendance gate (ISSUED-not-CHECKED_IN → 0), anon-EXECUTE
      denial ×3, toggle+one-event, DONE→CLOSED+closed_at, toggle membership guard,
      CLOSED-terminal + unknown-command, reactivation locked→refused /
      settled→LIVE+no-ledger-write, reactivation membership guard, direct-write
      denial. **Teeth proven** (broke assertion [2] on a scratchpad copy → exit 3 →
      discarded).
- [x] **Full suite sweep green** — **S004–S019 = 16/16 SQL suites exit 0**; the
      S021 bash concurrency suite re-run **ALL 5 PROOFS GREEN** (unaffected — no lock
      path altered; register signature unchanged).
- [x] **No out-of-scope files** — git diff = 3 migrations + 1 test + 1 Vol-14
      registry line + session docs. No crosswalk/order-fulfilment/Route-B/analytics;
      no money logic; `discovery_feed()` untouched.
- [x] Forward-only, committed (no AI trailer). No locked-stack drift. No secrets.

### 4a · Standing DoD (apply what this task triggers)
- [x] **Gates ran** —
      - `zuka-backend` (lead): the build itself — 3 forward-only migrations + RPCs,
        applied clean from scratch; register CREATE-OR-REPLACE signature-preserving.
      - `zuka-reviewer`: **PASS** — no ADR violations; ADR-015 registry same-commit,
        forward-only superset CHECK, separate-RPC discipline, faithful register
        replace, zero scope creep, teeth-bearing tests. Two non-blocking notes: (1)
        `VendorStatusChanged` `recorded_by` was NULL vs reactivate's person →
        **FIXED in-session** (actor now attributed); (2) s019 suite-name vs S023
        session — intentional (SQL-suite numbering), documented in the suite header.
      - `zuka-security`: **NOT RUN — account weekly usage limit reached** (infra
        error mid-launch, not a finding). Performed inline instead: attendance gate
        is before any row + non-leaky (returns 0, doesn't reveal vendor existence);
        SECURITY DEFINER correctly substitutes for RLS on the gated read;
        `discovery_feed()` untouched; reactivate reads `fee_cleared`, never writes
        the ledger, refuses while locked, membership-guarded; toggle membership +
        CLOSED-terminal guards hold; all three RPCs REVOKE PUBLIC/anon + GRANT
        authenticated, `auth.uid()`-bound (no `current_user`); event-after-row (trap
        #3). **Recommend a founder-time or post-reset independent `zuka-security`
        pass before this rides to any shared branch** (owed, R023).
      - `zuka-tester`: met by `s019` (12 hard-fail groups, teeth proven exit 3) +
        the S004–S019 sweep (16/16) + the S021 concurrency re-run (5/5).
      - `zuka-reality-checker`: no S024/S025/Route-B/ordering/analytics creep
        (git diff = 3 migrations + 1 test + 1 registry line); no money logic.
      - `zuka-legal` (light): the two event payloads (`VendorStatusChanged`,
        `VendorPresenceActivated`) carry only vendor/presence/gathering UUIDs +
        status strings — no phone/name/personal data.
- [x] **Tests enforce, not narrate** — every FAIL branch is `RAISE EXCEPTION`;
      PASS-only lines are NOTICE; teeth proven (exit 3 on a deliberate break).
- [x] **Privileged functions locked** — `vendor_feed` / `vendor_status_toggle` /
      `reactivate_vendor_presence` all REVOKE PUBLIC/anon + GRANT authenticated,
      bind `auth.uid()` (never `current_user`); anon-EXECUTE-denied tested ×3. The
      new `ticket.vendor_category_id` opens no write path (writes still RPC-only).
- [x] **Anon surface untouched & bounded** — `discovery_feed()` NOT modified;
      `vendor_feed` is authenticated + attendance-gated (CHECKED_IN) + bounded
      (rows ≤200, per-vendor menu items ≤200/default 50, with `menu_truncated`).
- [x] **No raw PII in the immutable store** — confirmed: no phone/name in the
      `VendorStatusChanged` / `VendorPresenceActivated` payloads (UUID references +
      status strings only).

---

## 5 · CONCLUSION GATE

0. **Finalize-or-it-didn't-happen (blocking):** (a) committed forward-only, no AI
   trailer, atomic (migration(s) + RPCs + Vol 14 registry edit + test, coherent
   commit(s)); (b) recorded — this file `status: DONE` + filled §4/§4a + §7
   appended; (c) indexed — a build row in `_INDEX.md`.
1. Show the filled §4/§4a.
2. 4–6 line summary: the RPCs, the status model + reactivation mechanism chosen,
   events registered, what an attendee now sees.
3. **Ask the founder to confirm explicitly.** Wait for "confirmed". Do not write
   the next prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm) — THE ORDER IS FIXED

The post-harness chain is fixed. Write **S024 = crosswalk write-path** next; do
not re-litigate the order:

```
S023  Session F — vendor_feed() + vendor_status_toggle() + reactivation   ← THIS session
S024  crosswalk write-path — create_vendor_tier() / extend create_tier() so an
        organiser can DESIGNATE a vendor tier in-app (today register_vendor_credential
        only runs against a SEEDED tier). Closes the S020-logged backlog item.
S025  order-fulfilment (Phase 2) — vendor ORDER state machine + fulfilment scan +
        the forgiving order-fee accrual into commission_debt_ledger; first path
        that WRITES an accrual (R018-F1 PSP-amount assert comes due). Prove the
        accrual under the S021 concurrency harness.
        Design of record: DESIGN_Vendor_Marketplace §9B + S025-DRAFT-vendor-order-fulfilment.md
```

On confirm: finalize this record to
`docs/sessions/archive/S023-2026-07-08-vendor-feed-and-console.md`; append a build
row + carry any discovered work to `_INDEX.md`; write the **S024 (crosswalk
write-path)** prompt from `_TEMPLATE.md` (`session_id`=S024, `parent_session`=S023,
`date`=today); refresh `docs/sessions/NEXT.md`; commit.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S023 — DONE
Did:        Attendee vendor_feed (attendance-gated) + vendor_status_toggle console +
            reactivate_vendor_presence; SOLD_OUT status value; ticket.vendor_category_id.
Changed:    supabase/migrations/20260708110000..110002 · supabase/tests/s019_* ·
            docs/architecture/bible-v4/14_Ticketing_Commerce.md (Ch15 +VendorStatusChanged)
Commit:     d504b35 (code) + docs-finalize
Next:       SESSION S024 — "crosswalk-write-path" (create_vendor_tier)  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · RS023 owed (incl. an independent
            zuka-security pass — that gate hit the account weekly limit this session)
Watch-outs: item 1 = ONE status column + SOLD_OUT (OPEN/PAUSE/SOLD_OUT/DONE →
            LIVE/PAUSED/SOLD_OUT/CLOSED, CLOSED terminal). item 2 = dedicated
            reactivation RPC (re-scan verified NOT viable — blocked scan leaves the
            ticket CHECKED_IN, re-scan RAISES 23505). item 3a = feed category via
            ticket.vendor_category_id stamped by register_vendor_credential.
            vendor_feed gates DISPLAY on a CHECKED_IN ticket (participation), NOT on
            snapshot existence (closes RS022-F2); discovery_feed untouched; no money.
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
