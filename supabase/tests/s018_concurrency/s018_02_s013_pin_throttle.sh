#!/usr/bin/env bash
# =====================================================================
# s018 [2] — S013 PIN-throttle advisory-lock contention proof
# =====================================================================
# CLAIM (S013-F0): _pin_throttle_assert() serialises same-key concurrent PIN
# attempts via pg_advisory_xact_lock(hashtext('pin_throttle:'||key)) so the
# windowed COUNT is not TOCTOU — "a burst cannot all read count<N before any
# commits its failure row" (migration comment). s013 exercises the throttle
# heavily but only ever single-session; the CONTENTION was static-inferred.
#
# This proves same-key attempts serialise (mutual exclusion), different keys do
# not contend, and removing the advisory lock destroys the serialisation. The
# assert primitive is the load-bearing lock on BOTH the assert-before-crypt
# (download/sync) authority endpoints — proving it here proves the bound holds
# under concurrent guesses. Commit-free: the primitive only reads; nothing is
# written, so the append-only store and scanner_pin_attempt are untouched.
#
# Called as postgres (the SECURITY DEFINER owner) — the helper is REVOKEd from
# all client roles by design (S013 hygiene), so no role switch is used.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

KEY_A='0c0de013-0000-0000-0000-0000000000aa'    # throttle key A (e.g. a scanner session)
KEY_B='0c0de013-0000-0000-0000-0000000000bb'    # a DIFFERENT key (must not contend)

build_teeth() {
  obs "DO \$outer\$
  DECLARE src text;
  BEGIN
    src := pg_get_functiondef('public._pin_throttle_assert(uuid,integer,interval)'::regprocedure);
    src := replace(src,'FUNCTION public._pin_throttle_assert(','FUNCTION public._pin_throttle_assert_teeth(');
    src := regexp_replace(src,'PERFORM pg_advisory_xact_lock\\([^;]*\\);','-- [teeth] advisory lock removed','g');
    EXECUTE src;
  END \$outer\$;
  -- Close the Supabase auto-EXECUTE-grant trap on the twin (zuka-security S021):
  -- the original is an internal helper REVOKEd from all client roles; the proof
  -- calls the twin as postgres (owner), so revoke every client role here too.
  REVOKE EXECUTE ON FUNCTION public._pin_throttle_assert_teeth(uuid,integer,interval) FROM anon, authenticated, PUBLIC;" >/dev/null
}
teeth_drop() { obs "DROP FUNCTION IF EXISTS public._pin_throttle_assert_teeth(uuid,integer,interval);" >/dev/null 2>&1 || true; }

assert_line() { # $1=fn $2=key
  echo "SELECT public.$1('$2'::uuid, 1, interval '5 minutes'); SELECT 'ASSERTED';"
}

RC=0
teeth_drop
trap 'harness_teardown; teeth_drop' EXIT INT TERM
harness_init

# --- [2a] same throttle key -> SERIALISE (S2 blocks on S1's advisory lock) ---
s1 "BEGIN;"; s1 "$(assert_line _pin_throttle_assert "$KEY_A")"
s2 "BEGIN;"; s2_async "$(assert_line _pin_throttle_assert "$KEY_A")"
if wait_blocked_by 2 1; then
  pass "[2a] same-key concurrent _pin_throttle_assert SERIALISED — S2 blocked on S1's advisory lock (windowed COUNT cannot be raced)"
else RC=1; fi
s1_rollback; s2_rollback

# --- [2b] different throttle key -> NO contention (per-key isolation) ---
s1 "BEGIN;"; s1 "$(assert_line _pin_throttle_assert "$KEY_A")"
s2 "BEGIN;"
if s2 "$(assert_line _pin_throttle_assert "$KEY_B")"; then
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  if [[ "$blk" == "0" ]]; then
    pass "[2b] different-key concurrent assert did NOT contend (advisory key is per-throttle-key)"
  else fail "[2b] different key unexpectedly blocked (len=$blk)"; RC=1; fi
else fail "[2b] different-key assert did not return (unexpected block)"; RC=1; fi
s1_rollback; s2_rollback

# --- [2c] TEETH: strip the advisory lock -> same-key asserts DO NOT serialise ---
build_teeth
s1 "BEGIN;"; s1 "$(assert_line _pin_throttle_assert_teeth "$KEY_A")"
s2 "BEGIN;"
if s2 "$(assert_line _pin_throttle_assert_teeth "$KEY_A")"; then
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  s1_ok=$(sx_out 1 | grep -c 'ASSERTED' || true)
  s2_ok=$(sx_out 2 | grep -c 'ASSERTED' || true)
  if [[ "$blk" == "0" && "$s1_ok" -ge 1 && "$s2_ok" -ge 1 ]]; then
    pass "[2c] TEETH: lock-stripped twin — same-key asserts ran CONCURRENTLY (no block), BOTH cleared the throttle → the TOCTOU the advisory lock closes"
  else fail "[2c] teeth inconclusive (blk=$blk s1=$s1_ok s2=$s2_ok — expected 0/≥1/≥1)"; RC=1; fi
else fail "[2c] teeth twin blocked — lock-strip did not take effect"; RC=1; fi
s1_rollback; s2_rollback

exit $(( RC | _H_FAILED ))
