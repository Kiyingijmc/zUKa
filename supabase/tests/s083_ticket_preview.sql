-- s083 · Ticket-preview (T2) — tier_class lookup, stamp rule, seeds, projection.
-- Run: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s083_ticket_preview.sql
\set ON_ERROR_STOP on
BEGIN;

-- 1 · the four canonical classes are seeded and active
DO $$
DECLARE n INT;
BEGIN
  SELECT count(*) INTO n FROM public.tier_class
   WHERE active AND code IN ('ordinary','vip','table','vendor');
  ASSERT n = 4, format('expected 4 tier_class rows, got %s', n);
END $$;

-- 2 · ticket_preview templates must carry a tier_class; posters must not
DO $$
BEGIN
  -- a ticket_preview row with NULL tier_class is rejected
  BEGIN
    INSERT INTO public.resource_template (resource_type, name, version, authorship, spec, tier_class)
    VALUES ('ticket_preview','bad',1,'zuka','{}'::jsonb, NULL);
    RAISE EXCEPTION 'ticket_preview with NULL tier_class was accepted';
  EXCEPTION WHEN check_violation OR not_null_violation THEN NULL;
  END;
END $$;

ROLLBACK;
