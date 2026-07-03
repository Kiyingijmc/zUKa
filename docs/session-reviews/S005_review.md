---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R005"
date:           "2026-07-03"
slug:           "review-of-S005"
parent_session: "S005"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  false
touches_trust_or_identity: true   # audits the trust non-exposure invariant (read-only)
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S005"
requested_target: "S005"          # debt-queue head after R004 closed S004
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R005** · target **S005**
### rls-identity-layer (RLS + auth.uid bind + trust_profile) · reviewed 2026-07-03

Two-pass (correctness, then adversarial). Constitutional focus: the trust-state
non-exposure invariant (SOUL.md red line 1) and the S004 deferred-HIGH closure.

---

## Executive verdict

**PASS with a HIGH** · Constitutional conformance: **CONCERNS** · Confidence: **CONFIRMED**.

S005 does the constitutional core genuinely well. The trust non-exposure invariant
is enforced by three co-operating mechanisms (REVOKE ALL from client roles +
default-deny RLS with zero client policies + service_role BYPASSRLS), documented
against SOUL red line 1 and Vol 11. It closed S004's deferred HIGH by rebinding the
mutating RPCs to `auth.uid()` (impersonation now raises), added ownership-scoped RLS
on person/ticket/venue with a sophisticated **column-restricted** UPDATE grant on
person (identity_level/verification_level/auth_user_id/phone_e164 deliberately
excluded), and — notably — *discovered and applied* the function-EXECUTE "privilege
trap" on `seed_trust_profile` that S004's gate had missed. Verified against `fb408bf`.

But the verification layer undercuts all of it: the 466-line s005 test is
**NOTICE-only** — 24 `[FAIL]` notices, **zero `RAISE EXCEPTION`** — so a breach of
the trust invariant or a successful impersonation would print `[FAIL]` and the run
would still exit 0. "19/19 pass" enforces nothing; it is a report a human must read.
This is a regression from s004's hard-fail `_assert` helper, and it is the origin of
a chain-wide pattern (s006 is NOTICE-only too). Separately, the `seed_trust_profile`
fix REVOKEs `FROM anon, authenticated` but **not `FROM PUBLIC`** — likely insufficient.

**The one thing to do next:** convert the s005 test to hard-fail (RAISE EXCEPTION on
any breach) so the trust non-exposure invariant and the impersonation guards are
actually *enforced*, not merely observed (F1).

---

## Findings register (most-severe first)

### F1 · HIGH · lens F · CONFIRMED — the s005 security test is NOTICE-only; it cannot fail on the breaches it checks
- **Evidence:** `s005_rls_verification.sql` sets `\set ON_ERROR_STOP on` (line 35)
  but every assertion is `RAISE NOTICE '[PASS]'` / `RAISE NOTICE '[FAIL]'` — 24
  `[FAIL]` notices and **0** `RAISE EXCEPTION` (HEAD unchanged since `fb408bf`).
  `ON_ERROR_STOP` only trips on an ERROR; a NOTICE is not an error. Step [14] guards
  the constitutional invariant: on breach it does `RAISE NOTICE '[FAIL] authenticated
  READ raw trust dimension reliability=% (INVARIANT BREACH)'` — a notice. Steps [16]-[18]
  (impersonation/no-auth on publish/issue/create) are the same.
- **Failure scenario:** a future migration drops the trust default-deny policy, or
  weakens an auth guard so impersonation succeeds. The s005 test prints `[FAIL] …
  INVARIANT BREACH` **and exits 0** — CI/the operator sees green. The single most
  important guarantee in ZUKA (trust is never a number to the world) has a test that
  is structurally incapable of failing. This is the "NOTICE-only assertions" weakness
  that S010's `zuka-tester` later recognised — but the **foundational** s005/s006
  tests were never retrofitted (both 0 `RAISE EXCEPTION` on HEAD).
- **Fix:** restore a hard-fail helper (s004 had `pg_temp._assert(name, cond, detail)`
  that raises) or a fail-counter that `RAISE EXCEPTION`s at teardown. Convert all 24
  `[FAIL]` branches to raise. Back-port to s006.
- **needs-ADR?** No.

