-- =====================================================================
-- S091 (organiser-remove-vendor-rpc) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migration under test):
--   20260731100000_fn_remove_vendor.sql
--     remove_vendor(p_credential_ticket_id UUID) RETURNS BOOLEAN
--
-- Design authority: docs/superpowers/specs/2026-07-21-vendor-organiser-door-
--   slot-split-design.md §8 (the "organiser remove vendor" gap this closes) and
--   §9 ("Remove a vendor mid-event -> deactivate -> CLOSED") · ADR-014
--   (revocation is human) · ADR-015 (append-only events; no hard DELETE).
--
-- Posture: demo-skeptic. Every assertion RAISE EXCEPTIONs on failure so a broken
--   invariant aborts the run non-zero. NOTICE is used only to narrate a pass.
--
-- Assertions:
--   [1] AUTHORIZATION. A vendor (the credential's own owner) and a DIFFERENT
--       organiser are both rejected with insufficient_privilege, and the target
--       ticket is byte-for-byte unchanged after each denial. An unauthenticated
--       `authenticated` session (no JWT sub -> auth.uid() NULL) is rejected too.
--   [2] HAPPY PATH. The organiser revokes: ticket -> REVOKED, a LIVE presence ->
--       CLOSED with closed_at stamped, and EXACTLY two events appear
--       (VendorCredentialRevoked + VendorStatusChanged), both attributed to the
--       organiser with source rpc:remove_vendor.
--   [3] IDEMPOTENCY. Re-calling returns true and emits NO further event; the
--       presence row's version/closed_at do not churn.
--   [4] ALREADY-CLOSED PRESENCE. A credential whose listing is already CLOSED
--       revokes cleanly and emits ONLY VendorCredentialRevoked — no duplicate
--       VendorStatusChanged, and the presence row is untouched (version stable).
--   [5] NO PRESENCE AT ALL. A credential that never checked in revokes and emits
--       exactly one event.
--   [6] SCOPE GUARDS. A non-vendor (attendee) ticket is refused (check_violation);
--       a credential already terminal by ANOTHER path (EXPIRED) is refused rather
--       than re-stamped REVOKED; an unknown id is no_data_found.
--  [10] PARTIAL-REMOVAL RECOVERY (credential already REVOKED, listing still open).
--       remove_vendor closes the orphaned listing and emits ONLY
--       VendorStatusChanged — no second VendorCredentialRevoked for a credential
--       it did not transition. This branch (v_revoked_now=false AND
--       v_presence_closed=true) is the one the early-return does NOT cover, and a
--       mutation run proved it was otherwise untested: making the revoked-event
--       emission unconditional left every other assertion green.
--   [7] CAPACITY PIN (deliberate non-behaviour). gathering_tier.tickets_sold is
--       NOT decremented by a removal — pinned so the choice cannot drift silently.
--   [8] EFFECTIVE ACL. Live has_function_privilege: authenticated may EXECUTE,
--       anon and PUBLIC may not; anon's call fails at the ACL.
--   [9] NO HARD DELETE (ADR-015). Every credential row still exists afterwards.
--
-- CLEANUP: one ROLLBACK transaction; all fixtures disposed by it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- =========================================================================
-- FIXTURES (suffix ...0091)
-- =========================================================================
INSERT INTO auth.users (id) VALUES
    ('09100000-0000-0000-0000-0000000a0091'),  -- organiser A (owns G)
    ('09100000-0000-0000-0000-0000000b0091'),  -- organiser B (owns G2 — outsider to G)
    ('09100000-0000-0000-0000-0000000c0091');  -- vendor owner (owns the credentials)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a9100000-0000-0000-0000-0000000a0091','09100000-0000-0000-0000-0000000a0091','Organiser A S091','+256700000910',true),
    ('a9100000-0000-0000-0000-0000000b0091','09100000-0000-0000-0000-0000000b0091','Organiser B S091','+256700000911',true),
    ('a9100000-0000-0000-0000-0000000c0091','09100000-0000-0000-0000-0000000c0091','Vendor Owner S091','+256700000912',true);

INSERT INTO public.venue (id, name, slug, is_active)
VALUES ('c9100000-0000-0000-0000-0000000000cc','Kampala S091','kampala-s091',true);

-- G is organiser A's LIVE gathering (credentials issue against it). G2 belongs to
-- organiser B and exists only to prove the gate is per-gathering, not "any organiser".
INSERT INTO public.gathering
    (id, venue_id, organiser_id, title, starts_at, ends_at, status, is_discoverable,
     gathering_medium, gathering_types, max_capacity)
VALUES
    ('69100000-0000-0000-0000-000000000001','c9100000-0000-0000-0000-0000000000cc','a9100000-0000-0000-0000-0000000a0091',
     'S091 G-Live', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL),
    ('69100000-0000-0000-0000-000000000002','c9100000-0000-0000-0000-0000000000cc','a9100000-0000-0000-0000-0000000b0091',
     'S091 G-Other', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'], NULL);

INSERT INTO public.vendor_category (id, name, trackability_level, active, sort_order)
VALUES ('ca910000-0000-0000-0000-0000000000f0','Food S091','fully',true,1);

INSERT INTO public.vendor_credential_fee (vendor_category_id, trackability_tier, amount_ugx)
VALUES ('ca910000-0000-0000-0000-0000000000f0','fully',100000);

-- Vendor company + four teams (one per credential scenario).
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000c0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Vendor Co S091', NULL, NULL);
    PERFORM set_config('s091.company', v_company::text, true);
    PERFORM set_config('s091.team_live',    public.create_vendor_team(v_company, 'Crew Live')::text, true);
    PERFORM set_config('s091.team_closed',  public.create_vendor_team(v_company, 'Crew Closed')::text, true);
    PERFORM set_config('s091.team_nopres',  public.create_vendor_team(v_company, 'Crew NoPresence')::text, true);
    PERFORM set_config('s091.team_expired', public.create_vendor_team(v_company, 'Crew Expired')::text, true);
    PERFORM set_config('s091.team_orphan',  public.create_vendor_team(v_company, 'Crew Orphan')::text, true);
END $$;

-- Organiser A authors terms + a Food vendor tier on G.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT template_id INTO v_tid FROM public.save_vendor_terms_template('S091 pitch terms; Zuka commission applies.');
    PERFORM set_config('s091.terms', v_tid::text, true);
    PERFORM set_config('s091.tier',
        public.create_vendor_tier('69100000-0000-0000-0000-000000000001','ca910000-0000-0000-0000-0000000000f0','Food Pitch S091', 20)::text, true);
END $$;

-- Vendor accepts terms and registers FOUR credentials on G (all PAYMENT_PENDING).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000c0091';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s091.company')::uuid,
        '69100000-0000-0000-0000-000000000001',
        current_setting('s091.terms')::uuid);

    PERFORM set_config('s091.cred_live',
        (SELECT ticket_id FROM public.register_vendor_credential(
            '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
            current_setting('s091.team_live')::uuid, current_setting('s091.terms')::uuid, NULL))::text, true);
    PERFORM set_config('s091.cred_closed',
        (SELECT ticket_id FROM public.register_vendor_credential(
            '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
            current_setting('s091.team_closed')::uuid, current_setting('s091.terms')::uuid, NULL))::text, true);
    PERFORM set_config('s091.cred_nopres',
        (SELECT ticket_id FROM public.register_vendor_credential(
            '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
            current_setting('s091.team_nopres')::uuid, current_setting('s091.terms')::uuid, NULL))::text, true);
    PERFORM set_config('s091.cred_expired',
        (SELECT ticket_id FROM public.register_vendor_credential(
            '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
            current_setting('s091.team_expired')::uuid, current_setting('s091.terms')::uuid, NULL))::text, true);
    PERFORM set_config('s091.cred_orphan',
        (SELECT ticket_id FROM public.register_vendor_credential(
            '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
            current_setting('s091.team_orphan')::uuid, current_setting('s091.terms')::uuid, NULL))::text, true);
