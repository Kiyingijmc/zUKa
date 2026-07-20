#!/usr/bin/env bash
# =====================================================================
# s018 [16] — S074 initiate_ticket_purchase: idempotency double-tap race
# =====================================================================
# CLAIM (S074): a dropped response + a re-tap fires initiate_ticket_purchase TWICE
# with the SAME p_idempotency_key. The engine (_issue_pending_ticket) takes a
# per-Person pg_advisory_xact_lock(hashtext(person)) BEFORE the idempotency check,
# so two same-Person same-key calls SERIALISE on that lock; the converge SELECT runs
# WHILE the second call holds the lock, on a FRESH READ COMMITTED snapshot (taken
# after the winner committed and released the lock), so the loser sees the winner's
# committed ticket and RETURNS it — exactly ONE ticket, no second tickets_sold
# reserve, no new tx_ref, no second PaymentIntentCreated. The partial
# UNIQUE(owner_id, idempotency_key) index is the durable backstop. This proves it
# under real contention (single-session logic is proven by s074_purchase_idempotency).
#
#   [16a] REAL contention: S1 real initiate (KEY) holds its advisory lock
#         (uncommitted); S2 real initiate (SAME person + KEY) BLOCKS on it
#         (pg_blocking_pids names S1). Both rolled back — no ticket committed.
#   [16b] OUTCOME (loser converges to the winner's committed ticket): the winner
#         takes the SAME advisory lock and RAW-inserts the pending ticket with the
#         key (no event, no reserve), commits; S2's real initiate unblocks, its
#         idempotency converge SELECT finds the winner's ticket and RETURNS that id
#         — exactly ONE ticket, ZERO PaymentIntentCreated from the loser, no reserve,
#         no error, no double-charge.
#   [16c] TEETH: two raw inserts of the same (owner, idempotency_key) WITHOUT the
#         ON CONFLICT → the loser hard-errors 23505 unique_violation. Proves the
#         partial unique index makes a same-key duplicate impossible even if the
#         advisory-lock serialization were ever refactored away. Raw rows purged.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_A='a1600000-0f16-4a00-0000-00000000ca16'    # buyer auth account
P_A='b1600000-0f16-4a00-0000-00000000ca16'       # buyer person
ORG_AUTH='a9600000-0f16-4a00-0000-00000000ca16'  # organiser auth
ORG='b9600000-0f16-4a00-0000-00000000ca16'       # organiser person
VENUE='c1600000-0f16-4a00-0000-00000000ca16'
GATH='d1600000-0f16-4a00-0000-00000000ca16'      # LIVE gathering both calls target
TIER='f9600000-0f16-4a00-0000-00000000ca16'      # priced, active, high-capacity tier
KEY='ff160000-0f16-4a00-0000-00000000ca16'       # the shared idempotency_key both calls send
T_RAW='e1600000-0f16-4a00-0000-00000000ca16'     # [16b] winner's raw ticket (no event)
T_T1='e2600000-0f16-4a00-0000-00000000ca16'      # [16c] teeth raw rows (same owner,key)
T_T2='e3600000-0f16-4a00-0000-00000000ca16'

purge() {
  obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id IN ('$P_A','$ORG')
         AND NOT EXISTS (SELECT 1 FROM public.domain_events WHERE recorded_by IN ('$P_A','$ORG'));
       DELETE FROM auth.users WHERE id IN ('$AUTH_A','$ORG_AUTH')
         AND NOT EXISTS (SELECT 1 FROM public.person WHERE auth_user_id IN ('$AUTH_A','$ORG_AUTH'));" >/dev/null 2>&1 || true
}

seed() {
  purge
  # LIVE gathering + one priced, active, high-capacity tier — DIRECT INSERT (no RPC,
  # ZERO domain_events) so the ONLY PaymentIntentCreated events are the ones the
  # purchase engine emits, making the [16b] "loser emitted 0 events" assertion exact.
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_A'),('$ORG_AUTH') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
      VALUES ('$P_A','$AUTH_A','Idem Buyer 16','+256700009116',true),
             ('$ORG','$ORG_AUTH','Idem Organiser 16','+256700009216',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Idem Venue 16','idem-venue-ca16',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types)
      VALUES ('$GATH','$VENUE','$ORG','Idem Gathering 16', now()+interval '2h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert']);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,is_active)
      VALUES ('$TIER','$GATH','Idempotent',30000,100,true);
  " >/dev/null
}

