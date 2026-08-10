#!/usr/bin/env bash
# =====================================================================
# s018 [15] — S059: amend_tier capacity-floor race under contention
#              (the shared tier-row FOR UPDATE read-lock)
# =====================================================================
# CLAIM (S059): amend_tier locks the target gathering_tier row SELECT ... FOR
# UPDATE *before* it checks the capacity floor, so the floor is evaluated against
# a tickets_sold that a concurrent purchase cannot move under it. The invariant
# amend guarantees is: after amend commits, capacity >= tickets_sold — it NEVER
# commits a capacity below the seats already sold (which would be a nonsensical
# oversold tier). The FOR UPDATE read is what makes that hold under contention.
#
# The interleave that isolates the lock: a purchase (raw seat consume — no RPC, no
# event, so the append-only store stays clean) holds the tier row's write lock
# with tickets_sold incremented but UNCOMMITTED; amend then tries to lower
# capacity to what WOULD be the floor for the pre-increment count.
#
#   [15a] REAL (locked): S1 raw-consumes a seat on PT (tickets_sold 1 -> 2, holds
#         the row lock, uncommitted). S2 amend_tier(PT, capacity=1) BLOCKS on S1's
#         lock (pg_blocking_pids names S1 — serialization proven). S1 commits
#         (sold=2). S2's FOR UPDATE read now returns the COMMITTED sold=2, the
#         floor guard rejects capacity=1 < 2 (check_violation), capacity stays 2.
#         One clean outcome, capacity 2 >= sold 2 — no bad state.
#   [15b] TEETH (the read-lock is load-bearing): an amend_tier_teeth twin built
#         from the LIVE body (pg_get_functiondef) with FOR UPDATE stripped (and
#         the event emit stripped so the committed bad-state proof never pollutes
#         the append-only store). Same interleave: S1 raw-consumes (sold 1 -> 2,
#         uncommitted, holds lock). S2 amend_teeth's now-UNLOCKED SELECT reads the
#         last-committed sold=1 (MVCC, does not block), the floor passes (1 >= 1),
#         THEN its capacity UPDATE blocks on S1's lock. S1 commits (sold=2). S2's
#         UPDATE wakes and commits capacity=1. Final: capacity=1 < tickets_sold=2
#         — the oversold-tier bad state the FOR UPDATE prevents. Proves the read
#         lock, not the floor arithmetic alone, is what holds the invariant.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_O='a0000000-0f59-ca99-0000-0000000ca999'   # organiser
P_O='b0000000-0f59-ca99-0000-0000000ca999'
AUTH_A='a1000000-0f59-ca99-0000-0000000ca999'   # attendee A (the raw consumer's owner)
P_A='b1000000-0f59-ca99-0000-0000000ca999'
VENUE='c0000000-0f59-ca99-0000-0000000ca999'
GATH='d0000000-0f59-ca99-0000-0000000ca999'
PT='e2000000-0f59-ca99-0000-0000000ca999'        # paid tier, capacity 2, sold 1

purge() {
  obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id IN ('$P_O','$P_A')
         AND id NOT IN (SELECT recorded_by FROM public.domain_events WHERE recorded_by IS NOT NULL);
       DELETE FROM auth.users WHERE id IN ('$AUTH_O','$AUTH_A')
         AND id NOT IN (SELECT auth_user_id FROM public.person WHERE auth_user_id IS NOT NULL);" >/dev/null 2>&1 || true
  obs "DROP FUNCTION IF EXISTS public.amend_tier_teeth(uuid,text,bigint,integer,integer);" >/dev/null 2>&1 || true
}

# Seed by DIRECT INSERT — no RPC, so ZERO domain_events are committed. PT is a
# paid (5000) tier, capacity 2, tickets_sold 1 (one seat already sold, one left).
seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_O'),('$AUTH_A') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing) VALUES
      ('$P_O','$AUTH_O','Conc Organiser S059','+256700000590',true),
      ('$P_A','$AUTH_A','Conc Attendee A S059','+256700000591',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue S059','conc-venue-ca959',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$P_O','Conc S059', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,tickets_sold) VALUES
      ('$PT','$GATH','Paid Cap2',5000,2,1);
  " >/dev/null
}
reset_tier() { obs "UPDATE public.gathering_tier SET capacity=2, tickets_sold=1 WHERE id='$PT';" >/dev/null; }

# Raw seat consume under the SAME tier lock the engine uses (no event -> store clean).
consume_line() { echo "SELECT id FROM public.gathering_tier WHERE id='$PT' FOR UPDATE; UPDATE public.gathering_tier SET tickets_sold=tickets_sold+1 WHERE id='$PT'; SELECT 'CONSUMED';"; }
# amend to capacity=1 (organiser). Postgres (superuser) bypasses the EXECUTE grant;
# auth.uid() reads the jwt sub GUC (the organiser-ownership check still runs).
amend_line() { echo "SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_O'; SELECT 'AMENDED' AS r FROM public.amend_tier('$PT'::uuid, NULL, NULL::bigint, 1);"; }
teeth_line() { echo "SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_O'; SELECT 'TEETH' AS r FROM public.amend_tier_teeth('$PT'::uuid, NULL, NULL::bigint, 1);"; }