END $$;

RESET ROLE;

-- Presence rows: exactly the shape check_in_ticket's vendor branch creates
-- (20260705110001) — one LIVE, one already CLOSED, and none for cred_nopres.
INSERT INTO public.vendor_presence (vendor_team_id, gathering_id, credential_id, status, activated_at)
VALUES (current_setting('s091.team_live')::uuid,'69100000-0000-0000-0000-000000000001',
        current_setting('s091.cred_live')::uuid,'LIVE', now()-interval '30 min');

INSERT INTO public.vendor_presence (vendor_team_id, gathering_id, credential_id, status, activated_at, closed_at)
VALUES (current_setting('s091.team_closed')::uuid,'69100000-0000-0000-0000-000000000001',
        current_setting('s091.cred_closed')::uuid,'CLOSED', now()-interval '30 min', now()-interval '5 min');

-- cred_expired is killed by ANOTHER path before we ever call remove_vendor.
UPDATE public.ticket SET status = 'EXPIRED' WHERE id = current_setting('s091.cred_expired')::uuid;

-- cred_orphan: a PARTIALLY removed vendor — credential already REVOKED but the
-- listing left open (the state a crash between the two mutations would leave).
-- [10] drives the recovery branch off this fixture.
INSERT INTO public.vendor_presence (vendor_team_id, gathering_id, credential_id, status, activated_at)
VALUES (current_setting('s091.team_orphan')::uuid,'69100000-0000-0000-0000-000000000001',
        current_setting('s091.cred_orphan')::uuid,'LIVE', now()-interval '30 min');