# Real initiate_ticket_purchase as the authenticated buyer, inside the open txn.
call_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_A'; SELECT 'INTENT='||ticket_id::text FROM public.initiate_ticket_purchase('$GATH'::uuid,'$TIER'::uuid,'$KEY'::uuid);"; }
# Winner: take the SAME per-Person advisory lock the engine takes, then RAW-insert
# the pending ticket with the key (no event, no reserve). $1 = ticket.id. The lock
# is what S2's real initiate blocks on.
lock_insert_line() { echo "SELECT pg_advisory_xact_lock(hashtext('$P_A')); INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,idempotency_key,attributes) VALUES ('$1','$GATH','$P_A','$P_A','standard','PAYMENT_PENDING','purchase',30000,'$KEY',jsonb_build_object('tier_id','$TIER','tx_ref','ZKA-RAW16')); SELECT 'INS=$1';"; }
# Teeth: raw insert with NO lock and NO ON CONFLICT — contends only on the unique index.
raw_line() { echo "INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,idempotency_key) VALUES ('$1','$GATH','$P_A','$P_A','standard','PAYMENT_PENDING','purchase','$2','$KEY'); SELECT 'RAWINS=$1';"; }

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [16a] REAL contention: S2 real initiate blocks on S1's uncommitted advisory
#     lock. Both real RPCs. Rolled back → no ticket, no event committed. ---
s1 "BEGIN;"; s1 "$(call_line)"
s2 "BEGIN;"; s2_async "$(call_line)"
if wait_blocked_by 2 1; then
  s1_intent=$(sx_out 1 | grep -c 'INTENT=' || true)
  [[ "$s1_intent" -ge 1 ]] && pass "[16a] two initiate_ticket_purchase calls with the SAME (person, idempotency_key) SERIALISED on the per-Person advisory lock — S2 blocked on S1's uncommitted call (pg_blocking_pids named S1)" || { fail "[16a] S1 initiate produced no INTENT"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback   # discard both — nothing committed
n0=$(obs "SELECT count(*) FROM public.ticket WHERE gathering_id='$GATH' AND idempotency_key='$KEY'")
[[ "$n0" == "0" ]] || { fail "[16a] rollback left $n0 ticket rows (expected 0)"; RC=1; }

# --- [16b] OUTCOME: winner = RAW pending ticket under the SAME advisory lock (no
#     event, no reserve), commits; loser's real initiate unblocks, its converge
#     SELECT finds the winner and RETURNS that id — one ticket, zero loser events. ---
seed
s1 "BEGIN;"; s1 "$(lock_insert_line "$T_RAW")"
s2 "BEGIN;"; s2_async "$(call_line)"
if wait_blocked_by 2 1; then
  s1_commit                                  # commit the raw winner (NO domain_events)
  s2_ok=0
  for _ in $(seq 1 300); do
    sx_out 2 | grep -q 'INTENT=' && { s2_ok=1; break; }
    sleep 0.02
  done
  s2_id=$(sx_out 2 | grep -o 'INTENT=[0-9a-f-]\+' | tail -1 | cut -d= -f2)
  n1=$(obs "SELECT count(*) FROM public.ticket WHERE gathering_id='$GATH' AND idempotency_key='$KEY'")
  ev=$(obs "SELECT count(*) FROM public.domain_events WHERE event_type='PaymentIntentCreated' AND recorded_by='$P_A'")
  sold=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$TIER'")
  s2_rollback
  obs "DELETE FROM public.ticket WHERE id='$T_RAW';" >/dev/null
  if [[ "$s2_ok" == "1" && "$s2_id" == "$T_RAW" && "$n1" == "1" && "$ev" == "0" && "$sold" == "0" ]]; then
    pass "[16b] OUTCOME: loser's initiate returned the winner's ticket ($s2_id), exactly 1 ticket exists, loser emitted 0 PaymentIntentCreated, tickets_sold=0 (no reserve) — no double-mint, no double-charge, no error"
  else fail "[16b] expected loser id=$T_RAW, 1 ticket, 0 events, sold=0 (got ok=$s2_ok id=$s2_id rows=$n1 events=$ev sold=$sold)"; RC=1; fi
else fail "[16b] S2 initiate did not block on the raw winner's advisory lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [16c] TEETH: naive raw double-insert (NO ON CONFLICT) → loser 23505. ---
seed
s1 "BEGIN;"; s1 "$(raw_line "$T_T1" 5000)"
s2 "BEGIN;"; s2_async "$(raw_line "$T_T2" 6000)"
if wait_blocked_by 2 1; then
  s1_commit
  s2_err=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -iE '23505|duplicate key|unique'; then s2_err=1; break; fi
    sleep 0.02
  done
  n2=$(obs "SELECT count(*) FROM public.ticket WHERE gathering_id='$GATH' AND idempotency_key='$KEY'")
  s2_rollback
  obs "DELETE FROM public.ticket WHERE id IN ('$T_T1','$T_T2');" >/dev/null
  if [[ "$s2_err" == "1" && "$n2" == "1" ]]; then
    pass "[16c] TEETH: without ON CONFLICT the losing insert hard-errored 23505 unique_violation and exactly 1 ticket exists — the partial unique index is load-bearing for the graceful [16b] convergence"
  else fail "[16c] teeth inconclusive (s2_err=$s2_err rows=$n2; want 1,1)"; RC=1; fi
else fail "[16c] S2 raw insert did not block on S1's uncommitted row"; RC=1; s1_rollback; s2_rollback; fi

exit $(( RC | _H_FAILED ))
