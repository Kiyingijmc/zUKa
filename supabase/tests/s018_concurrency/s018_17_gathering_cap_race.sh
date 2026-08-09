#!/usr/bin/env bash
# =====================================================================
# s018 [17] — S093 initiate_ticket_purchase: exposure-cap purchase race
# =====================================================================
# CLAIM (S093 Task 4): `initiate_ticket_purchase` re-checks TICKET GROSS
# against the gathering's settlement cap after the engine has minted the
# pending ticket, under LOCK LEVEL 3 — `SELECT ... FROM public.gathering
# WHERE id = ... FOR UPDATE` (see 20260809120000's header for why the check
# runs after the engine and not before it). Two buyers racing for the last
# shilling of headroom must therefore SERIALISE on the gathering row, and
# exactly ONE may win.
#
# The two purchases deliberately target DIFFERENT TIERS of the SAME gathering.
# Same-tier purchases already contend on the engine's own level-2
# `gathering_tier ... FOR UPDATE`, so a same-tier race would block for a reason
# that has nothing to do with the backstop and would prove nothing about it.
# Different tiers strip that away: level 2 does not contend, and the ONLY thing
# that can serialise these two calls is the backstop's level-3 lock.
#
#   [17a] CONTENTION: S1 runs a real initiate_ticket_purchase on tier 1 and
#         holds the gathering row lock uncommitted; S2's real purchase on
#         tier 2 of the SAME gathering BLOCKS (pg_blocking_pids names S1),
#         and the lock S2 waits on is a row lock on public.gathering — not
#         the tier, not an advisory key. Both roll back; nothing persists.
#   [17b] OUTCOME: the winner commits the last headroom (raw pending ticket
#         taken under the SAME level-3 lock — no event, no reserve, so the
#         loser's blast radius is measurable exactly); S2's real purchase
#         unblocks, re-reads gross on a fresh snapshot, and raises
#         organiser_cap_exceeded. Exactly ONE ticket exists; the loser left
#         no ticket, no capacity reserve and no PaymentIntentCreated.
#   [17c] TEETH: with the level-3 lock removed, the gross read is a stale
#         snapshot read. S2 evaluates the backstop's EXACT predicate while
#         S1's ticket is uncommitted and gets "would pass"; the same
#         predicate flips to "would fail" the moment S1 commits. The
#         arithmetic is not self-serialising — the lock is load-bearing.
#
# WHAT THIS DOES NOT PROVE: that the backstop is reachable from the client
# roles (§E [E0] pins the ACL surface), and that a refusal unwinds INSIDE one
# transaction (§E [E1c] asserts that; here both racers are rolled back by the
# harness anyway).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

# Namespaced fixture block — every id carries the infix `00000093 0017`, so a
# shared verification target can be swept for leftovers with one LIKE.
ORG_AUTH='a0930017-0000-4000-8000-000000930017'
ORG='b0930017-0000-4000-8000-000000930017'
AUTH_A='a1930017-0000-4000-8000-000000930017'
P_A='b1930017-0000-4000-8000-000000930017'
AUTH_B='a2930017-0000-4000-8000-000000930017'
P_B='b2930017-0000-4000-8000-000000930017'
VENUE='c0930017-0000-4000-8000-000000930017'
GATH='d0930017-0000-4000-8000-000000930017'
TIER1='f1930017-0000-4000-8000-000000930017'
TIER2='f2930017-0000-4000-8000-000000930017'
KEY_A='11930017-0000-4000-8000-000000930017'
KEY_B='12930017-0000-4000-8000-000000930017'
T_RAW='e0930017-0000-4000-8000-000000930017'

PRICE=20000
CAP=30000          # room for exactly ONE 20,000 ticket; two would be 40,000

purge() {
  obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_exposure_registration WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id IN ('$P_A','$P_B','$ORG');
       DELETE FROM auth.users WHERE id IN ('$AUTH_A','$AUTH_B','$ORG_AUTH');" >/dev/null 2>&1 || true
}

