-- Migration: fn_remove_vendor_tier_slot_release
-- Session: S091 (organiser-remove-vendor-rpc) — REVIEW REPAIR, applying RS091's
--   CHANGES verdict (docs/session-reviews/RS091.md, finding RS091-F2 HIGH).
-- Parent: 20260731100000_fn_remove_vendor.sql (this session's own RPC).
--
-- BYTE-PRESERVATION PROOF (trap-9 corollary, _TEMPLATE §4a): this body was
-- generated programmatically from `prosrc` of the LIVE function and edited in
-- exactly four anchored places — NEVER retyped, NEVER rebuilt from the parent
-- migration file. Reproducible in one query:
--   SELECT md5(prosrc) FROM pg_proc
--    WHERE oid = 'public.remove_vendor'::regproc;
--   BEFORE (S091 live body) = b5fbfaa4104bd488c5c643681b532ff1
--   AFTER  (this body)      = d83265f4df7e84d0c70f4b41b7b261fa
-- The complete semantic diff is four hunks: (1) two new DECLARE locals; (2) the
-- locked authoritative read also selects attributes->>'tier_id'; (3) the new
-- never-paid slot release inside the existing `IF v_status <> 'REVOKED'` block;
-- (4) the payload's hard-coded 'tier_slot_released', false becomes the truthful
-- v_slot_released, and gains 'tier_id'. Every other byte is unchanged.
--
-- WHY (RS091-F2, HIGH — CONFIRMED): the shipped RPC deliberately released no
-- tier capacity, citing the PAID refund precedent. That precedent is INVERTED
-- for the state a removed no-show is overwhelmingly in. A vendor credential is
-- born PAYMENT_PENDING (minted through initiate_ticket_purchase,
-- 20260708110001:188-192) holding a reserved gathering_tier.tickets_sold slot,
-- and the only two decrementers in the codebase — expire_pending_tickets
-- (20260702100000:92-96) and confirm_ticket_payment's failed/refund branches
-- (20260714090000:473, :567) — BOTH require status = 'PAYMENT_PENDING', which
-- the revocation overwrites. Once REVOKED the slot was unreachable forever, and
-- amend_tier refuses vendor tiers outright (20260721110000:339), so the
-- organiser could not even raise capacity to compensate. Six removals on a
-- 20-slot Food Pitch tier left six phantom units and no path to reclaim them —
-- the feature's own headline use case ("remove the no-show so someone else can
-- take the pitch") could not complete. Pre-S091 the expiry sweep would have
-- released every unpaid one of them automatically.
--
-- WHAT CHANGES: a revocation that transitions a PAYMENT_PENDING credential with
-- NO PaymentIntentVerified event (positive proof of never-paid, the same
-- discriminator confirm_ticket_payment's HIGH-1 guard uses) now decrements the
-- tier by one, clamped at zero, and records 'tier_slot_released': true in
-- VendorCredentialRevoked. Everything else is byte-unchanged.
--
-- WHAT DELIBERATELY DOES NOT CHANGE:
--   * A PAID credential (ISSUED / CHECKED_IN, or a PAYMENT_PENDING one whose
--     payment verified out of band) still keeps its slot consumed — the PAID
--     refund precedent (20260713100003_fn_mark_ticket_refund_executed) applies
--     there, and that money case remains the counsel-adjacent settlement
--     follow-up's. prior_status + tier_slot_released are its hooks.
--   * The idempotent re-call still releases nothing: the release lives inside
--     the `v_status <> 'REVOKED'` block, so only the call that actually
--     transitions the credential can decrement. No double-release.
--   * Still no refund, still no hard DELETE (ADR-015), still terminal (ADR-014).
--
-- CROSS-FUNCTION INVARIANT (paired with 20260801100001, RS091-F1): the slot of a
-- never-paid revoked credential is released HERE, exactly once. The REVOKED
-- branch added to confirm_ticket_payment in that migration therefore touches
-- capacity on NO path — a release there would be the second decrement for one
-- reservation. The two migrations are a pair; read them together.
--
-- LOCK ORDER: gathering → ticket → tier → vendor_presence. RS091-F2 proposed
-- gathering → tier → ticket; taking the tier BEFORE the ticket would invert
-- confirm_ticket_payment's own ticket→tier order (20260714090000:253-257) and
-- open a genuine deadlock cycle on the money path, so the established order
-- wins. The release is a bare row-locked UPDATE with a GREATEST clamp — the
-- failed branch's exact shape, no read-modify-write.
--
-- Traps: #1 (4-role REVOKE), #2 (auth.uid()), #3 (events after every mutation,
-- no RAISE after). Forward-only. No rollback migration.
-- Authority: RS091-F2 · ADR-014 · ADR-015 · ADR-016 · Vol 14 Ch2/Ch3.

CREATE OR REPLACE FUNCTION public.remove_vendor(
    p_credential_ticket_id  UUID
)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_caller_uid       UUID;
    v_person_id        UUID;
    v_gathering_id     UUID;
    v_organiser_id     UUID;
    v_ticket_type      TEXT;
    v_status           TEXT;
    v_team_id          UUID;
    v_company_id       UUID;
    v_presence_id      UUID;
    v_presence_status  TEXT;
    v_revoked_now      BOOLEAN := false;
    v_presence_closed  BOOLEAN := false;
    v_tier_id          UUID;
    v_slot_released    BOOLEAN := false;
    v_now              TIMESTAMPTZ := now();
BEGIN
    v_caller_uid := auth.uid();
    IF v_caller_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to remove a vendor'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT prsn.id INTO v_person_id
      FROM public.person prsn
     WHERE prsn.auth_user_id = v_caller_uid;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No Person record found for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Unlocked pre-read: which gathering owns this credential? (Lock-order note
    -- above.) A random-UUID prober learns only "this v4 uuid is/isn't a ticket" —
    -- the same disclosure every id-keyed RPC in this codebase carries.
    SELECT tk.gathering_id INTO v_gathering_id
      FROM public.ticket tk
     WHERE tk.id = p_credential_ticket_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor credential % not found', p_credential_ticket_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Lock the parent gathering FIRST and authorize against it, before reading
    -- any vendor reference data (create_vendor_tier's authorize-then-resolve
    -- posture — a non-organiser is rejected before it can probe team/company ids).
    SELECT g.organiser_id INTO v_organiser_id
      FROM public.gathering g
     WHERE g.id = v_gathering_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Gathering % not found', v_gathering_id
            USING ERRCODE = 'no_data_found';
    END IF;

    -- Opaque denial (deactivate_venue's wording, 20260717120003:73-74). The ids are
    -- deliberately NOT interpolated: any authenticated caller holding a ticket id
    -- could otherwise confirm it is a real ticket AND learn which gathering owns it
    -- — a cross-tenant mapping the caller has no right to (S091 security review, LOW).
    IF v_organiser_id <> v_person_id THEN
        RAISE EXCEPTION 'Only the organiser of this gathering may remove a vendor'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Authoritative read of the credential, now under both locks. tier_id comes
    -- off the same locked row (initiate_ticket_purchase stamps it into
    -- attributes; a ticket never changes tier) — it is what the RS091-F2 slot
    -- release below decrements.
    SELECT tk.ticket_type, tk.status, tk.vendor_team_id,
           (tk.attributes->>'tier_id')::uuid
      INTO v_ticket_type, v_status, v_team_id, v_tier_id
      FROM public.ticket tk
     WHERE tk.id = p_credential_ticket_id
       FOR UPDATE;

    -- Defensive: the pre-read saw this row, but re-check under the lock rather
    -- than letting NULLs fall through every comparison below (NULL <> 'vendor'
    -- is NULL, so an absent row would skip both guards and return a bare true).
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Vendor credential % not found', p_credential_ticket_id
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_ticket_type <> 'vendor' THEN
        RAISE EXCEPTION 'Ticket % is not a vendor credential (ticket_type=%) — remove_vendor manages vendor credentials only',
            p_credential_ticket_id, v_ticket_type
            USING ERRCODE = 'check_violation';
    END IF;

    -- Terminal-by-another-path guard. REVOKED falls through as the idempotent
    -- no-op; every other terminal state is refused (see GUARDS above).
    IF v_status <> 'REVOKED'
       AND v_status NOT IN ('PAYMENT_PENDING', 'ISSUED', 'CHECKED_IN') THEN
        RAISE EXCEPTION 'Vendor credential % is in terminal status % — it is already ended by another path and cannot be revoked',
            p_credential_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    -- Company (event payload parity with vendor_status_toggle). NULL-safe: a
    -- malformed credential with no team simply carries NULLs into the payload.
    IF v_team_id IS NOT NULL THEN
        SELECT vt.vendor_company_id INTO v_company_id
          FROM public.vendor_team vt
         WHERE vt.id = v_team_id;
    END IF;

    -- ── Mutation 1: revoke the credential (skipped if already REVOKED). ──
    IF v_status <> 'REVOKED' THEN
        UPDATE public.ticket
           SET status  = 'REVOKED',
               version = version + 1
         WHERE id = p_credential_ticket_id;

        v_revoked_now := true;

        -- ── Mutation 1b (RS091-F2): release the tier slot of a NEVER-PAID
        -- credential. The original S091 body released nothing and cited the PAID
        -- refund precedent — but that precedent is inverted for the UNPAID
        -- PAYMENT_PENDING state a removed no-show is overwhelmingly in: there,
        -- expire_pending_tickets (20260702100000:92-96) RELEASES. Without this,
        -- REVOKED burned the slot forever — the two decrementers in the codebase
        -- both require status = 'PAYMENT_PENDING', which the revoke above has
        -- just overwritten, and amend_tier refuses vendor tiers outright
        -- (20260721110000:339). Six removals on a 20-slot vendor tier left six
        -- phantom units and no RPC anywhere able to reclaim them, so the
        -- feature's own headline use case ("remove the no-show so someone else
        -- can take the pitch") could not complete.
        --
        -- NEVER-PAID is proven positively, not assumed: no PaymentIntentVerified
        -- for this ticket (the same discriminator confirm_ticket_payment's
        -- HIGH-1 guard uses). A PAID credential (ISSUED/CHECKED_IN, or a
        -- PAYMENT_PENDING one whose webhook verified out-of-band) keeps its slot
        -- consumed exactly as before — that money case stays with the
        -- counsel-adjacent settlement follow-up, and prior_status +
        -- tier_slot_released in the payload are its hooks.
        --
        -- LOCK ORDER: ticket → tier, matching EVERY existing capacity path
        -- (confirm_ticket_payment's failed/refund releases, the expiry sweep,
        -- initiate_ticket_purchase's check-and-reserve). RS091-F2 suggested
        -- gathering → tier → ticket; taking the tier BEFORE the ticket would
        -- invert confirm_ticket_payment's order and create a real deadlock
        -- cycle on the money path, so the established order wins. The bare
        -- row-locked UPDATE with the GREATEST clamp is the failed branch's
        -- shape (20260714090000:565-569) — no read-modify-write, no lost update.
        IF v_status = 'PAYMENT_PENDING'
           AND v_tier_id IS NOT NULL
           AND NOT EXISTS (
               SELECT 1
                 FROM public.domain_events de
                WHERE de.aggregate_type = 'Ticket'
                  AND de.aggregate_id   = p_credential_ticket_id
                  AND de.event_type     = 'PaymentIntentVerified'
           ) THEN
            UPDATE public.gathering_tier
               SET tickets_sold = GREATEST(tickets_sold - 1, 0)
             WHERE id = v_tier_id;

            v_slot_released := true;
        END IF;
    END IF;

    -- ── Mutation 2: close the listing, if one is still open. ──
    -- UNIQUE(credential_id) on vendor_presence makes this at most one row. The
    -- DONE transition is vendor_status_toggle's, reused verbatim in effect
    -- (status CLOSED + closed_at stamp + version bump); an already-CLOSED
    -- presence is left untouched, so a re-call emits nothing for it.
    SELECT vp.id, vp.status
      INTO v_presence_id, v_presence_status
      FROM public.vendor_presence vp
     WHERE vp.credential_id = p_credential_ticket_id
       FOR UPDATE;

    IF v_presence_id IS NOT NULL AND v_presence_status <> 'CLOSED' THEN
        UPDATE public.vendor_presence
           SET status    = 'CLOSED',
               closed_at = v_now,
               version   = version + 1
         WHERE id = v_presence_id;

        v_presence_closed := true;
    END IF;

    -- Nothing changed → idempotent success, no duplicate events (deactivate_venue's
    -- already-inactive return).
    IF NOT v_revoked_now AND NOT v_presence_closed THEN
        RETURN true;
    END IF;

    -- ── Events: appended AFTER both mutations; no RAISE follows (trap #3). ──
    -- References only, no personal data — the store is append-only and cannot
    -- honour a DPPA erasure by deletion (CONCEPT_EventStore_PII_Erasure).
    IF v_revoked_now THEN
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'Ticket',
            p_credential_ticket_id,
            'VendorCredentialRevoked',
            1,
            jsonb_build_object(
                'credential_ticket_id', p_credential_ticket_id,
                'gathering_id',         v_gathering_id,
                'vendor_team_id',       v_team_id,
                'vendor_company_id',    v_company_id,
                'prior_status',         v_status,
                'removed_by',           v_person_id,
                'presence_closed',      v_presence_closed,
                'tier_id',              v_tier_id,
                'tier_slot_released',   v_slot_released,
                'revoked_at',           v_now
            ),
            jsonb_build_object('source', 'rpc:remove_vendor', 'version', 1),
            v_person_id
        );
    END IF;

    IF v_presence_closed THEN
        -- Same event the vendor's own DONE toggle emits, so every vendor-console
        -- projection already understands it; the organiser origin is carried in
        -- metadata.source + payload.organiser_removed rather than a parallel type.
        INSERT INTO public.domain_events (
            aggregate_type, aggregate_id, event_type, event_version,
            payload, metadata, recorded_by
        )
        VALUES (
            'VendorPresence',
            v_presence_id,
            'VendorStatusChanged',
            1,
            jsonb_build_object(
                'vendor_presence_id',   v_presence_id,
                'vendor_team_id',       v_team_id,
                'vendor_company_id',    v_company_id,
                'gathering_id',         v_gathering_id,
                'command',              'DONE',
                'old_status',           v_presence_status,
                'new_status',           'CLOSED',
                'organiser_removed',    true,
                'credential_ticket_id', p_credential_ticket_id
            ),
            jsonb_build_object('source', 'rpc:remove_vendor', 'version', 1),
            v_person_id
        );
    END IF;

    RETURN true;
END;
$$;

COMMENT ON FUNCTION public.remove_vendor(UUID) IS
    'S091 (+RS091-F2 repair): organiser-gated vendor credential revocation (design spec §8 gap). Sets ticket.status=REVOKED on a vendor credential the caller organises, CLOSEs any open vendor_presence for it, and RELEASES the gathering_tier.tickets_sold slot when the credential was never paid (PAYMENT_PENDING with no PaymentIntentVerified); a PAID credential keeps its slot consumed. Idempotent; emits VendorCredentialRevoked (+ VendorStatusChanged when a listing actually closed). Does NOT refund the credential fee — see the migration header.';

-- Grant posture re-stated because CREATE OR REPLACE preserves the ACL but the
-- posture must survive a from-scratch apply (trap #1). MIGRATION_GRANT_CONVENTION.md
-- (S050) — name ALL FOUR grantees, then GRANT back only what the suite asserts.
-- s091[8a] verifies the effective bits live via has_function_privilege.
REVOKE EXECUTE ON FUNCTION public.remove_vendor(UUID)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.remove_vendor(UUID) TO authenticated;
