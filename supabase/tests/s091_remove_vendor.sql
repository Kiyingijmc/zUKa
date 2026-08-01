-- =====================================================================
-- S091 (organiser-remove-vendor-rpc) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Scope (migrations under test):
--   20260731100000_fn_remove_vendor.sql
--     remove_vendor(p_credential_ticket_id UUID) RETURNS BOOLEAN
--   20260801100000_fn_remove_vendor_tier_slot_release.sql          (RS091-F2)
--     never-paid revocation releases the gathering_tier slot
--   20260801100001_fn_confirm_ticket_payment_revoked_credential.sql (RS091-F1)
--     a webhook delivery for a REVOKED credential no longer 500-loops
--
-- Design authority: docs/superpowers/specs/2026-07-21-vendor-organiser-door-
--   slot-split-design.md §8 (the "organiser remove vendor" gap this closes) and
--   §9 ("Remove a vendor mid-event -> deactivate -> CLOSED") · ADR-014
--   (revocation is human) · ADR-015 (append-only events; no hard DELETE) ·
--   docs/session-reviews/RS091.md (the CHANGES verdict this suite re-pins).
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
--  [11] PAID-STATE REMOVALS (RS091-F5). The design's headline case — removing a
--       vendor MID-EVENT — is a CHECKED_IN credential, and the pre-repair suite
--       had no fixture outside PAYMENT_PENDING. Two credentials are now paid
--       through the REAL confirm_ticket_payment and one of them scanned in
--       through the REAL check_in_ticket, so its vendor_presence row is the one
--       production creates; a third (cred_seeded) is in a paid state with NO
--       payment event, the shape a direct seed leaves. All three are removed:
--       prior_status carries 'ISSUED' / 'CHECKED_IN', the LIVE listing closes,
--       redeemed_at survives, and NONE releases a tier slot.
--  [13] WEBHOOK AFTER REMOVAL (RS091-F1). A credential revoked while its MoMo
--       payment was still in flight, driven through the REAL
--       confirm_ticket_payment: (a) a wrong amount flags MISMATCH and does not
--       transition; (b) a verified-successful delivery lands in the human
--       REFUND_QUEUED queue with reason 'credential_revoked_before_confirmation'
--       instead of raising check_violation (which 500-looped the webhook and
--       orphaned the money); (c) a failed delivery is an idempotent no-op; (d) a
--       replayed delivery for a credential that was ALREADY paid before it was
--       revoked is a no-op, not a second refund. No path touches capacity.
--   [7] CAPACITY SPLIT (RS091-F2 — this assertion previously pinned the exact
--       opposite). A revocation releases gathering_tier.tickets_sold when the
--       credential was NEVER PAID (the state a removed no-show is in, and the
--       state expire_pending_tickets releases from), and leaves the slot
--       consumed when it was paid. Counted both ways, plus the truthful
--       tier_slot_released flag in every emitted payload.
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
    ('09100000-0000-0000-0000-0000000c0091'),  -- vendor owner C (the PAYMENT_PENDING credentials)
    ('09100000-0000-0000-0000-0000000d0091');  -- vendor owner D (the paid / webhook credentials)

INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing)
VALUES
    ('a9100000-0000-0000-0000-0000000a0091','09100000-0000-0000-0000-0000000a0091','Organiser A S091','+256700000910',true),
    ('a9100000-0000-0000-0000-0000000b0091','09100000-0000-0000-0000-0000000b0091','Organiser B S091','+256700000911',true),
    ('a9100000-0000-0000-0000-0000000c0091','09100000-0000-0000-0000-0000000c0091','Vendor Owner S091','+256700000912',true),
    ('a9100000-0000-0000-0000-0000000d0091','09100000-0000-0000-0000-0000000d0091','Vendor Owner D S091','+256700000913',true);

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

