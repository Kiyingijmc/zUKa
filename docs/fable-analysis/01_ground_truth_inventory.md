# ZUKA — Ground Truth Inventory (Fable Five)
# Built from actual migration files, not session summaries
# Date: 2026-07-02
# Source: 32 migration files in supabase/migrations/

---

## Tables (public schema)

| Table | Columns | PK | RLS Enabled | anon grants | authenticated grants |
|-------|---------|----|----|-------------|---------------------|
| domain_events | 10 (id, aggregate_type, aggregate_id, event_type, event_version, payload, metadata, occurred_at, recorded_at, recorded_by) | id (UUID) | YES | REVOKE ALL | REVOKE ALL |
| person | 17 (id, auth_user_id, display_name, phone_e164, email, identity_level, verification_level, locale, city, country_code, avatar_url, consent_marketing, consent_data_processing, attributes, version, created_at, updated_at, trust_profile_id) | id (UUID) | YES | REVOKE ALL | SELECT, UPDATE(profile fields only) |
| venue | 12 (id, name, slug, address_text, geo, city, country_code, capacity, is_active, attributes, version, created_at, updated_at) | id (UUID) | YES | SELECT (is_active=true) | SELECT (is_active=true) |
| gathering | 16 (id, venue_id, organiser_id, title, description, starts_at, ends_at, status, is_discoverable, max_capacity, gathering_medium, gathering_type, attributes, version, created_at, updated_at) | id (UUID) | YES | SELECT(id, is_discoverable) only | SELECT |
| ticket | 19 (id, ticket_ref, gathering_id, owner_id, original_purchaser_id, ticket_type, status, provenance_origin, price_ugx, qr_token, is_gift, issued_at, redeemed_at, expires_at, attributes, version, created_at, updated_at) | id (UUID) | YES | REVOKE ALL | SELECT (own tickets only) |
| trust_profile | 12 (id, subject_id, pyramid_level, reliability, authenticity, professionalism, safety, consistency, community_standing, version, created_at, updated_at) | id (UUID) | YES | REVOKE ALL | REVOKE ALL |
| scanner_session | 7 (id, gathering_id, operator_person_id, pin_hash, is_active, created_at, expires_at) | id (UUID) | YES + FORCE | REVOKE ALL | SELECT own (policy exists, no grant) |
| gathering_tier | 9 (id, gathering_id, tier_name, price_ugx, capacity, tickets_sold, is_active, created_at, updated_at) | id (UUID) | YES | SELECT (active + discoverable) | SELECT (active+discoverable OR own) |

---

## Functions / RPCs (public schema)

| Function | SECURITY DEFINER | search_path set | REVOKE from PUBLIC | Granted to |
|----------|------------------|-----------------|-------------------|------------|
| set_updated_at() | NO | - | - | - (trigger fn) |
| domain_events_append_only() | NO | - | - | - (trigger fn) |
| create_gathering(6 params) | YES | public | NO (S004 era) | authenticated |
| publish_gathering(UUID) | YES | public | NO (S005 rewrote) | authenticated |
| go_live(UUID) | YES | public | NO (S005 rewrote) | authenticated |
| discovery_feed(INT, INT) | YES | public | NO | anon, authenticated |
| issue_ticket(5 params) | YES | public | YES (FROM PUBLIC, anon, authenticated) | service_role only |
| seed_trust_profile(UUID) | YES | public | YES (FROM anon, authenticated) | service_role only |
| create_scanner_session(UUID, TEXT) | YES | public, extensions | YES (FROM PUBLIC, anon) | authenticated |
| check_in_ticket(UUID, TEXT) | YES | public, extensions | NO | anon, authenticated |
| initiate_ticket_purchase(UUID, UUID) | YES | public | YES (FROM PUBLIC, anon) | authenticated |
| confirm_ticket_payment(5 params) | YES | public | YES (FROM PUBLIC, anon, authenticated) | service_role only |
| create_tier(4 params) | YES | public | YES (FROM PUBLIC, anon) | authenticated |
| discovery_feed_nearby(3 params) | YES | public, extensions | NO | anon, authenticated |
| expire_pending_tickets(INT) | YES | public | YES (FROM PUBLIC, anon, authenticated) | none (pg_cron only) |

---

## pg_cron Jobs

| Job Name | Schedule | Function Called |
|----------|----------|-----------------|
| expire-pending-tickets | */5 * * * * | public.expire_pending_tickets() |

---

## Edge Functions (supabase/functions/)

| Function | Purpose | Auth |
|----------|---------|------|
| flutterwave-webhook | Receives Flutterwave payment notifications, validates signature + verify call, calls confirm_ticket_payment | verify_jwt=false (webhook auth via verif-hash) |
| initiate-flutterwave-payment | Takes PAYMENT_PENDING ticket_id, calls Flutterwave v3 /payments, returns hosted checkout link | verify_jwt=true (JWT required) |

---

## Extensions Enabled

| Extension | Schema | Purpose |
|-----------|--------|---------|
| pgmq | pgmq | Async queues (ADR-016) |
| pg_graphql | graphql/graphql_public | GraphQL API layer |
| postgis | extensions | Geo/spatial queries |
| pg_cron | pg_catalog | Scheduled jobs |
| pg_trgm | extensions | Trigram fuzzy search |
| pgcrypto | (built-in) | bcrypt for PIN hashing |

---

