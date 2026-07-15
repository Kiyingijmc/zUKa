-- Migration: revoke_vendor_table_select_from_anon_public
-- Session: S039 (anon-revoke-vendor-tables) — schema_change / security hygiene.
-- Origin: S020 LOW ("pin anon = no SELECT on every vendor* table"); same rot class
--         RNDS001 caught on seed_trust_profile (a "one-time all-locked" state
--         silently regressing) and S036 fixed (20260715100000).
--
-- WHY: no public.vendor* table grants SELECT to `anon` or PUBLIC — verified in the
-- migration corpus 2026-07-15 (S039 zuka-security gate corrected the tally):
--   11 tables: GRANT SELECT ... TO authenticated  (rls_vendor_company_team:119/140
--     [vendor_team, vendor_team_member], vendor_credential_presence:165,
--     vendor_organiser_setup:243/257/278/297, vendor_menu_templates:204/223,
--     vendor_order:201, vendor_order_offline:125) — RLS-gated.
--    3 tables: NO client table SELECT to anyone —
--     · vendor_company: GRANT at rls_vendor_company_team:106 was later REVOKED at
--       vendor_company_column_scoping:52; read is RPC-only via get_vendor_company()
--       (masks momo_number/owner_person_id). Do NOT re-grant table SELECT.
--     · vendor_order_fee_policy — vendor_order.sql:77 REVOKE ALL FROM PUBLIC,anon,authenticated
--     · vendor_fulfilment_manifest — vendor_order_offline.sql:83 REVOKE ALL FROM anon,authenticated
--       (that one OMITS PUBLIC — the exact FROM-PUBLIC gap this migration closes).
-- So anon holds no SELECT on any of the 14 today — denied by no-grant + RLS. But that
-- denial was INCIDENTAL: no explicit REVOKE pinned it and no test caught a regression.
-- A future accidental `GRANT SELECT ... TO anon`, or a vanilla `GRANT SELECT ... TO PUBLIC`
-- (the ACL trap: a PUBLIC grant leaks to anon even past a role-specific revoke —
-- project_supabase_auto_grant), would re-open anon reads and NOTHING would fail.
--
-- This migration makes the denial EXPLICIT and path-independent for all 14 current
-- vendor* tables: REVOKE SELECT FROM anon (documentary — anon holds nothing today)
-- AND FROM PUBLIC (the forward lock against the vanilla-PUBLIC-grant trap). The
-- existing GRANT SELECT ... TO authenticated is byte-untouched — this is anon/PUBLIC
-- SELECT hygiene only; no RLS policy, function grant, or authenticated grant is altered.
--
-- HONEST posture (S034 lesson — do NOT manufacture a gap): on a clean apply these
-- REVOKEs are NO-OPs (anon/PUBLIC hold no SELECT to revoke). The load-bearing
-- deliverable is the companion test s031_vendor_anon_select_lockdown.sql, which
-- converts this incidental denial into a pinned, drift-proof, anti-rot invariant.
-- Verify EFFECTIVE ACL after apply via has_table_privilege, never the REVOKE text.
--
-- Forward-only; no rollback migration (CLAUDE.md migration rule). Zero behaviour
-- change for any legitimate path.

REVOKE SELECT ON public.vendor_category                FROM anon;
REVOKE SELECT ON public.vendor_category                FROM PUBLIC;
REVOKE SELECT ON public.vendor_company                 FROM anon;
REVOKE SELECT ON public.vendor_company                 FROM PUBLIC;
REVOKE SELECT ON public.vendor_credential_fee          FROM anon;
REVOKE SELECT ON public.vendor_credential_fee          FROM PUBLIC;
REVOKE SELECT ON public.vendor_event_menu              FROM anon;
REVOKE SELECT ON public.vendor_event_menu              FROM PUBLIC;
REVOKE SELECT ON public.vendor_fulfilment_manifest     FROM anon;
REVOKE SELECT ON public.vendor_fulfilment_manifest     FROM PUBLIC;
REVOKE SELECT ON public.vendor_menu_item               FROM anon;
REVOKE SELECT ON public.vendor_menu_item               FROM PUBLIC;
REVOKE SELECT ON public.vendor_order                   FROM anon;
REVOKE SELECT ON public.vendor_order                   FROM PUBLIC;
REVOKE SELECT ON public.vendor_order_fee_policy         FROM anon;
REVOKE SELECT ON public.vendor_order_fee_policy         FROM PUBLIC;
REVOKE SELECT ON public.vendor_order_offline_scan_log  FROM anon;
REVOKE SELECT ON public.vendor_order_offline_scan_log  FROM PUBLIC;
REVOKE SELECT ON public.vendor_presence                FROM anon;
REVOKE SELECT ON public.vendor_presence                FROM PUBLIC;
REVOKE SELECT ON public.vendor_team                    FROM anon;
REVOKE SELECT ON public.vendor_team                    FROM PUBLIC;
REVOKE SELECT ON public.vendor_team_member             FROM anon;
REVOKE SELECT ON public.vendor_team_member             FROM PUBLIC;
REVOKE SELECT ON public.vendor_terms_acceptance        FROM anon;
REVOKE SELECT ON public.vendor_terms_acceptance        FROM PUBLIC;
REVOKE SELECT ON public.vendor_terms_template          FROM anon;
REVOKE SELECT ON public.vendor_terms_template          FROM PUBLIC;
