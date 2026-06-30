---
session_id:    "S004"
date:          "2026-06-30"
slug:          "go-live-slice"
parent_session: "S003"
status:        "DONE"
task_domain:   "ticketing"
touches_money: true
touches_trust_or_identity: true
drl_impact:    "DRL-0"
---

# ZUKA — Claude Code Session Record
### Session S004 · 2026-06-30 · "go-live-slice"

> Lineage: prompt written by session **S003**. Confirmed DONE by founder.

---

## Task

Go Live vertical slice — the three MVP proofs end-to-end in the local stack.

---

## Outcome

**DONE.** All three MVP constitutional proofs pass. Security addendum applied and verified.

### Migrations shipped (forward-only, in order)

| File | What it does |
|---|---|
| `20260630140001_fn_create_gathering.sql` | `create_gathering` RPC — DRAFT + GatheringCreated |
| `20260630140002_fn_publish_gathering.sql` | `publish_gathering` RPC — PUBLISHED + is_discoverable + GatheringPublished; ownership guard |
| `20260630140003_fn_go_live.sql` | `go_live` RPC — LIVE + GatheringWentLive; rejects DRAFT |
| `20260630140004_fn_discovery_feed.sql` | `discovery_feed` RPC — zero-login, 9 curated columns, granted to anon |
| `20260630140005_fn_issue_ticket.sql` | `issue_ticket` RPC — ISSUED ticket + qr_token + ticket_ref + TicketPurchased |
| `20260630140006_rls_discovery.sql` | RLS on gathering: anon=discoverable rows only; authenticated=all; no client writes |
| `20260630150000_harden_table_grants.sql` | Security addendum: REVOKE ALL on person/ticket/venue/domain_events from anon+authenticated; REVOKE SELECT on gathering from anon; ENABLE RLS on domain_events |

### MVP Proofs — all confirmed

| Proof | Test result |
|---|---|
| 1 · 60-second Go Live (DRAFT→PUBLISHED→LIVE + discoverable) | **PASS** |
| 2 · Zero-login discovery (`discovery_feed` with anon role) | **PASS** |
| 3 · 3-tap ticket (`issue_ticket` → ISSUED + qr_token + ticket_ref) | **PASS** |

### Reviews

| Gate | Verdict |
|---|---|
| zuka-reviewer (11 ADR checks) | **PASS** |
| zuka-tester (7 function assertions + 2 RLS assertions) | **PASS** |
| zuka-security | BLOCK → resolved via `20260630150000_harden_table_grants.sql` |
| Post-hardening security assertions (8 checks) | **PASS** |

---

## Security addendum findings and resolutions

The security agent blocked the gate on three findings:

**[Critical — RESOLVED]** person/ticket/venue/domain_events had no RLS and Supabase
default grants gave anon/authenticated full `arwdDxtm` access. Fixed by `REVOKE ALL`
on all four tables from anon+authenticated in `20260630150000`. RLS also enabled on
domain_events (default-deny closes the INSERT gap the append-only trigger didn't cover).

**[Medium — RESOLVED]** GRANT SELECT on gathering from anon exposed all columns
(organiser_id, description, attributes) via PostgREST, undermining discovery_feed's
9-column discipline. Fixed by `REVOKE SELECT ON gathering FROM anon` in the same
migration. Anon reads only via discovery_feed() SECURITY DEFINER now.

**[High — DEFERRED TO S005]** Mutating RPCs accept caller-supplied organiser_id/owner_id
without binding to auth.uid(). In production any authenticated caller who knows an
organiser_id could drive another organiser's lifecycle or mint tickets in someone else's
name. Resolution requires the full auth/identity layer (S005). Self-flagged in migration
headers; no production traffic until S005 ships.

**[Low — acknowledged, deferred]** issue_ticket issues directly to ISSUED without a
payment-verified gate (PAYMENT_PENDING → Flutterwave webhook → ISSUED). Correctly
self-flagged in the migration header as a known slice limitation for the demo path.
Must be split before production ticketing ships (later payment session).

---

## Discovered work for S005 / beyond

- **S005 must:** add RLS policies on person, ticket, venue (restore narrow, scoped access
  after the REVOKE ALL); bind mutating RPCs to auth.uid() instead of caller-supplied identity;
  seed the trust_profile table schema; wire service_role INSERT policy on domain_events.
- **Later:** split issue_ticket into PAYMENT_PENDING → Flutterwave webhook → ISSUED.
- **Later:** the REVOKE ALL on venue from authenticated means authenticated cannot browse
  venue list directly via PostgREST. A future venue_browse RPC or venue RLS policy is needed
  once the venue-selection UI flow is designed.

---

## Watch-outs for S005

1. person/ticket/venue have `REVOKE ALL` from anon+authenticated — no direct table reads.
   S005 must add RLS policies (owner-read on person, own-tickets on ticket, public-read on
   venue) before any UI flow that directly queries these tables via PostgREST.
2. domain_events has RLS enabled (default-deny). SECURITY DEFINER RPCs still write through
   fine (they run as postgres). If S005 introduces any direct domain_events reads (e.g. a
   feed of recent events), it must add an explicit policy.
3. auth.uid() binding in RPCs is the highest-priority security fix for S005 — without it,
   any authenticated session can impersonate any organiser by knowing their UUID.

---

*One session, one task. Honest gates. The city just came alive.*