-- ── Vendor owner D — the PAID and WEBHOOK fixtures (RS091-F1 / RS091-F5). ────
-- A SECOND vendor Person is structural, not cosmetic: initiate_ticket_purchase
-- rate-limits to 5 PaymentIntentCreated per Person per 10 minutes
-- (20260702110001:151) and owner C is already at exactly 5. Four more
-- credentials under owner C would ZK429 and the fixtures would never exist.
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000d0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE v_company UUID;
BEGIN
    v_company := public.create_vendor_company('Vendor Co D S091', NULL, NULL);
    PERFORM set_config('s091.company_d', v_company::text, true);
    PERFORM set_config('s091.team_issued',  public.create_vendor_team(v_company, 'Crew Issued')::text, true);
    PERFORM set_config('s091.team_checked', public.create_vendor_team(v_company, 'Crew CheckedIn')::text, true);
    PERFORM set_config('s091.team_webhook', public.create_vendor_team(v_company, 'Crew Webhook')::text, true);
    PERFORM set_config('s091.team_webfail', public.create_vendor_team(v_company, 'Crew WebhookFailed')::text, true);
    PERFORM set_config('s091.team_seeded',  public.create_vendor_team(v_company, 'Crew Seeded')::text, true);
END $$;

-- tx_ref is captured this time: the webhook assertions [13] drive the REAL
-- confirm_ticket_payment against these credentials, and tx_ref is its key.
DO $$
DECLARE r RECORD;
BEGIN
    PERFORM public.accept_vendor_terms(
        current_setting('s091.company_d')::uuid,
        '69100000-0000-0000-0000-000000000001',
        current_setting('s091.terms')::uuid);

    SELECT rvc.ticket_id, rvc.tx_ref, rvc.amount_ugx INTO r
      FROM public.register_vendor_credential(
          '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
          current_setting('s091.team_issued')::uuid, current_setting('s091.terms')::uuid, NULL) rvc;
    PERFORM set_config('s091.cred_issued', r.ticket_id::text, true);
    PERFORM set_config('s091.tx_issued',   r.tx_ref, true);
    PERFORM set_config('s091.fee',         r.amount_ugx::text, true);

    SELECT rvc.ticket_id, rvc.tx_ref INTO r
      FROM public.register_vendor_credential(
          '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
          current_setting('s091.team_checked')::uuid, current_setting('s091.terms')::uuid, NULL) rvc;
    PERFORM set_config('s091.cred_checked', r.ticket_id::text, true);
    PERFORM set_config('s091.tx_checked',   r.tx_ref, true);

    SELECT rvc.ticket_id, rvc.tx_ref INTO r
      FROM public.register_vendor_credential(
          '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
          current_setting('s091.team_webhook')::uuid, current_setting('s091.terms')::uuid, NULL) rvc;
    PERFORM set_config('s091.cred_webhook', r.ticket_id::text, true);
    PERFORM set_config('s091.tx_webhook',   r.tx_ref, true);

    SELECT rvc.ticket_id, rvc.tx_ref INTO r
      FROM public.register_vendor_credential(
          '69100000-0000-0000-0000-000000000001', current_setting('s091.tier')::uuid,
          current_setting('s091.team_webfail')::uuid, current_setting('s091.terms')::uuid, NULL) rvc;
    PERFORM set_config('s091.cred_webfail', r.ticket_id::text, true);
    PERFORM set_config('s091.tx_webfail',   r.tx_ref, true);
END $$;

-- cred_issued and cred_checked are PAID through the REAL webhook RPC, so each
-- carries a genuine PaymentIntentVerified event — the exact discriminator both
-- repairs read to tell "never paid" from "paid" — and a real ISSUED transition.
-- No hand-stamped status: a hand-set ISSUED would have no payment event and
-- would silently pass the never-paid branch for the wrong reason.
RESET ROLE;
DO $$
DECLARE v_status TEXT;
BEGIN
    SELECT cp.status INTO v_status
      FROM public.confirm_ticket_payment(
          current_setting('s091.tx_issued'), 'flw-s091-issued', 'successful',
          current_setting('s091.fee')::bigint, 'UGX') cp;
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][SETUP] cred_issued confirm expected ISSUED, got %', v_status;
    END IF;

    SELECT cp.status INTO v_status
      FROM public.confirm_ticket_payment(
          current_setting('s091.tx_checked'), 'flw-s091-checked', 'successful',
          current_setting('s091.fee')::bigint, 'UGX') cp;
    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION '[FAIL][SETUP] cred_checked confirm expected ISSUED, got %', v_status;
    END IF;

    -- Resolve the rotated qr_token BEFORE dropping to anon (anon holds no
    -- direct SELECT on ticket, by design).
    PERFORM set_config('s091.qr_checked',
        (SELECT tk.qr_token::text FROM public.ticket tk
          WHERE tk.id = current_setting('s091.cred_checked')::uuid), true);