UPDATE public.ticket SET status = 'REVOKED' WHERE id = current_setting('s091.cred_orphan')::uuid;

-- An attendee (non-vendor) ticket on the same gathering — the type guard's target.
INSERT INTO public.ticket (id, gathering_id, ticket_type, status, price_ugx)
VALUES ('7d910000-0000-0000-0000-0000000000a1','69100000-0000-0000-0000-000000000001','standard','PAYMENT_PENDING',30000);

-- Baselines for the capacity pin [7] and the closed-presence stability check [4].
DO $$ BEGIN
    PERFORM set_config('s091.sold_before',
        (SELECT tickets_sold::text FROM public.gathering_tier WHERE id = current_setting('s091.tier')::uuid), true);
    PERFORM set_config('s091.closed_presence_version',
        (SELECT version::text FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_closed')::uuid), true);
    PERFORM set_config('s091.closed_presence_closed_at',
        (SELECT closed_at::text FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_closed')::uuid), true);
END $$;

-- =========================================================================
-- [1] AUTHORIZATION — vendor, foreign organiser, and unauthenticated denied.
-- =========================================================================
-- [1a] The vendor who OWNS the credential may not remove it (only the organiser
--      may; the vendor's own exit is vendor_status_toggle DONE, not revocation).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000c0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_denied BOOLEAN := false; v_status TEXT; v_pres TEXT;
BEGIN
    BEGIN
        PERFORM public.remove_vendor(current_setting('s091.cred_live')::uuid);
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s091.cred_live')::uuid;
    SELECT status INTO v_pres FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_live')::uuid;

    IF v_denied AND v_status = 'PAYMENT_PENDING' AND v_pres = 'LIVE' THEN
        RAISE NOTICE '[PASS][1a] credential owner (vendor) denied; ticket still PAYMENT_PENDING, presence still LIVE';
    ELSE
        RAISE EXCEPTION '[FAIL][1a] denied=% ticket=% presence=% (want t,PAYMENT_PENDING,LIVE)', v_denied, v_status, v_pres;
    END IF;
END $$;

-- [1b] A DIFFERENT organiser (owns G2, not G) is denied — the gate is per
--      gathering ownership, not "is an organiser of something".
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000b0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_denied BOOLEAN := false; v_status TEXT;
BEGIN
    BEGIN
        PERFORM public.remove_vendor(current_setting('s091.cred_live')::uuid);
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s091.cred_live')::uuid;
    IF v_denied AND v_status = 'PAYMENT_PENDING' THEN
        RAISE NOTICE '[PASS][1b] foreign organiser denied; ticket untouched';
    ELSE
        RAISE EXCEPTION '[FAIL][1b] denied=% ticket=% (want t,PAYMENT_PENDING)', v_denied, v_status;
    END IF;
END $$;

-- [1c] authenticated role with NO JWT subject -> auth.uid() NULL -> denied.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_denied BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM public.remove_vendor(current_setting('s091.cred_live')::uuid);
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    IF v_denied THEN
        RAISE NOTICE '[PASS][1c] unauthenticated session denied (auth.uid() NULL gate)';
    ELSE
        RAISE EXCEPTION '[FAIL][1c] a session with no JWT subject removed a vendor';
    END IF;
END $$;

-- =========================================================================
-- [2] HAPPY PATH — organiser revokes; presence CLOSED; exactly two events.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ret BOOLEAN;
    v_status TEXT; v_pres_status TEXT; v_closed_at TIMESTAMPTZ;
    v_ev_revoked INT; v_ev_status INT; v_by UUID; v_src TEXT; v_prior TEXT;
BEGIN
    v_ret := public.remove_vendor(current_setting('s091.cred_live')::uuid);

    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s091.cred_live')::uuid;
    SELECT status, closed_at INTO v_pres_status, v_closed_at
      FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_live')::uuid;

    SELECT count(*) INTO v_ev_revoked FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_live')::uuid;
    SELECT count(*) INTO v_ev_status FROM public.domain_events
     WHERE event_type = 'VendorStatusChanged'
       AND (payload->>'credential_ticket_id')::uuid = current_setting('s091.cred_live')::uuid;

    SELECT recorded_by, metadata->>'source', payload->>'prior_status'
      INTO v_by, v_src, v_prior
      FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_live')::uuid;

    IF v_ret
       AND v_status = 'REVOKED'
       AND v_pres_status = 'CLOSED'
       AND v_closed_at IS NOT NULL
       AND v_ev_revoked = 1
       AND v_ev_status = 1
       AND v_by = 'a9100000-0000-0000-0000-0000000a0091'
       AND v_src = 'rpc:remove_vendor'
       AND v_prior = 'PAYMENT_PENDING' THEN
        RAISE NOTICE '[PASS][2] organiser removed: ticket REVOKED, presence CLOSED+stamped, 1 VendorCredentialRevoked + 1 VendorStatusChanged, attributed to the organiser';
    ELSE
        RAISE EXCEPTION '[FAIL][2] ret=% ticket=% presence=% closed_at=% ev_revoked=% ev_status=% by=% src=% prior=%',
            v_ret, v_status, v_pres_status, v_closed_at, v_ev_revoked, v_ev_status, v_by, v_src, v_prior;
    END IF;
END $$;

-- =========================================================================
-- [3] IDEMPOTENCY — re-call returns true, emits nothing, churns nothing.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ret BOOLEAN; v_ver_before INT; v_ver_after INT;
    v_ev_revoked INT; v_ev_status INT; v_closed_before TIMESTAMPTZ; v_closed_after TIMESTAMPTZ;
BEGIN
    RESET ROLE;
    SELECT version, closed_at INTO v_ver_before, v_closed_before
      FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_live')::uuid;

    SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
    SET LOCAL ROLE authenticated;
    v_ret := public.remove_vendor(current_setting('s091.cred_live')::uuid);

    RESET ROLE;
    SELECT version, closed_at INTO v_ver_after, v_closed_after
      FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_live')::uuid;

    SELECT count(*) INTO v_ev_revoked FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_live')::uuid;
    SELECT count(*) INTO v_ev_status FROM public.domain_events
     WHERE event_type = 'VendorStatusChanged'
       AND (payload->>'credential_ticket_id')::uuid = current_setting('s091.cred_live')::uuid;

    IF v_ret AND v_ev_revoked = 1 AND v_ev_status = 1
       AND v_ver_after = v_ver_before AND v_closed_after = v_closed_before THEN
        RAISE NOTICE '[PASS][3] idempotent re-call: true, still exactly 1+1 events, presence version/closed_at unchanged';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ret=% ev_revoked=% ev_status=% ver %->% closed_at %->%',
            v_ret, v_ev_revoked, v_ev_status, v_ver_before, v_ver_after, v_closed_before, v_closed_after;
    END IF;
END $$;

-- =========================================================================
-- [4] ALREADY-CLOSED PRESENCE — revoke only; no duplicate VendorStatusChanged.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ret BOOLEAN; v_status TEXT; v_pres_status TEXT;
    v_ver_after INT; v_closed_after TIMESTAMPTZ;
    v_ev_revoked INT; v_ev_status INT; v_presence_closed_flag BOOLEAN;
BEGIN
    v_ret := public.remove_vendor(current_setting('s091.cred_closed')::uuid);

    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s091.cred_closed')::uuid;
    SELECT status, version, closed_at INTO v_pres_status, v_ver_after, v_closed_after
      FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_closed')::uuid;

    SELECT count(*) INTO v_ev_revoked FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_closed')::uuid;
    SELECT count(*) INTO v_ev_status FROM public.domain_events
     WHERE event_type = 'VendorStatusChanged'
       AND (payload->>'credential_ticket_id')::uuid = current_setting('s091.cred_closed')::uuid;
    SELECT (payload->>'presence_closed')::boolean INTO v_presence_closed_flag
      FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_closed')::uuid;

    IF v_ret
       AND v_status = 'REVOKED'
       AND v_pres_status = 'CLOSED'
       AND v_ev_revoked = 1
       AND v_ev_status = 0
       AND v_presence_closed_flag = false
       AND v_ver_after = current_setting('s091.closed_presence_version')::int
       AND v_closed_after = current_setting('s091.closed_presence_closed_at')::timestamptz THEN
        RAISE NOTICE '[PASS][4] already-CLOSED presence: credential REVOKED, exactly 1 event (no duplicate VendorStatusChanged), presence row untouched';
    ELSE
        RAISE EXCEPTION '[FAIL][4] ret=% ticket=% presence=% ev_revoked=% ev_status=% flag=% ver=%(want %) closed_at=%(want %)',
            v_ret, v_status, v_pres_status, v_ev_revoked, v_ev_status, v_presence_closed_flag,
            v_ver_after, current_setting('s091.closed_presence_version'),
            v_closed_after, current_setting('s091.closed_presence_closed_at');
    END IF;
END $$;

-- =========================================================================
-- [5] NO PRESENCE AT ALL — a never-checked-in credential revokes cleanly.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_ret BOOLEAN; v_status TEXT; v_ev_revoked INT; v_ev_status INT;
BEGIN
    v_ret := public.remove_vendor(current_setting('s091.cred_nopres')::uuid);

    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s091.cred_nopres')::uuid;
    SELECT count(*) INTO v_ev_revoked FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_nopres')::uuid;
    SELECT count(*) INTO v_ev_status FROM public.domain_events
     WHERE event_type = 'VendorStatusChanged'
       AND (payload->>'credential_ticket_id')::uuid = current_setting('s091.cred_nopres')::uuid;

    IF v_ret AND v_status = 'REVOKED' AND v_ev_revoked = 1 AND v_ev_status = 0 THEN
        RAISE NOTICE '[PASS][5] presence-less credential revoked; exactly 1 event';
    ELSE
        RAISE EXCEPTION '[FAIL][5] ret=% ticket=% ev_revoked=% ev_status=% (want t,REVOKED,1,0)',
            v_ret, v_status, v_ev_revoked, v_ev_status;
    END IF;
END $$;

-- =========================================================================
-- [6] SCOPE GUARDS — attendee ticket, other-terminal state, unknown id.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_type_denied BOOLEAN := false; v_term_denied BOOLEAN := false; v_missing BOOLEAN := false;
    v_attendee_status TEXT; v_expired_status TEXT; v_ev INT;
BEGIN
    -- [6a] remove_vendor is not a general ticket-revocation surface.
    BEGIN
        PERFORM public.remove_vendor('7d910000-0000-0000-0000-0000000000a1');
    EXCEPTION WHEN check_violation THEN v_type_denied := true;
    END;

    -- [6b] a credential already dead by another path is NOT re-stamped REVOKED.
    BEGIN
        PERFORM public.remove_vendor(current_setting('s091.cred_expired')::uuid);
    EXCEPTION WHEN check_violation THEN v_term_denied := true;
    END;

    -- [6c] unknown id.
    BEGIN
        PERFORM public.remove_vendor('00000000-0000-0000-0000-00000000dead');
    EXCEPTION WHEN no_data_found THEN v_missing := true;
    END;

    RESET ROLE;
    SELECT status INTO v_attendee_status FROM public.ticket WHERE id = '7d910000-0000-0000-0000-0000000000a1';
    SELECT status INTO v_expired_status  FROM public.ticket WHERE id = current_setting('s091.cred_expired')::uuid;
    SELECT count(*) INTO v_ev FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id IN ('7d910000-0000-0000-0000-0000000000a1', current_setting('s091.cred_expired')::uuid);

    IF v_type_denied AND v_term_denied AND v_missing
       AND v_attendee_status = 'PAYMENT_PENDING' AND v_expired_status = 'EXPIRED' AND v_ev = 0 THEN
        RAISE NOTICE '[PASS][6] attendee ticket + EXPIRED credential + unknown id all refused; no state change, no events';
    ELSE
        RAISE EXCEPTION '[FAIL][6] type_denied=% term_denied=% missing=% attendee=% expired=% events=%',
            v_type_denied, v_term_denied, v_missing, v_attendee_status, v_expired_status, v_ev;
    END IF;
END $$;

-- =========================================================================
-- [10] PARTIAL-REMOVAL RECOVERY — already-REVOKED credential, still-open listing.
--      Closes the orphaned listing and emits ONLY VendorStatusChanged. This is
--      the branch the early-return does not cover; without it, an unconditional
--      VendorCredentialRevoked emission passes every other assertion.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ret BOOLEAN; v_status TEXT; v_pres_status TEXT; v_closed_at TIMESTAMPTZ;
    v_ev_revoked INT; v_ev_status INT; v_old_status TEXT;
BEGIN
    v_ret := public.remove_vendor(current_setting('s091.cred_orphan')::uuid);

    RESET ROLE;
    SELECT status INTO v_status FROM public.ticket WHERE id = current_setting('s091.cred_orphan')::uuid;
    SELECT status, closed_at INTO v_pres_status, v_closed_at
      FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_orphan')::uuid;

    SELECT count(*) INTO v_ev_revoked FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_orphan')::uuid;
    SELECT count(*), max(payload->>'old_status') INTO v_ev_status, v_old_status
      FROM public.domain_events
     WHERE event_type = 'VendorStatusChanged'
       AND (payload->>'credential_ticket_id')::uuid = current_setting('s091.cred_orphan')::uuid;

    IF v_ret
       AND v_status = 'REVOKED'
       AND v_pres_status = 'CLOSED'
       AND v_closed_at IS NOT NULL
       AND v_ev_revoked = 0
       AND v_ev_status = 1
       AND v_old_status = 'LIVE' THEN
        RAISE NOTICE '[PASS][10] partial-removal recovery: orphaned LIVE listing CLOSED; ONLY VendorStatusChanged emitted (no revoked-event for a credential this call did not transition)';
    ELSE
        RAISE EXCEPTION '[FAIL][10] ret=% ticket=% presence=% closed_at=% ev_revoked=%(want 0) ev_status=%(want 1) old_status=%',
            v_ret, v_status, v_pres_status, v_closed_at, v_ev_revoked, v_ev_status, v_old_status;
    END IF;
END $$;

-- =========================================================================
-- [7] CAPACITY PIN — tickets_sold is deliberately NOT released by a removal.
--     Three credentials were revoked above; if a future change starts
--     decrementing, this fails loudly instead of drifting in silence.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_before INT; v_after INT;
BEGIN
    v_before := current_setting('s091.sold_before')::int;
    SELECT tickets_sold INTO v_after FROM public.gathering_tier WHERE id = current_setting('s091.tier')::uuid;
    IF v_before = 5 AND v_after = 5 THEN
        RAISE NOTICE '[PASS][7] capacity pin: tickets_sold stayed % across 3 revocations (slot NOT auto-released — deliberate, see migration header)', v_after;
    ELSE
        RAISE EXCEPTION '[FAIL][7] tickets_sold %->% (want 5->5; a change here means the deliberate no-release decision drifted)', v_before, v_after;
    END IF;
END $$;

-- =========================================================================
-- [8] EFFECTIVE ACL — live privilege bits, not trusted from the DDL text.
-- =========================================================================
-- 4-ROLE lock (MIGRATION_GRANT_CONVENTION.md, S050): anon=f, authenticated=t,
-- service_role=f, PUBLIC=f. service_role is asserted explicitly because omitting it
-- is exactly how the amend_tier drift shipped untested (20260721110000:438 revoked
-- from `PUBLIC, anon` only; s059[15] has been red ever since). S091 security review
-- caught the same omission here before merge — this assertion is its teeth.
RESET ROLE;
DO $$
BEGIN
    IF     has_function_privilege('authenticated', 'public.remove_vendor(uuid)', 'EXECUTE')
       AND NOT has_function_privilege('anon',         'public.remove_vendor(uuid)', 'EXECUTE')
       AND NOT has_function_privilege('service_role', 'public.remove_vendor(uuid)', 'EXECUTE')
       AND NOT has_function_privilege('public',       'public.remove_vendor(uuid)', 'EXECUTE') THEN
        RAISE NOTICE '[PASS][8a] ACL 4-role lock: EXECUTE granted to authenticated; revoked from anon, service_role and PUBLIC';
    ELSE
        RAISE EXCEPTION '[FAIL][8a] effective ACL wrong: authenticated=% anon=% service_role=% public=%',
            has_function_privilege('authenticated','public.remove_vendor(uuid)','EXECUTE'),
            has_function_privilege('anon','public.remove_vendor(uuid)','EXECUTE'),
            has_function_privilege('service_role','public.remove_vendor(uuid)','EXECUTE'),
            has_function_privilege('public','public.remove_vendor(uuid)','EXECUTE');
    END IF;
END $$;

-- [8b] anon's actual call fails at the ACL.
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_denied BOOLEAN := false;
BEGIN
    BEGIN
        PERFORM public.remove_vendor(current_setting('s091.cred_expired')::uuid);
    EXCEPTION WHEN insufficient_privilege THEN v_denied := true;
    END;
    IF v_denied THEN
        RAISE NOTICE '[PASS][8b] anon cannot EXECUTE remove_vendor (REVOKE FROM PUBLIC, anon holds)';
    ELSE
        RAISE EXCEPTION '[FAIL][8b] anon EXECUTEd remove_vendor';
    END IF;
END $$;

-- =========================================================================
-- [9] NO HARD DELETE (ADR-015) — revocation is a status transition, not a purge.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE v_rows INT; v_presences INT;
BEGIN
    SELECT count(*) INTO v_rows FROM public.ticket
     WHERE id IN (current_setting('s091.cred_live')::uuid,
                  current_setting('s091.cred_closed')::uuid,
                  current_setting('s091.cred_nopres')::uuid,
                  current_setting('s091.cred_expired')::uuid,
                  current_setting('s091.cred_orphan')::uuid);
    SELECT count(*) INTO v_presences FROM public.vendor_presence
     WHERE credential_id IN (current_setting('s091.cred_live')::uuid,
                             current_setting('s091.cred_closed')::uuid,
                             current_setting('s091.cred_orphan')::uuid);

    IF v_rows = 5 AND v_presences = 3 THEN
        RAISE NOTICE '[PASS][9] no hard DELETE: all 5 credential rows and all 3 presence rows survive revocation';
    ELSE
        RAISE EXCEPTION '[FAIL][9] tickets=% presences=% (want 5,3 — something was deleted)', v_rows, v_presences;
    END IF;
END $$;

RESET ROLE;
DO $$ BEGIN RAISE NOTICE '[S091] all assertions passed — organiser remove_vendor verified'; END $$;

ROLLBACK;
