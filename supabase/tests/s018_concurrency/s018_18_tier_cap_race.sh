#!/usr/bin/env bash
# =====================================================================
# s018 [18] — S093 create_tier / chokepoint: organiser-cap TOCTOU race
# =====================================================================
# CLAIM (S093 Task 2, finding I4 — code-verified, never contention-proven
# until now): `_apply_paid_exposure_delta` takes LOCK LEVEL 3
# (`SELECT organiser_id FROM public.gathering WHERE id = ... FOR UPDATE`)
# BEFORE it reads `_gathering_paid_potential_ugx`. Without that lock two
# concurrent tier writes on the SAME gathering each read the same pre-write
# potential, each add their own delta to it, and BOTH clear a cap that only
# has room for one — the classic read-then-decide TOCTOU. The organiser ends
# up over their settlement cap with no gate having failed.
#
#   [18a] CONTENTION (production path): S1 runs a real create_tier and holds
#         the gathering row uncommitted; S2's real create_tier on the SAME
#         gathering BLOCKS (pg_blocking_pids names S1). Both roll back.
#   [18b] CONTENTION (chokepoint itself): the same block, driven straight
#         through `_apply_paid_exposure_delta`. [18a] alone cannot attribute
#         the serialisation to the chokepoint — create_tier takes its own
#         level-3 lock first (S005 pattern), so it would block even if I4's
#         lock were deleted. This phase calls the chokepoint with no wrapper,
#         so the ONLY lock in play is the one I4 added.
#   [18c] OUTCOME: the winner commits the last headroom (raw tier row under
#         the SAME level-3 lock — no event); S2's real create_tier unblocks,
#         re-reads the potential on a fresh snapshot and raises
#         organiser_cap_exceeded. Exactly one tier was added.
#   [18d] TEETH: with the level-3 lock removed, both sessions evaluate the
#         cap gate's EXACT predicate against a stale potential and both get
#         "would pass"; committing both then puts the gathering's real
#         potential OVER the cap. The breach is measured, not asserted.
#
# WHAT THIS DOES NOT PROVE: anything about the platform hard ceiling — two
# increases on DIFFERENT gatherings never touch this lock at all. That is
# s018_19's job, and it is a genuinely different race.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

ORG_AUTH='a0930018-0000-4000-8000-000000930018'
ORG='b0930018-0000-4000-8000-000000930018'
VENUE='c0930018-0000-4000-8000-000000930018'
GATH='d0930018-0000-4000-8000-000000930018'
TIER0='f0930018-0000-4000-8000-000000930018'   # the baseline paid tier
TIER_RAW='f9930018-0000-4000-8000-000000930018' # [18c] winner's raw tier
KEY1='11930018-0000-4000-8000-000000930018'
KEY2='12930018-0000-4000-8000-000000930018'
KEY3='13930018-0000-4000-8000-000000930018'
KEY4='14930018-0000-4000-8000-000000930018'

# Baseline potential 20,000 x 100 = 2,000,000. Each racer adds 20,000 x 20 =
# 400,000. Cap 2,500,000 clears exactly ONE of them (2,400,000) and refuses
# two (2,800,000). The cap is carried on the gathering's REGISTRATION row so
# the proof never has to touch the shared platform_money_config ladder.
DELTA=400000
CAP=2500000

purge() {
  obs "DELETE FROM public.gathering_exposure_registration WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id='$ORG';
       DELETE FROM auth.users WHERE id='$ORG_AUTH';" >/dev/null 2>&1 || true
}

seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$ORG_AUTH') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
      VALUES ('$ORG','$ORG_AUTH','Tier Race Organiser 18','+256700009318',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Tier Race Venue 18','tier-race-venue-930018',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types)
      VALUES ('$GATH','$VENUE','$ORG','Tier Race Gathering 18', now()+interval '2h', now()+interval '6h','PUBLISHED',false,'physical',ARRAY['concert']);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,is_active)
      VALUES ('$TIER0','$GATH','Baseline Tier 18',20000,100,true);
    INSERT INTO public.gathering_exposure_registration
      (gathering_id,organiser_id,cap_ugx_at_golive,potential_ugx)
      VALUES ('$GATH','$ORG',$CAP,2000000);
  " >/dev/null
}

# Real create_tier as the authenticated organiser. 20,000 x 20 = 400,000.
create_line() { # $1=client key  $2=tier name
  echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$ORG_AUTH'; SELECT 'TIER='||public.create_tier('$GATH'::uuid,'$2',20000,20,'$1'::uuid)::text;"
}
# The chokepoint with no wrapper — the only lock in play is I4's.
choke_line() { echo "SELECT public._apply_paid_exposure_delta('$GATH'::uuid,'$ORG'::uuid,$DELTA); SELECT 'CHOKE=ok';"; }
# Winner: hold the SAME level-3 lock, then RAW-insert the tier (no event).
lock_insert_line() { echo "SELECT organiser_id FROM public.gathering WHERE id='$GATH' FOR UPDATE; INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,is_active,client_key) VALUES ('$TIER_RAW','$GATH','Raw Winner 18',20000,20,true,'$KEY3'); SELECT 'INS=$TIER_RAW';"; }
# The cap gate's EXACT predicate, with NO level-3 lock — the teeth.
gate_probe_line() { echo "SELECT 'PROBE='||CASE WHEN public._gathering_paid_potential_ugx('$GATH'::uuid) + $DELTA > $CAP THEN 'WOULDFAIL' ELSE 'WOULDPASS' END;"; }

