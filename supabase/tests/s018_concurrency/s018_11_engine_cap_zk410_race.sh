#!/usr/bin/env bash
# =====================================================================
# s018 [11] — S029: _issue_pending_ticket (paid engine) capacity race,
#              loser code = ZK410, under the shared tier-row FOR UPDATE lock
# =====================================================================
# S029 retrofits the sold-out reject on BOTH attendee issuance paths from the
# generic check_violation to the distinct ZK410. s018_10 already proved the FREE
# path serializes and greps the loser's "sold out" message; this proof pins the
# PAID engine path: serialization is IDENTICAL to before (the FOR UPDATE lock is
# untouched — only the loser's ERRCODE changed), and the loser now aborts with
# SQLSTATE ZK410 (asserted as the code, not just the message).
#
#   [11a] REAL serialization: S1 raw-consumes the one PTIER seat under the tier
#         FOR UPDATE lock (no event); S2's real initiate_ticket_purchase on the
#         SAME tier BLOCKS on that lock (pg_blocking_pids names S1).
#   [11b] OUTCOME (loser ZK410): S1 commits the raw seat (no domain_events); S2
#         unblocks, re-reads tickets_sold=1 under its lock, and ABORTS with
#         SQLSTATE ZK410 (captured via a DO/EXCEPTION block). Exactly one seat
#         consumed, the loser issues nothing — serialization identical, new code.
#   [11c] TEETH (the engine lock is load-bearing): a _issue_pending_ticket_teeth
#         twin built from the LIVE engine body with FOR UPDATE stripped
#         (pg_get_functiondef) — two initiates (A, B) both read tickets_sold=0,
#         neither blocks at the read, BOTH insert -> 2 PAYMENT_PENDING past
#         capacity=1. Proves the row lock (not the ZK410 code) is what prevents
#         the oversell. (Event emit stripped from the twin: store stays clean.)
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_O='a0000000-0f28-ca92-000b-0000000ca92b'   # organiser
P_O='b0000000-0f28-ca92-000b-0000000ca92b'
AUTH_A='a1000000-0f28-ca92-000b-0000000ca92b'   # attendee A
P_A='b1000000-0f28-ca92-000b-0000000ca92b'
AUTH_B='a2000000-0f28-ca92-000b-0000000ca92b'   # attendee B
P_B='b2000000-0f28-ca92-000b-0000000ca92b'
VENUE='c0000000-0f28-ca92-000b-0000000ca92b'
GATH='d0000000-0f28-ca92-000b-0000000ca92b'
PTIER='e2000000-0f28-ca92-000b-0000000ca92b'    # paid tier, capacity 1
RAW_T='f0000000-0f28-ca92-000b-0000000ca92b'    # [11b] winner's raw seat (no event)

# Derive the engine's declared input-arg signature ONCE from the LIVE function, so
# every twin reference below tracks a future signature change instead of rotting.
# (S074 added p_idempotency_key -> the engine became 3-arg; this harness half-broke:
#  build_teeth was updated but the sibling refs still hard-coded (uuid,uuid), so the
#  [11c] regprocedure cast errored out and the teeth silently stopped biting. Found +
#  fixed at the S072 gate, 2026-07-22 — now derived, so it can't rot on the next change.)
ENGINE_ARGS="$(obs "SELECT pg_catalog.oidvectortypes(proargtypes) FROM pg_proc WHERE proname = '_issue_pending_ticket' AND pronamespace = 'public'::regnamespace" | tr -d '\n' | sed 's/^ *//;s/ *$//')"
[ -n "$ENGINE_ARGS" ] || { echo "[11] FATAL: could not derive public._issue_pending_ticket arg types — is the engine present?"; exit 1; }

purge() {
  obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id IN ('$P_O','$P_A','$P_B')
         AND id NOT IN (SELECT recorded_by FROM public.domain_events WHERE recorded_by IS NOT NULL);
       DELETE FROM auth.users WHERE id IN ('$AUTH_O','$AUTH_A','$AUTH_B')
         AND id NOT IN (SELECT auth_user_id FROM public.person WHERE auth_user_id IS NOT NULL);" >/dev/null 2>&1 || true
  obs "DROP FUNCTION IF EXISTS public._issue_pending_ticket_teeth(${ENGINE_ARGS});" >/dev/null 2>&1 || true
}

