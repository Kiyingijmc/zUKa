#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════
# DEV FIXTURE — LOCAL ONLY. NOT an app feature, NOT a schema migration.
# NEVER run this against a staging/production Supabase project.
# ═══════════════════════════════════════════════════════════════════════════
# Seeds the fixed dev-organiser account used by the Flutter F002 "60-second
# Go Live" flow (sacred proof #1). Two steps, both idempotent / re-runnable and
# surviving a `supabase db reset`:
#
#   1. Create the auth.users account via GoTrue (the /auth/v1/signup endpoint,
#      which produces a valid password hash + auth.identities row — a raw SQL
#      insert into auth.users would not). Local config has enable_signup=true
#      and enable_confirmations=false, so the account is auto-confirmed and can
#      sign in immediately. Skipped if the account already exists.
#   2. Link a public.person row to that account (postgres role) via the
#      committed idempotent SQL in link_dev_organiser_person.sql.
#
# FIXED, DOCUMENTED DEV CREDENTIALS (reproducible sign-in — dev only):
#   email:    organiser.dev@zuka.local
#   password: ZukaDev!Organiser1
#
# SUPERSEDED BY F003: real self-serve provisioning now exists — the
# `register_person` RPC (20260710090000_fn_register_person.sql) + the §5D sign-up
# screen provision a linked Person for any fresh auth account. This seed is now a
# CONVENIENCE (a fixed, reproducible dev login), NOT a requirement — real users
# self-provision. Kept for fast local iteration and existing tests/tooling.
#
# Usage (from repo root, local stack up):  bash supabase/dev_seed/seed_dev_organiser.sh
# ═══════════════════════════════════════════════════════════════════════════
set -euo pipefail

DEV_EMAIL="organiser.dev@zuka.local"
DEV_PASSWORD="ZukaDev!Organiser1"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT/env/local.json}"
LINK_SQL="$ROOT/supabase/dev_seed/link_dev_organiser_person.sql"

PGHOST="${PGHOST:-127.0.0.1}"
PGPORT="${PGPORT:-54322}"
PGUSER="${PGUSER:-postgres}"
PGPASSWORD="${PGPASSWORD:-postgres}"
export PGPASSWORD

# --- Safety guard: refuse anything that isn't the local dev DB ----------------
if [[ "$PGHOST" != "127.0.0.1" && "$PGHOST" != "localhost" ]]; then
  echo "REFUSING: PGHOST=$PGHOST is not local. This is a dev-only fixture." >&2
  exit 1
fi

# --- Read local API URL + anon key at runtime (never committed) ---------------
if [[ ! -f "$ENV_FILE" ]]; then
  echo "Missing $ENV_FILE (local Supabase env). Cannot reach GoTrue." >&2
  exit 1
fi
if command -v jq >/dev/null 2>&1; then
  SUPABASE_URL="$(jq -r '.SUPABASE_URL' "$ENV_FILE")"
  ANON_KEY="$(jq -r '.SUPABASE_ANON_KEY' "$ENV_FILE")"
else
  SUPABASE_URL="$(grep -oE '"SUPABASE_URL"[^,]*' "$ENV_FILE" | sed -E 's/.*:\s*"([^"]+)".*/\1/')"
  ANON_KEY="$(grep -oE '"SUPABASE_ANON_KEY"[^,]*' "$ENV_FILE" | sed -E 's/.*:\s*"([^"]+)".*/\1/')"
fi

# Safety guard (symmetric to the PGHOST guard): the GoTrue signup leg posts to
# SUPABASE_URL — refuse to create the fixture account anywhere but a local
# GoTrue, so a mispointed env/local.json can never seed a remote project.
case "$SUPABASE_URL" in
  http://127.0.0.1:*|http://localhost:*) : ;;
  *)
    echo "REFUSING: SUPABASE_URL=$SUPABASE_URL is not local. Dev-only fixture." >&2
    exit 1
    ;;
esac

psql_do() { psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres "$@"; }

# --- Step 1: create the auth user via GoTrue (idempotent) ---------------------
EXISTING_UID="$(psql_do -tAc "SELECT id FROM auth.users WHERE email = '${DEV_EMAIL}';" || true)"
if [[ -n "${EXISTING_UID:-}" ]]; then
  echo "auth.users account already exists for ${DEV_EMAIL} (uid ${EXISTING_UID}); skipping signup."
else
  echo "Creating auth account ${DEV_EMAIL} via GoTrue signup..."
  HTTP_CODE="$(curl -s -o /tmp/zuka_dev_signup.json -w '%{http_code}' \
    -X POST "${SUPABASE_URL}/auth/v1/signup" \
    -H "apikey: ${ANON_KEY}" \
    -H "Content-Type: application/json" \
    -d "{\"email\":\"${DEV_EMAIL}\",\"password\":\"${DEV_PASSWORD}\"}")"
  if [[ "$HTTP_CODE" != "200" ]]; then
    # A 4xx "User already registered" is fine (race / prior partial run).
    if grep -qiE 'already registered|already been registered' /tmp/zuka_dev_signup.json; then
      echo "Account already registered; continuing."
    else
      echo "GoTrue signup failed (HTTP $HTTP_CODE):" >&2
      cat /tmp/zuka_dev_signup.json >&2; echo >&2
      exit 1
    fi
  fi
fi

# --- Step 2: link the Person row (idempotent, postgres role) ------------------
echo "Linking public.person -> ${DEV_EMAIL} ..."
psql_do -v ON_ERROR_STOP=1 -f "$LINK_SQL"

echo "Dev organiser seed complete."
echo "  sign in with:  ${DEV_EMAIL} / ${DEV_PASSWORD}   (DEV ONLY)"