END $$;

-- Organiser A opens a scanner session; cred_checked is then scanned in through
-- the REAL check_in_ticket, so its vendor_presence row is the one the vendor
-- branch creates in production (20260705110001:255-262) rather than a
-- hand-inserted approximation (RS091-F5).
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
SELECT public.create_scanner_session('69100000-0000-0000-0000-000000000001','910910');

RESET ROLE;
SET LOCAL ROLE anon;
DO $$
DECLARE v_tid UUID;
BEGIN
    SELECT cit.ticket_id INTO v_tid
      FROM public.check_in_ticket(current_setting('s091.qr_checked')::uuid, '910910') cit;
    IF v_tid IS NULL THEN
        RAISE EXCEPTION '[FAIL][SETUP] cred_checked scan returned no row (check-in denied)';
    END IF;
END $$;

RESET ROLE;
DO $$
DECLARE v_status TEXT; v_pres TEXT;
BEGIN
    SELECT tk.status INTO v_status FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_checked')::uuid;
    SELECT vp.status INTO v_pres FROM public.vendor_presence vp
     WHERE vp.credential_id = current_setting('s091.cred_checked')::uuid;
    IF v_status <> 'CHECKED_IN' OR v_pres IS DISTINCT FROM 'LIVE' THEN
        RAISE EXCEPTION '[FAIL][SETUP] cred_checked expected CHECKED_IN + LIVE presence, got %/%',
            v_status, v_pres;
    END IF;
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

-- cred_seeded: a vendor credential in a PAID state that carries NO payment
-- event — the shape a direct seed / comp issuance leaves behind (s016's own
-- fixtures are exactly this). It exists to pin BOTH halves of the never-paid
-- guard: the PaymentIntentVerified proof alone would release this slot, because
-- there is no such event; only the prior_status = 'PAYMENT_PENDING' condition
-- stops it. It never went through initiate_ticket_purchase, so it holds no
-- tickets_sold unit to give back — releasing one would take a slot that belongs
-- to a real vendor. Not registered through the RPC, so it is NOT counted in
-- s091.sold_before.
INSERT INTO public.ticket
    (id, gathering_id, ticket_type, status, provenance_origin, price_ugx,
     vendor_team_id, attributes)
VALUES ('7d910000-0000-0000-0000-0000000000a2','69100000-0000-0000-0000-000000000001',
        'vendor','ISSUED','vendor_listing_fee',100000,
        current_setting('s091.team_seeded')::uuid,
        jsonb_build_object('tier_id', current_setting('s091.tier')));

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
    v_sold_before INT; v_sold_after INT;
