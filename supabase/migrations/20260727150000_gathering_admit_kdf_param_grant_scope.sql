-- Migration: gathering_admit_kdf_param_grant_scope
-- RS090-SEC2: `SELECT *` on public.gathering as `authenticated` now errors
-- (permission denied); column-named selects and the SECURITY DEFINER RPCs
-- are unaffected — any future PostgREST `select=*` on this table must name
-- columns.
-- Security gate finding HIGH-1 (RS090-SEC, 2026-07-28): 20260727120000 added
-- gathering.admit_salt / gathering.admit_kdf_iterations (ADR-023 Addendum
-- A2 — the ZUKA-KDF-1 parameters that turn an admit_code into its admit_key)
-- but public.gathering carries a TABLE-WIDE `GRANT SELECT ... TO authenticated`
-- (20260630-era, predates the admit-code columns) plus policy
-- `auth_select_all USING (true)` — so those two columns were readable by
-- EVERY authenticated Person for EVERY gathering, not just the organiser.
-- Leaking admit_salt + admit_kdf_iterations lets any authenticated caller
-- who also learns/guesses an 8-char Crockford admit_code (2^40 space —
-- brute-forceable offline once the KDF params are known) recompute a live
-- admit_key without ever holding a manifest. Merge blocker.
--
-- Fix: column-scope `authenticated`'s SELECT — REVOKE the table-wide grant,
-- re-GRANT SELECT on every column EXCEPT admit_salt/admit_kdf_iterations.
-- Column list enumerated from the LIVE table (information_schema.columns,
-- ordinal order) on 2026-07-28, not hand-guessed. `anon`'s SELECT grant was
-- ALREADY column-scoped to (id, is_discoverable, status) — untouched here,
-- confirmed unaffected by this migration.
--
-- INSERT/UPDATE/DELETE grants to `authenticated` are UNCHANGED (out of
-- scope for HIGH-1, which is a READ-exposure finding) — an authenticated
-- Person's ability to WRITE admit_salt/admit_kdf_iterations is gated by RLS
-- write policies elsewhere, not by this migration.
--
-- CAUTION (this repo's own scar tissue): an RLS policy's USING/WITH CHECK
-- subquery runs with CALLER privileges — narrowing a column grant can 42501
-- a policy that silently depended on the lost column. Verified after this
-- migration: the full test sweep (`run_all_tests.sh`) shows no new failure
-- beyond the 4 pre-existing ones (f006 dev-seed, s057 storage schema, s059[15]
-- amend_tier service_role drift, s062[1] ADR-026 settlement trip-wire).
-- Forward-only.

REVOKE SELECT ON public.gathering FROM authenticated;

GRANT SELECT (
    id,
    venue_id,
    organiser_id,
    title,
    description,
    starts_at,
    ends_at,
    status,
    is_discoverable,
    max_capacity,
    gathering_medium,
    attributes,
    version,
    created_at,
    updated_at,
    grace_window_minutes,
    client_key,
    poster_object_path,
    poster_updated_at,
    gathering_types
) ON public.gathering TO authenticated;

COMMENT ON COLUMN public.gathering.admit_salt IS
    'ZUKA-KDF-1 salt (ADR-023 Addendum A2). Per gathering: admit codes are '
    'constant across manifests, so per-manifest salting adds nothing. '
    'RS090-SEC HIGH-1: NOT in authenticated''s column-scoped SELECT grant '
    '(20260727150000) — readable only via SECURITY DEFINER RPCs (manifest '
    'generation/download), never by a raw client SELECT.';
COMMENT ON COLUMN public.gathering.admit_kdf_iterations IS
    'ZUKA-KDF-1 iteration count used for this gathering''s admit keys. '
    'Default 10000. RS090-SEC HIGH-1: NOT in authenticated''s column-scoped '
    'SELECT grant (20260727150000) — same posture as admit_salt.';
