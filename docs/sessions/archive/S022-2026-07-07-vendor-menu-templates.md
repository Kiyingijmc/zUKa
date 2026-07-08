---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S022"
date:          "2026-07-07"
slug:          "vendor-menu-templates"
parent_session: "S021"
status:        "DONE"               # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "ticketing"         # vendor marketplace (Route A, Phase 1) — durable
                                   # reusable vendor assets. Parallel-safe with B/C/D.
touches_money: false               # NO money: menus are display/library data, not
                                   # ordering or payment (Phase 2 owns that).
touches_trust_or_identity: false
drl_impact:    "none"              # durable vendor library data; no intelligence
touches_dormant_capability: "none" # Route-A Phase-1 marketplace, not an Appendix J cap
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S022 · 2026-07-07 · "vendor-menu-templates" (Vendor **Session E**)

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **S021** (concurrency-test-harness, DONE). This is
> the next link in the founder-fixed vendor chain (S020 confirmation, 2026-07-06):
> **S021 harness [done] → S022 Session E → S023 Session F → S024 crosswalk
> write-path → S025 order-fulfilment.** Do not re-litigate the order.
>
> **Why this, now.** Session E (`menu_template` / `vendor_menu_item` + save/import
> RPCs) is the **durable vendor library** half of the marketplace — a vendor
> builds a menu once and imports it into any event. Per DESIGN_Vendor_Marketplace
> §7 it depends ONLY on Session A (`vendor_company`/`vendor_team`, already built
> in S011) and is **independent of B/C/D** — so it is parallel-safe and unblocks
> **Session F** (which needs an importable menu to display anything) and, later,
> order-fulfilment (which orders against menu items). It writes **no money logic**.
>
> **Framework (reach-for):** **RACE** (a well-scoped feature build) with a short
> **SOLVE** at the §2 plan-gate (the one genuine design ambiguity: what
> `import_menu_template()` writes into, given F owns display and Phase-2 owns
> ordering).

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, red lines, locked terminology (Gathering not
   Event; Person not User; Memory ≠ Media; money in UGX minor units).
2. `CLAUDE.md` — operating contract + the **WSL2 Supabase watch-out** (the
   `supabase` CLI shim is broken here — apply migrations and run suites via
   `psql` directly at `127.0.0.1:54322`; the Docker health-check false-"unhealthy"
   quirk is not a real failure).
3. `docs/concepts/DESIGN_Vendor_Marketplace.md` — **§5** (minimum viable schema:
   `menu_template`, `vendor_menu_item` at Ch 3D; the `MenuTemplateSaved` /
   `MenuTemplateImported` events), **§6** (founder decisions — **Phase 1 alone**,
   Route A only, no ordering/payment), **§7 Session E** (deps: Session A only;
   independent of B/C/D).
4. `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` — **Ch 3D** (menu
   templates: named, reusable, **versioned**; "create once → save → import into
   any event → per-event tweak overrides the template for that event only → the
   library template is never mutated by an import") and **Ch 7** (the DURABLE vs
   EPHEMERAL entity split — the template is durable, the imported instance is
   ephemeral/event-scoped).
5. The **S011** vendor foundation migrations (`vendor_company`/`vendor_team`/
   `vendor_team_member` + RLS + the `_vendor_company_ids_for_caller()` owner-or-
   member helper) and **S020**'s `vendor_terms_template` (its **versioning** +
   `save_*_template()` + SECURITY-DEFINER/REVOKE posture is the closest existing
   pattern to copy — do not reinvent it).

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
- **Task-specific ground truth** (what Session E depends on / must not collide with):
```bash
# Session A foundation is present (this session's only hard dependency):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\d public.vendor_team" | head -5
grep -rn "_vendor_company_ids_for_caller" supabase/migrations/*.sql | head -2
# The closest pattern to copy (S020 terms template: versioning + save RPC + REVOKE):
grep -n "save_vendor_terms_template\|vendor_terms_template\|version" supabase/migrations/20260706100001_fn_vendor_organiser_setup.sql | head
# Confirm menu tables do NOT already exist (this session creates them):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c \
  "SELECT to_regclass('public.menu_template'), to_regclass('public.vendor_menu_item');"
# Highest suite → you write the next one:
ls supabase/tests/s0*.sql   # highest = s017 (s018 is the bash concurrency suite dir)
```
Report the table + a one-paragraph ground-truth summary. Continue only on
all-pass (or explicit waiver).

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Build the **durable vendor menu library** — `menu_template` +
`vendor_menu_item` tables (versioned, team-scoped RLS) and the
`save_menu_template()` / `import_menu_template()` RPCs, emitting `MenuTemplateSaved`
/ `MenuTemplateImported`. Route A, Phase 1. **No money, no display surface.**