### F2 · HIGH-if-confirmed · lens C · PLAUSIBLE — `seed_trust_profile` REVOKE targets roles, not PUBLIC
- **Evidence:** `20260630160005_trust_profile.sql:163`
  `REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM anon, authenticated;`
  — the documented fix for the S005 HIGH. But Postgres grants `EXECUTE` to `PUBLIC`
  by default on new functions, and **a privilege held via PUBLIC is not removed by
  revoking it from a specific role** (grants are additive; you must revoke the PUBLIC
  grant itself). Corroboration: every *later* ZUKA privileged function uses the
  correct form — `REVOKE EXECUTE … FROM PUBLIC, anon` (scanner `…170000:185`, purchase
  `…180001:203`, tier `…090000:162`, vendor `…120003:125`) — evidence the team learned
  `FROM anon, authenticated` alone was wrong, but **s005 was never back-fixed**.
- **Failure scenario:** if the PG default PUBLIC EXECUTE grant is active (the Supabase
  standard), `anon`/`authenticated` retain EXECUTE on `seed_trust_profile` via PUBLIC
  and can forge `trust_profile` rows + append `TrustProfileSeeded` events — i.e. the
  "HIGH resolved" is only *partly* resolved. **Untested:** the s005 test asserts
  `trust_profile` SELECT denial but never asserts `seed_trust_profile` EXECUTE denial.
- **Confidence:** PLAUSIBLE — depends on whether the stack carries the PUBLIC grant.
  Verify with `\df+ public.seed_trust_profile` (inspect the ACL for a PUBLIC `X`).
- **Fix:** `REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM PUBLIC;`
  and add a `SET ROLE anon; SELECT seed_trust_profile(...)` → expect-denied assertion.
- **needs-ADR?** No.

### F3 · MEDIUM · lens C · CONFIRMED (carried from R004-F3, still OPEN) — gathering DRAFT visibility not tightened
- **Evidence:** S005 was the identity/RLS session that S004 named as the owner of
  per-row gathering scoping. It added RLS to person/ticket/venue but **left
  `gathering.auth_select_all USING (true)` untouched** (`git grep` confirms no gathering
  policy change after `140006`). Any authenticated user still reads every organiser's
  private DRAFTs on HEAD.
- **Fix:** as R004-F3 — authenticated sees discoverable rows OR own-organiser rows
  (auth.uid()→person). The auth→person resolution now exists (S005), so the fix is cheap.
- **needs-ADR?** No.

### F4 · LOW · lens C · CONFIRMED — `venue_select_active` exposes all columns of active venues to anon
- **Evidence:** `20260630160003_rls_venue.sql` — policy `venue_select_active USING
  (is_active = true)` + `GRANT SELECT … TO anon, authenticated` (all columns).
- **Note:** venue data (name, address, geo, capacity) is broadly public by design, so
  this is low risk, but it is a *full-column* anon grant where discovery elsewhere uses
  curated SECURITY DEFINER projections. Acceptable for MVP; revisit if any sensitive
  venue attribute (e.g. an owner contact in `attributes`) is ever added.
- **needs-ADR?** No.

### F5 · ADVISORY · positive — what S005 did notably well (record it)
- **Three-mechanism trust non-exposure** with the invariant written down and tied to
  SOUL red line 1 — the constitutional core handled with real care.
- **Closed S004's deferred HIGH**: `auth.uid()` rebinding (publish/go_live/issue_ticket
  drop caller-supplied identity; create_gathering gains an auth==organiser guard) —
  and the s005 test *does* exercise impersonation/no-auth denial (even if NOTICE-only).
- **Discovered the privilege trap**: `seed_trust_profile` got a function-EXECUTE REVOKE
  (the very class S004 missed) — a genuine learning-loop win, even though F2 shows the
  revoke form was imperfect.
- **Column-restricted UPDATE grant** on person — advancing identity/verification levels
  only via future SECURITY DEFINER gates. Sophisticated and correct.

### F6 · ADVISORY · RECURRING — chain items
- AI `Co-Authored-By` trailer (R001-F4); everything (RLS + auth-bind + trust + test +
  S006 prompt) in one `feat` commit — bundling weakens per-change review/audit trail.
  Archive is a proper session record (R001-F2 not applicable). Cited, not re-litigated.

---

## Prompt-hardening (lens G)

S005's archive is a session record, not a runnable prompt. The template improvement
that would have prevented F1+F2 is a **standing verification DoD**: "security tests
must hard-fail (RAISE EXCEPTION), never NOTICE; every privileged function ships a
`SET ROLE anon` execute-denied assertion; every `REVOKE EXECUTE` names `PUBLIC`."
Fold into the `_TEMPLATE.md` change already tracked (R001-F2) and the `zuka-security`
checklist item from R004-lens-H.

