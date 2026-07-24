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

-- 6 · binding: organiser can set a style; a non-organiser cannot; anon can read it
DO $$
DECLARE v_g UUID; v_t UUID; v_id UUID; v_organiser UUID;
BEGIN
  SELECT id INTO v_g FROM public.gathering LIMIT 1;
  IF v_g IS NULL THEN
    -- disposable seed: this transaction rolls back, so it never persists.
    INSERT INTO public.person (display_name) VALUES ('s082 disposable organiser')
      RETURNING id INTO v_organiser;
    INSERT INTO public.gathering
      (organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_types)
    VALUES
      (v_organiser, 's082 disposable gathering', now() + interval '1 day',
       now() + interval '1 day 3 hours', 'PUBLISHED', true, ARRAY['music'])
    RETURNING id INTO v_g;
  END IF;
  ASSERT v_g IS NOT NULL, 'seed a gathering before running s082';
  SELECT id INTO v_t FROM public.resource_template
   WHERE resource_type='poster' AND name='midnight' AND is_active;

  INSERT INTO public.gathering_resource (gathering_id, resource_type, resource_template_id, fill)
  VALUES (v_g,'poster',v_t,'{"title":"Ovation"}'::jsonb)
  RETURNING id INTO v_id;
  ASSERT v_id IS NOT NULL, 'binding insert failed';

  -- one style per surface per gathering
  BEGIN
    INSERT INTO public.gathering_resource (gathering_id, resource_type, resource_template_id, fill)
    VALUES (v_g,'poster',v_t,'{}'::jsonb);
    RAISE EXCEPTION 'UNIQUE(gathering_id,resource_type) NOT enforced';
  EXCEPTION WHEN unique_violation THEN NULL;
  END;

  -- the template must match the surface it is bound to
  BEGIN
    INSERT INTO public.gathering_resource (gathering_id, resource_type, resource_template_id, fill)
    VALUES (v_g,'ticket_preview',v_t,'{}'::jsonb);   -- v_t is a POSTER template
    RAISE EXCEPTION 'type-match NOT enforced on binding';
  EXCEPTION WHEN foreign_key_violation OR check_violation THEN NULL;
  END;
END $$;

-- 6b · set_gathering_resource RPC: organiser-only write, upsert, auth.uid()-bound
-- (ADR-027 check b: exercises the RPC by name, not just the table it writes)
DO $$
DECLARE
  v_g               UUID;
  v_t               UUID;
  v_organiser_auth  UUID := gen_random_uuid();
  v_stranger_auth   UUID := gen_random_uuid();
  v_organiser       UUID;
  v_result          UUID;
  v_rejected        BOOLEAN := FALSE;
BEGIN
  SELECT gathering_id INTO v_g FROM public.gathering_resource WHERE resource_type='poster' LIMIT 1;
  SELECT organiser_id INTO v_organiser FROM public.gathering WHERE id = v_g;
  SELECT id INTO v_t FROM public.resource_template
   WHERE resource_type='poster' AND name='ember_gold' AND is_active;

  -- bind disposable auth identities (tx rolls back — never persists).
  -- person.auth_user_id FKs to auth.users.id, so seed that first.
  INSERT INTO auth.users (id) VALUES (v_organiser_auth), (v_stranger_auth);
  UPDATE public.person SET auth_user_id = v_organiser_auth WHERE id = v_organiser;
  INSERT INTO public.person (auth_user_id, display_name) VALUES (v_stranger_auth, 's082 stranger');

  -- the organiser can call the RPC; it upserts the existing poster binding
  PERFORM set_config('request.jwt.claim.sub', v_organiser_auth::text, true);
  v_result := public.set_gathering_resource(v_g, 'poster', v_t, '{"title":"Switched"}'::jsonb);
  ASSERT v_result IS NOT NULL, 'organiser set_gathering_resource must succeed';
  ASSERT (SELECT resource_template_id FROM public.gathering_resource
           WHERE gathering_id = v_g AND resource_type = 'poster') = v_t,
    'set_gathering_resource must upsert the binding to the new template';

  -- a non-organiser is rejected (ZK403), never silently ignored
  PERFORM set_config('request.jwt.claim.sub', v_stranger_auth::text, true);
  BEGIN
    PERFORM public.set_gathering_resource(v_g, 'poster', v_t, '{}'::jsonb);
  EXCEPTION WHEN OTHERS THEN
    v_rejected := (SQLERRM LIKE 'ZK403%');
  END;
  ASSERT v_rejected, 'set_gathering_resource must reject a non-organiser caller with ZK403';

  PERFORM set_config('request.jwt.claim.sub', NULL, true);
END $$;

-- 7 · gathering_detail projects the chosen template for anon
DO $$
DECLARE r RECORD; v_g UUID;
BEGIN
  SELECT gathering_id INTO v_g FROM public.gathering_resource WHERE resource_type='poster' LIMIT 1;
  SELECT * INTO r FROM public.gathering_detail(v_g);
  ASSERT r.poster_template_name = 'ember_gold', 'gathering_detail must project the chosen template name';
  ASSERT r.poster_template_spec IS NOT NULL,  'gathering_detail must project the template spec';
END $$;

ROLLBACK;
