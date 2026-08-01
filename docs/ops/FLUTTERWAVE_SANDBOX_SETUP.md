# Flutterwave Sandbox — acquisition & wiring runbook

```
Status:   ACTIVE runbook (founder-executed; steps 1–2 cannot be done by an agent)
Created:  2026-07-25
Target:   zuka-staging (project ref `iixtyhipzmusuguwgraw`, eu-west-2) — NOT local, NOT prod
Scope:    TEST MODE ONLY. No real money moves. This runbook does not touch the
          counsel gate: `FeatureFlags.paidTicketingEnabled` stays `false` in the
          shipped client regardless of anything here.
```

## Why this exists

Three pieces of already-built work are blocked on the absence of a Flutterwave
sandbox, and no amount of local testing can unblock them:

| Blocked | Why only a sandbox closes it |
|---|---|
| `vendor-fee-direct-stk-activation` (VS-4) | backlog row states it outright: "CANNOT build safely without a Flutterwave SANDBOX". Arms the dormant `payment_verified` promotion — the only non-forgeable anti-dodge signal |
| `vendor-bundled-webhook-branch` (VS-2b) | needs a verified `ZKA-BND-` webhook round-trip against real Flutterwave payloads |
| webhook field-shape flag | `flutterwave-webhook/index.ts` carries a standing **FIELD NAMES UNVERIFIED** flag; `parseChargeCompletedPayload` is written against *documented* shape, never an observed one. S033 / `CONCEPT_NotificationPipeline` both defer to "a real sandbox transaction" |

Deno is **not installed on this machine** and CI runs no Deno tests, so every
Edge Function in the payment path is currently executed by *nothing*. A sandbox
is the first environment in which this code has ever run.

**2026-08-01:** every open question this runbook raises (v3-vs-v4 account
provisioning, KYC-gating of test keys, which webhook signature scheme arrives)
is now tracked as a numbered ask in `docs/ops/FLUTTERWAVE_QUESTION_PACK.md` —
that pack is the single outreach artifact; send the questions from there and
record Flutterwave's written answers there, not just inline in this runbook.

## Step 1 — Get the account and test keys (FOUNDER ONLY)

An agent cannot do this: it needs your identity and business details.

1. Sign up / sign in at the Flutterwave dashboard.
2. Flip the dashboard's **test/live toggle** (top right) to **test mode**.
3. **Settings → API Keys** (Developers section) → copy the test keys. Test
   credentials are prefixed `FLWPUBK_TEST-` / `FLWSECK_TEST-`.
4. ZUKA only ever needs the **secret** key server-side. The public key is not
   used by this integration (checkout is initiated server-to-server, not by the
   client) — do not put any Flutterwave key in the Flutter app.

**Expected but unconfirmed:** test keys are normally issued on signup without
full business verification (KYC gates *live* keys). If Flutterwave demands
verification before releasing test keys, that becomes a founder/KYC task and
this runbook stalls at step 1 — record it in the backlog row rather than
working around it. (Tracked as question **A2** in `FLUTTERWAVE_QUESTION_PACK.md`.)

## ⚠️ Step 1b — WHICH API VERSION DID YOUR ACCOUNT ISSUE?

**Observed 2026-07-26:** a newly created account offered only **Client ID,
Client Secret, and Encryption Key** — those are **v4** credentials. No
`FLWSECK_TEST-` static key was on offer.

**This entire codebase is v3.** The difference is not cosmetic:

| | v3 (what ZUKA implements) | v4 (what the new account issued) |
|---|---|---|
| Auth | static `Authorization: Bearer FLWSECK_TEST-…` | OAuth 2.0 client-credentials → bearer token, **600s expiry** |
| Token endpoint | none | `https://idp.flutterwave.com/realms/flutterwave/protocol/openid-connect/token` |
| Charge | `POST api.flutterwave.com/v3/payments` | different path + payload shape |
| Verify | `GET /v3/transactions/{id}/verify` | different |
| Webhook | `verif-hash`, plain string compare | `flutterwave-signature`, HMAC-SHA256 |
| Encryption key | unused | encrypts card payloads (direct charge) |

That last row resolves the earlier `verif-hash` vs `flutterwave-signature`
question in the *worse* direction: on v4 it is HMAC, which `verify.ts` does not
implement.

**Before anything else, check the dashboard for a legacy/v3 API-keys section or
an API-version toggle.** The answer picks one of two very different paths.
(This is question **A1** in `FLUTTERWAVE_QUESTION_PACK.md` — send it to support
in writing rather than relying only on dashboard poking.)

- **Path A — the account can also issue v3 keys.** Use them. Zero code change;
  every step below works as written. Strongly preferred.