build_teeth() {
  obs "DO \$build\$
       DECLARE src text;
       BEGIN
         src := pg_get_functiondef('public.amend_tier(uuid,text,bigint,integer,integer)'::regprocedure);
         src := replace(src,'FUNCTION public.amend_tier(','FUNCTION public.amend_tier_teeth(');
         src := replace(src,'FOR UPDATE','/* [teeth] FOR UPDATE removed */');
         -- strip the event emits. Postgres default lets '.' match newlines
         -- (the INSERT spans lines); non-greedy '.*?;' stops at the statement's
         -- own terminator (no inner semicolons). The 'g' flag is load-bearing:
         -- amend_tier has emitted TWO domain events since 20260721110000
         -- (seats_per_unit), and regexp_replace without 'g' strips only the
         -- first — leaving a twin that can write an UNDELETABLE row to the
         -- append-only store (ADR-015) on any path that reaches the second.
         src := regexp_replace(src,'INSERT INTO public\\.domain_events.*?;','/* [teeth] event stripped */','g');
         EXECUTE src;
       END \$build\$;
       REVOKE EXECUTE ON FUNCTION public.amend_tier_teeth(uuid,text,bigint,integer,integer) FROM anon, authenticated, PUBLIC;" >/dev/null
}

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [15a] REAL: raw consume holds the lock; amend BLOCKS, then rejects on the
#     re-read committed sold=2 (floor). capacity stays 2 — no bad state.
reset_tier
s1 "BEGIN;"; s1 "$(consume_line)"                 # sold 1 -> 2, holds tier lock (uncommitted)
s2 "BEGIN;"; s2_async "$(amend_line)"             # amend(capacity=1) blocks on S1's FOR UPDATE lock
if wait_blocked_by 2 1; then
  s1_commit                                       # commit sold=2 (no event)
  s2_rej=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -i 'already sold\|check_violation'; then s2_rej=1; break; fi
    sleep 0.02
  done
  s2_rollback
  cap=$(obs "SELECT capacity FROM public.gathering_tier WHERE id='$PT'")
  sold=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$PT'")
  if [[ "$s2_rej" -ge 1 && "$cap" == "2" && "$sold" == "2" ]]; then
    pass "[15a] amend SERIALISED behind the purchase on the shared tier lock, re-read the committed tickets_sold=2, and REJECTED capacity=1 (floor). capacity stayed 2 >= sold 2 — no oversold state under contention"
  else fail "[15a] expected reject + capacity 2 + sold 2 (rej=$s2_rej cap=$cap sold=$sold)"; RC=1; fi
else fail "[15a] amend did not block on the purchase's tier lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [15b] TEETH: strip FOR UPDATE -> amend reads the STALE committed sold=1,
#     passes the floor, then commits capacity=1 while sold races to 2 -> the
#     oversold bad state (capacity < tickets_sold) the read-lock prevents.
reset_tier
build_teeth
s1 "BEGIN;"; s1 "$(consume_line)"                 # sold 1 -> 2, holds tier lock (uncommitted)
s2 "BEGIN;"; s2_async "$(teeth_line)"             # teeth SELECT reads committed sold=1 (no lock), floor OK; then its capacity UPDATE blocks on S1
if wait_blocked_by 2 1; then
  s1_commit                                       # commit sold=2
  for _ in $(seq 1 300); do sx_out 2 | grep -q 'TEETH' && break; sleep 0.02; done
  s2_commit                                       # teeth commits capacity=1 despite sold=2
else RC=1; s1_rollback; s2_rollback; fi
cap_t=$(obs "SELECT capacity FROM public.gathering_tier WHERE id='$PT'")
sold_t=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$PT'")
teeth_emits=$(obs "SELECT position('INSERT INTO public.domain_events' in pg_get_functiondef('public.amend_tier_teeth(uuid,text,bigint,integer,integer)'::regprocedure))")
reset_tier
obs "DROP FUNCTION IF EXISTS public.amend_tier_teeth(uuid,text,bigint,integer,integer);" >/dev/null
if [[ "$cap_t" == "1" && "$sold_t" == "2" && "$teeth_emits" == "0" ]]; then
  pass "[15b] TEETH: with FOR UPDATE stripped, amend read the stale committed sold=1, passed the floor, and committed capacity=1 while tickets_sold raced to 2 -> capacity 1 < sold 2 (oversold). The FOR UPDATE read-lock is load-bearing. (twin emits no event: source INSERT pos=$teeth_emits)"
else fail "[15b] teeth inconclusive (capacity=$cap_t sold=$sold_t twin_emit_pos=$teeth_emits; want 1,2,0)"; RC=1; fi

exit $(( RC | _H_FAILED ))
