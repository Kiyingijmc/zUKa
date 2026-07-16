-- MUTATION C: sabotage the ENGINE's tier-active identity args — pass a literal
-- `true` instead of v_tier_is_active, so the gate can never fire (the realistic
-- "wrong identity argument" slip this migration risks). Rebuilt from the LIVE body.
-- [11] must hard-FAIL (engine would issue a ticket on an inactive tier).
DO $mut$
DECLARE src text;
BEGIN
    src := pg_get_functiondef('public._issue_pending_ticket(uuid,uuid)'::regprocedure);
    src := replace(src,
        'public._tier_is_open(v_tier_is_active, NULL, 0, ''PUBLISHED'')',
        'public._tier_is_open(true, NULL, 0, ''PUBLISHED'')');
    EXECUTE src;
END $mut$;
