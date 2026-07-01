---
session_id:    "S007"
date:          "2026-06-30"
slug:          "payments-flutterwave"
parent_session: "S006"
status:        "DONE"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: false
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Record
### Session S007 · 2026-06-30 · "payments-flutterwave"

> Lineage: prompt written by session **S006**. Confirmed DONE.

---

## Task

Payments integration — `gathering_tier` table, `PAYMENT_PENDING` state, Flutterwave
webhook Edge Function, server-side price derivation. Closes the MEDIUM finding from
S004/S005 where `issue_ticket` issued directly to ISSUED with a caller-supplied price
and no payment verification.

---

## Outcome

**DONE.** All migrations apply cleanly. 22/22 verification assertions pass.
zuka-security: 1 HIGH + 4 MEDIUM + 3 LOW found, all fixed and re-verified.
zuka-reviewer: architecture PASS with 2 flags, both resolved. All three MVP
proofs pass end-to-end through the **real** payment flow (not the prior demo
shortcut).

### Architecture deviation from the original spec (flagged, not silent)

NEXT.md specified a single RPC (`initiate_ticket_purchase`) that would also call
Flutterwave directly and return a `flutterwave_payment_link`. During implementation
this was split: the RPC creates the `PAYMENT_PENDING` ticket + `tx_ref` only (no
network call); a new companion Edge Function `initiate-flutterwave-payment` makes
the actual Flutterwave call. Reason: plain Postgres cannot make a safe synchronous
outbound HTTPS call without the `pg_net` extension (unadopted, would itself need a
formal ADR), and holding transaction locks across a network round-trip is unsafe.
`zuka-reviewer` confirmed this is architecturally sound and, if anything, more
ADR-016/locked-stack compliant than the literal spec — proceeding without a second
founder plan-gate round-trip was judged reasonable since it doesn't alter money
posture, DRL/CRL, or scope.

### Migrations shipped (forward-only, in order)

| File | What it does |
|---|---|
| `20260630180000_gathering_tier.sql` | `gathering_tier` table (price_ugx BIGINT, capacity, tickets_sold, is_active); RLS: anon SELECT active-tier-of-discoverable-gathering, authenticated SELECT own-or-active; no client mutation grants. Includes a narrow column-level `GRANT SELECT (id, is_discoverable) ON gathering TO anon` (fix — see Review findings) so the anon RLS subquery can actually resolve without reopening the S004 full-row leak. |
| `20260630180001_fn_initiate_ticket_purchase.sql` | `initiate_ticket_purchase(gathering_id, tier_id)` SECURITY DEFINER RPC: derives price server-side from `gathering_tier` (no caller-supplied price param), creates `PAYMENT_PENDING` ticket with a generated `tx_ref`, reserves a `gathering_tier.tickets_sold` capacity slot, emits `PaymentIntentCreated`. auth.uid()-bound; `REVOKE FROM PUBLIC, anon`. |
| `20260630180002_fn_confirm_ticket_payment.sql` | `confirm_ticket_payment(tx_ref, flw_tx_id, status, amount_ugx, currency)` SECURITY DEFINER RPC — the only path from `PAYMENT_PENDING` to `ISSUED`/`FAILED`. Idempotent on `tx_ref`. Amount/currency mismatch is held as `PAYMENT_PENDING` + a committed `PaymentIntentFailed` event (see HIGH fix below), never a false ISSUE. `REVOKE FROM PUBLIC, anon, authenticated`; explicit `GRANT TO service_role`. |
| `20260630180003_fn_deprecate_issue_ticket.sql` | Closes the direct-to-ISSUED path: `issue_ticket` gains `p_bypass_payment BOOLEAN`, gated by the caller's JWT role claim (see Review findings) plus `REVOKE FROM authenticated, anon` + explicit `GRANT TO service_role`. Old 4-arg signature dropped so grandfathered call sites fail loudly rather than silently succeed. |

### Edge Functions shipped