# Seed by DIRECT INSERT — no RPC, so ZERO domain_events are committed. PTIER is a
# paid (5000) tier capacity 1.
seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_O'),('$AUTH_A'),('$AUTH_B') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing) VALUES
      ('$P_O','$AUTH_O','Conc Organiser S029','+256700000990',true),
      ('$P_A','$AUTH_A','Conc Attendee A S029','+256700000991',true),
      ('$P_B','$AUTH_B','Conc Attendee B S029','+256700000992',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue S029','conc-venue-ca92b',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$P_O','Conc S029', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity) VALUES
      ('$PTIER','$GATH','Paid Cap1',5000,1);
  " >/dev/null
}
reset_tier() { obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
                    UPDATE public.gathering_tier SET tickets_sold=0 WHERE gathering_id='$GATH';" >/dev/null; }

# Winner RAW seat consume under the SAME PTIER tier lock (no event -> store clean).
consume_line()  { echo "SELECT id FROM public.gathering_tier WHERE id='$PTIER' FOR UPDATE; UPDATE public.gathering_tier SET tickets_sold=tickets_sold+1 WHERE id='$PTIER'; INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,qr_token,attributes) VALUES ('$RAW_T','$GATH','$P_A','$P_A','standard','PAYMENT_PENDING','purchase',5000,gen_random_uuid(),jsonb_build_object('tier_id','$PTIER')); SELECT 'CONSUMED';"; }
# Loser real initiate — wrapped so the aborting SQLSTATE is captured as a NOTICE
# (the PERFORM still blocks on the tier lock first, then re-reads and aborts).
initiate_capture_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$1'; DO \$c\$ BEGIN PERFORM public.initiate_ticket_purchase('$GATH'::uuid,'$PTIER'::uuid); RAISE NOTICE 'LOSER_STATE=NONE'; EXCEPTION WHEN OTHERS THEN RAISE NOTICE 'LOSER_STATE=%', SQLSTATE; END \$c\$;"; }
# Teeth twin of the ENGINE (superuser; REVOKE'd from clients) — set the jwt sub,
# keep role postgres so the REVOKE does not block (superuser bypass); auth.uid()
# reads the GUC.
teeth_line()    { echo "SET LOCAL \"request.jwt.claim.sub\" TO '$1'; SELECT 'TK='||ticket_id::text FROM public._issue_pending_ticket_teeth('$GATH'::uuid,'$PTIER'::uuid);"; }

build_teeth() {
  obs "DO \$build\$
       DECLARE src text;
       BEGIN
         -- Derive the live engine body by OID (name is unique) — no hard-coded arg
         -- list, so this cannot rot when the engine's signature changes.
         src := pg_get_functiondef((SELECT p.oid FROM pg_proc p WHERE p.proname = '_issue_pending_ticket' AND p.pronamespace = 'public'::regnamespace));
         src := replace(src,'FUNCTION public._issue_pending_ticket(','FUNCTION public._issue_pending_ticket_teeth(');
         src := replace(src,'FOR UPDATE','/* [teeth] FOR UPDATE removed */');
         src := regexp_replace(src,'INSERT INTO public\\.domain_events.*?;','/* [teeth] event stripped */');
         EXECUTE src;
       END \$build\$;
       REVOKE EXECUTE ON FUNCTION public._issue_pending_ticket_teeth(${ENGINE_ARGS}) FROM anon, authenticated, PUBLIC;" >/dev/null
}

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [11a]/[11b] serialization + loser ZK410 on the paid engine path.
reset_tier
s1 "BEGIN;"; s1 "$(consume_line)"
s2 "BEGIN;"; s2_async "$(initiate_capture_line "$AUTH_B")"
if wait_blocked_by 2 1; then
  pass "[11a] paid engine SERIALISED: S2's initiate blocked on S1's uncommitted PTIER seat (shared tier-row FOR UPDATE lock)"
  s1_commit                        # commit the raw seat (NO domain_events)
  s2_state=""
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q 'LOSER_STATE=ZK410'; then s2_state="ZK410"; break; fi
    if sx_out 2 | grep -q 'LOSER_STATE=NONE'; then s2_state="NONE"; break; fi
    sleep 0.02
  done
  sold=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$PTIER'")
  ntk=$(obs "SELECT count(*) FROM public.ticket WHERE (attributes->>'tier_id')='$PTIER'")
  s2_rollback
  if [[ "$s2_state" == "ZK410" && "$sold" == "1" && "$ntk" == "1" ]]; then
    pass "[11b] OUTCOME: winner consumed the one PTIER seat; loser unblocked, re-read tickets_sold=1, and ABORTED with SQLSTATE ZK410. tickets_sold=$sold, tickets=$ntk — exactly one seat, loser issues nothing (identical serialization, new code)"
  else fail "[11b] expected loser ZK410 + exactly one seat (state=$s2_state sold=$sold tickets=$ntk; want ZK410,1,1)"; RC=1; fi
else fail "[11a] S2 initiate did not block on the raw seat lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [11c] TEETH: strip FOR UPDATE from the live engine -> the oversell reappears.
reset_tier
build_teeth
teeth_emits=$(obs "SELECT position('INSERT INTO public.domain_events' in pg_get_functiondef('public._issue_pending_ticket_teeth(${ENGINE_ARGS})'::regprocedure))")
s1 "BEGIN;"; s1 "$(teeth_line "$AUTH_A")"          # A reads tickets_sold=0 (no lock), inserts (uncommitted, holds the +1 row-write lock)
s2 "BEGIN;"; s2_async "$(teeth_line "$AUTH_B")"    # B's gate already passed at 0; blocks on the +1 UPDATE's row-write lock
if wait_blocked_by 2 1; then
  s1_commit                                        # release -> S2 unblocks and OVERSELLS (its gate already passed at 0)
  for _ in $(seq 1 300); do sx_out 2 | grep -q 'TK=' && break; sleep 0.02; done
  s2_commit
else RC=1; s1_rollback; s2_rollback; fi
n_teeth=$(obs "SELECT count(*) FROM public.ticket WHERE (attributes->>'tier_id')='$PTIER'")
sold_teeth=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$PTIER'")
reset_tier
obs "DROP FUNCTION IF EXISTS public._issue_pending_ticket_teeth(${ENGINE_ARGS});" >/dev/null
if [[ "$n_teeth" == "2" && "$sold_teeth" == "2" && "$teeth_emits" == "0" ]]; then
  pass "[11c] TEETH: with FOR UPDATE stripped, both initiates read 0 and BOTH issued -> 2 PAYMENT_PENDING past capacity=1 (tickets_sold=2). The engine tier-row lock is load-bearing. (twin emits no event: source INSERT pos=$teeth_emits)"
else fail "[11c] teeth inconclusive (tickets=$n_teeth sold=$sold_teeth twin_emit_pos=$teeth_emits; want 2,2,0)"; RC=1; fi

exit $(( RC | _H_FAILED ))