BEGIN
    RESET ROLE;
    SELECT version, closed_at INTO v_ver_before, v_closed_before
      FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_live')::uuid;
    -- The RS091-F2 release lives INSIDE the `v_status <> 'REVOKED'` block, so a
    -- re-call must decrement nothing. A release hoisted outside that block
    -- would drain the tier one unit per organiser re-tap.
    SELECT tickets_sold INTO v_sold_before FROM public.gathering_tier
     WHERE id = current_setting('s091.tier')::uuid;

    SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
    SET LOCAL ROLE authenticated;
    v_ret := public.remove_vendor(current_setting('s091.cred_live')::uuid);

    RESET ROLE;
    SELECT version, closed_at INTO v_ver_after, v_closed_after
      FROM public.vendor_presence WHERE credential_id = current_setting('s091.cred_live')::uuid;
    SELECT tickets_sold INTO v_sold_after FROM public.gathering_tier
     WHERE id = current_setting('s091.tier')::uuid;

    SELECT count(*) INTO v_ev_revoked FROM public.domain_events
     WHERE event_type = 'VendorCredentialRevoked'
       AND aggregate_id = current_setting('s091.cred_live')::uuid;
    SELECT count(*) INTO v_ev_status FROM public.domain_events
     WHERE event_type = 'VendorStatusChanged'
       AND (payload->>'credential_ticket_id')::uuid = current_setting('s091.cred_live')::uuid;

    IF v_ret AND v_ev_revoked = 1 AND v_ev_status = 1
       AND v_ver_after = v_ver_before AND v_closed_after = v_closed_before
       AND v_sold_after = v_sold_before THEN
        RAISE NOTICE '[PASS][3] idempotent re-call: true, still exactly 1+1 events, presence version/closed_at unchanged, tier capacity not re-released';
    ELSE
        RAISE EXCEPTION '[FAIL][3] ret=% ev_revoked=% ev_status=% ver %->% closed_at %->% tickets_sold %->%',
            v_ret, v_ev_revoked, v_ev_status, v_ver_before, v_ver_after,
            v_closed_before, v_closed_after, v_sold_before, v_sold_after;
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
-- [11] PAID-STATE REMOVALS (RS091-F5) — the design's headline case.
--      cred_issued is ISSUED (paid, never scanned); cred_checked is CHECKED_IN
--      with the presence row check_in_ticket actually creates. Both are removed
--      mid-event. prior_status must carry the real state (it is the hook the
--      settlement follow-up reads), the LIVE listing must close, redeemed_at
--      must survive, and NEITHER may release a tier slot — they were paid.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
DECLARE
    v_ret_issued BOOLEAN; v_ret_checked BOOLEAN; v_ret_seeded BOOLEAN;
    v_issued_status TEXT; v_checked_status TEXT;
    v_issued_prior TEXT;  v_checked_prior TEXT;
    v_issued_rel BOOLEAN; v_checked_rel BOOLEAN;
    v_seeded_prior TEXT;  v_seeded_rel BOOLEAN; v_sold_across INT; v_sold_before_paid INT;
    v_pres_status TEXT; v_pres_closed_at TIMESTAMPTZ; v_redeemed TIMESTAMPTZ;
    v_ev_status INT; v_old_status TEXT;
