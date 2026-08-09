#!/usr/bin/env bash
# =====================================================================
# s018 [14] — S048 create_tier: idempotency double-tap race
# =====================================================================
# CLAIM (S048 A1): a dropped response + a re-tap fires create_tier TWICE with the
# SAME p_client_key. create_tier already takes the parent gathering FOR UPDATE
# (the 8-cap race guard), so two same-key calls SERIALIZE on that row lock; the
# idempotency check runs WHILE HOLDING it and BEFORE the cap count, so the loser
# re-SELECTs the winner's committed tier and returns its id — exactly ONE tier,
# no second GatheringTierCreated event, no cap trip. (An ON CONFLICT on the
# partial unique index is a storage backstop.) This proves it under contention.
#
#   [14a] REAL contention: S1 create_tier holds the parent gathering FOR UPDATE
#         lock (uncommitted); S2 create_tier (SAME gathering + key) BLOCKS on it
#         (pg_blocking_pids names S1). Both rolled back — no event committed.
#   [14b] OUTCOME (loser converges to the winner's tier): the winner takes the
#         SAME gathering FOR UPDATE and RAW-inserts the tier with the key (no
#         event — store stays clean), commits; S2's real create_tier unblocks,
#         takes the lock, its idempotency SELECT finds the winner's tier and
#         RETURNS that id — exactly ONE tier, ZERO GatheringTierCreated emitted
#         by the loser, no error, no cap trip.
#   [14c] TEETH: two raw inserts of the same (gathering, client_key) WITHOUT the
#         ON CONFLICT → the loser hard-errors 23505 unique_violation. Proves the
#         partial unique index makes a same-key duplicate impossible even if the
#         FOR UPDATE serialization were ever refactored away. Raw rows purged.
#
# S093 fixture repair: the real create_tier calls below (ct_line / the matching
# raw winner in lock_insert_tier_line) price at 100000 x capacity 20, NOT the
# original x200. This suite predates S093's per-gathering exposure cap gate
# (5,000,000 UGX at ladder rung L0); 100000 x 200 = 20,000,000 trips
# organiser_cap_exceeded before the idempotency race under test ever runs. The
# identical 200 -> 20 correction (100000 x 20 = 2,000,000, comfortably under the
# L0 cap) was already applied to supabase/tests/s048_hosting_idempotency.sql —
# this was the one place that correction was missed. DO NOT restore 200: this
# suite proves idempotency-key convergence, not price/capacity, so the number
# is free to move and must stay under the cap for the suite to reach [14a-c] at
# all.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_A='a1400000-0f14-4a00-0000-00000000ca14'    # organiser auth account
P_A='b1400000-0f14-4a00-0000-00000000ca14'       # organiser person
VENUE='c1400000-0f14-4a00-0000-00000000ca14'
GATH='d1400000-0f14-4a00-0000-00000000ca14'      # the gathering both tier calls target
KEY='ff140000-0f14-4a00-0000-00000000ca14'       # the shared client_key both calls send
T_RAW='e1400000-0f14-4a00-0000-00000000ca14'     # [14b] winner's raw tier (no event)
T_T1='e2400000-0f14-4a00-0000-00000000ca14'      # [14c] teeth raw rows (same gathering,key)
T_T2='e3400000-0f14-4a00-0000-00000000ca14'

purge() {
  obs "DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id='$P_A'
         AND NOT EXISTS (SELECT 1 FROM public.domain_events WHERE recorded_by='$P_A');
       DELETE FROM auth.users WHERE id='$AUTH_A'
         AND NOT EXISTS (SELECT 1 FROM public.person WHERE auth_user_id='$AUTH_A');" >/dev/null 2>&1 || true
}