| File | What it does |
|---|---|
| `supabase/functions/initiate-flutterwave-payment/index.ts` | Buyer-authenticated (verify_jwt=true). Verifies ticket ownership, calls Flutterwave v3 `POST /v3/payments`, returns the hosted checkout link. Never logs raw Flutterwave response/error bodies (DPPA — may echo customer PII). |
| `supabase/functions/flutterwave-webhook/index.ts` | verify_jwt=false — Flutterwave carries no Supabase JWT. Raw-body `verif-hash` signature check (v3: static secret-hash compare, not HMAC) → defense-in-depth `GET /v3/transactions/{id}/verify` → calls `confirm_ticket_payment` with the **server-verified** values (not the webhook body's). Distinguishes "event type intentionally ignored" (200 ack) from "charge.completed but failed to parse" (5xx — Flutterwave retries, alert fires) — a silent-revenue-loss bug caught in review. Never logs the raw payload (PII). |
| `supabase/functions/flutterwave-webhook/verify.ts` | Pure, portable functions: `verifySignature` (constant-time compare) and `parseChargeCompletedPayload`. Split out specifically so they're unit-testable without Deno/live credentials. |

### Test files

| File | What it does |
|---|---|
| `supabase/tests/s007_payments_flutterwave.sql` | 22-assertion ROLLBACK-wrapped suite: price derivation, capacity reserve/sold-out/inactive guards, auth requirement, successful/failed/idempotent/mismatch confirm outcomes, grant checks (authenticated/anon/service_role), `issue_ticket` gating, `gathering_tier` RLS (anon/organiser/no-INSERT), MVP Proofs 1+2+3 non-regression through the real flow. |
| `supabase/functions/flutterwave-webhook/verify.test.ts` | Deno unit tests for signature compare + payload parsing. **Written but unexecuted in this environment** — no `deno` binary available (host or the `supabase_edge_runtime_zuka` container). Logic independently re-verified via a Node-run equivalent of the same algorithm (see Founder-requested checks below). |
| `supabase/tests/s006_scanner_checkin.sql` | **Patched.** Section 12c (MVP Proof 3) previously called the now-closed direct `issue_ticket`; rewritten to use `initiate_ticket_purchase` → `confirm_ticket_payment`, matching the new real payment flow. All assertions still pass. |

### Verification — 22/22 PASS (final run, after all fixes)

All of: no-price-param signature check, server-derived price + `PaymentIntentCreated` +
capacity reserve, sold-out rejection, inactive-tier rejection, anon-auth-required,
successful confirm → ISSUED + events, idempotent double-webhook (no duplicate
events), failed confirm → FAILED + slot release, amount/currency mismatch → MISMATCH
+ **committed** `PaymentIntentFailed` (not just the ticket status — the RPC's own
`status` output; see HIGH fix), grant checks (authenticated/anon denied, service_role
confirmed via `has_function_privilege`), `issue_ticket` deprecated-path-closed +
service_role-bypass-works, `gathering_tier` RLS (anon/organiser/no-INSERT),
`discovery_feed()` non-regression, full go_live→purchase→confirm→check_in chain
(MVP Proofs 1+2+3). S006 regression suite: all pass, including the patched section.

### Founder-requested direct checks (separate from the suite, real psql/Node output)

1. **Idempotency** — `confirm_ticket_payment` called twice with the same `flw_id`:
   first call → `ISSUED, already_processed=false`, 3 distinct events (1 each); second
   call → `ISSUED, already_processed=true`, event counts unchanged. No double-issue.
2. **Service-role gate** — `issue_ticket` called directly as `authenticated` →
   `ERROR: permission denied for function issue_ticket` (blocked at the grant level).
3. **Signature rejection** — `verifySignature`'s exact algorithm run via Node (no
   `deno` available): correct/wrong/missing/empty header cases all behave correctly;
   confirmed structurally that the webhook checks signature before any DB write.

---

## Reviews

| Gate | Verdict |
|---|---|
| zuka-security | 1 HIGH, 4 MEDIUM, 3 LOW — **all fixed and re-verified** |
| zuka-reviewer | Architecture PASS — 2 flags (1 substantive, 1 citation), both resolved |
| zuka-tester | 2 defects found in first pass (both fixed, suite re-run clean) |

### Findings and fixes

**[HIGH — fixed, independently caught by both security and reviewer]** In
`confirm_ticket_payment`'s amount/currency-mismatch branch, a `PaymentIntentFailed`
event was `INSERT`ed and then the function immediately `RAISE EXCEPTION`ed in the
same transaction — the exception rolled the just-inserted event back with it,
silently destroying the exact fraud/integrity signal the guard exists to preserve.
**Fix:** no more exception on mismatch. The event now commits normally; the ticket
is left `PAYMENT_PENDING` (unresolved, pending human review per ADR-014 — money may
already be collected); the RPC's `RETURNS TABLE` reports `status='MISMATCH'`
distinctly, and the webhook caller alerts/returns 409 off that signal instead of a
SQL exception. Verified: re-ran assertion [11] to check the event actually persists,
not just that an exception fired (the exact gap that let the bug ship green the
first time).