BEGIN
    RESET ROLE;
    SELECT tickets_sold INTO v_sold_before_paid FROM public.gathering_tier
     WHERE id = current_setting('s091.tier')::uuid;

    SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
    SET LOCAL ROLE authenticated;
    v_ret_issued  := public.remove_vendor(current_setting('s091.cred_issued')::uuid);
    v_ret_checked := public.remove_vendor(current_setting('s091.cred_checked')::uuid);
    -- cred_seeded: paid state, NO payment event. Only the prior_status condition
    -- stops this one releasing a slot it never reserved.
    v_ret_seeded  := public.remove_vendor('7d910000-0000-0000-0000-0000000000a2');

    RESET ROLE;
    SELECT tickets_sold INTO v_sold_across FROM public.gathering_tier
     WHERE id = current_setting('s091.tier')::uuid;

    SELECT de.payload->>'prior_status', (de.payload->>'tier_slot_released')::boolean
      INTO v_seeded_prior, v_seeded_rel
      FROM public.domain_events de
     WHERE de.event_type = 'VendorCredentialRevoked'
       AND de.aggregate_id = '7d910000-0000-0000-0000-0000000000a2';

    SELECT tk.status INTO v_issued_status FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_issued')::uuid;
    SELECT tk.status, tk.redeemed_at INTO v_checked_status, v_redeemed FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_checked')::uuid;

    SELECT de.payload->>'prior_status', (de.payload->>'tier_slot_released')::boolean
      INTO v_issued_prior, v_issued_rel
      FROM public.domain_events de
     WHERE de.event_type = 'VendorCredentialRevoked'
       AND de.aggregate_id = current_setting('s091.cred_issued')::uuid;
    SELECT de.payload->>'prior_status', (de.payload->>'tier_slot_released')::boolean
      INTO v_checked_prior, v_checked_rel
      FROM public.domain_events de
     WHERE de.event_type = 'VendorCredentialRevoked'
       AND de.aggregate_id = current_setting('s091.cred_checked')::uuid;

    SELECT vp.status, vp.closed_at INTO v_pres_status, v_pres_closed_at
      FROM public.vendor_presence vp
     WHERE vp.credential_id = current_setting('s091.cred_checked')::uuid;
    SELECT count(*), max(de.payload->>'old_status') INTO v_ev_status, v_old_status
      FROM public.domain_events de
     WHERE de.event_type = 'VendorStatusChanged'
       AND (de.payload->>'credential_ticket_id')::uuid = current_setting('s091.cred_checked')::uuid;

    IF v_ret_issued AND v_ret_checked AND v_ret_seeded
       AND v_issued_status = 'REVOKED' AND v_checked_status = 'REVOKED'
       AND v_issued_prior = 'ISSUED' AND v_checked_prior = 'CHECKED_IN'
       AND v_seeded_prior = 'ISSUED'
       AND v_issued_rel = false AND v_checked_rel = false AND v_seeded_rel = false
       AND v_sold_across = v_sold_before_paid
       AND v_pres_status = 'CLOSED' AND v_pres_closed_at IS NOT NULL
       AND v_ev_status = 1 AND v_old_status = 'LIVE'
       AND v_redeemed IS NOT NULL THEN
        RAISE NOTICE '[PASS][11] paid-state removals: ISSUED, CHECKED_IN and payment-event-less credentials revoked, prior_status carries the real state, real LIVE presence CLOSED, redeemed_at intact, NONE released a slot (tickets_sold stayed %)', v_sold_across;
    ELSE
        RAISE EXCEPTION '[FAIL][11] ret=%/%/% status=%/% prior=%/%/% released=%/%/% tickets_sold %->% presence=% closed_at=% ev_status=% old=% redeemed_at=%',
            v_ret_issued, v_ret_checked, v_ret_seeded, v_issued_status, v_checked_status,
            v_issued_prior, v_checked_prior, v_seeded_prior,
            v_issued_rel, v_checked_rel, v_seeded_rel,
            v_sold_before_paid, v_sold_across,
            v_pres_status, v_pres_closed_at, v_ev_status, v_old_status, v_redeemed;
    END IF;
END $$;

-- =========================================================================
-- [13] WEBHOOK AFTER REMOVAL (RS091-F1) — the money path this RPC re-opened.
--      A vendor credential is PAYMENT_PENDING with a live Flutterwave tx_ref
--      for the whole MoMo confirm + retry window, which is exactly when an
--      organiser removes a no-show. Pre-repair, the delivery raised
--      check_violation, the Edge Function 500'd on every retry, and the money
--      sat at the PSP with nothing in the human refund queue.
--      Two credentials are revoked here first (both never paid, so both
--      release their slot), then the REAL confirm_ticket_payment is driven
--      against them. Capacity is snapshotted AFTER the revocations so the
--      "webhook touches no capacity" claim is measured, not assumed.
-- =========================================================================
RESET ROLE;
SET LOCAL "request.jwt.claim.sub" TO '09100000-0000-0000-0000-0000000a0091';
SET LOCAL ROLE authenticated;
DO $$
BEGIN
    PERFORM public.remove_vendor(current_setting('s091.cred_webhook')::uuid);
    PERFORM public.remove_vendor(current_setting('s091.cred_webfail')::uuid);
END $$;

RESET ROLE;
DO $$ BEGIN
    PERFORM set_config('s091.sold_after_revoke',
        (SELECT tickets_sold::text FROM public.gathering_tier
          WHERE id = current_setting('s091.tier')::uuid), true);
END $$;

