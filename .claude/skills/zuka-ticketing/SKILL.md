---
name: zuka-ticketing
description: >
  Use for ZUKA ticketing and commerce work — the ticket state machine, tiers
  and pricing, the Go Live path, purchase and issuance, expiry sweeps, gift
  and free tickets, transfers, and resale. Carries the three sacred MVP proofs
  that ticketing must never regress, the real RPC surface, and which
  capabilities are specified-but-unbuilt (transfers) versus shipped. Triggers:
  "ticket", "tier", "go live", "capacity", "issue", "purchase", "gift ticket",
  "transfer", "resale", "sold out".
---

# ZUKA Ticketing

**Authority:** Vol 14 (Ticketing & Commerce) · ADR-015 · ADR-027 (hard scope
gate) · CLAUDE.md §4 (locked terminology) + §5 (three proofs).
**Gate:** `autoplan`. Route `zuka-backend` + `zuka-tester`. Anything touching
money also routes through `zuka-payments`.

## Locked terminology

**Gathering**, not "Event" (ADR-011) — the UI may *label* things "Events", but
schema, RPCs, and reasoning use Gathering. **Person**, not "User" (ADR-010).
GUID form `ZKA_<ENTITY>_<UUID>`.

## The three proofs ticketing must never regress

1. **60-second Go Live** — create to live in under a minute.
2. **Zero-login discovery** — browsing never requires an account.
   `test/live_zero_login_test.dart` must stay green.
3. **3-tap ticket** — from intent to held ticket in three taps.

These are constitutional. A ticketing change that adds a step to any of them
has failed even if it is otherwise correct. `zuka-reality-checker` confirms
before ship.

## Real surface

Create and publish: `create_gathering` · `create_tier` · `amend_tier` ·
`go_live` · `list_my_gatherings` · `gathering_detail` ·
`gathering_tier_stamp_class` · `my_tier_name_suggestions`.

Purchase and issue: `initiate_ticket_purchase` · `confirm_ticket_payment` ·
`_issue_pending_ticket` · `issue_ticket` · `claim_free_ticket` ·
`expire_pending_tickets` · `my_tickets` · `_tier_is_open`.

Entry: `check_in_ticket` (see `zuka-smart-bucket-qr` and `zuka-offline-sync`).

## What is shipped vs. specified-but-unbuilt

- **Tier editor is wired** (F006): sits between create and go-live, emits
  `GatheringTierCreated`, 8-tier cap, with an honest no-tier live state.
- **Idempotency**: `create_gathering` and `create_tier` take a `p_client_key`
  minted **per form-fill**, not per tap — same key across retries, new key when
  the form resets. On conflict they return the existing id, and a converged
  replay emits **no second domain event**.
- **Transfers are NOT built.** V4's transfer engine is *specified but unbuilt*
  — there is no transfer RPC or event, and `TRANSFERRING` is a bare CHECK
  value. Treat "just let them transfer it" as a full subsystem, post-launch.
- **Resale** is dormant behind ADR-029 with five preconditions, and is
  `zuka-legal`-gated: seller-direct is necessary but **not sufficient**.
- The create form is **minimal by design** — that is the 60-second proof.
  Description, poster, and richer pricing live *behind* go-live, deliberately.

## Rules that bite

- **No oversell.** Tier inventory is serialised (`FOR UPDATE`); the proof is
  the two-psql harness at `supabase/tests/s018_concurrency/`, whose
  `run_all.sh` is an explicit array — register new harnesses or they do not run.
- **Corrections append** (ADR-015). There is no UPDATE/DELETE on the event
  store; an edit is a new event, not a mutation.
- **Emit domain events after the state change succeeds** — an emit inside a
  path that may `RAISE` is destroyed by the rollback.
- **Capacity vs Units:** `seats_per_unit` distinguishes "Capacity" (new) from
  "Units" (existing). Do not conflate them in UI or schema.
- Money is `BIGINT` minor units UGX. Never `DECIMAL`.
