-- s082 · Resource Templates (T1/T2) — catalog, binding, projection.
-- Run: psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/s082_resource_templates.sql
\set ON_ERROR_STOP on
BEGIN;

-- 1 · the two resource types are seeded with the right flags
DO $$
BEGIN
  ASSERT (SELECT is_credential_bearing FROM public.resource_type WHERE code='ticket_preview') IS TRUE,
    'ticket_preview must be credential-bearing';
  ASSERT (SELECT allows_user_upload FROM public.resource_type WHERE code='ticket_preview') IS FALSE,
    'ticket_preview must NOT allow user upload';
  ASSERT (SELECT allows_user_upload FROM public.resource_type WHERE code='poster') IS TRUE,
    'poster must allow user upload (Door 2 / T4)';
END $$;

-- 2 · the three A-09 poster styles are seeded and active
DO $$
DECLARE n INT;
BEGIN
  SELECT count(*) INTO n FROM public.resource_template
   WHERE resource_type='poster' AND is_active
     AND name IN ('midnight','ember_gold','kampala_forest');
  ASSERT n = 3, format('expected 3 active poster styles, got %s', n);
END $$;

-- 3 · THE SPLIT RULE: a credential-bearing type rejects a user_upload template
DO $$
BEGIN
  BEGIN
    INSERT INTO public.resource_template (resource_type, name, version, authorship, spec)
    VALUES ('ticket_preview','forged',1,'user_upload','{}'::jsonb);
    RAISE EXCEPTION 'SPLIT RULE NOT ENFORCED: user_upload accepted on a credential-bearing type';
  EXCEPTION WHEN check_violation THEN
    NULL; -- expected
  END;
END $$;

-- 4 · brand law + deeplink painter ride in the seeded poster spec
DO $$
BEGIN
  ASSERT (SELECT spec->'brandLaw'->>'noCoralOnPosters' FROM public.resource_template
           WHERE resource_type='poster' AND name='midnight' AND is_active) = 'true',
    'no-coral-on-posters law missing from seeded spec';
  ASSERT NOT EXISTS (
    SELECT 1 FROM public.resource_template t,
         LATERAL jsonb_array_elements(t.spec->'slots') s
     WHERE s->>'kind'='qr' AND s->>'painter' <> 'deeplink'),
    'a template QR slot uses a painter other than deeplink';
END $$;

-- 5 · plan_min seam defaults to free
DO $$
BEGIN
  ASSERT (SELECT bool_and(plan_min='free') FROM public.resource_template WHERE authorship='zuka'),
    'seeded ZUKA templates must default to plan_min=free';
END $$;

ROLLBACK;