seed() {
  purge
  # Gathering seeded by DIRECT INSERT — no RPC, ZERO domain_events. LIVE + zero
  # tiers so the tier calls exercise the create path (create_tier accepts LIVE).
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_A') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
      VALUES ('$P_A','$AUTH_A','Idem Organiser 14','+256700009014',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Idem Venue 14','idem-venue-ca14',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$P_A','Idem Gathering 14', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'],NULL);
  " >/dev/null
}

# Real create_tier as the authenticated organiser, inside the open txn.
ct_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_A'; SELECT 'MK='||public.create_tier('$GATH'::uuid,'Ordinary',100000,20,'$KEY'::uuid)::text;"; }
# Winner: take the SAME parent FOR UPDATE lock create_tier takes, then RAW-insert
# the tier (no event). $1 = tier.id. The lock is what S2's create_tier blocks on.
# Capacity 20 (not 200) — see the S093 fixture-repair note in the file header.
lock_insert_tier_line() { echo "SELECT id FROM public.gathering WHERE id='$GATH' FOR UPDATE; INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,client_key) VALUES ('$1','$GATH','Raw Tier',100000,20,'$KEY'); SELECT 'INS=$1';"; }
# Teeth: raw insert with NO lock and NO ON CONFLICT — contends only on the unique index.
raw_tier_line() { echo "INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,client_key) VALUES ('$1','$GATH','Raw Tier','$2',10,'$KEY'); SELECT 'RAWINS=$1';"; }

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [14a] REAL contention: S2 create_tier blocks on S1's uncommitted parent
#     FOR UPDATE lock. Both real RPCs. Rolled back → no event committed. ---
s1 "BEGIN;"; s1 "$(ct_line)"
s2 "BEGIN;"; s2_async "$(ct_line)"
if wait_blocked_by 2 1; then
  s1_mk=$(sx_out 1 | grep -c 'MK=' || true)
  [[ "$s1_mk" -ge 1 ]] && pass "[14a] two create_tier calls with the SAME (gathering, client_key) SERIALISED on the parent gathering FOR UPDATE lock — S2 blocked on S1's uncommitted call (pg_blocking_pids named S1)" || { fail "[14a] S1 create_tier produced no id"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback   # discard both — no domain_events committed
n0=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH' AND client_key='$KEY'")
[[ "$n0" == "0" ]] || { fail "[14a] rollback left $n0 tier rows (expected 0)"; RC=1; }

# --- [14b] OUTCOME: winner = RAW tier under the SAME parent lock (no event),
#     commits; loser's real create_tier unblocks, its idempotency SELECT finds
#     the winner and RETURNS that id — one tier, zero events from the loser. ---
seed
s1 "BEGIN;"; s1 "$(lock_insert_tier_line "$T_RAW")"
s2 "BEGIN;"; s2_async "$(ct_line)"
if wait_blocked_by 2 1; then
  s1_commit                                  # commit the raw winner (NO domain_events)
  s2_ok=0
  for _ in $(seq 1 300); do
    sx_out 2 | grep -q 'MK=' && { s2_ok=1; break; }
    sleep 0.02
  done
  s2_id=$(sx_out 2 | grep -o 'MK=[0-9a-f-]\+' | tail -1 | cut -d= -f2)
  n1=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH' AND client_key='$KEY'")
  ev=$(obs "SELECT count(*) FROM public.domain_events WHERE event_type='GatheringTierCreated' AND aggregate_id='$T_RAW'")
  s2_rollback
  obs "DELETE FROM public.gathering_tier WHERE id='$T_RAW';" >/dev/null
  if [[ "$s2_ok" == "1" && "$s2_id" == "$T_RAW" && "$n1" == "1" && "$ev" == "0" ]]; then
    pass "[14b] OUTCOME: loser's create_tier returned the winner's id ($s2_id), exactly 1 tier exists, and the loser emitted 0 GatheringTierCreated — no duplicate, no error, no cap trip, no spurious event"
  else fail "[14b] expected loser id=$T_RAW, 1 tier, 0 events (got ok=$s2_ok id=$s2_id rows=$n1 events=$ev)"; RC=1; fi
else fail "[14b] S2 create_tier did not block on the raw winner's parent lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [14c] TEETH: naive raw double-insert (NO ON CONFLICT) → loser 23505. ---
seed
s1 "BEGIN;"; s1 "$(raw_tier_line "$T_T1" 5000)"
s2 "BEGIN;"; s2_async "$(raw_tier_line "$T_T2" 6000)"
if wait_blocked_by 2 1; then
  s1_commit
  s2_err=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -iE '23505|duplicate key|unique'; then s2_err=1; break; fi
    sleep 0.02
  done
  n2=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH' AND client_key='$KEY'")
  s2_rollback
  obs "DELETE FROM public.gathering_tier WHERE id IN ('$T_T1','$T_T2');" >/dev/null
  if [[ "$s2_err" == "1" && "$n2" == "1" ]]; then
    pass "[14c] TEETH: without ON CONFLICT the losing insert hard-errored 23505 unique_violation and exactly 1 tier exists — the partial unique index is load-bearing for the graceful [14b] convergence"
  else fail "[14c] teeth inconclusive (s2_err=$s2_err rows=$n2; want 1,1)"; RC=1; fi
else fail "[14c] S2 raw insert did not block on S1's uncommitted row"; RC=1; s1_rollback; s2_rollback; fi

exit $(( RC | _H_FAILED ))
