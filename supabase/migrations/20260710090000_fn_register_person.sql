-- Migration: fn_register_person
-- Session: F003 (organiser-identity-provisioning) — FLUTTER TRACK, mixed session.
--          A founder-directed exception: this Flutter-track session touches
--          supabase/migrations/ because F002 proved Person-provisioning is the
--          real blocker to real organiser identity. The vendor S-chain is NOT
--          renumbered and NOT touched. Timestamp 20260710090000 is later-than-latest
--          (a parallel session landed S026 20260709120000 mid-work; this file was
--          bumped past it so it never interleaves the chain — zuka-reviewer F003).
-- Parent: F002 (go-live-organiser-flow — A-minimal identity via a dev seed)
--
-- Capability: Close the F002 provisioning gap. The shipped schema has NO path to
--             create a Person for a fresh auth.users account (no auth.users
--             trigger, no create-person RPC, person has no INSERT RLS), so a real
--             organiser who signs up gets `insufficient_privilege` from
--             create_gathering / publish_gathering / go_live (fn_rpc_auth_bind).
--             register_person is the self-serve provisioning RPC the client calls
--             right after Supabase Auth sign-up: it creates exactly one linked
--             person row, seeds its trust_profile, and captures DPPA consent as
--             typed arguments. This retires the F002 dev-seed deferral.
--
-- Mechanism (founder-confirmed §1a — Option B, an RPC, NOT an auth.users trigger):
--   Chosen for testability (pgTAP + the S021 concurrency harness can PROVE
--   no-duplicate-under-race), idempotency via the existing UNIQUE(auth_user_id),
--   typed display_name/consent args (not the client-writable raw_user_meta_data
--   channel), and a blast radius confined to public.person. Both rls_person.sql
--   ("person creation goes through register_person RPC (future session)") and
--   trust_profile.sql ("called by service_role during person onboarding (future
--   register_person RPC)") already name this function as the intended path.
--
-- Authority:  Vol 08 Ch2 (identity lifecycle, 0=VISITOR), Ch5 (verification
--               levels, L0=Anonymous), Ch10 (one account per verified phone)
--             Vol 23 / DPPA 2019 §12 (consent mandatory before data processing —
--               person.sql:9,68-70)
--             ADR-015 (append-only Event Store — PersonRegistered is emitted)
--             ADR-016 (Supabase-first; SECURITY DEFINER RPC for privileged writes)
--             SOUL.md red line 1 (trust never a number — trust_profile stays
--               non-exposed; register_person only SEEDS it via seed_trust_profile)
--
-- DRL impact: DRL-0 — provisioning only. No scoring, no predictions, no trust
--             labels. identity_level and verification_level are LEFT at the schema
--             default 0 (founder-directed): a signed-up account is not yet phone-
--             verified, and advancing identity is a separately-gated action.
--
-- RLS posture: unchanged. person INSERT stays closed to every client role (no
--   grant, no policy — rls_person.sql). Creation flows ONLY through this
--   SECURITY DEFINER function, which bypasses RLS as the table owner. No existing
--   migration, policy, or RPC is modified.
--
-- Forward-only. No rollback migration — corrections append per ADR-015.

