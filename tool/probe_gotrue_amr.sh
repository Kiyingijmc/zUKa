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
# 1. `amr` (RF038-1). For each of the four ways this app can mint a session, it
#    drives the real endpoint and base64-decodes the access token's `amr` claim:
#
#     POST /verify {type: recovery}      <- the password-reset leg (§5A-R)
#     POST /verify {type: signup}        <- signup-confirm
#     POST /verify {type: magiclink}     <- magic link
#     POST /token?grant_type=password    <- a real sign-in
#
#    The question it answers is the one the guard turns on: is `recovery`
#    distinguishable from the other three in the token alone?
#
# 2. `session_id` stability across a refresh (RF039-2). The marker stores the
#    recovery session's `session_id` claim, and the cold-start guard compares it
#    against the RESTORED session's claim. That comparison assumes GoTrue keeps
#    one `session_id` across a token refresh. RF039-2 flagged that assumption as
#    the same shape of unmeasured claim RF038-1 turned out to be — asserted in a
#    comment, proven nowhere — so it is measured here rather than believed: mint
#    a recovery session, refresh it, diff the claim.
#
# STATUS OF THESE CLAIMS (be honest about provenance)
# ---------------------------------------------------
# The `amr` values quoted in `recovery_marker.dart` / `auth_repository.dart` /
# `organiser_recovery_coldstart_test.dart` come from a SOURCE READ of gotrue-dart
# and the supabase/auth Go handler, not from an executed run of this script:
# `verifyPost` stamps `models.OTP` for every OTP type. Every session since F039
# has been unable to run it (Docker down / permission-gated headless), so those
# values remain UNVERIFIED-BY-EXECUTION. The `session_id` claim was, until this
# addition, not even source-read. Running this script is what settles both.
#
# USAGE
# -----
#   supabase start --ignore-health-check     # this machine: the flag is required
#   ./tool/probe_gotrue_amr.sh
#
# Keys are read from `supabase status -o env`; override with SUPABASE_URL and
# SUPABASE_SERVICE_ROLE_KEY for a hosted project. Nothing is committed: local dev
# keys are well-known fixtures, but this script still never writes one to disk.
#
# SAFETY (zuka-security, RF039-3 gate — SEC-7/SEC-8)
# --------------------------------------------------
# This script creates a REAL, email-confirmed auth user. On a throwaway local
# stack that is noise; against a hosted project it is a live identity on the
# Crown-Jewel Identity Graph. So: the password is random (never derivable from
# the run's wall clock), the user is deleted on exit whatever happens, and a
# non-loopback target is refused unless it is asked for by name.
#   ZUKA_PROBE_ALLOW_REMOTE=1   run against a non-loopback GoTrue (zuka-staging)
# Still owed (not fixed here): the service-role key is passed as a curl ARGV
# header, so it is readable in /proc/<pid>/cmdline by another local user, and a
# `bash -x` run would print it. Prefer `curl -K -` and use the ANON key for the
# two non-admin legs.

set -euo pipefail
set +x  # never echo the service-role key, even if the caller exported an xtrace

API_URL="${SUPABASE_URL:-http://127.0.0.1:54321}"
SERVICE_KEY="${SUPABASE_SERVICE_ROLE_KEY:-}"

# Deliberately literal: a `[::1]` pattern would be read as a glob bracket
# expression, and anything unrecognised falling through to "ask for it by name"
# is the safe direction anyway.
case "$API_URL" in
  http://127.0.0.1:*|http://localhost:*) ;;
  *)
    if [[ "${ZUKA_PROBE_ALLOW_REMOTE:-0}" != "1" ]]; then
      echo "FAIL: $API_URL is not loopback, and this probe CREATES a real auth" >&2
      echo "      user. Re-run with ZUKA_PROBE_ALLOW_REMOTE=1 if that is meant." >&2
      exit 1
    fi
    echo "WARNING: creating a throwaway auth user on $API_URL" >&2
    ;;
esac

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

# Any other top-level claim, as a bare string — `session_id` is the one that
# matters here (RF039-2).
claim_of() { decode_payload "$1" | python3 -c \
  'import json,sys; print(json.load(sys.stdin).get(sys.argv[1],"<absent>"))' "$2" \
  2>/dev/null || echo '<undecodable>'; }

# One field out of a GoTrue JSON response on stdin. Empty when absent, so the
# callers can branch on emptiness rather than on a python traceback.
json_field() { python3 -c \
  'import json,sys; print(json.load(sys.stdin).get(sys.argv[1],""))' "$1" \
  2>/dev/null || true; }

admin() {
  curl -s --max-time 10 -X POST "$API_URL/auth/v1/$1" \
    -H "apikey: $SERVICE_KEY" -H "Authorization: Bearer $SERVICE_KEY" \
    -H 'Content-Type: application/json' -d "$2"
}

# A throwaway user per run, so a rerun never collides with a previous one. The
# password is RANDOM, not derived from the clock (SEC-7): a `date`-derived one is
# guessable inside a one-day window by anyone who knows this script exists, and
# the account outlives the run.
STAMP="$(date +%s)$$"
EMAIL="f039probe+${STAMP}@example.com"
PASSWORD="Probe-$(head -c 18 /dev/urandom | base64 | tr -d '/+=')-Aa1!"

