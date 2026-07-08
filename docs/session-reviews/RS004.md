---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R004"
date:           "2026-07-03"
slug:           "review-of-S004"
parent_session: "S004"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  true              # audits ticket-issuance + price paths (read-only)
touches_trust_or_identity: true   # audits identity-bound RPC surface (read-only)
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S004"
requested_target: "S004"          # debt-queue head after R003 closed S003
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R004** · target **S004**
### go-live-slice (5 SECURITY DEFINER RPCs + RLS + hardening) · reviewed 2026-07-03

Two-pass review (correctness, then adversarial) + full known-trap checklist —
this is the first session with a real privileged write surface.

---

## Executive verdict

**PASS with a HIGH finding** · Constitutional conformance: **CONCERNS** · Confidence: **CONFIRMED**.

S004 is impressive engineering: five SECURITY DEFINER RPCs that co-commit each row
and its DomainEvent in one transaction (Outbox/ADR-015), `SET search_path = public`
on every function (search-path-hijack aware), `FOR UPDATE` row locks on lifecycle
transitions, state guards on every transition, a zero-login `discovery_feed` that
exposes only 9 PII-free columns, and a **genuinely good table-grant hardening pass**
(REVOKE ALL + default-deny RLS) driven by the session's own `zuka-security` BLOCK.
It ships the first real committed test (335 lines) and all three MVP proofs pass.
Verified against `806f413` (RPCs, RLS, test) and `cff3be4` (hardening addendum).

