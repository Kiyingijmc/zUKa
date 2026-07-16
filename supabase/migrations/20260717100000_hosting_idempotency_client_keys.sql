-- Migration: hosting_idempotency_client_keys
-- Session: S048 (hosting-idempotency-client-key)
--
-- Capability: Idempotency keys on the two organiser write RPCs (Hosting
--             robustness A1). Neither create_gathering nor create_tier is
--             idempotent today — a dropped response + a re-tap double-creates a
--             gathering or duplicates a tier (§5 submit-ambiguity is a documented
--             mitigation, not a fix). This adds the storage: a nullable
--             client_key column on each table plus a partial unique index that
--             scopes the key so a converged retry can be detected on conflict.
--
-- Authority:  Design spec docs/superpowers/specs/2026-07-16-hosting-robustness-design.md §2 (A1)
--             Vol 13 (Gatherings) · Vol 14 Ch2 (tiers, 8-cap)
--             ADR-015 (append-only events — a converged replay emits no 2nd event;
--                      the event logic lives in the fn migrations that follow)
--
-- Idempotency scope (why these two index shapes):
--   gathering: UNIQUE(organiser_id, client_key) — a form-fill is per-organiser;
--              two DIFFERENT organisers may legitimately mint the same random key
--              (astronomically unlikely, but the scope makes it a non-collision by
--              construction, not by luck).
--   tier:      UNIQUE(gathering_id, client_key) — a tier form-fill is per-gathering
--              (the TierEditor lives inside one gathering); the same key on two
--              different gatherings is a non-collision.
--
-- Why NULLABLE + PARTIAL unique (WHERE client_key IS NOT NULL):
--   Forward-only (no rollback). Rows created BEFORE this migration have no natural
--   idempotency key; a NOT NULL column would need a meaningless backfill and a
--   table rewrite. A nullable column leaves those rows as client_key = NULL
--   ("pre-idempotency, untracked") and the PARTIAL index excludes NULLs so they
--   never collide. Every NEW row goes through the RPCs, which require a non-null
--   key (guarded in the function body — a signature can't express NOT NULL), so
--   the live write path is always covered by the index.
--
-- Forward-only. No rollback migration.

ALTER TABLE public.gathering       ADD COLUMN client_key UUID;
ALTER TABLE public.gathering_tier  ADD COLUMN client_key UUID;

CREATE UNIQUE INDEX gathering_organiser_client_key_uidx
    ON public.gathering (organiser_id, client_key)
    WHERE client_key IS NOT NULL;

CREATE UNIQUE INDEX gathering_tier_gathering_client_key_uidx
    ON public.gathering_tier (gathering_id, client_key)
    WHERE client_key IS NOT NULL;

COMMENT ON COLUMN public.gathering.client_key IS
    'A1 idempotency: the client mints one key per form-fill (stable across timeout '
    'retries). UNIQUE(organiser_id, client_key) lets create_gathering converge a '
    'replay to the existing row. NULL = a pre-A1 row (untracked).';
COMMENT ON COLUMN public.gathering_tier.client_key IS
    'A1 idempotency: one key per tier form-fill. UNIQUE(gathering_id, client_key) '
    'lets create_tier converge a replay to the existing tier. NULL = a pre-A1 row.';
