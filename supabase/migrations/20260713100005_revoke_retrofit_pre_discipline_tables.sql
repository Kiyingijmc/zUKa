-- Migration: revoke_retrofit_pre_discipline_tables
-- Session: S030 (settlement-webhook-expired-recovery) — plan-gate ruling ④
--          (the RS020-era queued "vendor-table REVOKE-retrofit hygiene" item,
--          founder-expanded to include the two same-class gathering tables).
-- Parent: 20260710130000_hygiene_grants_force_rls.sql (which did FORCE-RLS +
--         function grants ONLY — no table-level privilege revokes)
--
-- WHY: the ENABLE+FORCE RLS + explicit-write-REVOKE house pattern began ~S012
-- (vendor_order, 20260710100000:199, is the reference posture). Six earlier
-- tables predate it. Live effective-ACL check (information_schema.role_table_
-- grants, 2026-07-13 — trap 1: verified in the catalogue, not inferred from
-- migration text) shows anon + authenticated still hold TRUNCATE, TRIGGER,
-- REFERENCES on all six. These three privileges are RLS-IMMUNE — RLS gates
-- DML row visibility (SELECT/INSERT/UPDATE/DELETE); it does not gate TRUNCATE
-- (empties the table wholesale), TRIGGER (attach arbitrary trigger code), or
-- REFERENCES (FK-anchor probing) — so FORCE RLS does NOT cover this hazard
-- class. Not reachable through PostgREST today (it issues no such DDL/DCL),
-- so the exposure was latent — but the discipline is to not rely on
-- PostgREST's shape (zuka-security S030 plan-gate, cleared item 6: no
-- legitimate grantee exercises any of the three; zero behaviour change).
--
-- INSERT/UPDATE/DELETE are already revoked on all six (verified in the same
-- catalogue read); SELECT grants are left byte-untouched (RS020-F5 convention:
-- RLS-gated residual SELECT is the accepted posture, logged, with its own
-- follow-on). Effective ACL asserted in s027 via has_table_privilege.
--
-- Authority: S030 plan-gate rulings (founder 2026-07-13) · RS020-F5 (the
--   queued retrofit item) · capsule trap 1 · house pattern 20260710100000:199.
-- Forward-only. No rollback migration.

-- S011-era vendor tables + the S018 money ledger (the queued item proper):
REVOKE TRUNCATE, TRIGGER, REFERENCES
    ON public.vendor_company FROM anon, authenticated;
REVOKE TRUNCATE, TRIGGER, REFERENCES
    ON public.vendor_team FROM anon, authenticated;
REVOKE TRUNCATE, TRIGGER, REFERENCES
    ON public.vendor_team_member FROM anon, authenticated;
REVOKE TRUNCATE, TRIGGER, REFERENCES
    ON public.commission_debt_ledger FROM anon, authenticated;

-- S004-era foundation tables (founder-ruled expansion — same hazard class;
-- TRUNCATE on gathering would erase the live catalogue):
REVOKE TRUNCATE, TRIGGER, REFERENCES
    ON public.gathering FROM anon, authenticated;
REVOKE TRUNCATE, TRIGGER, REFERENCES
    ON public.gathering_tier FROM anon, authenticated;
