#!/usr/bin/env bash
# =====================================================================
# s018 [13] — S048 create_gathering: idempotency double-tap race
# =====================================================================
# CLAIM (S048 A1): a dropped response + a re-tap fires create_gathering TWICE
# with the SAME p_client_key. There is NO parent row to lock (unlike create_tier),
# so the sole race guard is INSERT ... ON CONFLICT (organiser_id, client_key)
# DO NOTHING + a re-SELECT converge. Under real contention the two calls must
# serialize on the partial unique index and yield EXACTLY ONE gathering; the
# loser returns the winner's id with no second GatheringCreated event. This proves
# it under contention (the only thing static review / a single-txn suite cannot).
#
#   [13a] REAL contention: S1 create_gathering holds the just-inserted row's
#         unique-index entry (uncommitted); S2 create_gathering (SAME organiser +
#         key) BLOCKS on it (pg_blocking_pids names S1). Both rolled back — no
#         domain_events committed (the harness never mutates the append-only store).
#   [13b] OUTCOME (loser converges to the winner's id): the winner takes the SAME
#         (organiser, client_key) via a RAW gathering insert (no event — store
#         stays clean) and commits; S2's real create_gathering unblocks, hits
#         ON CONFLICT DO NOTHING, re-SELECTs and RETURNS the winner's id — exactly
#         ONE gathering, ZERO GatheringCreated emitted by the loser, no error.
#   [13c] TEETH: the same race WITHOUT ON CONFLICT (a naive raw double-insert of
#         the same (organiser, client_key)) → the loser hard-errors 23505
#         unique_violation. Proves (i) the partial unique index makes a same-key
#         duplicate impossible and (ii) create_gathering's ON CONFLICT DO NOTHING
#         is load-bearing for the graceful [13b] convergence. Raw rows purged.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_A='a1300000-0f13-4900-0000-00000000c913'    # organiser auth account
P_A='b1300000-0f13-4900-0000-00000000c913'       # organiser person
VENUE='c1300000-0f13-4900-0000-00000000c913'
KEY='ff130000-0f13-4900-0000-00000000c913'       # the shared client_key both calls send
G_RAW='d1300000-0f13-4900-0000-00000000c913'     # [13b] winner's raw gathering (no event)
G_T1='e1300000-0f13-4900-0000-00000000c913'      # [13c] teeth raw rows (same organiser,key)
G_T2='e2300000-0f13-4900-0000-00000000c913'

purge() {
  # Freely-deletable fixtures. Gatherings created here are RAW (no domain_events),
  # so no append-only row FK-pins them; delete by organiser to catch any left by
  # an aborted prior run.
  obs "DELETE FROM public.gathering WHERE organiser_id='$P_A';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id='$P_A'
         AND NOT EXISTS (SELECT 1 FROM public.domain_events WHERE recorded_by='$P_A');
       DELETE FROM auth.users WHERE id='$AUTH_A'
         AND NOT EXISTS (SELECT 1 FROM public.person WHERE auth_user_id='$AUTH_A');" >/dev/null 2>&1 || true
}

seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_A') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
      VALUES ('$P_A','$AUTH_A','Idem Organiser 13','+256700009013',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Idem Venue 13','idem-venue-c913',true);
  " >/dev/null
}

