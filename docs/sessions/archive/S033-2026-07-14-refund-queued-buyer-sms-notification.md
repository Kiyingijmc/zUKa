---
session_id:    "S033"
date:          "2026-07-14"            # authored; run when the founder promotes it
slug:          "refund-queued-buyer-sms-notification"
parent_session: "RS032"                # RS032 recommended it; the design pass +
                                       # docs/concepts/CONCEPT_NotificationPipeline.md
                                       # (2026-07-14, researcher+legal+designer) is the source
status:        "DONE"
task_domain:   "payment_rails"         # NOT money-moving, but PSP-PII + DPPA + the refund
                                       # flow + a new external integration →
                                       # zuka-security + zuka-legal LEAD (plan AND diff)
touches_money: false                   # routes a NOTICE, not money (ADR-014; wallet frozen;
                                       # funds stay at the PSP). Reads payment context (phone).
touches_trust_or_identity: false
drl_impact:    "none"                  # DRL-0 operational notice; no scoring, no intelligence
touches_dormant_capability: "none"     # builds the PIPE (one event → one SMS), NOT a
                                       # notification framework (that stays dormant — §8 seam)
model_intent:  "opus-4.8"              # first async pipeline + first external SMS integration
                                       # + buyer PII from the PSP; gated
next_prompt_mode: "founder-directed"
---

# ZUKA — Session S033 · close the REFUND_QUEUED → buyer loop (SMS-first)

> Paste into a fresh session. **One vertical slice: one event (`PaidTicketRefundQueued`)
> → one SMS to the buyer.** This is ZUKA's FIRST async-notification pipeline AND first
> external SMS integration — bigger than the recent byte-minimal money guards, so the
> plan-gate leads and the reality-checker rules scope before code.
> **§0:** Load `docs/sessions/_CONTEXT_CAPSULE.md`, then the design source
> **`docs/concepts/CONCEPT_NotificationPipeline.md`** (the synthesized architecture +
> legal rulings + copy — this session BUILDS its MVP cut-line §9), then
> `docs/session-reviews/RS032.md` (why this is the recommended build, and RS032-F5's
> rule: **carries/claims cite `file:line` or are tagged UNVERIFIED**).
> **WORKTREE (mandatory, _TEMPLATE §1a):** `git worktree add .claude/worktrees/S033
> -b session/S033`; ff-only merge back at the gate.
> **GATES (payment_rails routing — PSP-PII + DPPA + external integration):**
> `zuka-security` and `zuka-legal` review the PLAN before code and the DIFF before
> merge — both, mandatory. `zuka-reality-checker` rules the scope-split (Q1) at the
> plan gate. No money moves; this only ROUTES a NOTICE of an already-committed refund.

## FOUNDER RULINGS ALREADY PINNED (2026-07-14 — do not re-litigate)
- **Window N = "within 5 business days"** (the copy input; honest worst-case, ADR-014
  human execution). The copy states this literally.
