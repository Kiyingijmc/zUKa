-- Migration: vendor_credential_presence
-- Session: S019 (vendor-credential-activation) — VENDOR SESSION B (Route A only)
-- Parent: 20260705100001_fn_commission_debt_ledger.sql
--
-- Capability: (1) credential shaping — 'vendor' ticket_type + 'vendor_listing_fee'
--             provenance_origin, so a vendor credential rides the existing closed-
--             system Ticket lifecycle (Vol 14 Ch1) with zero new states; (2) the
--             ticket->vendor_team resolution link (plan-gate judgment call #1 —
--             see below); (3) vendor_presence, the listing-lifecycle entity that
--             check_in_ticket() (next migration) activates or blocks.
-- Authority:  DESIGN_Vendor_Marketplace.md §1 (Entity Design) / §5 (minimum
--             viable schema) / §7 SESSION B. Vol 14 Ch1/Ch3 (closed-system
--             provenance, lifecycle). ADR-022 (S011 circular-RLS helper reuse).
--
-- Plan-gate judgment call #1 (founder-directed, S019 plan-gate): a vendor
-- credential (ticket.ticket_type='vendor') must resolve to a vendor_team at
-- scan time. Nothing in S011 links a ticket to a vendor_team yet — that link
-- is normally created by register_vendor_credential() (Session D, out of
-- scope here). Rather than a side-channel/stub, ticket gains a nullable
-- vendor_team_id FK, resolved off the SAME row check_in_ticket() already
-- locks (FOR UPDATE) — zero extra query, zero extra latency (Africa-first).
-- NULL for every non-vendor ticket (the 99% path is entirely unaffected).
-- Session D's register_vendor_credential() will populate it when issuing a
-- real vendor credential; this session's own test populates it directly via
-- UPDATE (same "insert/set directly to exercise the branch" pattern S018
-- used for commission_debt_ledger accruals).
--
-- vendor_presence is MUTABLE, not append-only: Session F's vendor_status_toggle()
-- RPC (OPEN/PAUSE/SOLD_OUT/DONE commands) will update `status` in place after
-- this session lands the LIVE/blocked states below (status vocabulary is
-- DORMANT/ACTIVATING/LIVE/PAUSED/CLOSED — the toggle command names are a
-- separate, future action vocabulary, not this column's own values), so it
-- gets the ordinary CanonicalEntity set_updated_at pattern
-- (vendor_company/vendor_team shape, S011) — NOT commission_debt_ledger's
-- append-only triggers (S018). Different entity, different mutability rule.
--
-- Forward-only. No rollback migration.

-- ---------------------------------------------------------------------------
-- 1. Credential shaping — 'vendor' ticket_type, 'vendor_listing_fee' origin.
--    Constraint names are Postgres's default inline-CHECK naming
--    (<table>_<column>_check), confirmed against the live schema before
--    writing this DROP/ADD pair.
-- ---------------------------------------------------------------------------
ALTER TABLE public.ticket
  DROP CONSTRAINT ticket_ticket_type_check,
  ADD CONSTRAINT ticket_ticket_type_check
    CHECK (ticket_type IN (
      'standard','group','table','vip','streaming','comp','staff','vendor'
    ));

ALTER TABLE public.ticket
  DROP CONSTRAINT ticket_provenance_origin_check,
  ADD CONSTRAINT ticket_provenance_origin_check
    CHECK (provenance_origin IN (
      'purchase','gift_transfer','promotion','points_redemption',
      'comp_issue','group_split','refund_reissue','migration',
      'vendor_listing_fee'
    ));

-- ---------------------------------------------------------------------------
-- 2. ticket.vendor_team_id — nullable resolution link (judgment call #1).
--    ON DELETE RESTRICT matches this codebase's vendor-FK convention
--    (vendor_team_id references elsewhere all RESTRICT, S011/S018) — a team
--    cannot be deleted out from under an issued credential.
-- ---------------------------------------------------------------------------
ALTER TABLE public.ticket
  ADD COLUMN vendor_team_id UUID REFERENCES public.vendor_team(id) ON DELETE RESTRICT;

-- Scan-time resolution index: check_in_ticket() already locks the ticket row
-- by qr_token; this supports any future lookup FROM the team side (Session D/F).
CREATE INDEX IF NOT EXISTS ticket_vendor_team_idx
    ON public.ticket (vendor_team_id) WHERE vendor_team_id IS NOT NULL;

-- ---------------------------------------------------------------------------
-- 3. vendor_presence — the listing-lifecycle entity (Design §1/§7).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.vendor_presence (
    id              UUID        NOT NULL DEFAULT gen_random_uuid(),

    vendor_team_id  UUID        NOT NULL REFERENCES public.vendor_team(id) ON DELETE RESTRICT,
    gathering_id    UUID        NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,
    credential_id   UUID        NOT NULL REFERENCES public.ticket(id) ON DELETE RESTRICT,

    status          TEXT        NOT NULL DEFAULT 'DORMANT',
    location_text   TEXT,

    activated_at    TIMESTAMPTZ,
    closed_at       TIMESTAMPTZ,

    -- CanonicalEntity metadata (Vol 04 Ch4) — mutable entity, matches
    -- vendor_company/vendor_team's shape, not commission_debt_ledger's.
    attributes      JSONB       NOT NULL DEFAULT '{}',
    version         INT         NOT NULL DEFAULT 1,

    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vendor_presence_pkey PRIMARY KEY (id),
    CONSTRAINT vendor_presence_status_chk
        CHECK (status IN ('DORMANT','ACTIVATING','LIVE','PAUSED','CLOSED')),
    -- One credential activates one presence, exactly once (re-scanning an
    -- already-CHECKED_IN ticket is already rejected upstream by
    -- check_in_ticket()'s status guard, so this is a belt-and-suspenders
    -- invariant, not the primary defense).
    CONSTRAINT vendor_presence_credential_unique UNIQUE (credential_id)
);

CREATE TRIGGER vendor_presence_set_updated_at
    BEFORE UPDATE ON public.vendor_presence
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Attendee-facing lookup (Session F's vendor_feed()): "which vendors are LIVE
-- at this gathering right now".
CREATE INDEX IF NOT EXISTS vendor_presence_gathering_status_idx
    ON public.vendor_presence (gathering_id, status);

CREATE INDEX IF NOT EXISTS vendor_presence_team_idx
    ON public.vendor_presence (vendor_team_id);

-- ---------------------------------------------------------------------------
-- 4. RLS — owner-or-team-member read (reuse S011's _vendor_company_ids_for_caller(),
--    ADR-022 pattern). Unlike the S018 debt ledger (owner-only, founder-ruled
--    narrower), team-visibility IS correct here per Design §1's "independent
--    activation, shared accountability": a team member working the gathering
--    needs to see their own team's presence (a future vendor console reads
--    this), same reasoning as vendor_team/vendor_team_member's own RLS.
--
--    No INSERT/UPDATE/DELETE policy for any client role: default-deny. The
--    only writers are check_in_ticket() (this session, activates/blocks) and,
--    in a future session, Session F's status-toggle RPC — both SECURITY
--    DEFINER, bypassing RLS as their function owner.
-- ---------------------------------------------------------------------------
ALTER TABLE public.vendor_presence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vendor_presence FORCE  ROW LEVEL SECURITY;

CREATE POLICY vendor_presence_select_owner_or_member
    ON public.vendor_presence
    FOR SELECT
    TO authenticated
    USING (
        vendor_team_id IN (
            SELECT vt.id FROM public.vendor_team vt
             WHERE vt.vendor_company_id IN (SELECT public._vendor_company_ids_for_caller())
        )
    );

-- No INSERT/UPDATE/DELETE policy for any client role → default-deny (RLS).
--
-- Explicit table-level REVOKE (zuka-security MED, S019 gate, fixed in-session):
-- Supabase auto-grants broad table privileges to anon/authenticated on every
-- public table (project memory: the standing auto-grant trap). RLS blocks
-- INSERT/UPDATE/DELETE via the API, but TRUNCATE is not RLS-gated at all —
-- the write barrier here was resting entirely on RLS, unlike this codebase's
-- Crown-Jewel tables (ticket, domain_events), which carry this REVOKE
-- explicitly. Not independently exploitable today (PostgREST/pg_graphql
-- expose no TRUNCATE path), but closing it now costs honest callers nothing
-- (every write already flows through a SECURITY DEFINER RPC) and matches
-- the codebase's own standing convention. NOTE: the identical gap
-- pre-exists on vendor_company (S011) and commission_debt_ledger (S018) —
-- out of this session's scope to retrofit; carried to backlog.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER
    ON public.vendor_presence FROM anon, authenticated;

GRANT SELECT ON TABLE public.vendor_presence TO authenticated;
