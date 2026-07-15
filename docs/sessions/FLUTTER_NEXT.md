---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F008"
date:          "2026-07-16"
slug:          "free-ticket-claim-lazy-account"
parent_session: "F007"               # founder-directed 2026-07-16 from the
                                     # FLUTTER_NEXT carry list — top candidate
                                     # (the 3-tap claim/buy CTA), FREE path first.
status:        "PLANNED"             # PLANNED → IN_PROGRESS → DONE | BLOCKED
task_domain:   "flutter_client"      # ticketing+identity-flavoured, CLIENT-ONLY (no SQL)
touches_money: false                 # the FREE claim charges nothing. The PAID
                                     # (initiate_ticket_purchase/Flutterwave) path
                                     # is a SEPARATE, money-gated future session.
touches_trust_or_identity: true      # builds the AccountSheet (§5D) + wires
                                     # register_person → an account-creation surface
                                     # → plan-gate + zuka-security + zuka-legal(DPPA).
drl_impact:    "none"                # no new data class; ticket issuance already exists
touches_dormant_capability: "none"
model_intent:  "opus-4.8"
next_prompt_mode: "founder-directed"
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session F008 · 2026-07-16 · "free-ticket-claim-lazy-account"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: founder-directed 2026-07-16, the F007 carry list's top candidate.
> F007 shipped the Detail **reader**; this shifts it from *"do I go?"* to *"go"* —
> the **free** branch of Sacred Proof #3 (3-tap ticket), made real end-to-end for
> the first time. The **paid** MoMo/Flutterwave path is deliberately a separate,
> money-gated session.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor, locked terminology, red lines (**3-tap ticket is
   sacred**; **Person** not "User"; money is integer minor UGX; PriceText "Free" law).
2. `CLAUDE.md` — the operating contract (`flutter_client` lane; **identity work is
   plan-gated** and routes to `zuka-security`; DPPA is the standing flag §8).
3. `docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md` → open **Vol 14
   (Ticketing & Commerce — free claim, ticket lifecycle, ZK4xx codes)** and the
   **DPPA/consent** volume (Vol 23) for the account-creation consent posture. Do
   not work from memory of them.
4. `docs/flutter/README.md` + `docs/architecture/ADR-028.md` — Flutter task: read
   FIRST. `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md` is the client's RPC law —
   confirm the `claim_free_ticket` + `register_person` entries (params, the ZK4xx
   error codes) and **echo any bound/error you rely on that isn't already there**.
   `ZUKA_FLUTTER_DESIGN_TOKENS.md` for tokens.
