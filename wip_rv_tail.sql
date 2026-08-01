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