But the adversarial pass surfaces a real **HIGH** the session's security gate
missed: the four *writing* SECURITY DEFINER RPCs are `GRANT`ed to `authenticated`
but **never `REVOKE`d from `PUBLIC`** — so at S004-as-shipped they were callable by
`anon`, and because they took caller-supplied identity, an unauthenticated actor
could create/publish/go-live gatherings and mint ISSUED tickets for arbitrary ids.
The security addendum hardened the *tables* but not the *functions*; the trap was
only discovered at S005 (the migrations literally name it "the S005 privilege
trap"). S005's `auth.uid()` rebinding later *mitigates* the exploit, but two gaps
remain **open on HEAD** (F1 residual + F3).

**The one thing to do next:** add `REVOKE EXECUTE ON FUNCTION … FROM PUBLIC` to
`create_gathering`/`publish_gathering`/`go_live` (never applied — still PUBLIC on
HEAD) and tighten `gathering.auth_select_all` so authenticated users can't read
every organiser's private DRAFTs (F3).

---

## Findings register (most-severe first)

### F1 · HIGH · lens C · known-trap #1 · CONFIRMED — write RPCs never `REVOKE EXECUTE … FROM PUBLIC`
- **Evidence:** `create_gathering`, `publish_gathering`, `go_live`, `issue_ticket`
  end with only `GRANT EXECUTE … TO authenticated` (e.g. `…fn_create_gathering.sql:91`).
  Postgres grants `EXECUTE` to `PUBLIC` by default on every new function, and
  `PUBLIC` includes `anon`. No `REVOKE … FROM PUBLIC` exists in any of the four
  migrations. The first `REVOKE EXECUTE … FROM PUBLIC` in the whole tree is in
  S005 (`20260630160005_trust_profile.sql:163`), and `20260630170000_scanner_session.sql:28`
  names the lesson: *"REVOKE EXECUTE from anon (S005 privilege trap)."*
- **Failure scenario (at S004):** these functions are `SECURITY DEFINER` (run as
  owner, bypass RLS) and take caller-supplied `p_organiser_id`/`p_owner_id`. An
  `anon` caller — reaching them via the default `PUBLIC` grant — can `create_gathering`
  as any organiser, `publish`/`go_live` any gathering, and `issue_ticket` (ISSUED,
  any price, any owner) for any gathering. The `zuka-security` addendum caught the
  *table* exposure but not the *function* exposure; the s004 test missed it too (F2).
- **Mitigation timeline / residual on HEAD:** S005's `fn_rpc_auth_bind`
  (`20260630160004`) added an `auth.uid()` NULL-guard to all four, so from S005 an
  `anon` call `RAISE`s → the *exploit* is closed. **But** the explicit
  `REVOKE … FROM PUBLIC` best-practice was applied to most later functions and to
  `issue_ticket` (via S007 deprecation) yet **never to `create_gathering`/
  `publish_gathering`/`go_live`** — confirmed: `git grep REVOKE EXECUTE …(create_gathering|
  publish_gathering|go_live)` → none. Those three still carry the redundant `PUBLIC`
  grant on HEAD. Not exploitable (auth guard blocks anon), but a live defense-in-depth
  inconsistency no prior review caught.
- **Fix:** append `REVOKE EXECUTE ON FUNCTION public.create_gathering(...) FROM PUBLIC;`
  (and `publish_gathering(UUID)`, `go_live(UUID)`) as a forward-only migration. Adopt
  "GRANT to the role **and** REVOKE from PUBLIC" as the standing SECURITY DEFINER pattern.
- **needs-ADR?** No (but see lens H — codify the pattern).

### F2 · MEDIUM · lens F · CONFIRMED — the s004 test checks the table door, not the function door
- **Evidence:** the 335-line `s004_go_live_slice_verify.sql` step 8 asserts
  `8.4 anon INSERT into gathering is denied` by doing `SET ROLE anon; INSERT INTO
  gathering …` (blocked by RLS). It **never** asserts that `anon` cannot *EXECUTE*
  `create_gathering()`/`issue_ticket()` — the actual open door (F1). The security
  gate went green because the test validated direct-write denial, not RPC-execute
  denial.
- **Failure scenario:** any privileged-function grant regression is invisible to the
  suite; the test's "anon can't write" claim is *narrower than it reads*.
- **Fix:** add assertions: `SET ROLE anon`; attempt each write RPC; expect
  `insufficient_privilege`/permission-denied. Pairs with F1's REVOKE.
- **needs-ADR?** No.

### F3 · MEDIUM · lens C · CONFIRMED (open on HEAD) — every authenticated user can read every organiser's DRAFTs
- **Evidence:** `20260630140006_rls_discovery.sql` policy `auth_select_all … TO
  authenticated USING (true)`. `git grep` confirms no later migration tightened it
  (only `140006` defines a gathering SELECT policy; S005 added RLS to person/ticket/
  venue, **not** gathering). Still `USING (true)` on HEAD.
- **Failure scenario:** any logged-in Person can `SELECT` every gathering including
  other organisers' unpublished `DRAFT`s (title, description, plans, attributes) —
  a competitive/confidential leak the moment there is >1 organiser. Self-flagged in
  the migration ("tighter per-row ownership scoping is deferred to the identity/persona
  session"), but that scoping was **never done**.
- **Fix:** replace with an ownership-aware policy — authenticated sees discoverable
  rows OR rows where `organiser_id` resolves to `auth.uid()`'s person. (Needs the
  auth→person resolution already present since S005.)
- **needs-ADR?** No.

### F4 · LOW · lens C (adversarial) · CONFIRMED — `discovery_feed` limit/offset unbounded
- **Evidence:** `discovery_feed(p_limit_n INT DEFAULT 20, p_offset_n INT DEFAULT 0)`
  passes both straight into `LIMIT/OFFSET` with no clamp; granted to `anon`.
- **Failure scenario:** an `anon` caller passes `p_limit_n = 2147483647` and pulls
  the entire discoverable set in one request — bulk scrape / needless load, directly
  against the header's own "≤3s on 3G" Africa-first goal.
- **Fix:** `LIMIT LEAST(GREATEST(p_limit_n,1), 100)` and cap offset (or keyset paginate).
- **needs-ADR?** No.

### F5 · ADVISORY · lens E/J · CONFIRMED — honestly self-flagged deferrals (credit + tracking)
- S004's addendum explicitly flagged: (a) auth.uid() binding [HIGH → **done S005**];
  (b) `issue_ticket` issues straight to ISSUED with no payment gate [→ **done S007**,
  which deprecated it for `initiate/confirm`]; and implicitly (c) `issue_ticket`
  enforces **no capacity** (`max_capacity` ignored) and takes a caller-supplied
  `price_ugx`. (c) was subsumed by S007's server-side price + later tier capacity.
  This self-flagging discipline is exactly right and worth preserving.

### F6 · ADVISORY · process · CONFIRMED — security-critical migration in a `chore` commit
- The hardening migration `20260630150000_harden_table_grants.sql` (a Critical/Medium
  security fix) landed inside `cff3be4 "chore(sessions): close S004 … write S005 prompt"`
  rather than its own `fix(security)` commit. Bundling a security fix with prompt
  bookkeeping weakens `git log` as a security-change audit trail. Prefer a dedicated
  commit. (Note: R001-F2 does **not** apply here — S004's archive is a proper filled
  session record, a real improvement over S001–S003.)

---

## What S004 did notably well

- **Outbox done right & trap-#3-safe:** every RPC validates first (all `RAISE`s
  precede the event `INSERT`), then co-commits row + DomainEvent, then returns — so
  no "INSERT event then RAISE eats it" bug (the very bug S007 later hit elsewhere).
- **`SET search_path = public`** on every SECURITY DEFINER function — search-path
  hijack closed proactively.
- **`FOR UPDATE`** locks in `publish_gathering`/`go_live` — concurrency-serialised
  lifecycle transitions.
- **Table-grant hardening** (`REVOKE ALL` on person/ticket/venue/domain_events +
  `domain_events` default-deny RLS) is textbook two-layer discipline, and closes the
  append-only trigger's INSERT blind spot.
- **First real committed test** (335 lines, MVP proofs + RLS row-filter checks) — a
  step-change in verification rigour, even with the F2 blind spot.

---

## Prompt-hardening (lens G)