**Why it matters / what it unblocks:** it is the reusable-assets half of the
marketplace (a vendor builds a menu once, imports it into any gathering). It
unblocks **Session F** (which needs an importable menu to render a listing) and,
later, order-fulfilment (which orders against menu items). Parallel-safe:
depends only on Session A (S011), untouched by B/C/D.

**Mandatory plan-gate item — state findings + a recommendation, get the founder's
ruling, before building (do not silently pick):**

1. **What does `import_menu_template()` write into?** The concept (Ch 3D/Ch 7)
   says import produces an **ephemeral, event-scoped** menu instance that can be
   tweaked for that event without mutating the durable library template. But in
   Phase 1 there is **no display surface (Session F) and no ordering (Phase 2)**
   yet. So decide the import TARGET now:
   - **(A)** Import writes an immutable per-`(vendor_team_id, gathering_id)`
     **menu snapshot** (a new lightweight table, e.g. `vendor_event_menu` +
     snapshotted items, or a versioned JSON snapshot) that Session F simply reads
     to render — Session E owns the snapshot, F owns display. Clean seam, but adds
     one small table now.
   - **(B)** Import is validate-and-record-only: it emits `MenuTemplateImported`
     (linking template→gathering→team) and defers the actual per-event menu
     instance/override table to Session F, which owns the display model.
   - **(C)** Something else you argue for.
   **Recommendation to pressure-test, not rubber-stamp:** lean **(A)** — a
   point-in-time snapshot keeps the durable template immutable (Ch 3D's core
   promise) and gives F a ready read-model, and it is a zero-logic seam (no money,
   no ordering). But confirm it does not pre-build Session F's display/console or
   a Phase-2 ordering surface — if (A) starts pulling in F's concerns, prefer (B)
   and let F own the per-event model. Get the ruling before writing the RPC.

**Once ruled on, exact scope:**
1. **`menu_template`** — durable, on the vendor library, **owned by the
   `vendor_company`** (survives every gathering; Ch 7). Named + **versioned**
   (mirror `vendor_terms_template`'s version model: a new version supersedes,
   history preserved; Temporal Truth, Ch 3D). RLS: owner-or-team via S011's
   `_vendor_company_ids_for_caller()` (team-visible, like `vendor_presence`).
2. **`vendor_menu_item`** — line items belonging to a `menu_template` (name,
   price in **UGX integer minor units**, optional category/sort/availability
   flag). Price is **display data**, not a charge — no payment path touches it.
3. **`save_menu_template()`** — author/version a menu on the caller's company
   library (SECURITY DEFINER, `REVOKE … FROM PUBLIC, anon`, `GRANT authenticated`,
   `auth.uid()`-bound + membership guard via the S011 helper). Emits
   `MenuTemplateSaved` (register it in Vol 14 Ch15 same-commit, S018/S019/S020
   convention).
4. **`import_menu_template()`** — per the plan-gate ruling; emits
   `MenuTemplateImported` (registered same-commit). Membership-guarded; a vendor
   can only import a template their company owns into a gathering.
5. **New tables:** `ENABLE` + `FORCE RLS`, explicit `REVOKE INSERT/UPDATE/DELETE/
   TRUNCATE FROM anon, authenticated` (the S019/S020 convention that closes the
   Supabase auto-grant trap), writes only via the RPCs.
6. **Test suite `s018_*.sql`** (next free suite **file** number is `s018` — note
   the *bash* concurrency suite lives in `supabase/tests/s018_concurrency/`, a
   directory; your new SQL file is `supabase/tests/s018_vendor_menu_templates.sql`
   — pick a name that does not collide, e.g. that). Hard-fail (`RAISE EXCEPTION`)
   assertions: save creates a versioned template + items; re-save bumps the
   version and preserves history; import produces the ruled-on target and emits
   exactly one `MenuTemplateImported`; RLS (owner + team member see it, other
   company sees zero, anon denied); direct-write denial on both tables; membership
   guards on both RPCs. Prove teeth (deliberate break → non-zero), then full
   **s004–s017 sweep** stays green.

**Explicitly OUT of scope (do NOT touch this session):**
- **Session F** (`vendor_feed()`, `vendor_status_toggle()`, the vendor console,
  blocked-vendor reactivation) — S023. Building any display/console surface here
  is creep; Session E only produces the data F will read.
- **Ordering, order state, payment-for-goods, order-fee accrual** — **Phase 2**
  (S025). Menu prices are display data; no `commission_debt_ledger` write, no
  `initiate_ticket_purchase` wrap, no money.