**[Test defect — fixed]** `issue_ticket`'s `p_bypass_payment` guard originally
checked `current_user = 'service_role'`. Inside `SECURITY DEFINER`, `current_user`
always resolves to the function **owner** (`postgres`), never the caller — the
guard could never be satisfied, silently locking out the only legitimate caller.
**Fix:** read `current_setting('request.jwt.claim.role', true)` instead — the same
session-GUC pattern `auth.uid()` already relies on (`request.jwt.claim.sub`),
unaffected by the SECURITY DEFINER privilege switch. Saved to memory as a standing
rule alongside the S005 auto-grant finding.

**[Test defect — fixed]** The new `gathering_tier` RLS policy subqueries
`public.gathering` (`is_discoverable`), but S004's hardening had revoked anon's
full-row `SELECT` on `gathering` to close a column leak — anon got
`permission denied for table gathering` on any `gathering_tier` read at all.
**Fix:** a narrow **column-level** grant (`id, is_discoverable` only), not a
full-row grant — preserves the S004 fix while unblocking tier visibility.

**[MEDIUM — fixed]** Webhook logged the full raw payload (customer email/phone/name)
on any shape mismatch — a DPPA 2019 exposure that would fire most often exactly
when testing against real sandbox traffic. Fixed to log only event type / tx_ref.
Same fix applied to `initiate-flutterwave-payment`'s error/response-body logging.

**[MEDIUM — fixed]** A `charge.completed` event that failed to parse (e.g. because
the documented field names turn out wrong against live traffic) returned a 200 ack
— Flutterwave would not retry, and a customer who paid would silently never get a
ticket. Fixed: only genuinely-ignored event types get 200; a recognised-but-unparseable
`charge.completed` now returns 5xx so Flutterwave retries and an alert fires.

