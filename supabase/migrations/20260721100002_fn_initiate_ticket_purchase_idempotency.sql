-- Migration: fn_initiate_ticket_purchase_idempotency
-- Session: S074 (purchase-idempotency-key-idempotency-key-on)
--
-- Capability: Thread the client idempotency key through the public purchase wrapper
--             to the engine. The wrapper stays a thin vendor-reject shim; the
--             converge logic lives in _issue_pending_ticket (previous migration).
--
-- Signature change ⇒ DROP + recreate (adding p_idempotency_key). The new trailing
--   param takes DEFAULT NULL so the not-yet-updated Flutter client, which still
--   calls initiate_ticket_purchase(p_gathering_id, p_tier_id) with no key, keeps
--   working unchanged (key NULL → no idempotency → today's behaviour). The client
--   that mints + sends a stable per-attempt UUID is a follow-up F-item; this seam is
--   inert until then. Grants re-asserted after recreate (Postgres auto-grants
--   EXECUTE to PUBLIC on a fresh function); posture unchanged: REVOKE PUBLIC,anon +
--   GRANT authenticated (20260709120000:296-297).
--
-- DERIVED FROM THE LIVE FUNCTION BODY (pg_get_functiondef at build time — trap-9 /
--   §4a). Only changes vs live: (1) the new trailing param; (2) the delegating call
--   passes p_idempotency_key through. The vendor-tier reject guard is byte-preserved.
--
-- Authority:  Vol 14 (Ticketing & Commerce) · RS024-F1 (vendor-tier reject on the
--             attendee path) · the three MVP proofs (3-tap ticket)
--
-- Forward-only. No rollback migration.

DROP FUNCTION IF EXISTS public.initiate_ticket_purchase(uuid, uuid);

CREATE FUNCTION public.initiate_ticket_purchase(
    p_gathering_id     uuid,
    p_tier_id          uuid,
    p_idempotency_key  uuid DEFAULT NULL
)
RETURNS TABLE(ticket_id uuid, ticket_ref text, amount_ugx bigint, tx_ref text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_vendor_category_id UUID;
BEGIN
    -- RS024-F1: a vendor tier lives in the shared gathering_tier table with a
    -- non-null vendor_category_id. The attendee purchase path must reject it — a
    -- vendor slot is acquired only via register_vendor_credential (which charges
    -- it through the engine directly). vendor_category_id is immutable per tier,
    -- so this unlocked read is race-safe; the engine re-locks + re-validates.
    SELECT gt.vendor_category_id INTO v_vendor_category_id
      FROM public.gathering_tier gt
     WHERE gt.id = p_tier_id
       AND gt.gathering_id = p_gathering_id;

    IF FOUND AND v_vendor_category_id IS NOT NULL THEN
        RAISE EXCEPTION 'Tier % is a vendor tier and is not directly purchasable — vendors acquire it via register_vendor_credential',
            p_tier_id
            USING ERRCODE = 'check_violation';
    END IF;

    -- Attendee tier (or a not-found tier — the engine raises the same no_data_found
    -- it always did): delegate to the purchase engine, threading the client
    -- idempotency key (S074) through so a double-tap / retry converges to the
    -- existing pending ticket.
    RETURN QUERY SELECT * FROM public._issue_pending_ticket(p_gathering_id, p_tier_id, p_idempotency_key);
END;
$function$;

-- Re-assert grants after DROP+recreate (Supabase auto-grants EXECUTE to PUBLIC —
-- covers anon — on a fresh function). Revoke that, then grant narrowly.
REVOKE EXECUTE ON FUNCTION public.initiate_ticket_purchase(uuid, uuid, uuid)
    FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.initiate_ticket_purchase(uuid, uuid, uuid)
    TO authenticated;