- **Sender ID = `ZUKA`** (registered alphanumeric via Africa's Talking). NOTE: Uganda
  Sender-ID registration has real lead time — **the pipeline is BUILT + TESTED against
  the AT sandbox / a stubbed sender this session; LIVE production send waits on the
  approved `ZUKA` Sender ID** (a go-live gate, not a build blocker). Keep the in-copy
  `ZUKA:` prefix until the Sender ID is live and trusted.

## 1 · PREFLIGHT
- Worktree entered; DB reachable (capsule env; warm-up `SELECT 1` first — cold psql
  hangs ~2 min on this box). `supabase start --ignore-health-check` if the stack is down.
- **Ground truth (read the LIVE artifacts, don't recall):**
  - **Emitter (untouched money code — DO NOT modify):** `PaidTicketRefundQueued` fires
    from `confirm_ticket_payment` at two sites — in-flight terminal
    (`20260714090000_fn_confirm_ticket_payment_inflight_gathering_terminal_guard.sql:500-513`)
    and EXPIRED-recovery (`:375-392`). Payload carries `ticket_id, ticket_ref,
    gathering_id, owner_id, tier_id, tx_ref, flw_transaction_id, amount_ugx, currency,
    queued_at, reason` (four `reason` values). This session **only READS** this event.
  - **Verify-by-reference precedent (reuse this exact pattern):** the webhook calls
    `GET https://api.flutterwave.com/v3/transactions/{flw_transaction_id}/verify` with
    `Authorization: Bearer FLW_SECRET_KEY` and reads `verifyJson.data`
    (`supabase/functions/flutterwave-webhook/index.ts:116-127`). The buyer phone is
    `data.customer.phone_number` — **PLAUSIBLE field name; CONFIRM against a real AT/FLW
    sandbox transaction before relying** (inherits the webhook's own "field names
    unverified" caveat, `index.ts:5-11`). Resolve it at send, pass to AT, **discard** —
    never persist it (legal HIGH; PII-by-reference, `CONCEPT_EventStore_PII_Erasure.md`).
  - **No phone on the Person row** (`20260710090000_fn_register_person.sql:54-56`);
    `auth.users.phone` is OTP-optional and unreliable (`initiate-flutterwave-payment/index.ts:113-118`).
    The Flutterwave `customer.phone_number` is the only reachable target — cite these lines.
  - **Amount unit — CONFIRMED, do not re-litigate:** `amount_ugx` is **BIGINT integer
    MINOR UGX units** (`ticket.sql:9`, `gathering_tier.sql:28`; SOUL.md/NPS-Act
    invariant). The SMS renderer **÷100** for display (`UGX 20,000`). A raw print is
    100× wrong. Confirm the multiplier against a real transaction in a test.
  - `pgmq` + `pg_cron` enabled (`20260630120000_enable_extensions.sql:24,31`); no
    notification pipeline exists yet — this builds the first.
- Suite numbering: re-derive at runtime (`tests/README.md` provenance table is authority);
  add a **new** suite for the pipeline (not an `s027` extension — different capability).

## 2 · THE ONE TASK — build the REFUND_QUEUED → buyer SMS pipeline (MVP cut-line, CONCEPT §9)

**Plan-gate first (money-adjacent — state a recommendation per item, then WAIT for the
founder's ruling; nothing is built before the ruling):**

1. **Scope split (reality-checker rules this).** The MVP vertical is: `notification_dispatch`
   table (+RLS) · `pgmq` queue · `pg_cron` drain · Edge Function `send-sms` · copy · tests.
   **Recommend: ONE session** — it is a single coherent vertical (one event → one SMS), and a
   DB-only half sends zero SMS (infra ahead of outcome). If `zuka-reality-checker` judges it
   too large at plan time, the clean split is **S033 = DB drain + dispatch state machine +
   a STUBBED consumer proving enqueue/dedupe end-to-end** then **S033B = the `send-sms` Edge
   Function + Africa's Talking + phone-by-reference**. Rule: one session, or split.

2. **SMS grain (the one real design ruling left).** A single terminal Gathering can queue
   many refunds for the same `owner_id`. **Recommend: coalesce per (buyer × gathering)** —
   one SMS with aggregated `{total_amount}` + `{count}` — because retrofitting the grain
   later is costly and per-ticket SMS to one phone reads as broken + burns segments/cost.
   Trade-off: coalescing adds grouping logic to the cron claim (group un-dispatched events by
   `(owner_id, gathering_id)`; the dedupe key becomes the group, not the single event). If the
   reality-checker finds this balloons Q1, the fallback is per-ticket now + coalescing as a
   fast-follow. Rule: coalesce per (buyer × gathering), or per-ticket MVP.

3. **Dedupe / delivery model.** **Recommend as designed (CONCEPT §2):** `notification_dispatch`
   keyed `UNIQUE` on the dispatch grain (Q2), cron claims via `INSERT … ON CONFLICT DO
   NOTHING`, `pgmq` visibility-timeout gives at-least-once, the consumer guards
   `PENDING→SENDING→SENT` so a redelivery finding `SENT` acks + skips. At-least-once with a
   strong dedupe (AT has no idempotency key) — a rare duplicate *notice* is cosmetic, never a
   money/trust defect, never silent. Confirm.

4. **Deferrals — confirm OUT of scope for S033 (CONCEPT §9):** the DLR callback Edge Function
   (`SENT→DELIVERED`), the confirmation-on-execution SMS, a `RefundNotificationSent`
   provenance event, and localization (English-only MVP). **Recommend: all deferred to a
   S034 candidate.** Dispatch stops at `SENT`; the passive `my_tickets` surface covers any
   gap (it is the system of record — SMS is a courtesy accelerator). Confirm.

5. **PII / DPPA posture (legal — confirm, do not weaken).** Phone resolved just-in-time from
   the PSP, passed to AT, **never persisted** to any ZUKA table; `notification_dispatch` has
   **no phone column** (stores the non-PII `at_message_id` correlator only). The refund SMS is
   **transactional** (`consent_data_processing`, not marketing) → **zero cross-sell** in the
   copy; **no STOP opt-out**. The null-owner / no-consent path is lawful on the transactional
   basis (gate the send on "an executed refund is owed on this tx", not the app consent flag).
   Confirm. (The human-executor access-log obligation binds the SEPARATE manual-refund tool,
   NOT this automated path — CONCEPT §6 — so it is out of scope here.)

**Once ruled, exact scope (MVP cut-line):**
1. **Migration(s), forward-only:**
   - `public.notification_dispatch` — dispatch ledger + dedupe. Columns: `id`,
     the dispatch-grain UNIQUE key (per Q2), `ticket_id`/`owner_id`/`gathering_id`,
     `event_type`, `template_key`, `channel DEFAULT 'sms'`, `state`, `attempt_count`,
     `at_message_id`, `last_attempt_at`, `created_at`. **No phone column.** **RLS: deny all
     client roles** (service_role/ops only — raw dispatch state is not a client surface;
     prove `anon`/`authenticated` denied, trap-1 + the RLS-coverage guard).
   - `pgmq` queue `notify_sms` (carries `domain_event_id`/group key only — no PII).
   - `pg_cron` job `drain_notification_dispatch` (`* * * * *`, `LIMIT N`/tick — state the cap;
     smoke-test the scheduled command actually resolves per _TEMPLATE §4a cron guard, RS029).
   - The cron drain fn: scan `domain_events` for un-dispatched `PaidTicketRefundQueued`
     (allowlist of event types **seeded with exactly one value** — the §8 reuse seam, NOT a
     framework), claim via `ON CONFLICT DO NOTHING`, enqueue to `pgmq`. Events READ-only; the
     money function and `domain_events` are **untouched** (ADR-015).
2. **Edge Function `supabase/functions/send-sms/`** — `pgmq` consumer: read → resolve phone
   by reference (FLW verify, reuse `flutterwave-webhook` pattern) → render copy (÷100 amount,
   N="within 5 business days", Sender `ZUKA`, GSM-7 ~1 segment, CONCEPT §5) → `POST
   https://api.africastalking.com/version1/messaging` → update `notification_dispatch` state
   → `pgmq.delete` on success. Secrets `AT_API_KEY`/`AT_USERNAME`/`AT_SENDER_ID` in **Edge
   secrets only** (never DB/repo — mirror the `FLW_SECRET_KEY` boundary). `verify_jwt` N/A
   (cron/internal-invoked, not a public client). No-phone → `NO_PHONE` terminal (no retry);
   AT failure → backoff to a `DEAD` cap + a Sentry alert.
3. **Tests (new suite, hard-fail `RAISE EXCEPTION` / Deno asserts — cite traps by NAME):**
   · cron claims a `PaidTicketRefundQueued` event exactly once (`ON CONFLICT` dedupe: a
     re-scan enqueues nothing) · `PENDING→SENDING→SENT` guard prevents a double-send on
     redelivery · **no-phone** branch → `NO_PHONE`, no crash, passive surface intact ·
     coalescing per Q2 (N tickets for one buyer×gathering → ONE dispatch/SMS, aggregated
     amount read back) · **amount ÷100 display** proven against a known minor-unit value ·
     **PII-never-stored**: assert `notification_dispatch` and `domain_events` contain no phone
     after a full run · RLS: `anon`/`authenticated` cannot read `notification_dispatch` ·
     the Edge Function unit-tested against a **stubbed AT + stubbed FLW verify** (no live
     external call in CI) · `fn_drift_guard` still green (S032's standing guard) · full sweep
     green (state the file count, not an S-range — R017-F1).

**OUT of scope:** any money movement / auto-refund (ADR-014 — human executes at the PSP) ·
the DLR callback function, confirmation-on-execution SMS, `RefundNotificationSent` event,
localization (all S034 candidates) · the human manual-refund tool + its executor access-log
(separate go-live workstream — CONCEPT §6) · a notification framework / preferences /
quiet-hours / multi-channel router (dormant — three-axis; build only the pipe + the thin
`template_key`/allowlist seam) · touching `confirm_ticket_payment`, `domain_events`, `ticket`,
or `person` (the pipeline is a pure downstream consumer) · the operational go-live carries
(named refund-queue owner · queue-depth alert threshold — founder decisions; restate, build
none, though DO wire a Sentry alert on the `DEAD`/backlog path).

## 3 · EXECUTION RULES
Worktree + explicit-path staging (concurrent sessions active — re-check HEAD before merge; a
plain `commit`/`--amend` sweeps other sessions' staged files — the S030/S031 incident).
Forward-only migrations. Events LAST, no side-effect inside the money tx (this session adds
NONE to it — the drain is a separate cron path). Grants: `notification_dispatch` and any new
fn get REVOKE PUBLIC/anon/authenticated + the minimal GRANT (trap 1); prove effective ACL via
`has_function_privilege`/RLS test, never infer. Secrets never touch the DB or repo.
`zuka-backend` builds (DB drain + Edge Function); `zuka-security` + `zuka-legal` lead the
gates (plan AND diff — PSP-PII, DPPA, external integration, secrets hygiene);
`zuka-tester` (the new suite + sweep); `zuka-reviewer` (ADR-015 money-fn-untouched,
forward-only, RLS coverage, PII-never-stored); `zuka-reality-checker` (rules Q1 scope-split;
the OUT-of-scope line is the creep boundary — this is the session most at risk of ballooning).

## 4 · DoD
- [ ] Plan-gate ruled (scope-split · SMS grain · dedupe model · deferrals · PII/DPPA posture)
      + founder-confirmed BEFORE code; `zuka-reality-checker` signed off on Q1
- [ ] Pipeline live: `notification_dispatch` (+RLS, no phone col) · `notify_sms` pgmq queue ·
      `drain_notification_dispatch` pg_cron (command smoke-tested, resolves) · `send-sms` Edge
      Function; `confirm_ticket_payment`/`domain_events`/`ticket`/`person` byte-untouched
- [ ] Phone resolved just-in-time from FLW `data.customer.phone_number` (field CONFIRMED vs a
      real sandbox tx) and **never persisted**; proven by a test asserting no phone in any row
- [ ] Copy correct: N="within 5 business days", Sender `ZUKA`, amount **÷100** display,
      GSM-7 ~1 segment, zero cross-sell, no STOP; coalescing per the Q2 ruling
- [ ] New test suite green (dedupe · double-send guard · no-phone · coalescing · amount ÷100 ·
      PII-never-stored · RLS deny · AT/FLW stubbed) + `fn_drift_guard` green + full sweep green
      (state the file count) — traps cited by NAME (RS032-F5)
- [ ] `zuka-security` + `zuka-legal` sign-offs recorded in-session (plan AND diff)
- [ ] Secrets `AT_*` documented as Edge-secret-only (never DB/repo); live send gated on the
      approved `ZUKA` Sender ID (go-live note, not a build blocker)
- [ ] Any carry naming an unbuilt gap cites `file:line` or is tagged UNVERIFIED (RS032-F5)
- [ ] Finalized: DONE + `archive/S033-*.md` + `_INDEX` row in ONE commit (§4a(d)); **record
      the FINAL `main` commit SHAs** (not worktree SHAs) + verify each reachable
      (`git merge-base --is-ancestor <sha> main`) — RS032-F1; worktree merged ff-only,
      explicit-path commits, no AI trailer

## 5 · CLOSE
Fill DoD → 4-line summary (the pipeline built, the money fn untouched, phone-by-reference /
PII-never-stored, what the buyer now receives, what deferred to S034) → founder confirms DONE
→ **stop** (founder-directed next). Hand-off per template §7 incl. `context: <model> · <~%
window> · escalations: <n>`. Update `CONCEPT_NotificationPipeline.md` status Proposed→Building
→Shipped as it lands, and disposition the concept's founder-decision table (which were built).

---

## FINALIZE (2026-07-14) — DONE

**Shipped:** ZUKA's first async-notification pipeline (`PaidTicketRefundQueued` → coalesced
buyer SMS). 4 forward-only migrations (`notification_dispatch` deny-all ledger · `notify_sms`
pgmq queue trap-1-locked · `fn_notification_pipeline` drain+claim+mark fns · two `pg_cron`
jobs) + the hardened `send-sms` Edge Function (service_role caller-auth · untrusted-input
re-validation · phone-by-reference never stored · zero-PII logs) + `s028` (18 hard-fail
assertions) + `config.toml`. **Money function untouched** (ADR-015; `confirm_ticket_payment`
md5 unchanged). Pipeline cannot send until Vault secrets are seeded.

**Gates:** plan-stage `zuka-security`+`zuka-legal` PASS-WITH-FIXES/CONDITIONS (folded in);
diff-stage five gates — security PASS-WITH-FIXES (0 Crit/0 High), legal PASS, reviewer PASS,
reality-checker IN-SCOPE, tester CONCERNS→remediated. All findings fixed or carried; s028
independently re-run 18/18 by the finalizer. Full report: `docs/session-reviews/RS033.md`.

**Founder ruling (2026-07-14):** straggler refund = one SMS per grain, not re-notified
(documented + pinned s028[18]).

**Final SHAs (main):** `1a04049` (ff-merge of `ef6aa1c`→`fb9dc78`→`1a04049`) + the finalize
commit. Worktree merged ff-only, explicit-path, no AI trailer.

**Go-live carries** (block first LIVE send, not merge): `deno test send-sms/` · 2 counsel
gates · FLW phone-field sandbox check · Vault secrets + `ZUKA` Sender ID · Sentry
context-off · refund-queue owner + queue-depth alert.

**Deferred → S034:** DLR callback · confirmation-on-execution SMS · `RefundNotificationSent`
event · localization.
