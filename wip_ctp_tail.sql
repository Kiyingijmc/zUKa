$$;

-- Webhook-only. Grants re-stated because CREATE OR REPLACE preserves the ACL but
-- the posture must survive a from-scratch apply (trap 1 — Supabase auto-grants
-- EXECUTE to anon/authenticated on every public function). Effective ACL
-- re-verified via has_function_privilege in s027, never inferred from this text.
REVOKE EXECUTE ON FUNCTION public.confirm_ticket_payment(TEXT, TEXT, TEXT, BIGINT, TEXT)
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_ticket_payment(TEXT, TEXT, TEXT, BIGINT, TEXT)
    TO service_role;
