#!/usr/bin/env bash
# =====================================================================
# s018 [19] — S093 platform hard ceiling: cross-gathering exposure race
# =====================================================================
# CLAIM (S093 Task 3 — the circuit breaker the whole design rests on, and
# until now a purely STATIC reading of the code): two exposure increases on
# DIFFERENT gatherings both evaluate
#   `_platform_live_exposure_ugx() + delta > hard_ceiling_ugx`.
# They share no gathering row, no tier row and no registration row, so the
# level-3 row lock that serialises everything else here CANNOT touch them. The
# only thing standing between the platform and a breached ceiling is LOCK
# LEVEL 4 — the single global advisory key taken through
# `public._lock_platform_exposure()` (`hashtextextended('platform_exposure',0)`).
#
# If that lock is wrong, the platform's maximum liability is not a ceiling: at
# 59m live against a 60m ceiling, two concurrent 1m increases both read 59m,
# both pass, and ZUKA lands at 61m with no gate having failed and no error
# anywhere to notice it by.
#
#   [19a] CONTENTION: with the ceiling pinned to leave headroom for exactly
#         ONE increase, S1 raises gathering A's exposure and holds; S2 raises
#         gathering B's and BLOCKS (pg_blocking_pids names S1) — and the lock
#         S2 waits on is an ADVISORY lock, asserted from pg_locks. That is the
#         load-bearing detail: a row-lock wait here would mean the two paths
#         had contended on something incidental instead.
#   [19b] OUTCOME: S1 commits; S2 unblocks, re-reads live exposure on a fresh
#         READ COMMITTED snapshot, sees the winner's increase and raises
#         platform_ceiling_reached. Exactly ONE increase landed; the platform
#         sits exactly ON the ceiling, never above it.
#   [19c] TEETH: with the level-4 lock removed — the ceiling test evaluated
#         under the level-3 row lock alone, exactly as Task 2 shipped it —
#         both sessions read the same stale exposure, both pass, both commit,
#         and live exposure ends up OVER the pinned ceiling. The breach is
#         measured in UGX, not argued.
#
# WHAT THIS DOES NOT PROVE: that go_live's ceiling check and the chokepoint's
# ceiling check use the same key (that is asserted structurally by [C9a] and
# behaviourally at the same pinned threshold by [C9b] in
# supabase/tests/s093_exposure_caps.sql); and nothing about the SOFT ceiling,
# which is a seam with no enforcement yet.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

ORG_A_AUTH='a1930019-0000-4000-8000-000000930019'
ORG_A='b1930019-0000-4000-8000-000000930019'
ORG_B_AUTH='a2930019-0000-4000-8000-000000930019'
ORG_B='b2930019-0000-4000-8000-000000930019'
VENUE='c0930019-0000-4000-8000-000000930019'
GATH_A='d1930019-0000-4000-8000-000000930019'
GATH_B='d2930019-0000-4000-8000-000000930019'

DELTA=1000000        # each racer's exposure increase, in UGX minor units
BIGCAP=500000000     # per-gathering frozen cap — deliberately not the binding gate

_CEIL_SAVED=""
_SOFT_SAVED=""

purge() {
  # Restore the shared config FIRST — a half-torn-down run must never leave a
  # pinned ceiling behind on a shared target. Both ceilings move together:
  # 20260809160000 added CHECK (hard_ceiling_ugx >= soft_ceiling_ugx), so
  # pinning the hard ceiling below the 30,000,000 soft line without moving the
  # soft line with it is now (correctly) rejected by the table.
  if [[ -n "$_CEIL_SAVED" && -n "$_SOFT_SAVED" ]]; then
    obs "UPDATE public.platform_money_config
            SET hard_ceiling_ugx = $_CEIL_SAVED, soft_ceiling_ugx = $_SOFT_SAVED WHERE id;" >/dev/null 2>&1 || true
  fi
  obs "DELETE FROM public.gathering_exposure_registration WHERE gathering_id IN ('$GATH_A','$GATH_B');
       DELETE FROM public.gathering_tier WHERE gathering_id IN ('$GATH_A','$GATH_B');
       DELETE FROM public.gathering WHERE id IN ('$GATH_A','$GATH_B');
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id IN ('$ORG_A','$ORG_B');
       DELETE FROM auth.users WHERE id IN ('$ORG_A_AUTH','$ORG_B_AUTH');" >/dev/null 2>&1 || true
}