echo "probe user: $EMAIL"
echo

USER_ID="$(admin admin/users \
  "{\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\",\"email_confirm\":true}" \
  | json_field id)"

# Delete the probe user however this script ends — success, failure, or Ctrl-C.
# Without this, every run leaves a live email-confirmed identity behind (SEC-7).
cleanup() {
  if [[ -n "$USER_ID" ]]; then
    curl -s --max-time 10 -X DELETE "$API_URL/auth/v1/admin/users/$USER_ID" \
      -H "apikey: $SERVICE_KEY" -H "Authorization: Bearer $SERVICE_KEY" \
      >/dev/null || true
  fi
}
trap cleanup EXIT

if [[ -z "$USER_ID" ]]; then
  echo "FAIL: could not create the probe user (no id in the admin response)." >&2
  exit 1
fi

# `generate_link` hands back the one-time token WITHOUT sending mail, which is
# what makes the recovery leg drivable headlessly at all. Echoes GoTrue's whole
# /verify response (empty on failure) — the `amr` leg wants one field of it, the
# refresh leg (RF039-2) wants the refresh_token too.
verify_session() {
  local link_type="$1" verify_type="$2" token
  token="$(admin admin/generate_link \
    "{\"type\":\"$link_type\",\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\"}" \
    | json_field hashed_token)"
  if [[ -z "$token" ]]; then return; fi

  curl -s --max-time 10 -X POST "$API_URL/auth/v1/verify" \
    -H "apikey: $SERVICE_KEY" -H 'Content-Type: application/json' \
    -d "{\"type\":\"$verify_type\",\"token_hash\":\"$token\"}"
}

verify_amr() {
  local res access
  res="$(verify_session "$1" "$2")"
  if [[ -z "$res" ]]; then echo '<generate_link failed>'; return; fi
  access="$(printf '%s' "$res" | json_field access_token)"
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

# ── 2 · does `session_id` survive a token refresh? (RF039-2) ─────────────────
#
# The guard's PRECISE branch is `sessionIdFromToken(current) == marked`. If a
# refresh re-stamps session_id, that branch stops matching for any recovery
# session that refreshed before the process-kill. The failure is fail-OPEN (a
# missed catch, never a wrongful sign-out — see RF039-2), which is exactly why
# it could sit unnoticed: nothing goes red, the RF036 window just quietly
# reopens for the refreshed-then-killed case. So it gets measured, not assumed.
echo
REC_RES="$(verify_session recovery recovery)"
REC_ACCESS="$(printf '%s' "$REC_RES" | json_field access_token)"
REC_REFRESH="$(printf '%s' "$REC_RES" | json_field refresh_token)"

if [[ -z "$REC_ACCESS" || -z "$REC_REFRESH" ]]; then
  echo 'session_id across refresh   = <could not mint a second recovery session>'
else
  REFRESHED="$(curl -s --max-time 10 -X POST \
    "$API_URL/auth/v1/token?grant_type=refresh_token" \
    -H "apikey: $SERVICE_KEY" -H 'Content-Type: application/json' \
    -d "{\"refresh_token\":\"$REC_REFRESH\"}" | json_field access_token)"

  BEFORE="$(claim_of "$REC_ACCESS" session_id)"
  printf 'recovery session_id  before refresh = %s\n' "$BEFORE"
  if [[ -z "$REFRESHED" ]]; then
    echo 'recovery session_id  after  refresh = <refresh failed>'
  else
    AFTER="$(claim_of "$REFRESHED" session_id)"
    printf 'recovery session_id  after  refresh = %s\n' "$AFTER"
    # Printed because the SENTINEL branch reads amr with `any`, on the premise
    # that a refresh APPENDS an entry rather than replacing the original.
    printf 'recovery amr         after  refresh = %s\n' "$(amr_of "$REFRESHED")"
    echo
    # Two `<absent>`s compare equal, which would read as STABLE while proving
    # nothing — the exact vacuous-assertion shape RF038-2 was about.
    if [[ "$BEFORE" != *-*-*-*-* ]]; then
      echo 'INCONCLUSIVE — no session_id claim in the recovery token at all.'
      echo 'That alone breaks the marker design: sessionIdFromToken would always'
      echo 'return null, markRecoverySessionMinted would leave the sentinel'
      echo 'standing, and only the coarse amr branch would ever run. Fix before'
      echo 'merge.'
    elif [[ "$BEFORE" == "$AFTER" ]]; then
      echo 'STABLE — the marker may keep storing session_id (F039 premise holds).'
    else
      echo 'CHANGED — session_id is NOT stable across a refresh. The exact-match'
      echo 'branch in isIncompleteRecoverySession silently stops firing for a'
      echo 'refreshed recovery session: store something refresh-stable instead'
      echo '(the user id + an armed-at timestamp), or treat the id branch as a'
      echo 'fast path with the sentinel branch as the floor. Fail-open either'
      echo 'way — but RF036 MED-1 reopens for refreshed-then-killed sessions.'
    fi
  fi
fi