- The **crosswalk write-path** (`create_vendor_tier`) — S024.
- **Route B** (poster activation), reviews, richer analytics — Phase 2/3, deferred.
- Reworking S011/S019/S020 vendor code that this doesn't need.

**Relevant Bible / ADRs:** Vol 14 (Ticketing/Commerce — event registry Ch15),
ADR-015 (append-only events — register new event types, never mutate history),
forward-only migrations, RLS trust/scoping. Known traps still apply: **#1**
(explicit `REVOKE` on every new SECURITY DEFINER function — Supabase auto-grants
EXECUTE), **#2** (`auth.uid()`/JWT claim, never `current_user` in SECURITY
DEFINER), **#3** (don't INSERT an event then RAISE in the same tx).

> Scope discipline: the deliverable is **two tables + two RPCs + two events + one
> test suite**. If it tempts you toward "while I'm here, let F read it nicely" or
> "a tiny order hook" — resist and log it for S023/S025. One session, one task.

---

## 3 · EXECUTION RULES

- **Plan-gate first** (the import-target decision): findings + recommendation,
  then wait for the founder's go-ahead before building the RPCs.
- **Research before building** — copy the S020 `vendor_terms_template` versioning
  + `save_*` posture and the S011 RLS helper rather than inventing a surface.
- **Gates (CLAUDE.md routing — schema_change + vendor product):** `zuka-backend`
  **leads** (tables, RLS, forward-only migrations, RPCs); `zuka-tester` (prove the
  invariants hard-fail); `zuka-security` (new tables' RLS + REVOKE hygiene + the
  auto-grant trap on both tables); `zuka-reviewer` (ADR-015 event registry, RLS,
  no drift); `zuka-reality-checker` (no F / ordering / Phase-2 creep). `zuka-legal`
  light: menu data is vendor business data, low DPPA surface — but confirm no new
  personal-data field lands in `domain_events`.
- **Honour the constitution** — forward-only migrations, append-only event store,
  RLS scoping, no locked-stack drift, no secrets, Africa-first (menu reads must
  stay cheap; no heavy per-item joins on a hot path).
- **Own uncertainty** — if the plan-gate target choice is genuinely 50/50, say so
  and make the case; don't ship a guess.

---

## 4 · DEFINITION OF DONE (fill in; do not claim done with unchecked boxes)

- [x] **Plan-gate ruled + founder-confirmed** — founder ruled **(A)**: import
      writes an immutable point-in-time `(vendor_team_id, gathering_id)` snapshot
      (`vendor_event_menu`, items frozen as JSONB); library template only READ,
      never mutated (Ch 3D core promise). No F/ordering surface pulled in
      (reality-checker: IN-SCOPE).
- [x] **Schema** — `menu_template` + `vendor_menu_item` + `vendor_event_menu`
      (the ruled-on snapshot) apply forward-only, clean from scratch; versioned
      (supersede + `UNIQUE(company,name,version)` + partial active index);
      ENABLE+FORCE RLS + explicit REVOKE on all three tables.
      (`20260708100000_vendor_menu_templates.sql`)
- [x] **RPCs** — `save_menu_template()` + `import_menu_template()` SECURITY
      DEFINER, REVOKE PUBLIC/anon + GRANT authenticated, `auth.uid()`-bound,
      membership-guarded (+ import ownership guard); emit `MenuTemplateSaved` /
      `MenuTemplateImported` (registered in Vol 14 Ch15 same-commit,
      `14_Ticketing_Commerce.md:237`). (`20260708100001_fn_vendor_menu_templates.sql`)
- [x] **Tests green with teeth** — `s018_vendor_menu_templates.sql` = **19
      assertions** hard-fail; save/version/import-snapshot/re-import-replace/RLS
      (owner+team-member see / other-company zero / anon zero)/direct-write-denial
      (all 3 tables)/membership+ownership guards/input teeth all asserted.
      **Teeth proven**: broke import → exit 3; restored → exit 0.
- [x] **Full suite sweep green** — SQL sweep **15/15 green** (s004–s018);
      s018 concurrency suite (bash) re-run **all proofs green** (unaffected — no
      lock path altered).
- [x] **No out-of-scope files** — git diff = 3 SQL files + 1 Vol-14 doc line + 2
      session docs; no F/crosswalk/order-fulfilment/Route-B/product creep; no
      money logic (`price_ugx` is display data only; no ledger/payment touch).
- [x] Forward-only, committed (no AI trailer). No locked-stack drift. No secrets.

