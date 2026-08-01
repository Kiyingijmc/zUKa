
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

