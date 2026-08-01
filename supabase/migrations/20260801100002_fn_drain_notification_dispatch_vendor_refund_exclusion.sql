-- Migration: fn_drain_notification_dispatch_vendor_refund_exclusion
-- Session: S091 (organiser-remove-vendor-rpc) — REVIEW REPAIR, applying the
--   zuka-security independent re-review's finding RS091-N2 (MED).
-- Parent: 20260717110003_notification_dispatch_fcm_fanout.sql (most recent prior
--   body-touch to drain_notification_dispatch; S049 fcm fan-out).
--
-- BYTE-PRESERVATION PROOF (trap-9 corollary, _TEMPLATE §4a): this body was
-- generated programmatically from `prosrc` of the LIVE function and edited in
-- exactly ONE anchored place — NEVER retyped, NEVER rebuilt from a historical
-- migration file. Reproducible in one query:
--   SELECT md5(prosrc) FROM pg_proc
--    WHERE oid = 'public.drain_notification_dispatch'::regproc;
--   BEFORE (live, pre-repair) = 5072e82fba161e9582e7ea6b1af98eaf
--   AFTER  (this body)        = 0a25be6c9cd87c0b7e8b1902db610a12
-- The complete diff is ONE hunk: a single new `AND coalesce(...) <> '...'`
-- predicate inserted into the first loop's WHERE clause. Every other byte —
-- the S049 fcm fan-out branch, the entire S071 ticket-template loop, the
-- LIMIT/allowlist constants, the dedupe ON CONFLICT clauses — is unchanged.
--
-- WHY (RS091-N2, MED — CONFIRMED by the independent zuka-security re-review of
-- the RS091-F1 repair, 20260801100001): that repair correctly routes a
-- REVOKED-mid-payment vendor credential's late webhook confirmation to
-- `PaidTicketRefundQueued` with `reason = 'credential_revoked_before_confirmation'`
-- — the right money outcome (ADR-014 human-executed refund, no auto-refund). But
-- this drain function coalesces EVERY `PaidTicketRefundQueued` grain by
-- (owner_id, gathering_id, event_type) into ONE generic SMS/FCM template,
-- `refund_queued_sms_v1` (`supabase/functions/send-sms/render.ts:58-91`,
-- session S033), whose copy is hard-authored for the four PRE-S091 reasons —
-- all of which mean "the Gathering itself became unavailable to this buyer":
--   "ZUKA: your payment ... went through, but it is no longer happening. We
--    are refunding ... to your MoMo within 5 business days."
-- A vendor whose OWN credential was revoked reads that as "the Gathering is
-- cancelled" — false. The Gathering is proceeding; only this vendor's
-- participation ended. Proven live (zuka-security, this review): inserting
-- the exact payload the RS091-F1 branch emits mints a real
-- `refund_queued_sms_v1` dispatch row with that copy.
--
-- WHAT CHANGES: `drain_notification_dispatch`'s first (refund) loop excludes
-- any `PaidTicketRefundQueued` grain whose `payload->>'reason'` is
-- `credential_revoked_before_confirmation` — the ONE reason value RS091-F1
-- introduced. The other four reasons (S033/S056/S084-era: gathering
-- cancelled, tier full, organiser action, mismatch-adjacent) are UNCHANGED
-- and continue to receive the coalesced copy, which is accurate for them.
--
-- WHAT DELIBERATELY DOES NOT CHANGE (posture, not oversight):
--   * The refund itself is UNAFFECTED — `PaidTicketRefundQueued` is still
--     emitted, still lands in the human refund queue, still settles to the
--     vendor's MoMo. This migration withholds ONLY the misleading SMS/FCM
--     twin, mirroring this same function's own S071 ticket-template loop,
--     which already excludes vendor-credential provenance from the attendee
--     admission-code SMS (`AND (e.payload->>'provenance_origin') IN
--     ('purchase','free_claim')`, a few lines below the edit here) — the
--     precedent this migration follows, not a new pattern.
--   * NO schema change. NO new `notification_dispatch` column, NO change to
--     the `notification_dispatch_grain_uniq` dedupe constraint, NO change to
--     the "exactly one SMS per (owner_id, gathering_id, event_type) grain"
--     founder-ruled invariant (2026-07-14, pinned by s028 assertion [18]).
--     A reason-branched `credential_removed_refund_sms_v1` template with
--     truthful vendor-facing copy is the real fix and IS a tracked follow-up
--     (copy is zuka-designer's call, per CLAUDE.md's ui_ux routing) — this
--     migration is the safe interim: never send false copy, same posture
--     `pipeline.ts:154-158` already states for an unknown template_key
--     ("telling someone their money is coming back when it is not is far
--     worse than sending nothing" — the mirror case, applied here to "telling
--     someone their event is cancelled when it is not").
--   * No grant change. Confirmed live: `has_function_privilege` for
--     anon/authenticated/service_role all remain `false` — this function has
--     no client-facing grant by design (runs under pg_cron as the `postgres`
--     job owner; see the S033 migration header), and `CREATE OR REPLACE`
--     does not add one.
--
-- Traps: #1 (no grant added), #3 (n/a — no event emitted by this function).
-- Forward-only. No rollback migration.
-- Authority: RS091-N2 (zuka-security independent re-review) · ADR-014 · ADR-015.

CREATE OR REPLACE FUNCTION public.drain_notification_dispatch()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pgmq
AS $$
DECLARE
    -- Batch cap per tick (MED fold-in — seed conservative, tune later).
    c_limit_n              CONSTANT INTEGER := 100;
    -- Reuse seam (CONCEPT §8): the allowlist is ONE value today, NOT a framework.
    c_allowed_event_types  CONSTANT TEXT[] := ARRAY['PaidTicketRefundQueued'];
    -- S071: the ticket-template event types, and the retro-blast epoch that keeps
    -- the first post-deploy tick from SMS-ing every historical ticket holder.
    c_confirm_event_types  CONSTANT TEXT[] := ARRAY['TicketPurchased','TicketClaimed'];
    c_expiry_event_types   CONSTANT TEXT[] := ARRAY['PaymentIntentExpired'];
    c_ticket_template_epoch CONSTANT TIMESTAMPTZ := TIMESTAMPTZ '2026-07-20 00:00:00+00';
    v_rec                  RECORD;
    v_dispatch_id          UUID;
    v_fcm_dispatch_id      UUID;   -- S049: the fcm twin's id (NULL when not minted)
    v_enqueued             INTEGER := 0;
BEGIN
    FOR v_rec IN
        SELECT
            (de.payload->>'owner_id')::uuid          AS owner_id,
            (de.payload->>'gathering_id')::uuid      AS gathering_id,
            de.event_type                            AS event_type,
            count(*)                                 AS ticket_count,
            sum((de.payload->>'amount_ugx')::bigint) AS total_amount_ugx,
            min(de.aggregate_id::text)::uuid         AS representative_ticket_id
          FROM public.domain_events de
         WHERE de.event_type = ANY (c_allowed_event_types)
           AND de.payload ? 'owner_id'
           AND de.payload ? 'gathering_id'
           AND de.payload ? 'amount_ugx'
           -- RS091-N2: a vendor-credential revocation refund (reason =
           -- credential_revoked_before_confirmation) is NOT an attendee's
           -- "the gathering is no longer happening" event — renderRefundSms's
           -- single coalesced copy would tell the vendor their event was
           -- cancelled when it is not. Exclude it from this grain rather than
           -- send false copy (mirrors the S071 ticket-template loop's own
           -- provenance_origin filter below). The refund itself is unaffected
           -- — this only withholds the SMS/FCM twin; a reason-specific
           -- template is a tracked follow-up, not this fix.
           AND coalesce(de.payload->>'reason', '') <> 'credential_revoked_before_confirmation'
           AND NOT EXISTS (
                 SELECT 1
                   FROM public.notification_dispatch nd
                  WHERE nd.owner_id     = (de.payload->>'owner_id')::uuid
                    AND nd.gathering_id = (de.payload->>'gathering_id')::uuid
                    AND nd.event_type   = de.event_type
               )
         GROUP BY (de.payload->>'owner_id')::uuid,
                  (de.payload->>'gathering_id')::uuid,
                  de.event_type
         ORDER BY min(de.recorded_at)
         LIMIT c_limit_n
    LOOP
        INSERT INTO public.notification_dispatch (
            owner_id, gathering_id, event_type, template_key, channel, state,
            ticket_count, total_amount_ugx, representative_ticket_id
        )
        VALUES (
            v_rec.owner_id, v_rec.gathering_id, v_rec.event_type,
            'refund_queued_sms_v1', 'sms', 'PENDING',
            v_rec.ticket_count, v_rec.total_amount_ugx, v_rec.representative_ticket_id
        )
        ON CONFLICT ON CONSTRAINT notification_dispatch_grain_uniq DO NOTHING
        RETURNING id INTO v_dispatch_id;

        IF v_dispatch_id IS NOT NULL THEN
            -- Handle-only payload: no PII, no amount, no tx (CONCEPT §2/§7).
            PERFORM pgmq.send('notify_sms', jsonb_build_object('dispatch_id', v_dispatch_id));
            v_enqueued := v_enqueued + 1;
        END IF;

        -- S049 FCM fan-out: mint the push twin ONLY when the owner has a device
        -- token (a guaranteed-NO_TOKEN row is not worth minting). v_enqueued is
        -- intentionally NOT bumped here — the return counts GRAINS dispatched (the
        -- sms row is the sentinel), preserving the S033 s028 drain-return contract.
        -- S071: still REFUND-ONLY. The S1/S2 loop below mints no fcm twin — push
        -- templates P1–P4 are a separate backlog row, explicitly out of scope.
        IF EXISTS (
            SELECT 1 FROM public.person_device_token pdt
             WHERE pdt.person_id = v_rec.owner_id
        ) THEN
            INSERT INTO public.notification_dispatch (
                owner_id, gathering_id, event_type, template_key, channel, state,
                ticket_count, total_amount_ugx, representative_ticket_id
            )
            VALUES (
                v_rec.owner_id, v_rec.gathering_id, v_rec.event_type,
                'refund_queued_fcm_v1', 'fcm', 'PENDING',
                v_rec.ticket_count, v_rec.total_amount_ugx, v_rec.representative_ticket_id
            )
            ON CONFLICT ON CONSTRAINT notification_dispatch_grain_uniq DO NOTHING
            RETURNING id INTO v_fcm_dispatch_id;

            IF v_fcm_dispatch_id IS NOT NULL THEN
                -- Handle-only payload: no PII, no token, no amount (CONCEPT §2/§7).
                PERFORM pgmq.send('notify_fcm', jsonb_build_object('dispatch_id', v_fcm_dispatch_id));
            END IF;
        END IF;
    END LOOP;

    -- ── S071: ticket-template loop (S1 confirm-with-code · S2 expired) ──────────
    -- PER-TICKET, not coalesced: each row is one ticket, because each ticket has
    -- its own admission code. total_amount_ugx is 0 (NOT NULL column; these
    -- templates state no money — S2 deliberately shows no amount-to-pay).
    -- owner_id: taken from the payload for the confirm events (the money/claim fn
    -- wrote it); joined from public.ticket for PaymentIntentExpired, whose payload
    -- has no owner_id. Either way it is SERVER-DERIVED — never caller input.
    FOR v_rec IN
        SELECT
            de.owner_id,
            de.gathering_id,
            de.event_type,
            de.subject_ticket_id,
            de.template_key
          FROM (
                SELECT
                    (e.payload->>'owner_id')::uuid     AS owner_id,
                    (e.payload->>'gathering_id')::uuid AS gathering_id,
                    e.event_type                       AS event_type,
                    (e.payload->>'ticket_id')::uuid    AS subject_ticket_id,
                    'ticket_confirm_code_sms_v1'       AS template_key,
                    e.recorded_at                      AS recorded_at
                  FROM public.domain_events e
                 WHERE e.event_type = ANY (c_confirm_event_types)
                   AND e.recorded_at >= c_ticket_template_epoch
                   AND e.payload ? 'owner_id'
                   AND e.payload ? 'gathering_id'
                   AND e.payload ? 'ticket_id'
                   -- Only the two holder-facing provenances. A vendor credential
                   -- or a migration/comp issue is NOT an attendee admission SMS.
                   AND (e.payload->>'provenance_origin') IN ('purchase','free_claim')

                 UNION ALL

                SELECT
                    t.owner_id                         AS owner_id,
                    (e.payload->>'gathering_id')::uuid AS gathering_id,
                    e.event_type                       AS event_type,
                    (e.payload->>'ticket_id')::uuid    AS subject_ticket_id,
                    'payment_expired_sms_v1'           AS template_key,
                    e.recorded_at                      AS recorded_at
                  FROM public.domain_events e
                  JOIN public.ticket t
                    ON t.id = (e.payload->>'ticket_id')::uuid
                 WHERE e.event_type = ANY (c_expiry_event_types)
                   AND e.recorded_at >= c_ticket_template_epoch
                   AND e.payload ? 'gathering_id'
                   AND e.payload ? 'ticket_id'
                   AND t.owner_id IS NOT NULL
               ) de
         WHERE de.owner_id IS NOT NULL
           AND NOT EXISTS (
                 SELECT 1
                   FROM public.notification_dispatch nd
                  WHERE nd.owner_id          = de.owner_id
                    AND nd.gathering_id      = de.gathering_id
                    AND nd.event_type        = de.event_type
                    AND nd.channel           = 'sms'
                    AND nd.subject_ticket_id = de.subject_ticket_id
               )
         ORDER BY de.recorded_at
         LIMIT c_limit_n
    LOOP
        INSERT INTO public.notification_dispatch (
            owner_id, gathering_id, event_type, template_key, channel, state,
            ticket_count, total_amount_ugx, representative_ticket_id,
            subject_ticket_id
        )
        VALUES (
            v_rec.owner_id, v_rec.gathering_id, v_rec.event_type,
            v_rec.template_key, 'sms', 'PENDING',
            1, 0, v_rec.subject_ticket_id,
            v_rec.subject_ticket_id
        )
        ON CONFLICT ON CONSTRAINT notification_dispatch_grain_uniq DO NOTHING
        RETURNING id INTO v_dispatch_id;

        IF v_dispatch_id IS NOT NULL THEN
            -- Handle-only payload: no PII, no code, no phone (CONCEPT §2/§7). The
            -- admission code NEVER touches the queue — the consumer re-derives it
            -- through sms_dispatch_claim, by id.
            PERFORM pgmq.send('notify_sms', jsonb_build_object('dispatch_id', v_dispatch_id));
            v_enqueued := v_enqueued + 1;
        END IF;
    END LOOP;

    RETURN v_enqueued;
END;
$$;
