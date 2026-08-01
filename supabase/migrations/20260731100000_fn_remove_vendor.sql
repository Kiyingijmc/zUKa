-- Migration: fn_remove_vendor
-- Session: S091 (organiser-remove-vendor-rpc) — D-track backend gap.
-- Parent pattern: 20260717120003_fn_deactivate_venue.sql (owner-gate + idempotent
--   return + event-after-row). Presence transition mirrors vendor_status_toggle's
--   DONE branch (20260708110002_fn_vendor_feed_console.sql).
-- Authority: docs/superpowers/specs/2026-07-21-vendor-organiser-door-slot-split-design.md
--   §8 ("An organiser 'remove vendor' RPC — grounding found no organiser-side
--   deactivate-credential path … flagged as a real gap") and §9 ("Remove a vendor
--   mid-event → deactivate → CLOSED"). ADR-014 (revocation is human), ADR-015
--   (append-only events), ADR-016 (modular monolith).
--
-- WHY: vendor lifecycle had two doors and no exit. A vendor self-registers
--   (register_vendor_credential) and toggles their own listing
--   (vendor_status_toggle) — but the ORGANISER, who owns the gathering, had no
--   way to revoke a no-show / misbehaving vendor's credential. That blocked D1
--   (the organiser vendor-management UI), whose vendor list needs a remove action.
--
-- ── SIGNATURE CHOICE (p_credential_ticket_id, not (team, gathering)) ──────────
-- ticket_vendor_credential_one_active_per_team_gathering_uidx (20260706120000)
-- makes (vendor_team_id, gathering_id) unique only across NON-TERMINAL
-- credentials. That shape is fine for a lookup, but wrong as this RPC's key for
-- two reasons:
--   1. IDEMPOTENCY. Once the credential is REVOKED it leaves the index predicate,
--      so a (team, gathering) key can no longer find it — a re-call could not tell
--      "already removed" from "never registered". A ticket id names the exact row
--      in every state, so the idempotent re-call is exact.
--   2. NO CROSS-CREDENTIAL MISFIRE. Revoking frees the index slot, so the team may
--      register AGAIN (paying the fee again). A stale organiser screen re-issuing a
--      (team, gathering)-keyed remove would silently kill that NEW credential. A
--      ticket id can only ever hit the row the organiser actually saw.
-- Precedent: deactivate_venue(p_venue_id) / deactivate_scanner_session are all
-- single-target-id RPCs. The uniqueness index still guarantees the organiser's
-- list has at most one active credential per team to point at.
--
-- ── GUARDS ───────────────────────────────────────────────────────────────────
--   * organiser-only — gathering.organiser_id must equal the caller's Person,
--     resolved from auth.uid() (trap #2 — never current_user, the definer/owner).
--     anon is denied by grant. Same gate create_vendor_tier already enforces, so
--     "who may manage this gathering's vendors" has ONE answer server-side
--     (design §9 / §10 "ownership is an authorization invariant").
--   * vendor credentials only — a non-vendor ticket_type is rejected. This RPC is
--     not a general ticket-revocation surface; attendee tickets keep their own
--     lifecycle (refund/expiry paths), untouched here.
--   * revocable states only — PAYMENT_PENDING / ISSUED / CHECKED_IN, exactly the
--     partial index's predicate. REVOKED → idempotent success. Any OTHER terminal
--     state (EXPIRED / FAILED / REFUNDED / REFUND_QUEUED / REJECTED) → rejected:
--     that credential is already dead by another path and re-stamping it REVOKED
--     would rewrite history the event store already tells.
--   * REVOKED is terminal (ADR-014) — there is no un-revoke here. Systems flag,
--     people act; if a removal was wrong, the vendor re-registers (a human act
--     with its own consent + fee), it is not silently reversed by a flag flip.
--
-- ── LOCK ORDER: gathering → ticket → vendor_presence ─────────────────────────
-- create_vendor_tier / create_tier take the gathering row FOR UPDATE first, and
-- the register path reaches the ticket underneath it. To avoid a deadlock cycle
-- this function takes the SAME order: an unlocked pre-read resolves the ticket's
-- gathering_id (a ticket never changes gathering, so the pre-read cannot go
-- stale for that purpose), then the gathering is locked, then the ticket row is
-- re-read FOR UPDATE — the authoritative read of status under both locks.
--
-- ── WHAT THIS DELIBERATELY DOES NOT DO ───────────────────────────────────────
--   * NO tier capacity release. gathering_tier.tickets_sold is NOT decremented.
--     Only _issue_pending_ticket (increment) and expire_pending_tickets
--     (decrement, on an UNPAID PAYMENT_PENDING ticket) touch that counter; the
--     PAID terminal paths (refund: 20260713100003_fn_mark_ticket_refund_executed)
--     leave the seat consumed. A removed vendor's slot therefore stays consumed —
--     consistent with that precedent, and it also stops a removed vendor from
--     re-registering into a full tier. Reopening the slot is a capacity-accounting
--     decision for the D1 build (organiser "reopen slot"), not a side effect
--     smuggled into a revocation RPC. The suite PINS this (no silent drift).
--   * NO refund / settlement. The credential fee is platform-fixed and already
--     paid (ADR-026); money handling for a revoked-after-payment credential is a
--     separate, counsel-adjacent decision. prior_status in the payload is the
--     hook a settlement follow-up reads to find these.
--   * NO hard DELETE (ADR-015) — status transition + appended event only.
--
-- ROLLBACK-TRAP (ADR-015): both events are appended AFTER every mutation, on the
--   success path only, with no RAISE after them — a denied/blocked call raises
--   before any write and emits nothing.
--
-- Traps: #1 (REVOKE FROM PUBLIC), #2 (auth.uid()), #3 (event-after-row).
-- Forward-only. No rollback migration.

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

    -- Authoritative read of the credential, now under both locks.
    SELECT tk.ticket_type, tk.status, tk.vendor_team_id
      INTO v_ticket_type, v_status, v_team_id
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
                'tier_slot_released',   false,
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
    'S091: organiser-gated vendor credential revocation (design spec §8 gap). Sets ticket.status=REVOKED on a vendor credential the caller organises and CLOSEs any open vendor_presence for it; idempotent; emits VendorCredentialRevoked (+ VendorStatusChanged when a listing actually closed). Does NOT release gathering_tier.tickets_sold and does NOT refund the credential fee — both are deliberate, see the migration header.';

-- remove_vendor is authenticated-only: an organiser acting on their own gathering.
-- Grant posture: MIGRATION_GRANT_CONVENTION.md (S050) — name ALL FOUR grantees so
-- neither the PUBLIC path nor any baseline per-role grant survives, then GRANT back
-- only what the suite asserts. NOTE the parent (deactivate_venue, 20260717120003:119)
-- predates this convention and revokes from `PUBLIC, anon` only; copying it verbatim
-- is what left service_role EXECUTE on amend_tier (20260721110000:438, s059[15] red
-- ever since). The convention wins over the parent pattern here.
REVOKE EXECUTE ON FUNCTION public.remove_vendor(UUID)
    FROM PUBLIC, anon, authenticated, service_role;
GRANT  EXECUTE ON FUNCTION public.remove_vendor(UUID) TO authenticated;