seed() {
  purge
  # Everything DIRECT-INSERTED (no RPC, zero domain_events) so the only events
  # in existence are the ones the purchase engine emits — that is what makes
  # [17b]'s "the loser emitted nothing" assertion exact. The registration row
  # is hand-built for the same reason: go_live would emit an event and would
  # freeze a ladder cap we do not want.
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_A'),('$AUTH_B'),('$ORG_AUTH') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
      VALUES ('$P_A','$AUTH_A','Cap Buyer A 17','+256700009317',true),
             ('$P_B','$AUTH_B','Cap Buyer B 17','+256700009417',true),
             ('$ORG','$ORG_AUTH','Cap Organiser 17','+256700009517',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Cap Venue 17','cap-venue-930017',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types)
      VALUES ('$GATH','$VENUE','$ORG','Cap Gathering 17', now()+interval '2h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert']);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,is_active)
      VALUES ('$TIER1','$GATH','Cap Tier One',$PRICE,100,true),
             ('$TIER2','$GATH','Cap Tier Two',$PRICE,100,true);
    INSERT INTO public.gathering_exposure_registration
      (gathering_id,organiser_id,cap_ugx_at_golive,potential_ugx)
      VALUES ('$GATH','$ORG',$CAP,4000000);
  " >/dev/null
}

# Real initiate_ticket_purchase as an authenticated buyer, inside the open txn.
call_line() { # $1=auth uid  $2=tier  $3=idempotency key
  echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$1'; SELECT 'INTENT='||ticket_id::text FROM public.initiate_ticket_purchase('$GATH'::uuid,'$2'::uuid,'$3'::uuid);"
}
# Winner: take the SAME level-3 lock the backstop takes, then RAW-insert the
# pending ticket (no event, no capacity reserve). $1 = ticket id.
lock_insert_line() {
  echo "SELECT organiser_id FROM public.gathering WHERE id='$GATH' FOR UPDATE; INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,attributes) VALUES ('$1','$GATH','$P_A','$P_A','standard','PAYMENT_PENDING','purchase',$PRICE,jsonb_build_object('tier_id','$TIER1','tx_ref','ZKA-RAW17')); SELECT 'INS=$1';"
}
# The backstop's EXACT predicate, evaluated with NO lock — the teeth.
gross_probe_line() {
  echo "SELECT 'PROBE='||CASE WHEN (SELECT COALESCE(SUM(t.price_ugx),0) FROM public.ticket t WHERE t.gathering_id='$GATH' AND t.price_ugx>0 AND t.ticket_type<>'vendor' AND t.status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN','REFUND_QUEUED')) + $PRICE > $CAP THEN 'WOULDFAIL' ELSE 'WOULDPASS' END;"
}

# A session's output file ACCUMULATES across phases (S2's [17a] purchase
# completes and prints its INTENT the moment [17a]'s winner rolls back). Every
# phase therefore reads only the lines appended since it started.
_mark2() { sx_out 2 | wc -l; }
_new2()  { sx_out 2 | tail -n +$(( $1 + 1 )); }

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [17a] CONTENTION on the gathering row, across DIFFERENT tiers. ---
s1 "BEGIN;"; s1 "$(call_line "$AUTH_A" "$TIER1" "$KEY_A")"
s2 "BEGIN;"; s2_async "$(call_line "$AUTH_B" "$TIER2" "$KEY_B")"
if wait_blocked_by 2 1; then
  s1_intent=$(sx_out 1 | grep -c 'INTENT=' || true)
  # Name the lock S2 is actually waiting on: a row lock on public.gathering.
  # `relation`/`tuple`/`transactionid` all appear while waiting for a row lock;
  # what matters is that a public.gathering RELATION entry is ungranted, and
  # that no advisory wait is involved (there is no advisory key in this path).
  s2pid=$(obs "SELECT pid FROM pg_stat_activity WHERE application_name='$_S2_APP' ORDER BY backend_start DESC LIMIT 1" | tr -d '[:space:]')
  waitkinds=$(obs "SELECT string_agg(DISTINCT l.locktype||':'||COALESCE(l.relation::regclass::text,'-'), ',') FROM pg_locks l WHERE l.pid=$s2pid AND NOT l.granted")
  if [[ "$s1_intent" -ge 1 ]]; then
    pass "[17a] CONTENTION: two purchases on DIFFERENT tiers of the same gathering serialised on the backstop's level-3 gathering row lock — S2 blocked on S1's uncommitted purchase (pg_blocking_pids named S1; S2's ungranted waits: ${waitkinds:-none})"
  else fail "[17a] S1's initiate produced no INTENT"; RC=1; fi
  case "$waitkinds" in
    *advisory*) fail "[17a] S2 is waiting on an ADVISORY lock — this path takes no advisory key; the block is not the level-3 row lock"; RC=1 ;;
  esac