## Domain Events Emitted (from migrations)

| Event Type | Aggregate | Emitted By | Vol 14 Ch15 Registered |
|------------|-----------|------------|------------------------|
| GatheringCreated | Gathering | create_gathering | implicit |
| GatheringPublished | Gathering | publish_gathering | implicit |
| GatheringWentLive | Gathering | go_live | implicit |
| TicketPurchased | Ticket | issue_ticket, confirm_ticket_payment | YES |
| TrustProfileSeeded | TrustProfile | seed_trust_profile | YES (Vol 08) |
| ScannerSessionCreated | ScannerSession | create_scanner_session | YES |
| TicketCheckedIn | Ticket | check_in_ticket | YES |
| AttendanceSeedRecord | Ticket | check_in_ticket | YES (Vol 13) |
| PaymentIntentCreated | Ticket | initiate_ticket_purchase | YES |
| PaymentIntentVerified | Ticket | confirm_ticket_payment | YES |
| PaymentIntentFailed | Ticket | confirm_ticket_payment | YES |
| PaymentIntentExpired | Ticket | expire_pending_tickets | YES |
| GatheringTierCreated | GatheringTier | create_tier | YES |

---

## Indexes (non-default)

| Table | Index Name | Columns | Type | Purpose |
|-------|------------|---------|------|---------|
| domain_events | domain_events_aggregate_idx | (aggregate_type, aggregate_id) | btree | Aggregate timeline lookup |
| domain_events | domain_events_occurred_at_idx | (occurred_at) | btree | Time-range scans |
| domain_events | domain_events_recorded_by_type_occurred_idx | (recorded_by, event_type, occurred_at) | btree | S010 rate-limit velocity check |
| person | person_auth_user_id_idx | (auth_user_id) WHERE NOT NULL | btree | Auth lookup |
| person | person_phone_e164_idx | (phone_e164) WHERE NOT NULL | btree | Phone lookup |
| venue | venue_geo_idx | (geo) | GIST | Proximity queries |
| venue | venue_slug_idx | (slug) | btree | Deep links |
| venue | venue_is_active_idx | (is_active) WHERE true | btree | Discovery |
| gathering | gathering_discoverable_starts_at_idx | (starts_at) WHERE is_discoverable=true | btree | Discovery feed |
| gathering | gathering_status_idx | (status) | btree | Live/status filter |
| gathering | gathering_organiser_idx | (organiser_id) | btree | Organiser's gatherings |
| gathering | gathering_venue_idx | (venue_id) WHERE NOT NULL | btree | Venue timeline |
| ticket | ticket_gathering_owner_idx | (gathering_id, owner_id) WHERE status='ISSUED' | btree | Scanner hot-path |
| ticket | ticket_owner_idx | (owner_id) WHERE NOT NULL | btree | My tickets |
| ticket | ticket_qr_token_idx | (qr_token) | unique btree | QR lookup |
| ticket | ticket_status_idx | (status) WHERE status IN (...) | btree | Gift/payment escrow |
| scanner_session | scanner_session_gathering_active_idx | (gathering_id, is_active) | btree | PIN validation |
| gathering_tier | gathering_tier_gathering_active_idx | (gathering_id) WHERE is_active=true | btree | Checkout |

---

## Known Security Patterns (from Claude Code memory + session watch-outs)

### TRAP 1: Supabase auto-grants EXECUTE to anon/authenticated on all public functions
**Status:** Addressed in S005+ with explicit REVOKE EXECUTE FROM PUBLIC, anon after every SECURITY DEFINER function.
**Finding:** create_gathering, publish_gathering, go_live, discovery_feed, check_in_ticket do NOT have this REVOKE — they predate the pattern (S004) or intentionally grant anon (check_in_ticket).

### TRAP 2: SECURITY DEFINER — current_user = owner, not caller
**Status:** Discovered S007 (issue_ticket deprecation). Fixed by reading `request.jwt.claim.role` GUC instead.
**Verification:** Only issue_ticket uses this pattern; all other auth checks use auth.uid().

### TRAP 3: auth.uid() reads request.jwt.claim.sub (not .claims)
**Status:** Consistently applied across all auth-binding functions.

### TRAP 4: Domain events in same transaction — rollback eats audit
**Status:** Discovered S007 (confirm_ticket_payment). Fixed by not raising exception after event insert.
**Verification:** All INSERT INTO domain_events are followed by RETURN, not RAISE EXCEPTION.

### TRAP 5: PL/pgSQL RETURNS TABLE — bare column refs ambiguous
**Status:** Discovered S008 (discovery_feed_nearby). Fixed with wrapping subquery.
**Verification:** discovery_feed_nearby wraps sections in subqueries with aliases.

### TRAP 6: REVOKE from PUBLIC+anon, not just anon
**Status:** Applied S006+ (create_scanner_session onwards).
**Finding:** Earlier functions (create_gathering, publish_gathering, go_live) only have `GRANT ... TO authenticated`, no explicit REVOKE FROM PUBLIC.

---

## Summary Statistics

- **Tables:** 8
- **Functions:** 15
- **Triggers:** 10 (set_updated_at × 6, domain_events_append_only × 3)
- **pg_cron jobs:** 1
- **Edge Functions:** 2
- **Extensions:** 5
- **Domain event types:** 13
- **Custom indexes:** 18

---

> Ground truth verified from migration source files. This is what exists.
> The city just came alive.
