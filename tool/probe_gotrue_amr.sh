#!/usr/bin/env bash
# F039 · RF038-1 — the empirical GoTrue `amr` probe.
#
# WHY THIS FILE EXISTS
# --------------------
# F038 shipped a cold-start guard that tested the access token's `amr` claim for
# `AMRMethod.recovery`. It never fired. It passed 13 tests anyway, because the
# test fixture hand-wrote `amr: [{method: "recovery"}]` and then asserted the
# reader read it back — self-fulfilling. The headless review called it
# "well-tested against real GoTrue".
#
# The lesson (RF038-1): a claim about what a SERVER stamps can only be settled by
# executing against that server. So the claim is not allowed to live in a comment
# any more — it lives here, as something anyone can re-run in one command.
#
# WHAT IT MEASURES
# ----------------
# For each of the four ways this app can mint a session, it drives the real
# endpoint and base64-decodes the resulting access token's `amr` claim:
#
#     POST /verify {type: recovery}      <- the password-reset leg (§5A-R)
#     POST /verify {type: signup}        <- signup-confirm
#     POST /verify {type: magiclink}     <- magic link
#     POST /token?grant_type=password    <- a real sign-in
#
# The question it answers is the one the guard turns on: is `recovery`
# distinguishable from the other three in the token alone?
#
# USAGE
# -----
#   supabase start --ignore-health-check     # this machine: the flag is required
#   ./tool/probe_gotrue_amr.sh
#
# Keys are read from `supabase status -o env`; override with SUPABASE_URL and
# SUPABASE_SERVICE_ROLE_KEY for a hosted project. Nothing is committed: local dev
# keys are well-known fixtures, but this script still never writes one to disk.

set -euo pipefail

API_URL="${SUPABASE_URL:-http://127.0.0.1:54321}"
SERVICE_KEY="${SUPABASE_SERVICE_ROLE_KEY:-}"

if [[ -z "$SERVICE_KEY" ]]; then
  if ! command -v supabase >/dev/null 2>&1; then
    echo "FAIL: no SUPABASE_SERVICE_ROLE_KEY and no supabase CLI on PATH." >&2
    exit 1
  fi
  SERVICE_KEY="$(supabase status -o env 2>/dev/null \
    | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')"
fi

if [[ -z "$SERVICE_KEY" ]]; then
  echo "FAIL: could not resolve the service-role key. Is 'supabase start' up?" >&2
  exit 1
fi

if ! curl -sf --max-time 5 "$API_URL/auth/v1/health" >/dev/null; then
  echo "FAIL: GoTrue unreachable at $API_URL — start Supabase first." >&2
  echo "      supabase start --ignore-health-check" >&2
  exit 1
fi

# Decode a JWT payload. `tr` fixes the base64url alphabet; the loop restores the
# padding GoTrue's tokens ship without (bare `base64 -d` rejects both).
decode_payload() {
  local payload="${1#*.}"; payload="${payload%%.*}"
  payload="$(printf '%s' "$payload" | tr '_-' '/+')"
  while (( ${#payload} % 4 )); do payload+='='; done
  printf '%s' "$payload" | base64 -d 2>/dev/null
}

amr_of() { decode_payload "$1" | python3 -c \
  'import json,sys; print(json.dumps([e["method"] for e in json.load(sys.stdin).get("amr",[])]))' \
  2>/dev/null || echo '<undecodable>'; }

admin() {
  curl -s --max-time 10 -X POST "$API_URL/auth/v1/$1" \
    -H "apikey: $SERVICE_KEY" -H "Authorization: Bearer $SERVICE_KEY" \
    -H 'Content-Type: application/json' -d "$2"
}

# A throwaway user per run, so a rerun never collides with a previous one.
STAMP="$(date +%s)$$"
EMAIL="f039probe+${STAMP}@example.com"
PASSWORD="Probe-$(date +%s)-Aa1!"

echo "probe user: $EMAIL"
echo

admin admin/users \
  "{\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\",\"email_confirm\":true}" \
  >/dev/null

# `generate_link` hands back the one-time token WITHOUT sending mail, which is
# what makes the recovery leg drivable headlessly at all.
verify_amr() {
  local link_type="$1" verify_type="$2" token
  token="$(admin admin/generate_link \
    "{\"type\":\"$link_type\",\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\"}" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin).get("hashed_token",""))')"
  if [[ -z "$token" ]]; then echo '<generate_link failed>'; return; fi

  local access
  access="$(curl -s --max-time 10 -X POST "$API_URL/auth/v1/verify" \
    -H "apikey: $SERVICE_KEY" -H 'Content-Type: application/json' \
    -d "{\"type\":\"$verify_type\",\"token_hash\":\"$token\"}" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))')"
  if [[ -z "$access" ]]; then echo '<verify failed>'; return; fi
  amr_of "$access"
}

printf 'POST /verify {type: recovery}     amr = %s\n' "$(verify_amr recovery recovery)"
printf 'POST /verify {type: signup}       amr = %s\n' "$(verify_amr signup signup)"
printf 'POST /verify {type: magiclink}    amr = %s\n' "$(verify_amr magiclink magiclink)"

PW_ACCESS="$(curl -s --max-time 10 -X POST "$API_URL/auth/v1/token?grant_type=password" \
  -H "apikey: $SERVICE_KEY" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\"}" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin).get("access_token",""))')"
printf 'POST /token?grant_type=password   amr = %s\n' "$(amr_of "$PW_ACCESS")"

echo
echo 'Expected (the F039 premise): the first three are all ["otp"] and only the'
echo 'fourth differs. If "recovery" ever appears in line 1, GoTrue changed and'
echo 'the token became sufficient on its own — revisit RecoveryMarker.'
