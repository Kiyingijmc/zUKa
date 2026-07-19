#!/usr/bin/env bash
# =====================================================================
# s018 [10] — S028: claim_free_ticket capacity race + free/paid partition
#              under contention (the shared tier-row FOR UPDATE lock)
# =====================================================================
# CLAIM (S028): claim_free_ticket takes the SAME tier-row FOR UPDATE lock
# initiate_ticket_purchase takes, so (a) two free claims on one tier serialize on
# its capacity, and (b) a free claim and a paid initiate contending on the SAME
# tier row serialize on that lock — the price partition then rejects whichever
# caller is in the wrong price space. Free and paid tickets never share a
# physical seat (tickets_sold is per-tier-row), so the mixed case proves
# serialization + partition-non-regression, not seat-arbitration.
#
#   [10a] REAL serialization: S1 claim (A) holds the FCAP tier lock; S2 claim (B)
#         on the SAME tier BLOCKS on it (pg_blocking_pids names S1). Two free
#         claims serialize on the shared capacity. Commit-free (both rolled back;
#         no domain_events committed).
#   [10b] OUTCOME (loser sold out): winner RAW-consumes the one FCAP seat under
#         the SAME lock (no event committed); S2's real claim (B) unblocks,
#         re-reads tickets_sold=1 under its lock, and ABORTS sold-out
#         (check_violation). Exactly one ISSUED, the loser aborts.
#   [10c] TEETH (the lock is load-bearing): a claim_free_ticket_teeth twin built
#         from the LIVE body with FOR UPDATE stripped (pg_get_functiondef) — two
#         claims (A, B) both read tickets_sold=0, neither blocks at the read,
#         BOTH insert -> 2 ISSUED past capacity=1. Proves the row lock is what
#         prevents the oversell. (Event emit also stripped from the twin so the
#         committed oversell proof never pollutes the append-only store.)
#   [10d] MIXED, free tier: S1 claim (A) holds the FCAP lock; S2 initiate (B) on
#         the SAME free tier BLOCKS (serialize); released, S2's initiate REJECTS
#         the free tier (no payable price — partition non-regression).
#   [10e] MIXED, paid tier: S1 initiate (A) holds the PTIER lock; S2 claim (B) on
#         the SAME paid tier BLOCKS (serialize); released, S2's claim REJECTS the
#         paid tier (partition).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_O='a0000000-0f28-ca99-0000-0000000ca999'   # organiser
P_O='b0000000-0f28-ca99-0000-0000000ca999'
AUTH_A='a1000000-0f28-ca99-0000-0000000ca999'   # attendee A
P_A='b1000000-0f28-ca99-0000-0000000ca999'
AUTH_B='a2000000-0f28-ca99-0000-0000000ca999'   # attendee B
P_B='b2000000-0f28-ca99-0000-0000000ca999'
VENUE='c0000000-0f28-ca99-0000-0000000ca999'
GATH='d0000000-0f28-ca99-0000-0000000ca999'
FCAP='e1000000-0f28-ca99-0000-0000000ca999'      # free tier, capacity 1
PTIER='e2000000-0f28-ca99-0000-0000000ca999'     # paid tier, capacity 1
RAW_T='f0000000-0f28-ca99-0000-0000000ca999'     # [10b] winner's raw seat (no event)

purge() {
  obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id IN ('$P_O','$P_A','$P_B')
         AND id NOT IN (SELECT recorded_by FROM public.domain_events WHERE recorded_by IS NOT NULL);
       DELETE FROM auth.users WHERE id IN ('$AUTH_O','$AUTH_A','$AUTH_B')
         AND id NOT IN (SELECT auth_user_id FROM public.person WHERE auth_user_id IS NOT NULL);" >/dev/null 2>&1 || true
  obs "DROP FUNCTION IF EXISTS public.claim_free_ticket_teeth(uuid,uuid);" >/dev/null 2>&1 || true
}

