-- Migration: fn_check_in_ticket_vendor_branch
-- Session: S019 (vendor-credential-activation) — VENDOR SESSION B (Route A only)
-- Parent: 20260705110000_vendor_credential_presence.sql
--
-- Capability: extend check_in_ticket() IN PLACE so that scanning a vendor-class
--             credential activates or blocks its vendor_presence listing in the
--             SAME transaction as check-in — "no scan, no listing" by
--             construction (Design §2 Q trigger point, Ch 3G).
-- Authority:  DESIGN_Vendor_Marketplace.md §2 Activation Flow / §7 SESSION B.
--             Vol 14 Ch6/7 (Matching Engine, contextual-blind scanner).
--             docs/session-reviews/S018_review.md (R018 deadlock-hygiene note:
--             fee_cleared read here must NOT take FOR UPDATE — settle_commission_debt()
--             locks vendor_company, so a lock-order cycle is the risk).
--
-- CRITICAL — S013-F0 throttle preservation (R013 CRITICAL, load-bearing):
-- the function body below is BYTE-IDENTICAL to
-- 20260704100002_pin_hardening_functions.sql's check_in_ticket() from the
-- opening DECLARE through the wrong-PIN RETURN and the two existing event
-- inserts. The crypt-first PIN-throttle ordering (a correct PIN is NEVER
-- gated; the throttle applies only to the wrong-PIN path, keyed on
-- gathering_id) is UNCHANGED. The only insertions are: (1) t.ticket_type and
-- t.vendor_team_id added to the initial ticket SELECT (already FOR UPDATE —
-- zero extra query); (2) the vendor branch, inserted AFTER the existing
-- TicketCheckedIn/AttendanceSeedRecord event inserts and BEFORE the final
-- RETURN QUERY; (3) RETURNS TABLE gains one nullable trailing column,
-- vendor_lock_message TEXT, and the final RETURN QUERY carries it (NULL for
-- the non-vendor path, unchanged 4-column shape for any positional reader).
--
-- Postgres constraint found this session (not anticipated by the S019 prompt,
-- which said "CREATE OR REPLACE"): changing a RETURNS TABLE column list is
-- REJECTED by CREATE OR REPLACE ("cannot change return type of existing
-- function" / 42P13) — verified against live PG 17.6. This migration DROPS
-- the function first, then CREATEs it fresh with the extended signature, then
-- reapplies the identical REVOKE/GRANT. Forward-only safe: no data loss (a
-- function is code, not storage); the argument signature (UUID, TEXT) is
-- unchanged so no caller-visible break beyond the additive 5th output column.
--
-- Trap #3 (insert-then-raise eats the event, project memory / found S007):
-- BOTH vendor-branch outcomes (activate, block, unresolved-team) only ever
-- INSERT — never RAISE. The attendee's own check-in has already committed
-- its status UPDATE + two event inserts above this branch; a blocked listing
-- is explicitly NOT a check-in failure (Design §2, Ch 3G "told at the gate,
-- not discovered by silence") — the Person stays CHECKED_IN regardless.
--
-- Trap #4 (RETURNS TABLE ambiguous column, project memory / found S008):
-- vendor_lock_message is a genuinely new name (no existing table has that
-- column), but every table reference below stays alias-qualified (vc., vt.,
-- t.) defensively, matching this codebase's standing discipline.
--
-- fee_cleared read (R018 deadlock note): a PLAIN SELECT, no FOR UPDATE, on
-- vendor_company — this function never locks that row, so it cannot
-- lock-order-cycle with settle_commission_debt()'s/the S018 trigger's
-- FOR UPDATE on the same table.
--
-- Balance-model reconciliation (mirrors S018's own logged divergence): the
-- blocked-path message reports the OUTSTANDING BALANCE (SUM(accrual) -
-- SUM(settlement), same aggregate the S018 trigger/settle_commission_debt()
-- use), not "the one debt-causing event" the Design §2 prose sketch shows —
-- S018 built a balance-model ledger, not per-entry matching, so there is no
-- single "source event" to name once a company has multiple accruals. The
-- aggregate only runs on the (rare) blocked path — the common LIVE path stays
-- a single indexed boolean read, no added latency (Africa-first, ADR-021).
--
-- Forward-only. No rollback migration (function DROP+CREATE is idempotent
-- forward, not a data-destructive rollback).

DROP FUNCTION IF EXISTS public.check_in_ticket(UUID, TEXT);

CREATE FUNCTION public.check_in_ticket(
    p_qr_token UUID,
    p_operator_pin TEXT
)
RETURNS TABLE(
    ticket_id UUID,
    person_id UUID,
    gathering_id UUID,
    checked_in_at TIMESTAMPTZ,
    vendor_lock_message TEXT
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_ticket_id     UUID;
    v_ticket_ref    TEXT;
    v_gathering_id  UUID;
    v_owner_id      UUID;
    v_status        TEXT;
    v_expires_at    TIMESTAMPTZ;
    v_session_id    UUID;
    v_now           TIMESTAMPTZ := now();
    -- vendor-branch locals (new)
    v_ticket_type       TEXT;
    v_vendor_team_id    UUID;
    v_vendor_company_id UUID;
    v_fee_cleared       BOOLEAN;
    v_company_name      TEXT;
    v_outstanding_ugx   BIGINT;
    v_vendor_presence_id UUID;
    v_vendor_lock_message TEXT;
BEGIN
    SELECT t.id, t.ticket_ref, t.gathering_id, t.owner_id, t.status, t.expires_at,
           t.ticket_type, t.vendor_team_id
      INTO v_ticket_id, v_ticket_ref, v_gathering_id, v_owner_id, v_status, v_expires_at,
           v_ticket_type, v_vendor_team_id
      FROM public.ticket t
     WHERE t.qr_token = p_qr_token
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'No ticket found for the provided QR token'
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_status = 'CHECKED_IN' THEN
        RAISE EXCEPTION 'Ticket % has already been checked in', v_ticket_id
            USING ERRCODE = '23505';
    END IF;

    IF v_status <> 'ISSUED' THEN
        RAISE EXCEPTION 'Ticket % cannot be checked in from status % (must be ISSUED)',
            v_ticket_id, v_status
            USING ERRCODE = 'check_violation';
    END IF;

    IF v_expires_at IS NOT NULL AND v_expires_at < v_now THEN
        RAISE EXCEPTION 'QR token for ticket % expired at %', v_ticket_id, v_expires_at
            USING ERRCODE = 'check_violation';
    END IF;

    -- S013 fix 1: verify the PIN FIRST. A CORRECT PIN is NEVER gated by the
    -- throttle, so a wrong-PIN burst can never lock out a legitimate operator —
    -- closing the denial-of-entry the zuka-security gate flagged (HIGH): the key
    -- here is gathering_id, shared across a venue's gates, so throttling BEFORE
    -- the PIN check would let one live ticket + 10 wrong PINs block the whole
    -- gate. The throttle now applies ONLY to the wrong-PIN path, and correct-PIN
    -- entry never touches the advisory lock either (dissolves the hot-key smell).
    SELECT s.id INTO v_session_id
      FROM public.scanner_session s
     WHERE s.gathering_id = v_gathering_id
       AND s.is_active = true
       AND (s.expires_at IS NULL OR s.expires_at > v_now)
       AND crypt(p_operator_pin, s.pin_hash) = s.pin_hash
     LIMIT 1;

    IF NOT FOUND THEN
        -- Wrong PIN. Throttle the WRONG-guess rate only: assert first (RAISE
        -- ZK423 once >= N wrong in the window; this also self-caps row growth),
        -- else record the failure and DENY by empty result. The record path must
        -- NOT raise or the row rolls back (trap #3) and the counter never
        -- accumulates.
        PERFORM public._pin_throttle_assert(v_gathering_id, 10, interval '10 minutes');
        PERFORM public._pin_throttle_note_failure(v_gathering_id);
        RETURN;
    END IF;

    UPDATE public.ticket
       SET status            = 'CHECKED_IN',
           qr_token          = NULL,
           redeemed_token_fp = encode(digest(p_qr_token::text, 'sha256'), 'hex'),
           redeemed_at       = v_now,
           version           = version + 1
     WHERE id = v_ticket_id;

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'TicketCheckedIn',
        1,
        jsonb_build_object(
            'ticket_id',           v_ticket_id,
            'ticket_ref',          v_ticket_ref,
            'gathering_id',        v_gathering_id,
            'person_id',           v_owner_id,
            'checked_in_at',       v_now,
            'operator_session_id', v_session_id
        ),
        jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
        NULL
    );

    INSERT INTO public.domain_events (
        aggregate_type, aggregate_id, event_type, event_version,
        payload, metadata, recorded_by
    )
    VALUES (
        'Ticket',
        v_ticket_id,
        'AttendanceSeedRecord',
        1,
        jsonb_build_object(
            'ticket_id',           v_ticket_id,
            'person_id',           v_owner_id,
            'gathering_id',        v_gathering_id,
            'checked_in_at',       v_now,
            'operator_session_id', v_session_id
        ),
        jsonb_build_object(
            'source',  'rpc:check_in_ticket',
            'version', 1,
            'note',    'Vol 10 Ch11 seed — Memory OS realises to Memory entity at DRL-1'
        ),
        NULL
    );

    -- ------------------------------------------------------------------
    -- VENDOR BRANCH (new, S019). Runs only for ticket_type = 'vendor' —
    -- the 99% attendee path never enters this block. "No scan, no listing":
    -- activation/block happens in this same transaction as the check-in
    -- above, so no listing can go live without a real scan and no second
    -- call can be skipped or replayed.
    -- ------------------------------------------------------------------
    IF v_ticket_type = 'vendor' THEN
        -- Plain read, NO FOR UPDATE (R018 deadlock note) — this function never
        -- takes a lock on vendor_company, so it cannot lock-order-cycle with
        -- settle_commission_debt()'s / the S018 trigger's FOR UPDATE on that
        -- same row.
        SELECT vt.vendor_company_id, vc.fee_cleared, vc.name
          INTO v_vendor_company_id, v_fee_cleared, v_company_name
          FROM public.vendor_team vt
          JOIN public.vendor_company vc ON vc.id = vt.vendor_company_id
         WHERE vt.id = v_vendor_team_id;

        IF NOT FOUND THEN
            -- Malformed/unlinked vendor credential (no vendor_team_id, or a
            -- dangling one). Not reachable via a real register_vendor_credential()
            -- issuance (Session D always sets vendor_team_id) — but a directly
            -- seeded/malformed row must not crash an otherwise-successful
            -- check-in. Treated as blocked, never raised (trap #3): the
            -- attendee's own check-in already committed above.
            v_vendor_lock_message := 'Vendor credential has no linked team — listing cannot activate.';

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_ticket_id,
                'VendorPresenceBlocked',
                1,
                jsonb_build_object(
                    'credential_id', v_ticket_id,
                    'gathering_id',  v_gathering_id,
                    'reason',        'no_vendor_team_linked'
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        ELSIF v_fee_cleared THEN
            INSERT INTO public.vendor_presence (
                vendor_team_id, gathering_id, credential_id, status, activated_at
            )
            VALUES (
                v_vendor_team_id, v_gathering_id, v_ticket_id, 'LIVE', v_now
            )
            RETURNING id INTO v_vendor_presence_id;

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_vendor_presence_id,
                'VendorPresenceActivated',
                1,
                jsonb_build_object(
                    'vendor_presence_id', v_vendor_presence_id,
                    'vendor_team_id',     v_vendor_team_id,
                    'vendor_company_id',  v_vendor_company_id,
                    'gathering_id',       v_gathering_id,
                    'credential_id',      v_ticket_id,
                    'activated_at',       v_now
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        ELSE
            -- Locked. Outstanding balance — same aggregate the S018 trigger /
            -- settle_commission_debt() use — only computed on this rare path
            -- (no added latency to the common LIVE case).
            SELECT COALESCE(
                       SUM(CASE WHEN cdl.entry_type = 'accrual'
                                THEN cdl.amount_ugx
                                ELSE -cdl.amount_ugx
                           END),
                       0
                   )
              INTO v_outstanding_ugx
              FROM public.commission_debt_ledger cdl
             WHERE cdl.vendor_company_id = v_vendor_company_id;

            v_vendor_lock_message := format(
                'Listing locked. %s has an unsettled platform fee of UGX %s. Settle to go live.',
                v_company_name, v_outstanding_ugx
            );

            INSERT INTO public.domain_events (
                aggregate_type, aggregate_id, event_type, event_version,
                payload, metadata, recorded_by
            )
            VALUES (
                'VendorPresence',
                v_ticket_id,
                'VendorPresenceBlocked',
                1,
                jsonb_build_object(
                    'vendor_team_id',    v_vendor_team_id,
                    'vendor_company_id', v_vendor_company_id,
                    'gathering_id',      v_gathering_id,
                    'credential_id',     v_ticket_id,
                    'outstanding_ugx',   v_outstanding_ugx,
                    'reason',            'fee_not_cleared'
                ),
                jsonb_build_object('source', 'rpc:check_in_ticket', 'version', 1),
                NULL
            );
        END IF;
    END IF;

    RETURN QUERY SELECT v_ticket_id, v_owner_id, v_gathering_id, v_now, v_vendor_lock_message;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) FROM PUBLIC;
GRANT  EXECUTE ON FUNCTION public.check_in_ticket(UUID, TEXT) TO anon, authenticated;