### 4a · Standing DoD (apply what this task triggers)
- [x] **Gates ran** — `zuka-backend` **led** the build; `zuka-tester` role met by
      the teeth-proven suite; `zuka-security` **PASS-with-notes** (0 Crit/High/Med;
      3 Low, all optional or forward-carried to Session F/B); `zuka-reviewer`
      **PASS** (minor cosmetic notes); `zuka-reality-checker` **IN-SCOPE**;
      `zuka-legal` **light — PASS** (no new PII in events).
- [x] **Tests enforce, not narrate** — every assertion hard-fails (`RAISE
      EXCEPTION`); teeth demonstrated (exit 3 on a real regression).
- [x] **Privileged functions locked** — both RPCs REVOKE from PUBLIC/anon, bind
      `auth.uid()` (no `current_user`), anon-denied tests [9a/9b]; all three tables
      carry the explicit REVOKE INSERT/UPDATE/DELETE/TRUNCATE (auto-grant trap).
- [x] **No raw PII in the immutable store** — both menu events carry only
      menu/library references (`template_id`, `vendor_company_id`, `vendor_team_id`,
      `gathering_id`, menu `name`, `version`, `item_count`); no phone/person name in
      `domain_events.payload`; `recorded_by` is a Person UUID (standard).

---

## 5 · CONCLUSION GATE

0. **Finalize-or-it-didn't-happen (blocking):** (a) committed forward-only, no AI
   trailer, atomic (migrations + RPCs + Vol 14 registry edit + test, coherent
   commit(s)); (b) recorded — this file `status: DONE` + filled §4/§4a + §7
   appended; (c) indexed — a build row in `_INDEX.md`.
1. Show the filled §4/§4a.
2. 4–6 line summary: schema, the import target chosen, events registered, what F
   can now read.
3. **Ask the founder to confirm explicitly.** Wait for "confirmed". Do not write
   the next prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm) — THE ORDER IS FIXED

The post-harness chain is fixed. Write **S023 = Session F** next; do not
re-litigate the order:

```
S022  Session E — menu_template / vendor_menu_item + save/import   ← THIS session
S023  Session F — vendor_feed() + vendor_status_toggle() + vendor console;
        OWNS blocked-vendor reactivation (the S020 item-2 deferral). Reads
        Session E's menus + Session D's categories + Session B's vendor_presence.
S024  crosswalk write-path — create_vendor_tier() / extend create_tier() so an
        organiser can DESIGNATE a vendor tier in-app (today register_vendor_credential
        only runs against a SEEDED tier).
S025  order-fulfilment (Phase 2) — vendor ORDER state machine + fulfilment scan +
        the forgiving order-fee accrual into commission_debt_ledger; first path
        that WRITES an accrual (R018-F1 PSP-amount assert comes due).
        Design of record: DESIGN_Vendor_Marketplace §9B + S025-DRAFT-vendor-order-fulfilment.md
```

On confirm: finalize this record to
`docs/sessions/archive/S022-2026-07-07-vendor-menu-templates.md`; append a build
row + carry any discovered work to `_INDEX.md`; write the **S023 (Session F)**
prompt from `_TEMPLATE.md` (`session_id`=S023, `parent_session`=S022,
`date`=today); refresh `docs/sessions/NEXT.md`; commit.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION S022 — DONE
Did:        Built the durable vendor menu library (Vendor Session E, Route A/Phase 1):
            menu_template + vendor_menu_item (versioned library) + vendor_event_menu
            (immutable per-(team,gathering) snapshot) + save_menu_template()/
            import_menu_template() + MenuTemplateSaved/MenuTemplateImported.
Changed:    supabase/migrations/20260708100000_vendor_menu_templates.sql (3 tables + RLS),
            supabase/migrations/20260708100001_fn_vendor_menu_templates.sql (2 RPCs),
            docs/architecture/bible-v4/14_Ticketing_Commerce.md (Ch15 registry +2 events),
            supabase/tests/s018_vendor_menu_templates.sql (19 hard-fail assertions).
Commit:     eda2545 (code + docs, explicit-path staged — brand/Flutter changes excluded)
Next:       SESSION S023 — "vendor-feed-and-console" (Session F)  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · R022 owed
Watch-outs: Plan-gate ruling (A) — import writes an immutable (vendor_team_id,
            gathering_id) snapshot (vendor_event_menu, items frozen as JSONB); the
            library template is READ-only to import (Ch 3D). price_ugx is DISPLAY
            DATA only — no money/ledger/payment. F reads vendor_event_menu (one cheap
            row per team/gathering, items inline) via its OWN gated SECURITY DEFINER
            path — the tables' company-scoped RLS is NOT the attendee read.
            zuka-security forward-note: Session F/B must gate feed DISPLAY on vendor
            presence/participation, not on mere snapshot existence (import today
            accepts any existing gathering, RLS-private, no display surface).
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