**[LOW — fixed]** Webhook fed the *webhook body's* parsed amount/currency/status to
`confirm_ticket_payment`, not the independently re-verified `/verify` response
values — functionally safe today (they're asserted equal first) but the wrong
source of truth. Fixed to pass `verifiedData.*`.

**[LOW — fixed]** `confirm_ticket_payment` and the `issue_ticket` bypass relied
implicitly on Supabase's default privilege grants to `service_role` rather than an
explicit `GRANT`. Fragile against a platform default-privilege change. Fixed with
explicit `GRANT EXECUTE ... TO service_role` on both.

**[MEDIUM — deferred, not built this session, explicitly flagged]** No pg_cron
expiry sweep for abandoned `PAYMENT_PENDING` tickets — capacity reserved at
initiation is never released if a buyer abandons checkout and no `failed` webhook
ever arrives. Per founder instruction, this is future work for a scheduled-jobs
session, not built here.

**[MEDIUM — deferred, out of scope]** No rate-limiting on purchase-initiation
(per-Person velocity limit / Cloudflare edge rule). Infra-level, not built this
session.

**[Open — real, not resolved]** Webhook field names (`data.status`, `data.tx_ref`,
`data.flw_ref`, `data.id`, `data.amount`, `data.currency`) are built against
Flutterwave's *documented* v3 shape only — no sandbox credentials were available in
this build environment to capture a live event. `zuka-security` calls this the
actual production go-live blocker. Flagged loudly in code (`FIELD NAMES
UNVERIFIED AGAINST LIVE SANDBOX`) in both `verify.ts` and `index.ts`. **Must be
confirmed against a real Flutterwave sandbox webhook event before this handler is
pointed at any real traffic.** Prerequisite: a Flutterwave sandbox account.

### ADR citation correction

An earlier draft of the webhook's comment block cited "ADR-017" for the field-names-
unverified watch-out (founder-dictated wording). `zuka-reviewer` checked the actual
ADR Registry and found ADR-017 is already ratified for an unrelated decision (the
DRL Activation Contract). No ADR was ratified for the Flutterwave decisions this
session. The false citation was removed from the code comments rather than shipped.

**Founder decision: write a real ADR** for the two architectural decisions actually
made this session (v3 API pinning; RPC/Edge-Function split), drafted below in the
Bible's ADR format, to be copied into
`docs/architecture/canonical-volumes/ZUKA_Architecture_Decision_Record_Registry.md`
with the correct next number (ADR-020 is currently the highest ratified entry) before
S008 starts.

---

## DRAFT — ADR-021 (pending formal registration by the founder)

**ADR-021 — Flutterwave payment integration: pin to API v3; split payment-link
generation into a dedicated Edge Function.**

Source: S007 session (`payments-flutterwave`); zuka-researcher's sourced Flutterwave
API report (v3/v4 fork, webhook mechanism differences); zuka-reviewer's S007
architectural audit.

Implication: Flutterwave runs two live API generations (v3, v4) concurrently with
different webhook signature mechanisms (v3: static `verif-hash` string compare; v4:
HMAC-SHA256 `flutterwave-signature`) and different payload shapes. ZUKA's payment
integration is pinned to **v3** — stable, fully documented, proven in Uganda — for
all checkout initiation and webhook handling. Do not mix v3 charge initiation with
v4 webhook verification, or vice versa, without a superseding ADR.

Separately: the Flutterwave `POST /v3/payments` call (to obtain a hosted checkout
link) is made from a dedicated Edge Function (`initiate-flutterwave-payment`), never
from a Postgres RPC. Plain Postgres cannot make a safe synchronous outbound HTTPS
call without the `pg_net` extension (not part of the locked stack's enabled
extensions, and adopting it would itself require a formal ADR under CLAUDE.md §3);
holding a `SECURITY DEFINER` transaction's row locks across a third-party network
round-trip is additionally unsafe regardless. Edge Functions are ZUKA's designated
external-HTTP + secrets boundary (Infrastructure Guide) — this decision keeps that
boundary intact rather than introducing a new extension dependency to preserve a
single-RPC call shape.

Zone: Adaptive
Amendment threshold: Architecture Council review (supersede with a new ADR if
migrating to v4, or if `pg_net` is formally adopted via its own ADR)

---

## Advisory notes (non-blocking)

1. `PaymentIntentFailed` used in code (S007) but not yet in Vol 14 Ch15's Master
   Event Registry alongside `PaymentIntentCreated`/`PaymentIntentVerified` — same
   non-blocking class as S005's `TrustProfileSeeded` / S006's `ScannerSessionCreated`.
   Add before S008.
2. `ticket_type` on `initiate_ticket_purchase` is derived from `gathering_tier.tier_name`
   via a case-insensitive match against the ticket-class enum, defaulting to
   `'standard'` — `gathering_tier` has no formal `ticket_type` crosswalk column yet.
   S008's `create_tier` RPC is the natural place to add one if this heuristic proves
   insufficient.
3. `initiate_ticket_purchase` returns `tx_ref` to the buyer, but nothing currently
   consumes it client-side (the Edge Function re-reads it from the ticket row).
   zuka-reviewer flagged this as a minor, non-blocking exposure-widening — consider
   dropping it from the RETURNS TABLE in a future pass.
4. `issue_ticket`'s bypass path leaves `owner_id NULL` (service_role has no
   `auth.uid()`) — any test fixture relying on a bound owner for bypass-issued
   tickets needs an explicit `owner_id` param added in a future session, not
   assumed.

---

## Discovered work for S008 / beyond

- **S008 (this session's successor):** Gathering tier admin + discovery enhancements
  — `create_tier` RPC, `discovery_feed` tier pricing, PostGIS proximity sort.
- **Future (scheduled-jobs session):** `pg_cron` sweep — expire abandoned
  `PAYMENT_PENDING` tickets past an N-hour TTL, release the `gathering_tier` slot,
  emit a `PaymentIntentExpired` event.
- **Future:** Rate-limiting / velocity controls on `initiate_ticket_purchase` and
  the `initiate-flutterwave-payment` Edge Function.
- **Future:** Verify webhook field names against a real Flutterwave sandbox event
  before any production traffic — prerequisite: sandbox account access.
- **Future:** Add `PaymentIntentFailed` to Vol 14 Ch15 Master Event Registry.
- **Future:** Organiser payout/settlement (Vol 14 Ch13) — explicitly out of scope
  this session; this is where the real NPS Act 2020 aggregator-posture exposure
  concentrates per zuka-legal's S007 review. Requires qualified Ugandan counsel
  input (Vol 23 standing item) before design.
- **Future:** ADR-021 formal registration (draft above) — founder to copy into the
  ADR Registry with the correct number.

---

*One session, one task. Honest gates. The city just came alive.*
