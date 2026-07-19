#!/usr/bin/env bash
# =====================================================================
# s018 [4] — S009 expire-vs-confirm FOR UPDATE contention proof
# =====================================================================
# CLAIM (R009-F3 / S009): expire_pending_tickets() SELECT ... FOR UPDATE re-locks
# and re-checks each PAYMENT_PENDING ticket, so a ticket being CONFIRMED
# concurrently (confirm_ticket_payment also FOR UPDATEs the same row) cannot be
# double-processed — no capacity slot both issued and released. s009's suite is
# single-session; the confirm-vs-expire CONTENTION was static-inferred only.
#
#   [4a] REAL: S1 confirm_ticket_payment() holds the ticket row lock; S2
#        expire_pending_tickets() BLOCKS at its FOR UPDATE (before entering the
#        sweep loop) — pg_blocking_pids names S1. The sweep cannot even read the
#        row until the confirm's txn ends, at which point its re-check sees the
#        now-ISSUED status and skips it.
#   [4b] TEETH: a FOR-UPDATE-stripped expire twin — its sweep SELECT reads the
#        ticket as PENDING (STALE, missing the in-flight confirm) and enters the
#        loop, NOTICE-announcing it is about to EXPIRE a ticket being confirmed
#        (it then blocks at the row UPDATE) — the exact double-process the
#        re-check prevents.
#
# SCOPE NOTE (zuka-tester S021): this proof demonstrates (a) that the REAL sweep
# is serialised (blocked) by the concurrent confirm, and (b) that removing the
# FOR UPDATE lets the sweep capture the in-flight row (the race). The POSITIVE
# outcome — that after unblocking, the re-check sees the now-committed ISSUED
# status and SKIPS the row — is a single-session property proven sequentially by
# the s009 suite; the commit-free rollback design here cannot drive it (rolling
# S1 back reverts ISSUED, so a post-unblock expire would legitimately expire the
# row). The two suites together cover serialisation + re-check-skip.
#
# Commit-free / ADR-015-safe: both sessions ROLL BACK; no ISSUED/EXPIRED
# transition and no Ticket event is committed. The teeth twin is a SEPARATE
# function (the real expire_pending_tickets is never touched) and is dropped at
# teardown.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_O='00000000-0c0d-e400-0000-0000000c0de4'
PERSON_O='11111111-0c0d-e400-0000-0000000c0de4'
VENUE='44444444-0c0d-e400-0000-0000000c0de4'
GATH='55555555-0c0d-e400-0000-0000000c0de4'
TIER='66666666-0c0d-e400-0000-0000000c0de4'
TICKET='77777777-0c0d-e400-0000-0000000c0de4'
TXREF='CONC-TXREF-0C0DE4'

purge() {
  obs "DELETE FROM public.ticket WHERE id='$TICKET';
       DELETE FROM public.gathering_tier WHERE id='$TIER';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';
       DELETE FROM public.person WHERE id='$PERSON_O';
       DELETE FROM auth.users WHERE id='$AUTH_O';
       DROP FUNCTION IF EXISTS public.expire_pending_tickets_teeth(integer);" >/dev/null 2>&1 || true
}
seed() {
  purge
  obs "INSERT INTO auth.users (id) VALUES ('$AUTH_O');
       INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
         VALUES ('$PERSON_O','$AUTH_O','Conc Expire Owner','+256700000941',true);
       INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue E4','conc-venue-0c0de4',true);
       INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types)
         VALUES ('$GATH','$VENUE','$PERSON_O','Conc Expire', now()+interval '2h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert']);
       INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,tickets_sold,is_active)
         VALUES ('$TIER','$GATH','GA',5000,100,1,true);
       INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,qr_token,created_at,attributes)
         VALUES ('$TICKET','$GATH','$PERSON_O','$PERSON_O','standard','PAYMENT_PENDING','purchase',5000,'99999999-0c0d-e400-0000-0000000c0de4',
                 now()-interval '1 hour', jsonb_build_object('tx_ref','$TXREF','tier_id','$TIER'));
       " >/dev/null
}

confirm_line() {  # confirm the PENDING ticket (matching price 5000 UGX, successful)
  echo "SELECT 'CONFIRMED='||status FROM public.confirm_ticket_payment('$TXREF','FLW-CONC-1','successful',5000,'UGX');"
}

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [4a] REAL: confirm holds the row; expire BLOCKS at its FOR UPDATE ---
s1 "BEGIN;"; s1 "$(confirm_line)"
s2 "BEGIN;"; s2_async "SELECT expired_count FROM public.expire_pending_tickets(30);"
if wait_blocked_by 2 1; then
  # and prove the sweep never reached the loop (no expiry announced/performed)
  s1_issued=$(sx_out 1 | grep -c 'CONFIRMED=ISSUED' || true)
  if [[ "$s1_issued" -ge 1 ]]; then
    pass "[4a] confirm-vs-expire SERIALISED — confirm ISSUED the ticket while expire_pending_tickets() BLOCKED on its FOR UPDATE (sweep cannot double-process the row)"
  else fail "[4a] confirm did not report ISSUED (out: $(sx_out 1 | tr '\n' ' '))"; RC=1; fi
else RC=1; fi
s1_rollback; s2_rollback

# --- [4b] TEETH: FOR-UPDATE-stripped expire captures the in-flight PENDING row ---
"${_PSQL_OBS[@]}" -f "$HERE/_build_expire_teeth.sql" >/dev/null
s1 "BEGIN;"; s1 "$(confirm_line)"                 # confirm holds the row lock (uncommitted ISSUED)
s2 "BEGIN;"; s2_async "SELECT expired_count FROM public.expire_pending_tickets_teeth(30);"
teeth_seen=""
for _ in $(seq 1 300); do
  grep -q "TEETH_EXPIRING=$TICKET" "$_S2_OUT" && { teeth_seen=1; break; }
  sleep 0.02
done
if [[ -n "$teeth_seen" ]]; then
  pass "[4b] TEETH: FOR-UPDATE-stripped sweep read the ticket as PENDING (stale) and entered the loop to EXPIRE a ticket being CONFIRMED concurrently → the double-process the re-check prevents"
else
  fail "[4b] teeth NOTICE never observed (S2 out: $(sx_out 2 | tr '\n' ' '))"; RC=1
fi
s1_rollback; s2_rollback
obs "DROP FUNCTION IF EXISTS public.expire_pending_tickets_teeth(integer);" >/dev/null 2>&1 || true

exit $(( RC | _H_FAILED ))