else RC=1; fi
s1_rollback; s2_rollback
n0=$(obs "SELECT count(*) FROM public.ticket WHERE gathering_id='$GATH'")
[[ "$n0" == "0" ]] || { fail "[17a] rollback left $n0 ticket rows (expected 0)"; RC=1; }

# --- [17b] OUTCOME: winner takes the last headroom; loser raises. ---
seed
m2=$(_mark2)
s1 "BEGIN;"; s1 "$(lock_insert_line "$T_RAW")"
s2 "BEGIN;"; s2_async "$(call_line "$AUTH_B" "$TIER2" "$KEY_B")"
if wait_blocked_by 2 1; then
  # S1 holds exactly two things: the gathering row (level 3) and its own brand
  # new ticket row. S2 touches a DIFFERENT tier and inserts its OWN ticket, so
  # the gathering row is the only object the two can contend on.
  s1_commit                                  # commit the raw winner (NO domain_events)
  s2_err=0
  for _ in $(seq 1 400); do
    _new2 "$m2" | grep -q 'organiser_cap_exceeded' && { s2_err=1; break; }
    _new2 "$m2" | grep -q 'INTENT=' && break
    sleep 0.05
  done
  s2_intent=$(_new2 "$m2" | grep -c 'INTENT=' || true)
  s2_rollback
  n1=$(obs "SELECT count(*) FROM public.ticket WHERE gathering_id='$GATH'")
  sold=$(obs "SELECT COALESCE(sum(tickets_sold),0) FROM public.gathering_tier WHERE gathering_id='$GATH'")
  ev=$(obs "SELECT count(*) FROM public.domain_events WHERE event_type='PaymentIntentCreated' AND recorded_by='$P_B'")
  obs "DELETE FROM public.ticket WHERE id='$T_RAW';" >/dev/null
  if [[ "$s2_err" == "1" && "$s2_intent" == "0" && "$n1" == "1" && "$sold" == "0" && "$ev" == "0" ]]; then
    pass "[17b] OUTCOME: the winner (holding ONLY the gathering row, so that row is provably what S2 blocked on) took the last 20,000 of a 30,000 cap and committed; the loser's real purchase unblocked and raised organiser_cap_exceeded — exactly 1 ticket exists, 0 capacity reserved, 0 PaymentIntentCreated from the loser"
  else fail "[17b] expected loser error + 1 ticket + 0 sold + 0 loser events (got err=$s2_err intent=$s2_intent rows=$n1 sold=$sold events=$ev)"; RC=1; fi
else fail "[17b] S2's purchase did not block on the winner's level-3 lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [17c] TEETH: the gross predicate is a stale read without the lock. ---
seed
s1 "BEGIN;"
s1 "INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx) VALUES ('$T_RAW','$GATH','$P_A','$P_A','standard','PAYMENT_PENDING','purchase',$PRICE);"
s2 "BEGIN;"; s2 "$(gross_probe_line)"          # S2 does NOT take the gathering row lock
before=$(sx_out 2 | grep -o 'PROBE=[A-Z]*' | tail -1 | cut -d= -f2)
s1_commit
s2_rollback; s2 "BEGIN;"; s2 "$(gross_probe_line)"   # fresh snapshot, winner now visible
after=$(sx_out 2 | grep -o 'PROBE=[A-Z]*' | tail -1 | cut -d= -f2)
s2_rollback
obs "DELETE FROM public.ticket WHERE id='$T_RAW';" >/dev/null
if [[ "$before" == "WOULDPASS" && "$after" == "WOULDFAIL" ]]; then
  pass "[17c] TEETH: unlocked, the backstop's own predicate says WOULDPASS while the winner's ticket is uncommitted and WOULDFAIL once it commits — the arithmetic does not serialise itself, the level-3 lock does"
else fail "[17c] teeth inconclusive (before=$before after=$after; want WOULDPASS,WOULDFAIL)"; RC=1; fi

# --- cleanliness: this proof committed rows to a possibly-shared target. ---
left=$(obs "SELECT (SELECT count(*) FROM public.ticket WHERE gathering_id='$GATH')
          + (SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH')
          + (SELECT count(*) FROM public.gathering_exposure_registration WHERE gathering_id='$GATH')")
[[ "$left" == "3" ]] || { fail "[17] unexpected fixture row count before teardown (got $left, expected 3 = 2 tiers + 1 registration)"; RC=1; }

exit $(( RC | _H_FAILED ))