-- ---------------------------------------------------------------------------
-- register_person — provision the Person for the authenticated caller.
--   Minimal by design: display_name + consent only. Phone is a separately-gated
--   verification flow (Vol 08 Ch10); locale/city/avatar are editable post-
--   registration through the existing column-restricted UPDATE-own grant
--   (rls_person.sql). Adding them here would be scope creep.
--   Idempotent: a second call for the same account returns the SAME person.id
--   and neither re-seeds the trust profile nor re-emits an event.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.register_person(
    p_display_name            TEXT,
    p_consent_data_processing BOOLEAN,
    p_consent_marketing       BOOLEAN DEFAULT false
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid       UUID;
    v_person_id UUID;
    v_name      TEXT;
BEGIN
    -- 1. Auth guard. Also prevents an ON CONFLICT miss on the NULL-permitting
    --    auth_user_id unique constraint (UNIQUE allows many NULLs).
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to register a Person'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- 2. DPPA gate (Vol 23 / DPPA §12): there is exactly one Person-create path
    --    and it CANNOT create a Person without data-processing consent. IS NOT
    --    TRUE also rejects a NULL consent argument.
    IF p_consent_data_processing IS NOT TRUE THEN
        RAISE EXCEPTION 'Data-processing consent is required to register (DPPA 2019 §12)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- 3. Validation. A server-side length bound too — the RPC is directly callable
    --    by any authenticated role, so the client's maxLength is not a trust
    --    boundary (zuka-security F003 LOW; zero-trust-of-client).
    v_name := btrim(coalesce(p_display_name, ''));
    IF v_name = '' THEN
        RAISE EXCEPTION 'A display name is required to register'
            USING ERRCODE = 'check_violation';
    END IF;
    IF char_length(v_name) > 120 THEN
        RAISE EXCEPTION 'Display name is too long (max 120 characters)'
            USING ERRCODE = 'check_violation';
    END IF;

    -- 4. Idempotent insert. The existing UNIQUE(auth_user_id) is the race guard:
    --    a concurrent duplicate conflicts and DO NOTHING returns no row.
    --    identity_level / verification_level are left at the schema default 0.
    INSERT INTO public.person (
        auth_user_id,
        display_name,
        consent_data_processing,
        consent_marketing
    )
    VALUES (
        v_uid,
        v_name,
        true,
        coalesce(p_consent_marketing, false)
    )
    ON CONFLICT (auth_user_id) DO NOTHING
    RETURNING id INTO v_person_id;

    -- 5. Already-provisioned branch: no row inserted → resolve the existing id and
    --    return WITHOUT re-seeding the trust profile or re-emitting an event.
    IF v_person_id IS NULL THEN
        SELECT id INTO v_person_id
          FROM public.person
         WHERE auth_user_id = v_uid;

        IF v_person_id IS NULL THEN
            -- Extreme race: the conflicting tx rolled back mid-flight. Retriable,
            -- not corruption — the caller may safely call register_person again.
            RAISE EXCEPTION 'Person provisioning contended — retry'
                USING ERRCODE = 'serialization_failure';
        END IF;

        RETURN v_person_id;
    END IF;

    -- 6. New-person branch. Seed the trust profile (reuses the existing idempotent
    --    RPC — creates trust_profile, back-links person.trust_profile_id, emits
    --    TrustProfileSeeded). register_person runs as the definer-owner, so this
    --    PERFORM passes seed_trust_profile's REVOKE-from-client-roles (EXECUTE is
    --    checked against the current owner, not the original caller).
    PERFORM public.seed_trust_profile(v_person_id);

    -- Emit PersonRegistered (ADR-015 — append-only, co-committed). DATA-MINIMISED
    -- (zuka-security F003 MED): the payload carries only person_id + consent flags +
    -- levels — NOT the display_name, auth_user_id, or email. The append-only store
    -- cannot honour DPPA erasure (no_delete/no_update triggers), so no personal data
    -- that lives erasably on the `person` row is duplicated here; person_id + consent
    -- flags + the automatic timestamp are all a consent audit needs. NOTE: no RAISE
    -- after this INSERT — a raised exception here would destroy the event with the
    -- row (domain-event rollback trap).
    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Person', v_person_id, 'PersonRegistered', 1,
        jsonb_build_object(
            'person_id',               v_person_id,
            'consent_data_processing', true,
            'consent_marketing',       coalesce(p_consent_marketing, false),
            'identity_level',          0,
            'verification_level',      0
        ),
        jsonb_build_object('source', 'rpc:register_person', 'version', 1),
        v_person_id
    );

    RETURN v_person_id;
END;
$$;

-- Grant hygiene (verified by effective ACL below, never inferred from this text).
-- On a fresh apply the Supabase default privileges grant EXECUTE to PUBLIC, anon,
-- authenticated, and service_role. anon inherits EXECUTE via the PUBLIC grant, so
-- revoking anon alone is NOT enough (proven: it leaves anon effective-true through
-- PUBLIC) — revoke PUBLIC *and* anon. The just-signed-up caller carries the
-- authenticated role, so it keeps its explicit grant; service_role keeps its own.
-- Target effective ACL: authenticated=true, service_role=true, anon=false.
REVOKE EXECUTE ON FUNCTION public.register_person(TEXT, BOOLEAN, BOOLEAN) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.register_person(TEXT, BOOLEAN, BOOLEAN) TO authenticated;