5. `docs/design/ZUKA_DESIGN_LIVING_DOC.md` — **authoritative UX**. Read **§6
   (Gathering Detail — the 3-tap launchpad; §6.3 flow, free-tier arming FDES-02)**,
   **§7.1–§7.2b (THE AUTH MOMENT = lazy account; the free-claim branch; tap
   counts)**, and **§5D + the AccountSheet entry (~line 127: "§5D's fields as a
   modal bottom sheet… ONE identity surface, two skins, attendee copy")**. The
   design is already decided here — build to it; `zuka-designer` owns any new copy.

Confirm in one line that you've loaded these and state ZUKA's identity in your own
words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Run `_TEMPLATE.md` §1 in full and **report a pass/fail table**: §1a location +
**worktree isolation is mandatory if any other session is live** (S-track was
active recently — check; `git worktree add .claude/worktrees/F008 -b
session/F008`), §1b arsenal global, §1c the nine subagents, §1d session dir.

**§1e (DB):** this session writes **no SQL** and needs no migration, but you WILL
want the local stack up to exercise `register_person` + `claim_free_ticket` live
(and the **dev organiser / a seeded Person** to test the returning-person path).
Probe first (`PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d
postgres -c 'SELECT 1'`); a non-zero exit there is the DB, not your code. Widget
tests (`flutter test`) need no DB — mock the repo.

Report the preflight table. Only on all-pass (or my explicit waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Make the **free** ticket claim real end-to-end — on the Detail
screen (`/g/:id`), select a free tier → **[Count me in — Free]** → (no session? a
lazy **AccountSheet** provisions the Person via `register_person`) →
`claim_free_ticket` → a confirmed ticket. Sacred Proof #3, free branch.

**Why it matters / what it unblocks:** F007 made a gathering's tiers **visible**;
nobody can yet **get** a ticket. `claim_free_ticket` (S029, `authenticated`-only,
velocity-capped) and `register_person` (F003, idempotent, DPPA-gated) both exist
and are unused by any attendee path — there is **no attendee-facing auth or claim
surface at all** (all auth UI today is under `lib/features/organiser/`). This
session closes that: zero-login discovery (preserved) → identity enters **only at
the write** via the lazy AccountSheet → a free ticket bound to a Person. It makes
the 3-tap proof exercisable against app-created gatherings for the first time, and
it **builds the shared account moment** the future paid path will reuse unchanged.

**This is a CLIENT-ONLY session. You write no SQL.** `claim_free_ticket`,
`register_person`, and `gathering_detail` ship **unmodified**. If you believe one
needs a change, STOP and say so — that is a different (backend) session.

**Exact scope (what "doing this task" means):**

- **Tier SELECTION on Detail (§6.3).** Today F007's TierRows are display-only.
  Make them selectable: **single-tier preselects** (the primary button *is* the
  tier); **multi-tier** → TierRow tap selects (1 tap), primary reflects it. A
  selected **free** (`price_ugx == 0`) tier arms the primary as **[Count me in —
  Free]** (PriceText law — never "UGX 0") → the free-claim branch.
- **The lazy AccountSheet (§7.1 decision, §5D fields, attendee copy).** Tapping
  the primary with **no Person session** raises a modal bottom sheet over Detail
  (the gathering never leaves the background, the tap is never lost): §5D's fields
  (display name · email · password · **DPPA consent**), attendee-context copy.
  On success it calls **`register_person`** (idempotent, F003) and the **armed
  claim fires on sheet success** — no re-tap. **Reuse the existing auth
  machinery** (`auth_repository.dart` / the `organiserSession`/`AuthRepository`
  `registerPerson` path resolves a `person.id` from the supabase_flutter session)
  — generalise it to a Person session rather than building a parallel one; a
  **returning** person (session present) skips the sheet → **1-tap claim**.
- **Wire `claim_free_ticket(gathering, tier)`** through **`ZukaRpcClient`**
  (never a raw `supabase.rpc` in a widget/provider) → returns `(ticket_id,
  ticket_ref)`. Map every documented failure to the §7.2b copy:
  **ZK429** (velocity — "wait a few minutes"), **ZK410** (sold out),
  **ZK409** (already claimed — **idempotent: treat as a soft success**, "You
  already have a free ticket for this gathering" + a path to it, NOT a scary
  error), status-not-claimable (`check_violation` — gathering not
  PUBLISHED/ACTIVE/LIVE), and offline/timeout (calm, **no blanket auto-retry**,
  ADR-021).
- **Confirmation + landing.** On success show the issued moment (the `ticket_ref`,
  SpaceMono per §8 idiom) with **[See my ticket]** → route to `/tickets`. The
  **rich ticket-detail render is OUT of scope** (`/tickets/:ticketId` is still an
  honest §9.5 placeholder — a later session builds it); F008 proves *the ticket
  exists and is reachable*, not the ticket's full face.
- **Echo the contract** — ensure `claim_free_ticket` + `register_person` (params,
  ZK4xx codes, the "one free ticket per Person per gathering" idempotency) are in
  `ZUKA_FLUTTER_RPC_CONTRACT.md`; add what's missing.
- **Spec** the tier-selection interaction, the AccountSheet attendee skin, and the
  claim states/copy into `ZUKA_DESIGN_LIVING_DOC.md` via `zuka-designer` (§6/§7
  already carry the plan; append what F008 realises, like F007 did).

**Explicitly OUT of scope (do NOT touch this session):**

- **The PAID path.** `initiate_ticket_purchase`, the Edge
  `initiate-flutterwave-payment`, the hosted-checkout handoff, `confirm_ticket_
  payment`, `tx_ref` — the entire MoMo/Flutterwave money flow is a **separate,
  `touches_money`, `zuka-security`-gated** session. If a **paid** tier is
  selected, the primary shows the **§6.7 paid-gated disabled state** ("Paid
  tickets open soon — free entry works now."), it does NOT attempt a purchase.
- **The rich ticket-detail screen** (`/tickets/:ticketId` face: QR, transfer,
  check-in state). Land on `/tickets`; the ticket render is later.
- **Waitlist / notify** for the all-tiers sold-out posture (no backend; §6.7
  degrades to Share).
- **Any backend change / migration / new dependency.** Any change to
  `claim_free_ticket`, `register_person`, or `gathering_detail`.
- **Renaming/refactoring the organiser flow** beyond what's needed to share the
  Person session (don't rewrite `/host`).

**Relevant Bible volume(s) / ADRs:** Vol 14 (free claim, ticket lifecycle, ZK4xx)
· Vol 23 (DPPA consent at account creation) · ADR-028 (Flutter state/nav) ·
ADR-021 (no blanket retry) · ADR-010 (Person, not User) · SOUL.md (3-tap sacred;
PriceText "Free"). Design **§5D/§6/§7** are authoritative for UX.

> Scope discipline: if you discover work you didn't expect, do NOT silently
> expand. Finish the defined scope and record the discovery in the carry list (§6).

### 2a · New-architecture check (ADR-027) — expected: NONE

You are wiring **existing** RPCs (`claim_free_ticket`, `register_person`) through
the **existing** repo/RPC-client/session patterns, plus one shared widget
(AccountSheet, already designed §5D). No new subsystem, engine, or table. If the
work tempts you toward one (a new "identity engine", a bespoke retry layer), run
`_TEMPLATE.md` §2a and STOP.

### 2b · Premise check (blocking — do BEFORE any edit)

Confirm against the LIVE tree, citing `file:line`:
- Detail's TierRows are still **display-only** and there is **no [Count me in] /
  [Get ticket] CTA** (`lib/features/discovery/gathering_detail_screen.dart`).
- There is still **no attendee AccountSheet / claim path** (auth only under
  `lib/features/organiser/`).
- `claim_free_ticket` is still `authenticated`-only and returns `(ticket_id,
  ticket_ref)`; `register_person` still idempotent.

If any of this is already built (a later session beat this), STOP — do not rebuild
or invert. Mark `DONE — no-op`/`BLOCKED` with the `file:line`, report at §5.

---

## 3 · PLAN GATE (mandatory — `touches_trust_or_identity: true`. Do not write code first.)

State your plan and **wait for my go-ahead** before code. Your plan must answer:

### 3a · The identity surface — what the AccountSheet collects and how consent is honest
- Exactly which §5D fields the sheet collects and which `register_person` **requires**
  (do not collect more than the RPC needs — data minimisation, DPPA). State the
  **consent** capture: DPPA consent is a **typed argument** to `register_person`
  (not implied) — the sheet must capture an explicit, un-pre-checked consent and
  pass it; declining must be a clean, honest dead-end (no ticket, no dark pattern).
- Where the Person session lives after provisioning, and how a **dismiss** returns
  to a still-armed primary (the tap is never lost, §7.1).
- **No secret/PII mishandling:** password handling goes straight to Supabase Auth
  (never logged, never in an event/Sentry breadcrumb); no raw PII on any wire you
  add. Confirm nothing you add writes PII to `domain_events`.

### 3b · The claim integrity posture
- **Commit-once / no double-claim:** the armed claim must fire **exactly once** on
  sheet success and not re-fire on a re-tap or a rebuild (the F006 commit-once
  precedent). `claim_free_ticket` is idempotent server-side (**ZK409 / one free
  ticket per Person per gathering**), but the client must not spam it — disable-on-
  submit + a single in-flight guard.
- **ZK409 is a SUCCESS-shaped state, not an error** — a returning person who
  already claimed lands on/through to their ticket, not a red banner.
- **No blanket retry** (ADR-021): network-ambiguous claim = honest "we're not sure
  it went through — check your tickets" copy, human-gated, not an auto-retry
  (a claim is not safely blind-retryable beyond the server's own idempotency).

### 3c · Proof integrity (the 3-tap / 1-tap count)
- State the **real tap count** you deliver: returning-person free claim = **1 tap**
  (§7.1); first-time = form + 1. Measure/reason it honestly; if the AccountSheet
  adds friction beyond the spec, say so rather than claim the number.
- Zero-login discovery is **unregressed** — Detail still renders fully signed-out;
  identity appears only at the primary tap. Confirm this explicitly.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] On `/g/:id`, a **free** tier can be **selected** (single-tier preselected;
      multi-tier by tap) and the primary reads **[Count me in — Free]**.
- [ ] Tapping it **with no session** raises the **AccountSheet**; a valid submit
      calls `register_person` and the **claim fires on success with no re-tap**;
      **with a session** it is a **1-tap** claim (no sheet).
- [ ] A successful claim calls `claim_free_ticket` via a `ZukaRpcClient`-wrapped
      repo (no raw `supabase.rpc` in UI), shows the `ticket_ref`, and **[See my
      ticket]** routes to `/tickets`.
- [ ] **Every documented failure renders honest §7.2b copy** — ZK429 · ZK410 ·
      **ZK409 as a soft success** · status-not-claimable · offline/timeout (no
      auto-retry) — each covered by a **hard-failing** test.
- [ ] **Commit-once:** a double-tap / rebuild fires `claim_free_ticket` **exactly
      once** — mutation-teeth test (mutate the guard → two calls turns it red).
- [ ] **Consent is explicit & minimal:** the sheet captures an un-pre-checked DPPA
      consent, passes it to `register_person`, and **declining blocks provisioning**
      cleanly — test-covered.
- [ ] **Zero-login unregressed:** Detail renders fully signed-out; a signed-out
      run/test confirms identity only appears at the primary tap.
- [ ] `flutter analyze` clean (no new issues) + `flutter test` green; **new tests
      committed**, enforcing not narrating.
- [ ] Gates ran (name each + verdict): inline verify · `zuka-designer` ·
      `zuka-reviewer` · **`zuka-security`** (identity/auth surface) · **`zuka-legal`**
      (DPPA consent capture).
- [ ] `ZUKA_FLUTTER_RPC_CONTRACT.md` + `ZUKA_DESIGN_LIVING_DOC.md` updated. No
      out-of-scope files (no paid path, no ticket-face render, no migration, no new
      dep). No secrets/PII committed or logged.
- [ ] Committed forward-only, explicit-path staged, clear message (no AI trailer),
      final `main` SHA recorded at finalize.

### 4a · Standing DoD — the surface guards (apply the ones this task triggers)

- [ ] **Premise verified live (§2b) — always applies** (cite `file:line`).
- [ ] **Gates ran** — inline verify · designer · reviewer · **security** · **legal**,
      each named with a verdict (identity work: security + legal are NOT optional).
- [ ] **Tests enforce, not narrate** — commit-once, each error code, consent-decline,
      zero-login all backed by hard-failing tests.
- [ ] **Anon/auth boundary honoured** — discovery stays zero-login; the claim is
      `authenticated`-only and the client respects that (no attempt to claim anon).
- [ ] **No raw PII in the immutable store / logs** — password + personal fields
      never hit `domain_events`, Sentry breadcrumbs, or any log line you add.
- [ ] **Bounded read echoed (RS029-F3)** — if you consume any bounded read, the
      contract knows its ceiling. **No new `SECURITY DEFINER` fn / migration** — N/A
      by scope; confirm N/A, don't skip silently.

Present this checklist filled in. **Do not claim done with unchecked boxes.**

---

## 5 · CONCLUSION GATE (the chain cannot advance without this)

Run `_TEMPLATE.md` §5 in full: **(0) finalize-or-it-didn't-happen** — `DONE`
requires committed (final `main` SHA recorded + ancestor-verified), front-matter
`DONE` + filled §4/§4a + §7 appended into this file, an `_INDEX` build row, all
for THIS session (founder-directed self-finalize clause applies). **(1)** show the
filled DoD. **(2)** 4–6 line summary incl. the honest tap count and any claim-path
caveat. **(3) Ask me to confirm conclusion explicitly** — wait for "confirmed" /
"blocked" / "more work" before writing the next prompt.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after I confirm)

Follow `_TEMPLATE.md` §6: finalise + archive THIS file to
`docs/sessions/archive/F008-2026-07-16-free-ticket-claim-lazy-account.md`
(front-matter `DONE`, filled §4/§4a + §7), add the `_INDEX` row. **Founder-directed
track** — do NOT auto-chain. Refresh `FLUTTER_NEXT.md` to the directed-wait schema
and **carry the list forward**, top candidate now:

- **The PAID path (proof #3 completed)** — `initiate_ticket_purchase` →
  Flutterwave hosted checkout → `confirm_ticket_payment` (§7). **`touches_money`,
  `zuka-security`-gated**, reuses F008's AccountSheet. The heavy money session.
- **The rich ticket-detail face** (`/tickets/:ticketId`: QR, transfer, check-in).
- Then the F007 carries (F-1 allowlist, F-2/F-3), create-form description (needs a
  backend `Sxxx`), poster (Storage), and the older F-track debts.

Commit forward-only (clear message, no AI trailer, explicit path).

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
SESSION F008 — <status>
Did:        <one line>
Changed:    <files/areas>
Next:       founder-directed — open FLUTTER_NEXT.md (top candidate: the PAID path, proof #3 complete)
Audit:      docs/sessions/_INDEX.md updated · review owed: RF008
Watch-outs: <honest tap count; ZK409 handled as soft-success; consent-decline dead-end;
            AccountSheet is the SHARED account moment the paid path will reuse; paid path deferred>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