-- [13a] MISMATCH still outranks everything: a sum we do not trust is flagged
--       for a human and NOT routed to the refund queue.
RESET ROLE;
DO $$
DECLARE
    v_status TEXT; v_proc BOOLEAN; v_ticket TEXT; v_ev INT; v_at TEXT; v_queued INT;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_proc
      FROM public.confirm_ticket_payment(
          current_setting('s091.tx_webhook'), 'flw-s091-mismatch', 'successful',
          current_setting('s091.fee')::bigint + 1, 'UGX') cp;

    SELECT tk.status INTO v_ticket FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_webhook')::uuid;
    SELECT count(*), max(de.payload->>'ticket_status_at_delivery') INTO v_ev, v_at
      FROM public.domain_events de
     WHERE de.event_type = 'PaymentIntentFailed'
       AND de.aggregate_id = current_setting('s091.cred_webhook')::uuid;
    SELECT count(*) INTO v_queued FROM public.domain_events de
     WHERE de.event_type = 'PaidTicketRefundQueued'
       AND de.aggregate_id = current_setting('s091.cred_webhook')::uuid;

    IF v_status = 'MISMATCH' AND NOT v_proc AND v_ticket = 'REVOKED'
       AND v_ev = 1 AND v_at = 'REVOKED' AND v_queued = 0 THEN
        RAISE NOTICE '[PASS][13a] wrong-amount delivery for a REVOKED credential: MISMATCH flagged (ticket_status_at_delivery=REVOKED), no transition, nothing queued for refund';
    ELSE
        RAISE EXCEPTION '[FAIL][13a] status=% already_processed=% ticket=% failed_events=% at=% queued=%',
            v_status, v_proc, v_ticket, v_ev, v_at, v_queued;
    END IF;
END $$;

-- [13b] The finding itself: a genuine verified payment for a credential the
--       organiser revoked mid-flight lands in the EXISTING human refund queue.
RESET ROLE;
DO $$
DECLARE
    v_status TEXT; v_proc BOOLEAN; v_ticket TEXT;
    v_verified INT; v_queued INT; v_reason TEXT; v_sold INT;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_proc
      FROM public.confirm_ticket_payment(
          current_setting('s091.tx_webhook'), 'flw-s091-ok', 'successful',
          current_setting('s091.fee')::bigint, 'UGX') cp;

    SELECT tk.status INTO v_ticket FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_webhook')::uuid;
    SELECT count(*) INTO v_verified FROM public.domain_events de
     WHERE de.event_type = 'PaymentIntentVerified'
       AND de.aggregate_id = current_setting('s091.cred_webhook')::uuid;
    SELECT count(*), max(de.payload->>'reason') INTO v_queued, v_reason
      FROM public.domain_events de
     WHERE de.event_type = 'PaidTicketRefundQueued'
       AND de.aggregate_id = current_setting('s091.cred_webhook')::uuid;
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
     WHERE id = current_setting('s091.tier')::uuid;

    IF v_status = 'REFUND_QUEUED' AND NOT v_proc AND v_ticket = 'REFUND_QUEUED'
       AND v_verified = 1 AND v_queued = 1
       AND v_reason = 'credential_revoked_before_confirmation'
       AND v_sold = current_setting('s091.sold_after_revoke')::int THEN
        RAISE NOTICE '[PASS][13b] verified payment for a REVOKED credential: REFUND_QUEUED + PaymentIntentVerified + PaidTicketRefundQueued(credential_revoked_before_confirmation); no 500-loop, no orphaned money, capacity untouched (released once, at revocation)';
    ELSE
        RAISE EXCEPTION '[FAIL][13b] status=% already_processed=% ticket=% verified=% queued=% reason=% tickets_sold=%(want %)',
            v_status, v_proc, v_ticket, v_verified, v_queued, v_reason,
            v_sold, current_setting('s091.sold_after_revoke');
    END IF;
END $$;

