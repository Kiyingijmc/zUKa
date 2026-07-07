-- Builds public.expire_pending_tickets_teeth() from the LIVE body of
-- expire_pending_tickets() with the FOR UPDATE re-check STRIPPED and a NOTICE
-- injected at the top of the sweep loop. Used only by s018_04 to demonstrate
-- (commit-free) that removing FOR UPDATE lets the sweep capture a PENDING ticket
-- a concurrent confirm is mid-flight on — the double-process the re-check
-- prevents. The real expire_pending_tickets() is never modified; the twin is
-- dropped at teardown. pg_get_functiondef returns prosrc verbatim, so the exact
-- source substrings below match.
DO $build$
DECLARE src text;
BEGIN
    src := pg_get_functiondef('public.expire_pending_tickets(integer)'::regprocedure);
    src := replace(src,
        'FUNCTION public.expire_pending_tickets(',
        'FUNCTION public.expire_pending_tickets_teeth(');
    -- strip the row lock / re-check
    src := replace(src, 'FOR UPDATE', '/* [teeth] FOR UPDATE removed */');
    -- announce each row the sweep is about to expire, BEFORE the row-UPDATE
    -- (which will still block on the concurrent confirm's row lock)
    src := replace(src,
        'UPDATE public.ticket',
        'RAISE NOTICE ''TEETH_EXPIRING=%'', v_ticket.id; UPDATE public.ticket');
    EXECUTE src;
END $build$;

-- Close the Supabase auto-EXECUTE-grant trap on the twin (zuka-security S021):
-- the proof calls it as postgres (owner), so revoke every client role.
REVOKE EXECUTE ON FUNCTION public.expire_pending_tickets_teeth(integer) FROM anon, authenticated, PUBLIC;