- **Path B — v4 only.** ZUKA's Flutterwave integration then needs a **v4
  migration** before any sandbox transaction is possible at all: OAuth token
  fetch + cache (600s TTL, refresh before expiry), rewritten charge and verify
  calls, and an HMAC branch in `verify.ts`. Money-path work requiring
  zuka-security — not a config change. Backlog: `flutterwave-v4-migration-oauth`.

### Path B was confirmed 2026-07-26 — and the research says DO NOT migrate yet

Three findings, in descending order of decisiveness:

1. **v4 has no hosted checkout.** Flutterwave's own engineering blog, answering
   this exact question: *"v4 Checkout that supports payment link and hosted
   collection is still in work. Coming out very soon. Please use the APIs
   instead."* ZUKA's `initiate-flutterwave-payment` exists to return
   `data.link` — a hosted page opened in the **external browser** per ADR-034
   §7.2, because entering a MoMo PIN inside ZUKA's own chrome is the phishing
   surface the project refuses to normalise. **v4 cannot express that flow
   today.**
2. **v4 is public beta.** Migrating the money path onto a beta API, pre-launch,
   is a poor trade — especially when the paid flag is counsel-gated anyway and
   nothing is shipping on it this quarter.
3. **v3 is explicitly not going away.** *"There are currently no plans to
   deprecate v3, and you can continue using it without interruption."*

**Therefore the recommended action is to fix the ACCOUNT, not the code.** The v4
announcement references a dashboard button *"Switch to v4 Live API Keys"*, which
implies accounts carry both key sets with v4 as opt-in — so a v4-only view is
anomalous and probably resolvable. Ask Flutterwave Uganda support
(**+256 31 5100400**) whether this account can issue v3 keys, mentioning that
signup was initially entered through a Nigeria-scoped funnel.

**What v4 would look like when it IS the right move** (keep for later): mobile
money becomes a **direct charge** — `POST /payment-methods` with
`type: mobile_money`, `country_code: "256"`, `network: MTN|AIRTEL`,
`phone_number` — returning `next_action: payment_instruction` for the customer
to approve on their handset. Two notes for whoever picks this up: (a) the PIN is
then entered in the **telco's own prompt**, which is arguably a *stronger*
anti-phishing story than a hosted web page; and (b) this is precisely the direct
STK that **VS-4** needs to arm `payment_verified`. So a future v4 migration and
VS-4 should be planned as one piece of work, not two.

Do **not** paste a v4 Client Secret into `FLW_SECRET_KEY` as a workaround. The
code would send it as a v3 static bearer token, every call would fail auth, and
it would read as a credentials problem rather than a version problem.

## Step 2 — Invent and record the webhook secret hash (FOUNDER ONLY)

`verif-hash` is **not** an HMAC — Flutterwave echoes back verbatim whatever
static string you set in the dashboard, and `verify.ts` does a constant-time
string compare. So:

1. Generate a long random string (e.g. `openssl rand -hex 32`).
2. Dashboard → **Settings → Webhooks** → paste it as the secret hash.
3. Set the webhook URL to:
   `https://iixtyhipzmusuguwgraw.supabase.co/functions/v1/flutterwave-webhook`
   (`verify_jwt = false` is already set for this function in `config.toml` —
   Flutterwave cannot present a Supabase JWT, so auth is the hash alone.)
4. Keep the string only in the dashboard and in Supabase secrets. It must never
   reach the repo, a commit, or a log line.

## Step 3 — Wire the secrets into zuka-staging

```bash
supabase secrets set \
  FLW_SECRET_KEY='FLWSECK_TEST-...' \
  FLW_SECRET_HASH='<the string from step 2>' \
  FLW_CHECKOUT_REDIRECT_URL='https://zukaapp.com/checkout/return' \
  --project-ref iixtyhipzmusuguwgraw
```

`SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are injected by the platform —
do not set them by hand.

> **Resolved 2026-07-26 (founder-directed):** `initiate-flutterwave-payment`
> previously defaulted `FLW_CHECKOUT_REDIRECT_URL` to
> `https://zuka.app/checkout/return` and built its fallback customer email at
> `@zuka.app` — a domain ZUKA has never owned. Both now name `zukaapp.com`.
> Setting the secret explicitly (as above) is still preferred; the default is a
> safety net, not the configuration.

## Step 4 — Deploy the two functions to staging

```bash
supabase functions deploy flutterwave-webhook --project-ref iixtyhipzmusuguwgraw
supabase functions deploy initiate-flutterwave-payment --project-ref iixtyhipzmusuguwgraw
```

## Step 5 — The first sandbox transaction (the whole point)

