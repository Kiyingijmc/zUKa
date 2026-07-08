-- ═══════════════════════════════════════════════════════════════════════════
-- DEV FIXTURE — NOT a schema migration, NOT an app feature, NOT for production.
-- ═══════════════════════════════════════════════════════════════════════════
-- Links a Person record to the fixed dev-organiser auth account so the Flutter
-- F002 "60-second Go Live" flow has a real auth.uid() -> person.id binding.
--
-- WHY THIS EXISTS: the shipped schema has NO person-provisioning path — no
-- trigger on auth.users, no signup/create_person RPC, and person has no INSERT
-- RLS policy (only person_select_own / person_update_own). So a fresh Supabase
-- Auth session alone cannot call create_gathering/publish_gathering/go_live —
-- they all do `SELECT id FROM person WHERE auth_user_id = auth.uid()` and raise
-- insufficient_privilege if no row matches. This fixture bridges that gap for
-- LOCAL DEV ONLY, run with the postgres/service role (bypasses the missing
-- INSERT RLS legitimately, exactly as the pgTAP fixtures in supabase/tests/ do).
--
-- REAL provisioning (an auth.users trigger or a signup RPC + zuka-security gate)
-- is deliberately OUT of F002 scope and is logged as the F003 candidate.
--
-- Idempotent: guarded on NOT EXISTS, so it survives repeated runs and a
-- `supabase db reset`. Run seed_dev_organiser.sh, which creates the auth user
-- via GoTrue first, then applies this file.
-- ═══════════════════════════════════════════════════════════════════════════

INSERT INTO public.person (
    auth_user_id,
    display_name,
    email,
    city,
    country_code,
    identity_level
)
SELECT
    u.id,
    'Dev Organiser (F002)',
    u.email,
    'Kampala',
    'UG',
    1
FROM auth.users u
WHERE u.email = 'organiser.dev@zuka.local'
  AND NOT EXISTS (
      SELECT 1 FROM public.person p WHERE p.auth_user_id = u.id
  );

-- Report the linkage (visible when run via psql).
SELECT p.id AS person_id, p.auth_user_id, p.display_name, p.email
FROM public.person p
JOIN auth.users u ON u.id = p.auth_user_id
WHERE u.email = 'organiser.dev@zuka.local';
