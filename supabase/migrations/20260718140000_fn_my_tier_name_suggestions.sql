-- Migration: fn_my_tier_name_suggestions
-- Session: S058 (tier-name-suggestions-rpc)
--
-- Capability: The organiser's OWN tier-name HISTORY, as a read RPC. Founder ask
--             ("set their types of tickets so the next gathering is less hassle")
--             delivered the YAGNI way: the organiser's past tier names ARE their
--             presets. No preset table, no write surface, no management UI — the
--             §5E create-tier name field becomes a combobox seeded from this read.
--             Unblocks the F-track `tier-name-combobox-presets`.
--
-- Contract: no parameters — caller-scoped BY CONSTRUCTION (nothing to inject).
--   Returns the DISTINCT, trimmed names of the caller's OWN past ticket tiers,
--   most-recently-used first, capped at 20 (CAP below). A single TEXT column.
--   Bounded read: LIMIT 20 (API law 3; the cap is echoed into
--   ZUKA_FLUTTER_RPC_CONTRACT.md §5 so the combobox designs around ≤20 — a cap the
--   backend knows but the client doesn't is a silent "why is my 21st name missing"
--   bug, RS029-F3).
--
-- CALLER-SCOPING (SECURITY DEFINER trap #2): the organiser is resolved from
--   auth.uid() -> person, NEVER current_user (which in a SECURITY DEFINER function
--   is the owner, postgres). Organiser A never sees organiser B's tier names.
--
-- PERSON-LESS AUTHED CALLER: an authenticated caller with no Person row gets an
--   EMPTY result set (RETURN; no rows) — NOT a 42501 raise. "You have no history
--   yet" is the same honest empty whether the cause is no-Person or zero-tiers; the
--   combobox simply shows no suggestions and the field stays free-type. Anon is
--   denied at the ACL (REVOKE below); the auth.uid() IS NULL guard is defence in
--   depth for that path (mirrors list_my_gatherings, S052).
--
-- WHAT COUNTS: the caller's OWN ticket tiers only — gathering_tier rows on their
--   gatherings with vendor_category_id IS NULL. Vendor tiers (a separate
--   marketplace concept, the RS021 read-isolation lesson) are excluded, matching
--   the create_tier surface the combobox feeds and list_my_gatherings' tier_count.
--   is_active is NOT filtered: a name the organiser has RETIRED is still a name they
--   have used, and remains a valid preset to re-pick. Blank/whitespace-only names
--   are excluded (trim() <> '') so an empty suggestion never reaches the combobox.
--
-- DISTINCT + RECENCY: names are de-duplicated on their TRIMMED value (GROUP BY),
--   so "VIP " and "VIP" collapse to one suggestion. Recency = the MOST RECENT
--   created_at across every tier sharing that trimmed name (max(created_at)); the
--   list is ordered that timestamp DESC, with the trimmed name ASC as the
--   deterministic tiebreaker. De-dup is case-sensitive by design — 'VIP' and 'vip'
--   are distinct presets and we cannot know which casing the organiser prefers, so
--   both are offered.
--
-- RETURNS TABLE trap #4: the output column tier_name is also an implicit OUT-param.
--   Every reference is qualified — the outer SELECT reads q.tier_name from the
--   subquery alias, and the inner GROUP BY / trim() reads gt.tier_name — so no bare
--   reference can collide with the OUT-param.
--
-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) 4-role REVOKE — strips the
--   PUBLIC path AND every baseline per-role grant regardless of create-time posture
--   — then GRANT authenticated only (a caller-scoped read is never anon). Effective
--   ACL asserted live in s058 via has_function_privilege, not trusted from DDL text.
--
-- Authority:  Vol 14 (Ticketing) · API law 10 (RPC-first reads) · ADR-016
--             (Supabase-first) · ADR-027 (a history READ, not a preset engine — no
--                      new table, no write path, no cross-organiser ranking)
--
-- Forward-only. No rollback migration.

CREATE OR REPLACE FUNCTION public.my_tier_name_suggestions()
RETURNS TABLE (
    tier_name  TEXT
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid  UUID;
    v_person_id   UUID;
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to read your tier-name suggestions'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT p.id INTO v_person_id
      FROM public.person p
     WHERE p.auth_user_id = v_caller_uid;

    -- Person-less authed caller: clean empty, not a 42501 leak-through (see header).
    IF NOT FOUND THEN
        RETURN;
    END IF;

    -- All output taken from the subquery alias q, so no bare reference collides
    -- with the RETURNS TABLE OUT-param (trap #4). GROUP BY the trimmed name gives
    -- DISTINCT; max(created_at) gives recency.
    RETURN QUERY
    SELECT q.tier_name
    FROM (
        SELECT trim(gt.tier_name)  AS tier_name,
               max(gt.created_at)  AS last_used
        FROM public.gathering g
        JOIN public.gathering_tier gt ON gt.gathering_id = g.id
        WHERE g.organiser_id        = v_person_id
          AND gt.vendor_category_id IS NULL          -- own ticket tiers only (RS021)
          AND trim(gt.tier_name)    <> ''            -- never suggest a blank name
        GROUP BY trim(gt.tier_name)
    ) q
    ORDER BY q.last_used DESC, q.tier_name ASC
    LIMIT 20;                                        -- CAP: ≤20 suggestions
END $$;

-- Grant posture (MIGRATION_GRANT_CONVENTION.md, S050): name all four grantees in
-- the REVOKE so neither the PUBLIC path nor any baseline per-role grant survives,
-- then grant back only authenticated (a caller-scoped read is never anon).
REVOKE EXECUTE ON FUNCTION public.my_tier_name_suggestions()
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.my_tier_name_suggestions() TO authenticated;