# Seed by DIRECT INSERT — no RPC, so ZERO domain_events are committed. FCAP is a
# free (price 0) tier capacity 1; PTIER a paid (5000) tier capacity 1.
seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_O'),('$AUTH_A'),('$AUTH_B') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing) VALUES
      ('$P_O','$AUTH_O','Conc Organiser S028','+256700000980',true),
      ('$P_A','$AUTH_A','Conc Attendee A S028','+256700000981',true),
      ('$P_B','$AUTH_B','Conc Attendee B S028','+256700000982',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue S028','conc-venue-ca928',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$P_O','Conc S028', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity) VALUES
      ('$FCAP','$GATH','Free Cap1',0,1),
      ('$PTIER','$GATH','Paid Cap1',5000,1);
  " >/dev/null
}
reset_tier() { obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
                    UPDATE public.gathering_tier SET tickets_sold=0 WHERE gathering_id='$GATH';" >/dev/null; }

# Authenticated real-RPC lines (claim granted to authenticated; initiate too).
claim_line()    { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$1'; SELECT 'CK='||ticket_id::text FROM public.claim_free_ticket('$GATH'::uuid,'$2'::uuid);"; }
initiate_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$1'; SELECT 'IN='||ticket_id::text FROM public.initiate_ticket_purchase('$GATH'::uuid,'$2'::uuid);"; }
# Winner RAW seat consume under the SAME tier lock (no event -> store clean).
consume_line()  { echo "SELECT id FROM public.gathering_tier WHERE id='$FCAP' FOR UPDATE; UPDATE public.gathering_tier SET tickets_sold=tickets_sold+1 WHERE id='$FCAP'; INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,qr_token) VALUES ('$RAW_T','$GATH','$P_A','$P_A','standard','ISSUED','free_claim',0,gen_random_uuid()); SELECT 'CONSUMED';"; }
# Teeth twin (superuser; REVOKE'd from clients) — set the jwt sub but keep role
# postgres so the REVOKE does not block (superuser bypasses it); auth.uid() reads
# the GUC.
teeth_line()    { echo "SET LOCAL \"request.jwt.claim.sub\" TO '$1'; SELECT 'TK='||ticket_id::text FROM public.claim_free_ticket_teeth('$GATH'::uuid,'$FCAP'::uuid);"; }

build_teeth() {
  obs "DO \$build\$
       DECLARE src text;
       BEGIN
         src := pg_get_functiondef('public.claim_free_ticket(uuid,uuid)'::regprocedure);
         src := replace(src,'FUNCTION public.claim_free_ticket(','FUNCTION public.claim_free_ticket_teeth(');
         src := replace(src,'FOR UPDATE','/* [teeth] FOR UPDATE removed */');
         -- strip the event emit. No flag: Postgres default lets '.' match
         -- newlines (the INSERT spans lines); non-greedy '.*?;' stops at the
         -- statement's own terminator (no inner semicolons).
         src := regexp_replace(src,'INSERT INTO public\\.domain_events.*?;','/* [teeth] event stripped */');
         EXECUTE src;
       END \$build\$;
       REVOKE EXECUTE ON FUNCTION public.claim_free_ticket_teeth(uuid,uuid) FROM anon, authenticated, PUBLIC;" >/dev/null
}

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [10a] REAL serialization: two claims on FCAP; S2 blocks on S1's tier lock.
reset_tier
s1 "BEGIN;"; s1 "$(claim_line "$AUTH_A" "$FCAP")"
s2 "BEGIN;"; s2_async "$(claim_line "$AUTH_B" "$FCAP")"
if wait_blocked_by 2 1; then
  s1_ck=$(sx_out 1 | grep -c 'CK=' || true)
  [[ "$s1_ck" -ge 1 ]] && pass "[10a] two free claims SERIALISED on the shared FCAP tier-row lock — S2's claim blocked on S1's uncommitted claim" || { fail "[10a] S1 claim produced no ticket"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback   # discard both — no domain_events committed

# --- [10b] OUTCOME: winner raw-consumes the one seat; loser aborts sold-out.
reset_tier
s1 "BEGIN;"; s1 "$(consume_line)"
s2 "BEGIN;"; s2_async "$(claim_line "$AUTH_B" "$FCAP")"
if wait_blocked_by 2 1; then
  s1_commit                    # commit the raw seat (NO domain_events)
  s2_soldout=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -i 'sold out\|check_violation'; then s2_soldout=1; break; fi
    sleep 0.02
  done
  sold=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$FCAP'")
  ntk=$(obs "SELECT count(*) FROM public.ticket WHERE (attributes->>'tier_id')='$FCAP' OR id='$RAW_T'")
  s2_rollback
  if [[ "$s2_soldout" -ge 1 && "$sold" == "1" && "$ntk" == "1" ]]; then
    pass "[10b] OUTCOME: winner consumed the one FCAP seat (raw, no event); S2's claim unblocked, re-read tickets_sold=1, and ABORTED sold-out. tickets_sold=$sold, tickets=$ntk — exactly one issued, loser aborts"
  else fail "[10b] expected loser sold-out + exactly one seat (soldout=$s2_soldout sold=$sold tickets=$ntk)"; RC=1; fi
else fail "[10b] S2 claim did not block on the raw seat lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [10c] TEETH: strip FOR UPDATE from the live body -> the oversell reappears.
reset_tier
build_teeth
# The twin emits NO event: assert its SOURCE has no domain_events INSERT (the
# velocity SELECT ... FROM domain_events legitimately remains). Source-based so
# it is immune to events any earlier run left in the append-only store.
teeth_emits=$(obs "SELECT position('INSERT INTO public.domain_events' in pg_get_functiondef('public.claim_free_ticket_teeth(uuid,uuid)'::regprocedure))")
s1 "BEGIN;"; s1 "$(teeth_line "$AUTH_A")"          # A reads tickets_sold=0 (no lock), inserts (uncommitted, holds the FCAP row-write lock)
s2 "BEGIN;"; s2_async "$(teeth_line "$AUTH_B")"    # B's SELECT already read 0 and passed the capacity gate; it now blocks on the +1 UPDATE's row-write lock
if wait_blocked_by 2 1; then
  s1_commit                                        # release -> S2 unblocks and OVERSELLS (its gate already passed at 0)
  for _ in $(seq 1 300); do sx_out 2 | grep -q 'TK=' && break; sleep 0.02; done
  s2_commit
else RC=1; s1_rollback; s2_rollback; fi
n_teeth=$(obs "SELECT count(*) FROM public.ticket WHERE (attributes->>'tier_id')='$FCAP'")
sold_teeth=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$FCAP'")
reset_tier
obs "DROP FUNCTION IF EXISTS public.claim_free_ticket_teeth(uuid,uuid);" >/dev/null
if [[ "$n_teeth" == "2" && "$sold_teeth" == "2" && "$teeth_emits" == "0" ]]; then
  pass "[10c] TEETH: with FOR UPDATE stripped, both claims read 0 and BOTH issued -> 2 tickets past capacity=1 (tickets_sold=2). The tier-row lock is load-bearing. (twin emits no event: source INSERT pos=$teeth_emits)"
else fail "[10c] teeth inconclusive (tickets=$n_teeth sold=$sold_teeth twin_emit_pos=$teeth_emits; want 2,2,0)"; RC=1; fi

# --- [10d] MIXED, free tier: claim holds FCAP lock; initiate on SAME tier blocks,
#     then REJECTS the free tier (partition non-regression).
reset_tier
s1 "BEGIN;"; s1 "$(claim_line "$AUTH_A" "$FCAP")"
s2 "BEGIN;"; s2_async "$(initiate_line "$AUTH_B" "$FCAP")"
if wait_blocked_by 2 1; then
  s1_rollback                  # release the lock; discard S1's would-be claim
  s2_rej=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -i 'payable price'; then s2_rej=1; break; fi
    sleep 0.02
  done
  s2_rollback
  if [[ "$s2_rej" -ge 1 ]]; then
    pass "[10d] MIXED (free tier): initiate SERIALISED on the shared tier lock behind the claim, then REJECTED the free tier (no payable price) — partition holds under contention"
  else fail "[10d] initiate did not reject the free tier after serialising"; RC=1; fi
else fail "[10d] initiate did not block on the claim's tier lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [10e] MIXED, paid tier: initiate holds PTIER lock; claim on SAME tier blocks,
#     then REJECTS the paid tier (partition).
reset_tier
s1 "BEGIN;"; s1 "$(initiate_line "$AUTH_A" "$PTIER")"
s2 "BEGIN;"; s2_async "$(claim_line "$AUTH_B" "$PTIER")"
if wait_blocked_by 2 1; then
  s1_rollback                  # release the lock; discard S1's would-be intent
  s2_rej=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -i 'paid tier'; then s2_rej=1; break; fi
    sleep 0.02
  done
  s2_rollback
  if [[ "$s2_rej" -ge 1 ]]; then
    pass "[10e] MIXED (paid tier): claim SERIALISED on the shared tier lock behind the initiate, then REJECTED the paid tier — partition holds both ways under contention"
  else fail "[10e] claim did not reject the paid tier after serialising"; RC=1; fi
else fail "[10e] claim did not block on the initiate's tier lock"; RC=1; s1_rollback; s2_rollback; fi

exit $(( RC | _H_FAILED ))