-- [13c] A failed delivery collects nothing, so it owes nothing — and must NOT
--       re-release the slot revocation already released.
RESET ROLE;
DO $$
DECLARE
    v_status TEXT; v_proc BOOLEAN; v_ticket TEXT; v_ev INT; v_sold INT;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_proc
      FROM public.confirm_ticket_payment(
          current_setting('s091.tx_webfail'), 'flw-s091-failed', 'failed',
          current_setting('s091.fee')::bigint, 'UGX') cp;

    SELECT tk.status INTO v_ticket FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_webfail')::uuid;
    SELECT count(*) INTO v_ev FROM public.domain_events de
     WHERE de.aggregate_id = current_setting('s091.cred_webfail')::uuid
       AND de.event_type IN ('PaymentIntentVerified','PaymentIntentFailed','PaidTicketRefundQueued');
    SELECT tickets_sold INTO v_sold FROM public.gathering_tier
     WHERE id = current_setting('s091.tier')::uuid;

    IF v_status = 'REVOKED' AND v_proc AND v_ticket = 'REVOKED' AND v_ev = 0
       AND v_sold = current_setting('s091.sold_after_revoke')::int THEN
        RAISE NOTICE '[PASS][13c] failed delivery for a REVOKED credential: idempotent no-op, no events, no second capacity release';
    ELSE
        RAISE EXCEPTION '[FAIL][13c] status=% already_processed=% ticket=% money_events=% tickets_sold=%(want %)',
            v_status, v_proc, v_ticket, v_ev, v_sold, current_setting('s091.sold_after_revoke');
    END IF;
END $$;

-- [13d] A credential that was ALREADY PAID before it was revoked (cred_issued,
--       revoked from ISSUED in [11]) must not be refunded twice by a replayed
--       webhook: the PaymentIntentVerified it already carries is the guard.
RESET ROLE;
DO $$
DECLARE
    v_status TEXT; v_proc BOOLEAN; v_ticket TEXT; v_verified INT; v_queued INT;
BEGIN
    SELECT cp.status, cp.already_processed INTO v_status, v_proc
      FROM public.confirm_ticket_payment(
          current_setting('s091.tx_issued'), 'flw-s091-issued-replay', 'successful',
          current_setting('s091.fee')::bigint, 'UGX') cp;

    SELECT tk.status INTO v_ticket FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_issued')::uuid;
    SELECT count(*) INTO v_verified FROM public.domain_events de
     WHERE de.event_type = 'PaymentIntentVerified'
       AND de.aggregate_id = current_setting('s091.cred_issued')::uuid;
    SELECT count(*) INTO v_queued FROM public.domain_events de
     WHERE de.event_type = 'PaidTicketRefundQueued'
       AND de.aggregate_id = current_setting('s091.cred_issued')::uuid;

    IF v_status = 'REVOKED' AND v_proc AND v_ticket = 'REVOKED'
       AND v_verified = 1 AND v_queued = 0 THEN
        RAISE NOTICE '[PASS][13d] replayed delivery for an already-paid, then-revoked credential: no-op, still exactly 1 PaymentIntentVerified, no second refund queued';
    ELSE
        RAISE EXCEPTION '[FAIL][13d] status=% already_processed=% ticket=% verified=%(want 1) queued=%(want 0)',
            v_status, v_proc, v_ticket, v_verified, v_queued;
    END IF;
END $$;

-- [13e] RS091-N2 (zuka-security independent re-review of the [13b] repair): the
--       PaidTicketRefundQueued grain [13b] just emitted (reason =
--       credential_revoked_before_confirmation) must NOT reach the attendee-
--       facing "the gathering is no longer happening" SMS/FCM copy — that copy
--       is false for a single-vendor removal. Drain for real and prove the
--       grain produced NO refund_queued_sms_v1 / refund_queued_fcm_v1 dispatch
--       row, scoped to [13b]'s own (owner_id, gathering_id) so an unrelated
--       fixture row elsewhere in the suite can't produce a false pass.
RESET ROLE;
DO $$
DECLARE
    v_owner UUID; v_gathering UUID; v_dispatched INT;
BEGIN
    SELECT tk.owner_id, tk.gathering_id INTO v_owner, v_gathering
      FROM public.ticket tk
     WHERE tk.id = current_setting('s091.cred_webhook')::uuid;

    PERFORM public.drain_notification_dispatch();

    SELECT count(*) INTO v_dispatched
      FROM public.notification_dispatch nd
     WHERE nd.owner_id     = v_owner
       AND nd.gathering_id = v_gathering
       AND nd.event_type   = 'PaidTicketRefundQueued';

    IF v_dispatched = 0 THEN
        RAISE NOTICE '[PASS][13e] credential-revoked refund grain excluded from drain — no false "gathering cancelled" SMS/FCM to the vendor';
    ELSE
        RAISE EXCEPTION '[FAIL][13e] drain minted % dispatch row(s) for the credential-revoked refund grain (want 0 — this is the false-copy regression RS091-N2 fixed)', v_dispatched;
    END IF;