# Real create_gathering as the authenticated organiser, inside the open txn.
cg_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_A'; SELECT 'MK='||public.create_gathering('$P_A'::uuid,'$VENUE'::uuid,'Race Gathering', now()+interval '7 days', now()+interval '7 days'+interval '4 hours',ARRAY['concert'],'physical','$KEY'::uuid)::text;"; }
# RAW gathering insert (no RPC → ZERO domain_events). $1 = gathering.id; the
# (organiser_id, client_key) is what contends on the partial unique index.
raw_gathering_line() { echo "INSERT INTO public.gathering (id,organiser_id,venue_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,client_key) VALUES ('$1','$P_A','$VENUE','Raw Winner', now()+interval '7 days', now()+interval '7 days'+interval '4 hours','DRAFT',false,'physical',ARRAY['concert'],'$KEY'); SELECT 'RAWINS=$1';"; }

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [13a] REAL contention: S2 create_gathering blocks on S1's uncommitted
#     same-key row. Both real RPCs. Rolled back → no event committed. ---
s1 "BEGIN;"; s1 "$(cg_line)"
s2 "BEGIN;"; s2_async "$(cg_line)"
if wait_blocked_by 2 1; then
  s1_mk=$(sx_out 1 | grep -c 'MK=' || true)
  [[ "$s1_mk" -ge 1 ]] && pass "[13a] two create_gathering calls with the SAME (organiser, client_key) SERIALISED on the partial unique index — S2 blocked on S1's uncommitted gathering (pg_blocking_pids named S1)" || { fail "[13a] S1 create_gathering produced no id"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback   # discard both — no domain_events committed
n0=$(obs "SELECT count(*) FROM public.gathering WHERE organiser_id='$P_A' AND client_key='$KEY'")
[[ "$n0" == "0" ]] || { fail "[13a] rollback left $n0 gathering rows (expected 0)"; RC=1; }

# --- [13b] OUTCOME: winner = RAW gathering (no event), commits; loser's real
#     create_gathering unblocks, hits ON CONFLICT DO NOTHING, and RETURNS the
#     winner's id — one gathering, zero events emitted by the loser. ---
seed
s1 "BEGIN;"; s1 "$(raw_gathering_line "$G_RAW")"
s2 "BEGIN;"; s2_async "$(cg_line)"
if wait_blocked_by 2 1; then
  s1_commit                                  # commit the raw winner (NO domain_events)
  s2_ok=0
  for _ in $(seq 1 300); do
    sx_out 2 | grep -q 'MK=' && { s2_ok=1; break; }
    sleep 0.02
  done
  s2_id=$(sx_out 2 | grep -o 'MK=[0-9a-f-]\+' | tail -1 | cut -d= -f2)
  n1=$(obs "SELECT count(*) FROM public.gathering WHERE organiser_id='$P_A' AND client_key='$KEY'")
  ev=$(obs "SELECT count(*) FROM public.domain_events WHERE event_type='GatheringCreated' AND aggregate_id='$G_RAW'")
  s2_rollback
  obs "DELETE FROM public.gathering WHERE id='$G_RAW';" >/dev/null   # purge the raw winner (no event pins it)
  if [[ "$s2_ok" == "1" && "$s2_id" == "$G_RAW" && "$n1" == "1" && "$ev" == "0" ]]; then
    pass "[13b] OUTCOME: loser's create_gathering returned the winner's id ($s2_id), exactly 1 gathering exists, and the loser emitted 0 GatheringCreated — no duplicate, no error, no spurious event"
  else fail "[13b] expected loser id=$G_RAW, 1 gathering, 0 events (got ok=$s2_ok id=$s2_id rows=$n1 events=$ev)"; RC=1; fi
else fail "[13b] S2 create_gathering did not block on the raw winner"; RC=1; s1_rollback; s2_rollback; fi

# --- [13c] TEETH: naive raw double-insert (NO ON CONFLICT) → loser 23505. ---
seed
s1 "BEGIN;"; s1 "$(raw_gathering_line "$G_T1")"
s2 "BEGIN;"; s2_async "$(raw_gathering_line "$G_T2")"
if wait_blocked_by 2 1; then
  s1_commit
  s2_err=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -iE '23505|duplicate key|unique'; then s2_err=1; break; fi
    sleep 0.02
  done
  n2=$(obs "SELECT count(*) FROM public.gathering WHERE organiser_id='$P_A' AND client_key='$KEY'")
  s2_rollback
  obs "DELETE FROM public.gathering WHERE id IN ('$G_T1','$G_T2');" >/dev/null
  if [[ "$s2_err" == "1" && "$n2" == "1" ]]; then
    pass "[13c] TEETH: without ON CONFLICT the losing insert hard-errored 23505 unique_violation and exactly 1 gathering exists — the partial unique index + create_gathering's ON CONFLICT DO NOTHING are load-bearing for the graceful [13b] convergence"
  else fail "[13c] teeth inconclusive (s2_err=$s2_err rows=$n2; want 1,1)"; RC=1; fi
else fail "[13c] S2 raw insert did not block on S1's uncommitted row"; RC=1; s1_rollback; s2_rollback; fi

exit $(( RC | _H_FAILED ))