S004's archive is a **session record**, not a runnable prompt, so there is no prompt
to rewrite — but the record is high quality (migrations table, MVP-proof results,
gate verdicts, the security BLOCK→resolve narrative, and explicit S005 watch-outs).
The one improvement for the *template* that generated it: a session touching a
privileged function surface should carry a **standing DoD line** — "every new
SECURITY DEFINER function: `REVOKE EXECUTE FROM PUBLIC` **and** a test proving
`anon`/unauthorised callers are denied." That single line would have caught F1+F2 at
the source. (Feed into the `_TEMPLATE.md` fix already tracked in R001-F2.)

---

## Tooling / agent / skill / framework optimization (lens H)

- **`zuka-security` worked — with a blind spot.** It correctly BLOCKED on the RLS /
  table-grant exposure (its finest hour in the chain so far) but did **not** inspect
  *function-level* grants — exactly where trap #1 lived. **Adoptable:** add
  "function EXECUTE grants (PUBLIC/anon default)" to the `zuka-security` checklist,
  as a first-class item alongside RLS/REVOKE-on-tables.
- **`zuka-tester` mirrored the blind spot** (F2): it tested the RLS door, not the
  RPC door. Pair the security checklist item with a mandatory `SET ROLE anon` RPC-deny
  assertion.
- **Framework:** ticketing/lifecycle slice → **RACE/PACT** would fit; the record
  doesn't name one, but the work was well-structured regardless.
- **Ranked improvements:** (1) function-grant item on the security checklist; (2)
  anon-RPC-deny assertion pattern in every privileged-function test; (3) dedicated
  `fix(security)` commits (F6).

---

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now (no DRL gate):**
- F1 residual — `REVOKE EXECUTE FROM PUBLIC` on create/publish/go_live (one migration).
- F3 — ownership-scoped `gathering` SELECT policy for authenticated.
- F4 — clamp `discovery_feed` limit/offset.
- F2 — anon-RPC-deny test assertions.

**Innovate-when-ready (post-MVP):**
- A reusable **`private.require_person()` helper** returning the caller's `person.id`
  from `auth.uid()` (raising if absent) — the S005 rebind inlines this pattern into
  every function; extracting it (carefully, once stable) would DRY the auth guard and
  make the "no unauthenticated writes" invariant one auditable place. DRL-agnostic.

---

## Durable docs authored

**None new.** F1/F3 are code-fix findings, not reusable concepts; the SECURITY
DEFINER grant pattern belongs on the `zuka-security` checklist (lens H), not a
`docs/concepts/` file. Declined per the low-value-doc guardrail.

## ADRs this implies

- (Carried) **ADR-024** (governed tooling), **ADR-025** (event-store PII). No new
  ADR — F1/F3/F4 are code fixes, not constitutional changes.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **CONCERNS** — Outbox/ADR-015 & forward-only honoured, but the "writes only via *audited, access-controlled* RPC" guarantee was undercut by the PUBLIC-execute trap (F1). |
| B · Correctness & logic | **PASS** — state guards, FOR UPDATE locks, RAISE-before-event ordering, RETURNS TABLE qualified (no ambiguity), FK-enforced inputs. |
| C · Security & data-trust | **CONCERNS** — F1 (HIGH), F3 (MED), F4 (LOW); strong table hardening offset by the function-grant + DRAFT-visibility gaps. |
| D · Architecture & stack fit | **PASS** — Supabase-native RPC pattern, default-deny RLS, forward-only, no premature infra. |
| E · Scope & readiness | **PASS** — vertical slice held; deferrals explicitly flagged (F5). |
| F · Testing & verification | **CONCERNS** — first real test (good), but F2 blind spot (tested table door, not RPC door). |
| G · Prompt quality | **N/A→note** — record not a prompt; template DoD line proposed. |
| H · Tooling/agent/framework | **KEY** — security checklist needs a function-grant item; tester needs anon-RPC-deny. |
| I · Reality & Africa-first | **PASS w/ F4** — zero-login feed works; unbounded limit is the one 3G-relevant blemish. |
| J · Innovation & forward advice | **DONE** — register above. |

## Review-debt reconciliation

- S004 **was** the head of the debt queue after R003 closed S003. No waiver used.
- **Remaining debt, oldest-first:** S005, S006, S007, S008, S009, S010, S011 —
  then S012 once it reaches DONE.
- **Cross-reference for R005:** verify S005's `fn_rpc_auth_bind` auth guard is
  watertight (NULL / unregistered-account paths) and check whether S005 closed
  **F3** (it did not) — carry F3 forward as an open item.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F6): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — record (not prompt); template DoD line proposed instead.
- [x] Tooling optimization report (lens H), ranked — security/tester checklist gaps.
- [x] Innovation register, DRL-tagged.
- [x] Durable docs — assessed; none warranted (rationale given).
- [x] ADRs implied — none new; carried ADR-024/025.
- [x] Coverage statement (A–J), incl. two-pass adversarial.
- [x] Review-debt reconciliation + explicit F3 carry-forward.
- [x] RESUME STATE — n/a (single sitting).

---

*R004 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.*