---

## Tooling / agent / skill / framework optimization (lens H)

- **`zuka-tester` regressed** between S004 (hard-fail `_assert`) and S005 (NOTICE-only).
  The agent's own output quality is inconsistent session-to-session — a strong argument
  for a **shared, committed test helper** (`pg_temp._assert` / `_expect_denied`) that
  every session `\i`-includes, so hard-fail is the default, not a per-session choice.
- **`zuka-security` improved** (caught the function-EXECUTE trap this time) but its
  REVOKE recipe was wrong (`FROM anon, authenticated`, not `FROM PUBLIC`) — add
  "REVOKE must name PUBLIC" to the checklist (pairs with R004-lens-H's function-grant item).
- **Ranked:** (1) shared hard-fail test helper; (2) `REVOKE … FROM PUBLIC` canonical
  form on the security checklist; (3) anon-execute-denied assertion per privileged fn.

---

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now (no DRL gate):**
- F1 — convert s005 (and s006) tests to hard-fail; introduce a shared `_assert` include.
- F2 — `REVOKE … FROM PUBLIC` on `seed_trust_profile`; add the execute-denied test.
- F3 — ownership-scoped gathering SELECT policy.

**Innovate-when-ready (post-MVP, DRL-gated):**
- The **computed trust_state label** (Vol 11 Ch4) is the sanctioned public surface over
  the six hidden dimensions. When DRL permits (not now — DRL-0 forbids trust labels),
  it must be a SECURITY DEFINER projection that never exposes a raw dimension or a
  number — the non-exposure invariant's designed escape hatch. Logged, not built.

## Durable docs authored

**None new.** F1/F2/F3 are code/test fixes; the trust_state-label note references the
existing Vol 11, not a new concept. Declined per the low-value-doc guardrail.

## ADRs this implies

- (Carried) ADR-024 (tooling), ADR-025 (event-store PII). None new.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **CONCERNS** — trust non-exposure *designed* correctly, but its test can't fail (F1) and the seed REVOKE may be porous (F2). |
| B · Correctness & logic | **PASS** — RLS policies sound; auth.uid rebinding + guards correct; idempotent seed; FK CASCADE on trust_profile.subject_id. |
| C · Security & data-trust | **CONCERNS** — F2 (seed REVOKE form), F3 (DRAFT visibility), F4 (venue full-column anon); strong RLS otherwise. |
| D · Architecture & stack fit | **PASS** — Supabase-native RLS, default-deny, BYPASSRLS for service_role, forward-only. |
| E · Scope & readiness | **PASS** — DRL-0 respected (schema only; no scoring/labels); person/ticket/venue scoped; gathering deferral is the gap (F3). |
| F · Testing & verification | **CONCERNS (HIGH)** — F1: NOTICE-only; the invariant's test is decorative. |
| G · Prompt quality | **N/A→note** — record, not prompt; verification DoD proposed. |
| H · Tooling/agent/framework | **KEY** — shared hard-fail helper; REVOKE-names-PUBLIC on the checklist. |
| I · Reality & Africa-first | **N/A** — no runtime/UI surface; policy/schema only. |
| J · Innovation & forward advice | **DONE** — trust_state-label escape hatch logged (DRL-gated). |

## Review-debt reconciliation

- S005 **was** the head of the debt queue after R004 closed S004. No waiver used.
- **Remaining debt, oldest-first:** S006, S007, S008, S009, S010, S011 — then S012.
- **Carry-forward for R006+:** (a) F3 gathering DRAFT visibility still OPEN; (b) the
  NOTICE-only test pattern — check s006 (confirmed NOTICE-only), s007 (has 1 exception),
  and whether S010's fix was localised to s010 or generalised.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F6): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — verification DoD proposed (record, not prompt).
- [x] Tooling optimization report (lens H), ranked.
- [x] Innovation register, DRL-tagged (trust_state label escape hatch).
- [x] Durable docs — assessed; none warranted (rationale given).
- [x] ADRs implied — none new; carried.
- [x] Coverage statement (A–J), two-pass adversarial.
- [x] Review-debt reconciliation + carry-forwards for R006.
- [x] RESUME STATE — n/a (single sitting).

---

*R005 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.*