END $$;

-- =========================================================================
-- [7] CAPACITY SPLIT (RS091-F2) — a never-paid revocation RELEASES the tier
--     slot; a paid one keeps it consumed. This assertion previously pinned
--     "never releases", which is what let the slot leak: the only two
--     decrementers in the codebase both require PAYMENT_PENDING, which the
--     revocation overwrites, and amend_tier refuses vendor tiers — so a
--     removed no-show's slot was unreachable forever.
--     9 credentials registered through the RPC; 5 revoked from PAYMENT_PENDING
--     (cred_live, cred_closed, cred_nopres, cred_webhook, cred_webfail) release;
--     3 revoked from a paid state (cred_issued, cred_checked, and the seeded
--     cred_seeded which never reserved a slot at all) do not; cred_orphan was
--     already REVOKED so it transitions nothing; cred_expired is refused.
-- =========================================================================
RESET ROLE;
DO $$
DECLARE
    v_before INT; v_after INT; v_released INT; v_kept INT; v_tier_mismatch INT;
BEGIN
    v_before := current_setting('s091.sold_before')::int;
    SELECT tickets_sold INTO v_after FROM public.gathering_tier WHERE id = current_setting('s091.tier')::uuid;

    SELECT count(*) FILTER (WHERE (de.payload->>'tier_slot_released')::boolean),
           count(*) FILTER (WHERE NOT (de.payload->>'tier_slot_released')::boolean),
           count(*) FILTER (WHERE de.payload->>'tier_id' IS DISTINCT FROM current_setting('s091.tier'))
      INTO v_released, v_kept, v_tier_mismatch
      FROM public.domain_events de
     WHERE de.event_type = 'VendorCredentialRevoked'
       AND (de.payload->>'gathering_id')::uuid = '69100000-0000-0000-0000-000000000001';

    IF v_before = 9 AND v_after = 4
       AND v_released = 5 AND v_kept = 3 AND v_tier_mismatch = 0 THEN
        RAISE NOTICE '[PASS][7] capacity split: tickets_sold %->% — 5 never-paid revocations released their slot, 3 paid-state ones kept it consumed, every payload carries the true tier_slot_released flag and the tier id', v_before, v_after;
    ELSE
        RAISE EXCEPTION '[FAIL][7] tickets_sold %->% (want 9->4) released=%(want 5) kept=%(want 3) tier_id_mismatches=%(want 0)',
            v_before, v_after, v_released, v_kept, v_tier_mismatch;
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
                  current_setting('s091.cred_orphan')::uuid,
                  current_setting('s091.cred_issued')::uuid,
                  current_setting('s091.cred_checked')::uuid,
                  current_setting('s091.cred_webhook')::uuid,
                  current_setting('s091.cred_webfail')::uuid,
                  '7d910000-0000-0000-0000-0000000000a2');
    SELECT count(*) INTO v_presences FROM public.vendor_presence
     WHERE credential_id IN (current_setting('s091.cred_live')::uuid,
                             current_setting('s091.cred_closed')::uuid,
                             current_setting('s091.cred_orphan')::uuid,
                             current_setting('s091.cred_checked')::uuid);

    IF v_rows = 10 AND v_presences = 4 THEN
        RAISE NOTICE '[PASS][9] no hard DELETE: all 10 credential rows and all 4 presence rows survive revocation (and the refund-queue routing)';
    ELSE
        RAISE EXCEPTION '[FAIL][9] tickets=% presences=% (want 10,4 — something was deleted)', v_rows, v_presences;
    END IF;
END $$;

RESET ROLE;
DO $$ BEGIN RAISE NOTICE '[S091] all assertions passed — organiser remove_vendor verified'; END $$;

ROLLBACK;
