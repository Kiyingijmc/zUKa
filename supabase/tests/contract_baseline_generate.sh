#!/usr/bin/env bash
# Generate the client-contract baseline (ADR-039 §4).
#
# The baseline is the set of surfaces a CLIENT can reach: every public function
# on which anon or authenticated holds EXECUTE, with its identity arguments,
# return signature, and per-role EXECUTE flags. s093_contract_baseline.sql
# compares the live database against the committed file and fails on drift.
#
#   bash supabase/tests/contract_baseline_generate.sh > supabase/tests/contract_baseline.txt
#
# ─────────────────────────────────────────────────────────────────────────────
# RUN THIS ONLY AGAINST A CLEAN, COMPLETE APPLY. NEVER a half-migrated dev DB.
#
# A baseline generated from an incomplete database bakes in an incomplete
# contract: functions that never got created read as "absent", so once the
# database is whole the checker reports them as NEW ADDITIONS rather than as the
# shipped surface they always were. That inverts the tool — it would then be
# silent about the removal that matters.
#
# On this host a psql-direct apply CANNOT complete: 20260718120000_gathering_-
# poster_media.sql needs `storage.buckets`, which the Supabase STORAGE SERVICE
# creates, not ZUKA's migrations. So the container stack must be up. Verify
# before generating:
#
#   psql ... -c "SELECT count(*) FROM information_schema.tables
#                WHERE table_schema='public';"          -- expect the full set
#   psql ... -c "SELECT to_regclass('storage.buckets');" -- must NOT be null
#   psql ... -c "SELECT to_regproc('public.gathering_detail');" -- must NOT be null
#
# gathering_detail is the canary: its defining migration sits AFTER the halt
# point, so if it is missing the apply is incomplete and this baseline is junk.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-54322}"
PGUSER="${PGUSER:-postgres}"
PGDATABASE="${PGDATABASE:-postgres}"
export PGPASSWORD="${PGPASSWORD:-postgres}"

# Refuse to emit a baseline from an obviously incomplete database.
canary=$(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$PGDATABASE" -At -c \
  "SELECT coalesce(to_regproc('public.gathering_detail')::text, 'MISSING');")
if [ "$canary" = "MISSING" ]; then
  echo "REFUSING: public.gathering_detail is absent — this database is incompletely" >&2
  echo "migrated, and a baseline generated from it would bake in a partial contract." >&2
  echo "Bring the Supabase stack up so storage.buckets exists, apply all migrations," >&2
  echo "then re-run. See ADR-039 §4." >&2
  exit 2
fi

psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d "$PGDATABASE" -At -F'|' <<'SQL'
SELECT p.proname
       || '|' || pg_get_function_identity_arguments(p.oid)
       || '|' || pg_get_function_result(p.oid)
       || '|anon='          || has_function_privilege('anon',          p.oid, 'EXECUTE')::text
       || '|authenticated=' || has_function_privilege('authenticated', p.oid, 'EXECUTE')::text
  FROM pg_proc p
  JOIN pg_namespace n ON n.oid = p.pronamespace
 WHERE n.nspname = 'public'
   AND (has_function_privilege('anon',          p.oid, 'EXECUTE')
     OR has_function_privilege('authenticated', p.oid, 'EXECUTE'))
 ORDER BY p.proname, pg_get_function_identity_arguments(p.oid);
SQL