In test mode, Ugandan mobile-money charges **auto-authorise after a few seconds**
and then fire the webhook — no phone or SIM needed. Drive one purchase end to
end and capture the results:

1. Create a paid Gathering + tier on staging; call `initiate_ticket_purchase`
   to mint a `PAYMENT_PENDING` ticket with a `tx_ref`.
2. Call `initiate-flutterwave-payment`; open the returned `data.link`.
3. Pay with test mobile money (MTN or AIRTEL, UGX).
4. **Capture the raw `charge.completed` webhook body** (from the function logs —
   redact PII before it goes anywhere near the repo).

### ⚠️ Check this FIRST — which signature scheme actually arrives

Flutterwave documents **two** webhook verification mechanisms tied to the same
dashboard secret hash:

| Header | Value | Our support |
|---|---|---|
| `verif-hash` | the secret hash echoed back **verbatim** — plain string compare | **implemented** (`verify.ts`, constant-time compare) |
| `flutterwave-signature` | **HMAC-SHA256(secretHash, rawBody)**, base64 | **not implemented** |

`verify.ts` deliberately implements only the first (an S007 decision, documented
in its header as "v3 = static hash, HMAC is the v4 mechanism"). Current
Flutterwave docs describe the HMAC/`flutterwave-signature` form prominently, so
**which header a newly-created 2026 test account actually sends is unverified.**
(Tracked as question **B1** in `FLUTTERWAVE_QUESTION_PACK.md` — ask in writing;
the first webhook's logged headers will also answer this empirically.)

If only `flutterwave-signature` arrives, every webhook is rejected 401 and no
payment ever confirms. That is a **fail-closed** failure — loud and safe, not a
silent mis-credit — but it blocks the whole flow until `verifySignature` gains an
HMAC branch. `index.ts` already reads the raw body before parsing, so adding one
is small. **Log the full set of received headers on the first webhook and decide
from evidence.** Note the HMAC form is the stronger of the two: a static
`verif-hash` is effectively a bearer token, replayable by anyone who observes it.

### What that one transaction must prove

- [ ] a recognised signature header arrives and verifies (see the check above)
- [ ] the `charge.completed` body **matches `parseChargeCompletedPayload`'s
      expected shape**. If it 500s with "did not match the expected field shape",
      that is the UNVERIFIED flag firing exactly as designed — fix the parser
      against the observed body, then re-run
- [ ] the server-side `/v3/transactions/{id}/verify` re-check returns the shape
      the code expects
- [ ] `confirm_ticket_payment` applies **once**; a replayed webhook is idempotent
      and does not double-issue
- [ ] amount + currency equality holds (UGX, integer minor units)

Only when all five are ticked should the UNVERIFIED flag be struck from
`flutterwave-webhook/index.ts` and `CONCEPT_NotificationPipeline`.

## Known defects this runbook is working around

1. **`zuka.app` on the unmerged branches.** Fixed on `main`, but the same two
   references still exist in every live worktree's copy of
   `initiate-flutterwave-payment/index.ts` (F038, S079, S081, VS-1/2/3/integ)
   — and **`initiate-vendor-fee-payment/index.ts` on VS-2 and VS-integ carries
   the identical defect** (its own redirect default + synthetic email), which
   `main` cannot fix because the function only exists on those branches. Any of
   those branches merging without a rebase **reintroduces `zuka.app` into the
   money path.** Re-check after each VS merge.
2. **Nothing here is covered by an automated test.** Deno is absent locally and
   CI runs no Deno tests (`ci-runs-no-deno-tests-github`). The step-5 checklist
   is a manual substitute for a test suite, not an equal to one.

## What this does NOT unblock

- **Paid ticketing going live.** `paidTicketingEnabled` is a counsel gate, not a
  technical one. A working sandbox does not move it.
- **ADR-026 Alt-A subaccount split** (S084) — still unbuilt and separately
  gated. Sandbox charges therefore route to ZUKA's own test account, which is
  fine in *test* mode but is exactly the aggregator posture that must not ship.
- The VS stack's **counsel clearance** (`vendor-settlement-counsel-dppa-clearance`).

## Sources

- `docs/ops/FLUTTERWAVE_QUESTION_PACK.md` — consolidated outreach questions (A1, A2, B1 trace back to this runbook)
- [Flutterwave live and test environments](https://flutterwave.com/mu/support/integrations/flutterwave-live-and-test-environments)
- [Getting your API keys](https://flutterwave.com/us/support/my-account/getting-your-api-keys)
- [Uganda Mobile Money (v3)](https://developer.flutterwave.com/v3.0/docs/uganda)
- [Flutterwave API docs](https://developer.flutterwave.com/) — v3 remains current; no announced deprecation
