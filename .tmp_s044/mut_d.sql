-- MUTATION D: sabotage the ENGINE's pre-lock gathering-status identity args —
-- pass a literal 'PUBLISHED' instead of v_gathering_status, so the status gate can
-- never fire. This is behaviourally the SAME outcome the `AND p_capacity > 0` trap
-- would produce (the status call stops tracking the real status).
-- [12] must hard-FAIL (engine would sell a ticket for a DRAFT gathering).
DO $mut$
DECLARE src text;
BEGIN
    src := pg_get_functiondef('public._issue_pending_ticket(uuid,uuid)'::regprocedure);
    src := replace(src,
        'public._tier_is_open(true, NULL, 0, v_gathering_status)',
        'public._tier_is_open(true, NULL, 0, ''PUBLISHED'')');
    EXECUTE src;
END $mut$;
