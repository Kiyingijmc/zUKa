---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R006"
date:           "2026-07-03"
slug:           "review-of-S006"
parent_session: "S006"
status:         "DONE"
task_domain:    "meta_review"
touches_money:  false
touches_trust_or_identity: true   # audits the check-in / attendance-seed path (read-only)
drl_impact:     "none"
model:          "opus-4-8"
review_target:  "S006"
requested_target: "S006"          # debt-queue head after R005 closed S005
resume_of:      "none"
# ─────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · **R006** · target **S006**
### scanner-checkin (bcrypt PIN + anon check_in_ticket) · reviewed 2026-07-03

Two-pass (correctness, then adversarial). The adversarial pass is the point here:
`check_in_ticket` is granted to `anon`, so it is an internet-reachable endpoint.

---

## Executive verdict

**PASS with a HIGH** · Constitutional conformance: **PASS** · Confidence: **CONFIRMED**.

The core scanner design is genuinely strong. `create_scanner_session` uses the
**correct** `REVOKE EXECUTE … FROM PUBLIC, anon` form (so R005-F2 is *not* repeated —
the privilege-trap lesson stuck), the table is `FORCE ROW LEVEL SECURITY` +
default-deny with `pin_hash` never client-readable, `SET search_path = public,
extensions` correctly includes where `crypt()` lives, PINs are bcrypt-hashed and
verified with the proper `crypt(input, hash) = hash` pattern, and the **contextual-blind**
property (a PIN only matches sessions for the *same* gathering) is a thoughtful,
correctly-implemented security invariant. `check_in_ticket` locks the ticket
`FOR UPDATE`, guards double-check-in and expiry, and co-commits `TicketCheckedIn` +
`AttendanceSeedRecord` (Outbox, RAISE-before-event — trap #3 clean). Verified against
`bc7ecdf`. S006 also cleanly separated its `feat` commit from its close commit — a
process improvement over S002/S005.

But `check_in_ticket` is an **anon endpoint guarding physical event entry with a
6-digit PIN**, and it ships with **no rate-limit, no lockout, no attempt counter, and
the default (low) bcrypt cost** — a brute-forceable authenticator, still completely
unmitigated on HEAD. And it leaks ticket existence/status/UUID *before* the PIN is
checked (a status oracle).

**The one thing to do next:** put a throttle + lockout on `check_in_ticket` PIN
verification (per gathering / per qr_token / per source) and raise the bcrypt cost —
a 6-digit PIN over an unauthenticated endpoint with unlimited tries is guessable (F1).

---

## Findings register (most-severe first)

### F1 · HIGH · lens C (adversarial) · CONFIRMED (OPEN on HEAD) — brute-forceable 6-digit PIN on an anon endpoint
- **Evidence:** `20260630170001_fn_check_in_ticket.sql` — `GRANT EXECUTE …
  check_in_ticket(UUID, TEXT) TO anon`. The PIN is validated against
  `scanner_session.pin_hash` with **no** rate-limit, lockout, or failed-attempt
  counter anywhere (`git grep` for rate/attempt/lockout on check-in → none on HEAD;
  `check_in_ticket` was never modified after `bc7ecdf`). PINs are `crypt(p_pin,
  gen_salt('bf'))` at the **default** cost (pgcrypto `bf` default ≈ 6 — fast).
- **Failure scenario:** an attacker holding *any* valid `qr_token` (their own ticket,
  or a photographed/leaked one) calls `check_in_ticket(qr_token, pin)` in a loop over
  the 10⁶ PIN space. Low bcrypt cost + no throttle makes this practical. On success
  they can flip tickets to `CHECKED_IN` — fraudulently admitting, or **denying a
  legitimate attendee entry** (their ticket now reads "already checked in"). This is
  the authenticator for physical entry to a paid event.
- **Fix:** (1) throttle PIN attempts (per `gathering_id`/`qr_token`/source, e.g. via
  the same `domain_events`-windowed counter S010 later used for purchases); (2)
  lockout an active `scanner_session` after N failures; (3) raise cost —
  `gen_salt('bf', 12)`; (4) consider a longer/rotating operator secret than 6 digits.
- **needs-ADR?** No (but this is `smart_bucket_qr` domain → route the fix through
  `zuka-security` per the CLAUDE.md routing table).

### F2 · MEDIUM · lens C (adversarial) · CONFIRMED (OPEN on HEAD) — status oracle: ticket state + UUID leaked before PIN auth
- **Evidence:** in `check_in_ticket` the ticket is looked up and the existence /
  double-check-in / status / expiry guards all run **before** PIN validation, and
  their `RAISE EXCEPTION` messages embed the internal `ticket_id` and status:
  *"Ticket <uuid> has already been checked in"*, *"Ticket <uuid> cannot be checked in
  from status <X>"*, *"QR token for ticket <uuid> expired at <ts>"*. Only afterwards
  is the PIN checked.
- **Failure scenario:** an `anon` caller with a `qr_token` but **no PIN** learns
  whether the token is a real ticket, its exact lifecycle status, its expiry, and its
  internal UUID — an unauthenticated information-disclosure/oracle. (`qr_token` is a
  122-bit UUID so mass-enumeration is impractical, but any leaked/printed token is
  probed for free, and the ordering is backwards: work + disclosure before auth.)
- **Fix:** authenticate first — validate the PIN/active-session **before** touching or
  revealing ticket state, and return generic errors (no `ticket_id`, no status) to an
  unauthenticated caller. Keep the specific messages for the post-auth path only.
- **needs-ADR?** No.

### F3 · MEDIUM · lens F · CONFIRMED (carries R005-F1, still OPEN) — s006 test is NOTICE-only
- **Evidence:** `s006_scanner_checkin.sql` has **0** `RAISE EXCEPTION` (HEAD) and 31
  `RAISE NOTICE '[FAIL]'`. It correctly exercises double-check-in [3], expiry [4], and
  wrong-PIN [5], but every `[FAIL]` branch is a notice — a real regression (double
  check-in succeeding, wrong PIN accepted) prints `[FAIL]` and the run exits 0.
- **Failure scenario:** identical to R005-F1 — the scanner's security assertions
  cannot fail the suite. The NOTICE-only pattern now spans s005 **and** s006 (the two
  foundational security tests), neither retrofitted by S010's later NOTICE fix.
- **Fix:** shared hard-fail `_assert`/`_expect_raise` include (see R005 lens H); the
  test also has *no* case for F1 (brute-force) or F2 (oracle) — add both once fixed.
- **needs-ADR?** No.

### F4 · ADVISORY · lens B/J · CONFIRMED — QR token not rotated on check-in (Vol 14 Ch4 deferred)
- **Evidence:** on `ISSUED → CHECKED_IN`, `check_in_ticket` sets `status`,
  `redeemed_at`, `version` but leaves `qr_token` unchanged, while the header cites
  Vol 14 Ch4 "QR rotated on every significant state change." The double-check-in guard
  (`CHECKED_IN → 23505`) covers replay for the check-in flow, so this is safe *now*;
  QR rotation (C2) is explicitly deferred in `CONCEPT_Scanner_Pro_Capability_Model.md`.
  Recorded so the deferral is tracked, not lost.
- **needs-ADR?** No.

### F5 · ADVISORY · positive — what S006 did notably well
- **Correct REVOKE form** (`FROM PUBLIC, anon`) — the S005-F2 mistake was *not*
  repeated; the privilege-trap lesson is now internalised.
- **`FORCE ROW LEVEL SECURITY`** + `REVOKE ALL` + `pin_hash` never client-readable —
  strong secret hygiene.
- **Contextual-blind PIN** (gathering-scoped match) — a real, correctly-built security
  property from Vol 14 Ch6.
- **Clean transactional design** — FOR UPDATE lock, ordered guards, Outbox two-event
  co-commit with RAISE-before-event (trap #3 safe), `recorded_by NULL` honestly handled
  for the account-less anon scanner.
- **Commit hygiene improved** — `feat` (migrations+test) separated from the close commit.

### F6 · ADVISORY · RECURRING — AI `Co-Authored-By` trailer (R001-F4). Cited, not re-litigated.

---

## Prompt-hardening (lens G)

Archive is a session record, not a prompt. The template gap this exposes: a session
that ships an **anon-callable** function needs a standing DoD line — "any function
granted to `anon` must document its threat model and ship an abuse control
(rate-limit/lockout) or an explicit, justified deferral; and a test that exercises the
abuse case." That single line would have forced F1/F2 to the surface at build time.
Fold into the `_TEMPLATE.md` + `zuka-security` checklist work already tracked.

---

## Tooling / agent / skill / framework optimization (lens H)

- **`zuka-security` passed S006** — but it verified the *table/grant* posture (which is
  excellent) and missed the *anon-endpoint abuse* posture (brute-force/oracle). Add to
  its checklist: "for every `anon`-granted function: rate-limit/lockout present? errors
  auth-first and generic? authenticator entropy vs endpoint exposure?" This is the
  `smart_bucket_qr` routing domain — the checklist is where the muscle memory lives.
- **`zuka-tester`** still NOTICE-only (F3) and did not author an abuse-case test.
- **Ranked:** (1) anon-endpoint abuse checklist item for `zuka-security`; (2) shared
  hard-fail test include (carried R005); (3) an abuse-case test pattern (loop N wrong
  PINs → expect throttled/locked).

---

## Innovation register (lens J) — DRL/phase-tagged

**Harden-now (no DRL gate):**
- F1 — throttle + lockout + higher bcrypt cost on `check_in_ticket` (reuse S010's
  `domain_events`-windowed counter pattern).
- F2 — reorder to auth-first; generic unauthenticated errors.
- F3 — hard-fail s005/s006 tests + abuse-case coverage.

**Innovate-when-ready (post-MVP, tracked in concepts):**
- **QR rotation on state change** (Vol 14 Ch4 / Scanner-Pro C2) — rotate `qr_token`
  on check-in so a captured pre-scan token can't be replayed even if the status guard
  is ever weakened. Deferred by design; revisit with the offline-scanner work (S012).
- **AttendanceSeedRecord → Memory realisation** — the seed event is correctly emitted
  now (DRL-0, no Memory row); the Memory-OS session realises it at DRL-1. Well-staged.

## Durable docs authored

**None new.** F1/F2 are code fixes; F4/QR-rotation already lives in
`CONCEPT_Scanner_Pro_Capability_Model.md`. Declined per the low-value-doc guardrail.

## ADRs this implies

- (Carried) ADR-024 (tooling), ADR-025 (event-store PII). None new.

---

## Coverage statement (every lens A–J run)

| Lens | Result |
|---|---|
| A · Constitutional conformance | **PASS** — ADR-015 Outbox honoured; append-only respected; DRL-0 attendance seed (no Memory row); forward-only. |
| B · Correctness & logic | **PASS** — ordered guards, FOR UPDATE, double-check-in dedup, contextual-blind PIN, RETURNS TABLE unambiguous. |
| C · Security & data-trust | **CONCERNS (HIGH)** — F1 (PIN brute-force), F2 (status oracle); table/secret hygiene otherwise excellent. |
| D · Architecture & stack fit | **PASS** — Supabase-native, pgcrypto, FORCE RLS, forward-only. |
| E · Scope & readiness | **PASS** — scanner slice held; QR-rotation deferral explicit (F4). |
| F · Testing & verification | **CONCERNS** — F3 NOTICE-only; no abuse-case coverage. |
| G · Prompt quality | **N/A→note** — anon-endpoint DoD line proposed. |
| H · Tooling/agent/framework | **KEY** — anon-endpoint abuse item for zuka-security; hard-fail tests. |
| I · Reality & Africa-first | **PASS w/ note** — account-less PIN scanner is exactly right for the field; the brute-force gap (F1) is the flip side of that low-friction design and must be throttled server-side (offline-friendly). |
| J · Innovation & forward advice | **DONE** — QR rotation + Memory realisation staged. |

## Review-debt reconciliation

- S006 **was** the head of the debt queue after R005 closed S005. No waiver used.
- **Remaining debt, oldest-first:** S007, S008, S009, S010, S011 — then S012.
- **Carry-forward for R007+:** (a) NOTICE-only tests now confirmed across s005+s006;
  check whether S007 (has 1 `RAISE EXCEPTION`) and S010 generalised the fix. (b) F3
  gathering DRAFT visibility (R004/R005) still OPEN. (c) F1/F2 scanner hardening OPEN.

## Definition-of-Done checklist

- [x] Executive verdict + constitutional PASS/CONCERNS/FAIL + single next action.
- [x] Findings register (F1–F6): severity, lens, `file:line`/sha, scenario, fix, needs-ADR.
- [x] Prompt-hardening — anon-endpoint DoD line proposed (record, not prompt).
- [x] Tooling optimization report (lens H), ranked.
- [x] Innovation register, DRL-tagged.
- [x] Durable docs — assessed; none warranted (rationale given).
- [x] ADRs implied — none new; carried.
- [x] Coverage statement (A–J), two-pass adversarial.
- [x] Review-debt reconciliation + carry-forwards for R007.
- [x] RESUME STATE — n/a (single sitting).

---

*R006 · subordinate to SOUL.md and ZukaBibleV4 · flags and proposes; people and
ADRs decide. Two-pass complete; every finding anchors to a sha or `file:line`.*