seed() {
  purge
  # Two organisers, two gatherings, two registrations at potential 0. No tiers:
  # `_gathering_paid_potential_ugx` is then 0, so the organiser cap gate (which
  # runs BEFORE the ceiling gate) passes on 0 + DELTA <= BIGCAP and cannot be
  # what refuses anyone. The ceiling is the only gate with anything to say.
  #
  # The config row is patched with a RAW UPDATE rather than
  # set_platform_money_config: the RPC appends a PlatformMoneyConfigChanged
  # domain event, and domain_events is append-only (no DELETE trigger escape),
  # so a harness that used it could not clean up after itself on a shared
  # target.
  obs "
    INSERT INTO auth.users (id) VALUES ('$ORG_A_AUTH'),('$ORG_B_AUTH') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
      VALUES ('$ORG_A','$ORG_A_AUTH','Ceiling Organiser A 19','+256700009319',true),
             ('$ORG_B','$ORG_B_AUTH','Ceiling Organiser B 19','+256700009419',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Ceiling Venue 19','ceiling-venue-930019',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types)
      VALUES ('$GATH_A','$VENUE','$ORG_A','Ceiling Gathering A 19', now()+interval '2h', now()+interval '6h','PUBLISHED',false,'physical',ARRAY['concert']),
             ('$GATH_B','$VENUE','$ORG_B','Ceiling Gathering B 19', now()+interval '2h', now()+interval '6h','PUBLISHED',false,'physical',ARRAY['concert']);
    INSERT INTO public.gathering_exposure_registration
      (gathering_id,organiser_id,cap_ugx_at_golive,potential_ugx)
      VALUES ('$GATH_A','$ORG_A',$BIGCAP,0),('$GATH_B','$ORG_B',$BIGCAP,0);
  " >/dev/null
  # Pin the ceiling to CURRENT live exposure + exactly one DELTA. Measured, not
  # hardcoded: this target may carry other live registrations.
  # The soft ceiling is pinned to the SAME value alongside it — the ordering
  # CHECK added by 20260809160000 forbids hard < soft, and this harness
  # deliberately pins the hard ceiling far below the 30,000,000 default, so
  # soft must move down with it or the UPDATE itself would violate the CHECK.
  # S093 fixture repair: this used to drop soft_ceiling_ugx to 0, which is
  # backwards — `_exposure_soft_line_sweep` (20260809140000) fires whenever
  # `v_live > v_soft`, so soft=0 against ANY live exposure would make the
  # hourly cron append a SPURIOUS PlatformExposureSoftLineCrossed row to the
  # append-only event store for the ~80s this harness runs, which purge()
  # cannot remove (append-only forbids DELETE). Pinning soft to the SAME
  # `live + DELTA` value as hard keeps `live <= soft` (no spurious alert) while
  # still satisfying `hard >= soft`; purge() restores both saved values.
  obs "UPDATE public.platform_money_config
          SET hard_ceiling_ugx = public._platform_live_exposure_ugx() + $DELTA,
              soft_ceiling_ugx = public._platform_live_exposure_ugx() + $DELTA WHERE id;" >/dev/null
}

# The real chokepoint. Level 3 (its own gathering row) then level 4 (global).
delta_line() { echo "SELECT public._apply_paid_exposure_delta('$1'::uuid,'$2'::uuid,$DELTA); SELECT 'DELTA=ok';"; }
# Task 2's shipped shape: level-3 row lock, ceiling test, write — NO level 4.
nolock_line() { # $1=gathering $2=nothing
  echo "SELECT organiser_id FROM public.gathering WHERE id='$1' FOR UPDATE; SELECT 'PROBE='||CASE WHEN public._platform_live_exposure_ugx() + $DELTA > (SELECT hard_ceiling_ugx FROM public.platform_money_config WHERE id) THEN 'WOULDFAIL' ELSE 'WOULDPASS' END; UPDATE public.gathering_exposure_registration SET potential_ugx = potential_ugx + $DELTA WHERE gathering_id='$1';"
}

_mark2() { sx_out 2 | wc -l; }
_new2()  { sx_out 2 | tail -n +$(( $1 + 1 )); }

RC=0
# Snapshot the shared ceiling BEFORE anything touches it, and arm the trap
# before the first mutation so a crash still restores it.
trap 'harness_teardown; purge' EXIT INT TERM
harness_init
_CEIL_SAVED=$(obs "SELECT hard_ceiling_ugx FROM public.platform_money_config WHERE id" | tr -d '[:space:]')
[[ "$_CEIL_SAVED" =~ ^[0-9]+$ ]] || { fail "[19] could not read the current hard ceiling (got '$_CEIL_SAVED')"; exit 1; }
_SOFT_SAVED=$(obs "SELECT soft_ceiling_ugx FROM public.platform_money_config WHERE id" | tr -d '[:space:]')
[[ "$_SOFT_SAVED" =~ ^[0-9]+$ ]] || { fail "[19] could not read the current soft ceiling (got '$_SOFT_SAVED')"; exit 1; }
seed

ceil=$(obs "SELECT hard_ceiling_ugx FROM public.platform_money_config WHERE id")
live0=$(obs "SELECT public._platform_live_exposure_ugx()")
# Non-vacuity: the fixture must genuinely leave room for one DELTA and not two.
if (( live0 + DELTA > ceil )) || (( live0 + 2*DELTA <= ceil )); then
  fail "[19] fixture is vacuous: live=$live0 ceiling=$ceil delta=$DELTA — headroom is not exactly one increase"; RC=1
fi

# --- [19a] CONTENTION on the level-4 global advisory lock. ---
m2=$(_mark2)
s1 "BEGIN;"; s1 "$(delta_line "$GATH_A" "$ORG_A")"
s2 "BEGIN;"; s2_async "$(delta_line "$GATH_B" "$ORG_B")"
if wait_blocked_by 2 1; then
  s2pid=$(obs "SELECT pid FROM pg_stat_activity WHERE application_name='$_S2_APP' ORDER BY backend_start DESC LIMIT 1" | tr -d '[:space:]')
  waitkinds=$(obs "SELECT string_agg(DISTINCT l.locktype, ',') FROM pg_locks l WHERE l.pid=$s2pid AND NOT l.granted")
  s1_ok=$(sx_out 1 | grep -c 'DELTA=ok' || true)
  if [[ "$s1_ok" -ge 1 && "$waitkinds" == "advisory" ]]; then
    pass "[19a] CONTENTION: two exposure increases on DIFFERENT gatherings (no shared row anywhere) serialised on the level-4 global advisory lock — S2 blocked on S1 and its ONLY ungranted lock is locktype='advisory'"
  else
    fail "[19a] expected S1 ok and an advisory-only wait (got s1_ok=$s1_ok waitkinds='$waitkinds')"; RC=1
  fi
else RC=1; fi
s1_rollback; s2_rollback
p0=$(obs "SELECT COALESCE(sum(potential_ugx),0) FROM public.gathering_exposure_registration WHERE gathering_id IN ('$GATH_A','$GATH_B')")
[[ "$p0" == "0" ]] || { fail "[19a] rollback left $p0 UGX of registered potential (expected 0)"; RC=1; }

# --- [19b] OUTCOME: exactly one increase fits; the loser is refused. ---
m2=$(_mark2)
s1 "BEGIN;"; s1 "$(delta_line "$GATH_A" "$ORG_A")"
s2 "BEGIN;"; s2_async "$(delta_line "$GATH_B" "$ORG_B")"
if wait_blocked_by 2 1; then
  s1_commit
  s2_err=0
  for _ in $(seq 1 400); do
    _new2 "$m2" | grep -q 'platform_ceiling_reached' && { s2_err=1; break; }
    _new2 "$m2" | grep -q 'DELTA=ok' && break
    sleep 0.05
  done
  s2_ok=$(_new2 "$m2" | grep -c 'DELTA=ok' || true)
  s2_rollback
  pa=$(obs "SELECT potential_ugx FROM public.gathering_exposure_registration WHERE gathering_id='$GATH_A'")
  pb=$(obs "SELECT potential_ugx FROM public.gathering_exposure_registration WHERE gathering_id='$GATH_B'")
  live1=$(obs "SELECT public._platform_live_exposure_ugx()")
  if [[ "$s2_err" == "1" && "$s2_ok" == "0" && "$pa" == "$DELTA" && "$pb" == "0" && "$live1" == "$ceil" ]]; then
    pass "[19b] OUTCOME: the winner's $DELTA landed and the loser raised platform_ceiling_reached — live exposure is $live1, exactly ON the pinned ceiling of $ceil and never above it"
  else fail "[19b] expected loser platform_ceiling_reached, A=$DELTA, B=0, live=$ceil (got err=$s2_err ok=$s2_ok A=$pa B=$pb live=$live1)"; RC=1; fi
else fail "[19b] S2's increase did not block on the level-4 lock"; RC=1; s1_rollback; s2_rollback; fi
obs "UPDATE public.gathering_exposure_registration SET potential_ugx = 0 WHERE gathering_id IN ('$GATH_A','$GATH_B');" >/dev/null

# --- [19c] TEETH: level-3 only (Task 2's shipped shape) breaches the ceiling. ---
s1 "BEGIN;"; s1 "$(nolock_line "$GATH_A")"
s2 "BEGIN;"; s2 "$(nolock_line "$GATH_B")"     # NOT async: it must NOT block
q1=$(sx_out 1 | grep -o 'PROBE=[A-Z]*' | tail -1 | cut -d= -f2)
q2=$(sx_out 2 | grep -o 'PROBE=[A-Z]*' | tail -1 | cut -d= -f2)
s1_commit; s2_commit
live2=$(obs "SELECT public._platform_live_exposure_ugx()")
obs "UPDATE public.gathering_exposure_registration SET potential_ugx = 0 WHERE gathering_id IN ('$GATH_A','$GATH_B');" >/dev/null
if [[ "$q1" == "WOULDPASS" && "$q2" == "WOULDPASS" ]] && (( live2 == ceil + DELTA )); then
  pass "[19c] TEETH: with only the level-3 row lock, the two DIFFERENT gatherings never contended, both read the same stale exposure and both cleared the ceiling (WOULDPASS/WOULDPASS) — committing both put the platform at $live2 UGX against a $ceil UGX ceiling, breached by exactly $DELTA"
else fail "[19c] teeth inconclusive (s1=$q1 s2=$q2 live_after=$live2, wanted WOULDPASS,WOULDPASS,$(( ceil + DELTA )))"; RC=1; fi

# --- cleanliness before teardown: exposure back to the seeded zero. ---
pz=$(obs "SELECT COALESCE(sum(potential_ugx),0) FROM public.gathering_exposure_registration WHERE gathering_id IN ('$GATH_A','$GATH_B')")
[[ "$pz" == "0" ]] || { fail "[19] $pz UGX of fixture potential left before teardown (expected 0)"; RC=1; }

exit $(( RC | _H_FAILED ))