_mark2() { sx_out 2 | wc -l; }
_new2()  { sx_out 2 | tail -n +$(( $1 + 1 )); }

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [18a] CONTENTION on the production path. ---
m2=$(_mark2)
s1 "BEGIN;"; s1 "$(create_line "$KEY1" 'Racer One 18')"
s2 "BEGIN;"; s2_async "$(create_line "$KEY2" 'Racer Two 18')"
if wait_blocked_by 2 1; then
  s1_tier=$(sx_out 1 | grep -c 'TIER=' || true)
  [[ "$s1_tier" -ge 1 ]] && pass "[18a] CONTENTION: two concurrent create_tier calls on the SAME gathering serialised on the level-3 gathering row lock — S2 blocked on S1's uncommitted call (pg_blocking_pids named S1)" || { fail "[18a] S1's create_tier produced no TIER"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback
n0=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH'")
[[ "$n0" == "1" ]] || { fail "[18a] rollback left $n0 tiers (expected 1 — the baseline only)"; RC=1; }

# --- [18b] CONTENTION driven through the chokepoint alone (I4's own lock). ---
m2=$(_mark2)
s1 "BEGIN;"; s1 "$(choke_line)"
s2 "BEGIN;"; s2_async "$(choke_line)"
if wait_blocked_by 2 1; then
  s1_ok=$(sx_out 1 | grep -c 'CHOKE=' || true)
  [[ "$s1_ok" -ge 1 ]] && pass "[18b] CONTENTION: _apply_paid_exposure_delta called with NO wrapper still serialises two concurrent increases on the same gathering — the level-3 lock is the chokepoint's own (I4), not create_tier's" || { fail "[18b] S1's chokepoint call produced no CHOKE marker"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback
p0=$(obs "SELECT potential_ugx FROM public.gathering_exposure_registration WHERE gathering_id='$GATH'")
[[ "$p0" == "2000000" ]] || { fail "[18b] rollback left registration potential at $p0 (expected 2000000)"; RC=1; }

# --- [18c] OUTCOME: winner takes the last headroom; loser raises. ---
seed
m2=$(_mark2)
s1 "BEGIN;"; s1 "$(lock_insert_line)"
s2 "BEGIN;"; s2_async "$(create_line "$KEY4" 'Racer Four 18')"
if wait_blocked_by 2 1; then
  s1_commit                                   # raw tier only — NO domain_events
  s2_err=0
  for _ in $(seq 1 400); do
    _new2 "$m2" | grep -q 'organiser_cap_exceeded' && { s2_err=1; break; }
    _new2 "$m2" | grep -q 'TIER=' && break
    sleep 0.05
  done
  s2_tier=$(_new2 "$m2" | grep -c 'TIER=' || true)
  s2_rollback
  n1=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH'")
  pot=$(obs "SELECT public._gathering_paid_potential_ugx('$GATH'::uuid)")
  obs "DELETE FROM public.gathering_tier WHERE id='$TIER_RAW';" >/dev/null
  if [[ "$s2_err" == "1" && "$s2_tier" == "0" && "$n1" == "2" && "$pot" == "2400000" ]]; then
    pass "[18c] OUTCOME: the winner took the last 400,000 of a 2,500,000 cap (potential 2,000,000 -> 2,400,000) and committed; the loser's real create_tier unblocked and raised organiser_cap_exceeded — exactly ONE tier was added"
  else fail "[18c] expected loser error + 2 tiers + potential 2400000 (got err=$s2_err tier=$s2_tier tiers=$n1 potential=$pot)"; RC=1; fi
else fail "[18c] S2's create_tier did not block on the winner's level-3 lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [18d] TEETH: without the lock both gates read stale and the cap breaks. ---
seed
s1 "BEGIN;"; s1 "$(gate_probe_line)"          # NO `FOR UPDATE` anywhere in this phase
s1 "INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,is_active) VALUES ('$TIER_RAW','$GATH','Teeth A 18',20000,20,true);"
s2 "BEGIN;"; s2 "$(gate_probe_line)"          # concurrent, unblocked, stale snapshot
s2 "INSERT INTO public.gathering_tier (gathering_id,tier_name,price_ugx,capacity,is_active) VALUES ('$GATH','Teeth B 18',20000,20,true);"
p1=$(sx_out 1 | grep -o 'PROBE=[A-Z]*' | tail -1 | cut -d= -f2)
p2=$(sx_out 2 | grep -o 'PROBE=[A-Z]*' | tail -1 | cut -d= -f2)
s1_commit; s2_commit
breach=$(obs "SELECT public._gathering_paid_potential_ugx('$GATH'::uuid)")
obs "DELETE FROM public.gathering_tier WHERE gathering_id='$GATH' AND tier_name IN ('Teeth A 18','Teeth B 18');" >/dev/null
if [[ "$p1" == "WOULDPASS" && "$p2" == "WOULDPASS" && "$breach" == "2800000" ]]; then
  pass "[18d] TEETH: unlocked, BOTH sessions read the same stale potential and both cleared the gate (WOULDPASS/WOULDPASS); committing both put the gathering at 2,800,000 against a 2,500,000 cap — a real, measured breach the level-3 lock is what prevents"
else fail "[18d] teeth inconclusive (s1=$p1 s2=$p2 potential_after=$breach; want WOULDPASS,WOULDPASS,2800000)"; RC=1; fi

# --- cleanliness before teardown: only the seeded baseline should remain. ---
left=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH'")
[[ "$left" == "1" ]] || { fail "[18] $left tier rows left before teardown (expected 1 — the baseline)"; RC=1; }

exit $(( RC | _H_FAILED ))
