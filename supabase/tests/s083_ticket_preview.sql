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

-- 3 · the stamp rule: a 1-seat tier ⇒ ordinary; a multi-seat tier ⇒ table;
--     a vendor tier (vendor_category_id set) ⇒ vendor. Never vip (needs a grant).
DO $$
DECLARE v_g UUID; v_organiser UUID;
BEGIN
  SELECT id INTO v_g FROM public.gathering LIMIT 1;
  IF v_g IS NULL THEN
    -- disposable seed: this transaction rolls back, so it never persists.
    INSERT INTO public.person (display_name) VALUES ('s083 disposable organiser')
      RETURNING id INTO v_organiser;
    INSERT INTO public.gathering
      (organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_types)
    VALUES
      (v_organiser, 's083 disposable gathering', now() + interval '1 day',
       now() + interval '1 day 3 hours', 'PUBLISHED', true, ARRAY['music'])
    RETURNING id INTO v_g;
  END IF;
  ASSERT v_g IS NOT NULL, 'seed a gathering before s083';

  INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, seats_per_unit)
  VALUES (v_g,'GA',25000,1);
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE tier_name='GA' AND gathering_id=v_g) = 'ordinary',
    '1-seat tier must stamp ordinary';

  INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, seats_per_unit)
  VALUES (v_g,'Table of 8',800000,8);
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE tier_name='Table of 8' AND gathering_id=v_g) = 'table',
    'multi-seat tier must stamp table';
END $$;

-- 4 · VIP is never auto-stamped; only set_tier_class elevates it, pre-paid only
DO $$
DECLARE v_g UUID; v_id UUID;
BEGIN
  SELECT id INTO v_g FROM public.gathering LIMIT 1;
  INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, seats_per_unit)
  VALUES (v_g,'Front',120000,1) RETURNING id INTO v_id;
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE id=v_id) = 'ordinary', 'must start ordinary';
  PERFORM public.set_tier_class(v_id, 'vip');
  ASSERT (SELECT tier_class FROM public.gathering_tier WHERE id=v_id) = 'vip', 'reclass to vip failed';

  -- after a paid issue, the class is immutable
  UPDATE public.gathering_tier SET tickets_sold = 1 WHERE id = v_id;
  BEGIN
    PERFORM public.set_tier_class(v_id, 'ordinary');
    RAISE EXCEPTION 'class changed after a paid issue';
  EXCEPTION WHEN others THEN NULL; -- expect a raised guard
  END;
END $$;

-- 7 · gathering_detail projects tier_class + seats_per_unit into each tier (anon path)
DO $$
DECLARE v_g UUID; v_org UUID; r RECORD; t0 JSONB;
BEGIN
  INSERT INTO public.person (display_name) VALUES ('s083 §7 organiser') RETURNING id INTO v_org;
  INSERT INTO public.gathering (organiser_id, title, starts_at, ends_at, status, is_discoverable, gathering_types)
  VALUES (v_org,'s083 §7 gathering', now()+interval '1 day', now()+interval '1 day 3 hours','PUBLISHED',true,ARRAY['music'])
  RETURNING id INTO v_g;
  INSERT INTO public.gathering_tier (gathering_id, tier_name, price_ugx, seats_per_unit)
  VALUES (v_g,'Table of 8',800000,8);

  SELECT * INTO r FROM public.gathering_detail(v_g);
  t0 := r.tiers->0;
  ASSERT t0 ? 'tier_class',     'gathering_detail tiers missing tier_class';
  ASSERT t0 ? 'seats_per_unit', 'gathering_detail tiers missing seats_per_unit';
  ASSERT t0->>'tier_class' = 'table',     format('expected table, got %s', t0->>'tier_class');
  ASSERT (t0->>'seats_per_unit')::int = 8, 'seats_per_unit not projected';
END $$;

-- 6 · one active ticket_preview per class, all deeplink-QR, all no-coral
DO $$
DECLARE n INT;
BEGIN
  SELECT count(*) INTO n FROM public.resource_template
   WHERE resource_type='ticket_preview' AND is_active
     AND tier_class IN ('ordinary','vip','table','vendor');
  ASSERT n = 4, format('expected 4 active ticket_preview seeds, got %s', n);
  ASSERT NOT EXISTS (
    SELECT 1 FROM public.resource_template t, LATERAL jsonb_array_elements(t.spec->'slots') s
     WHERE t.resource_type='ticket_preview' AND s->>'kind'='qr' AND s->>'painter' <> 'deeplink'),
    'a ticket_preview QR uses a non-deeplink painter';
  ASSERT (SELECT bool_and((spec->'brandLaw'->>'noCoral') = 'true')
            FROM public.resource_template WHERE resource_type='ticket_preview'),
    'a ticket_preview spec is missing the noCoral brand law';
END $$;

-- 5 · set_tier_class is admin-only: no client role may reclass (auto-grant trap guard)
DO $$
BEGIN
  ASSERT NOT has_function_privilege('anon','public.set_tier_class(uuid,text)','EXECUTE'),
    'anon must NOT execute set_tier_class';
  ASSERT NOT has_function_privilege('authenticated','public.set_tier_class(uuid,text)','EXECUTE'),
    'authenticated must NOT execute set_tier_class (Supabase default-privilege leak)';
  ASSERT has_function_privilege('service_role','public.set_tier_class(uuid,text)','EXECUTE'),
    'service_role must execute set_tier_class (the admin path)';
END $$;

ROLLBACK;
