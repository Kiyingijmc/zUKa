#!/usr/bin/env bash
# =====================================================================
# s018 [90] — S090 sync_offline_scans v2: party-accrual + journal-claim races
# =====================================================================
# CLAIM (S090 Task 7, scanner-offline-robustness-backend): sync_offline_scans
# v2 (RS090 review round 1) added (a) party accrual under a ticket-row FOR
# UPDATE lock and (b) a CLAIM-FIRST two-phase journal write — an
# INSERT ... ON CONFLICT DO NOTHING RETURNING id against the GATHERING-scoped
# unique index (gathering_id, device_id, journal_seq) runs BEFORE any ticket
# work, so a losing element resolves to DUPLICATE with zero ticket effects and
# the batch never aborts. This harness opens two REAL concurrent backends to
# prove both invariants under genuine contention (not merely single-session
# logic, already covered by the s090 pgTAP suite):
#
#   [A] accrual race: two DIFFERENT (device,seq) elements admitting the SAME
#       8-seat ticket concurrently (5 then 3) must SERIALISE on the ticket's
#       `FOR UPDATE` row lock — final admits_count = 8 exactly, status
#       CHECKED_IN, exactly one result carries the burn (the other the
#       accrual), no over_admission flag.
#   [B] journal-claim race: the IDENTICAL (device,seq) element submitted by
#       two DIFFERENT scanner sessions concurrently. The second session's
#       claim INSERT must BLOCK on the first's uncommitted claim row (proven
#       via pg_blocking_pids, not inferred from the outcome alone), then
#       resolve to DUPLICATE (details race:true) once the first commits —
#       admits_count increases by exactly 2 (not 4), exactly one
#       offline_scan_log row exists for the pair, and the batch does not
#       abort (no unique_violation escapes to the client).
#
# Two DIFFERENT scanner_session ids are used deliberately in BOTH scenarios:
# _pin_throttle_assert takes a session-scoped pg_advisory_xact_lock, which
# would otherwise itself serialise same-session concurrent calls BEFORE they
# ever reach the ticket FOR UPDATE / journal claim INSERT — masking the very
# invariant under test. Two sessions on the same gathering (a realistic
# multi-scanner-device setup) isolate the ticket-row and journal-index locks
# as the ONLY serialisation points, which is also why the journal unique
# index had to be GATHERING-scoped rather than session-scoped (S090 review).
#
# sync_offline_scans COMMITS its effects (unlike s018_08/09's rollback-only
# vendor proofs) — winning statements are actually committed here, then the
# fixture rows (person/venue/gathering/scanner_session/ticket/offline_scan_log/
# domain_events) are purged in an EXIT-guarded step, mirroring s018_16's
# committed-row cleanup posture (obs DELETE by explicit fixture id, not a
# blanket rollback).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

ORG='11111111-0090-e800-0000-000000000090'
OWNER='22222222-0090-e800-0000-000000000090'
VENUE='33333333-0090-e800-0000-000000000090'
GATH='44444444-0090-e800-0000-000000000090'
SESS_A='55555555-0090-e800-aaaa-000000000090'   # PIN 654321
SESS_B='55555555-0090-e800-bbbb-000000000090'   # PIN 111111
T1='66666666-0090-e800-aaaa-000000000090'       # [A] seats_per_unit=8
T2='66666666-0090-e800-bbbb-000000000090'       # [B] seats_per_unit=10
QR1='77777777-0090-e800-aaaa-000000000090'
QR2='77777777-0090-e800-bbbb-000000000090'
D1='88888888-0090-e800-aaaa-000000000090'       # [A] device 1
D2='88888888-0090-e800-bbbb-000000000090'       # [A] device 2 (different -> no journal collision)
D_SHARED='88888888-0090-e800-cccc-000000000090' # [B] SAME device on both racing sessions

purge() {
  # domain_events is append-only (ADR-015) — never DELETE it (recorded_by is
  # NULL for these RPC-authored events, so it carries no FK back to our
  # fixture person rows; the rows simply persist, harmlessly, forever).
  obs "DELETE FROM public.offline_scan_log WHERE gathering_id='$GATH';
       DELETE FROM public.scanner_pin_attempt WHERE throttle_key IN ('$SESS_A','$SESS_B');
       DELETE FROM public.ticket WHERE id IN ('$T1','$T2');
       DELETE FROM public.scanner_session WHERE id IN ('$SESS_A','$SESS_B');
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';
       DELETE FROM public.person WHERE id IN ('$ORG','$OWNER');" >/dev/null 2>&1 || true
}

seed() {
  purge
  obs "
    INSERT INTO public.person (id,display_name,consent_data_processing) VALUES
      ('$ORG','Scanner Organiser 090',true),
      ('$OWNER','Ticket Owner 090',true);
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Venue 090','venue-090',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types)
      VALUES ('$GATH','$VENUE','$ORG','Gathering 090', now()-interval '1h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert']);
    -- Two INDEPENDENT scanner sessions on the SAME gathering (see header note:
    -- avoids the pin_throttle session-scoped advisory lock masking the race).
    INSERT INTO public.scanner_session (id,gathering_id,operator_person_id,pin_hash,is_active) VALUES
      ('$SESS_A','$GATH','$ORG',crypt('654321',gen_salt('bf',10)),true),
      ('$SESS_B','$GATH','$ORG',crypt('111111',gen_salt('bf',10)),true);
    -- admits_count starts NULL (ticket_admits_count_positive: NULL or >=1).
    INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,price_ugx,qr_token,seats_per_unit,admits_count) VALUES
      ('$T1','$GATH','$OWNER','$OWNER','table','ISSUED',0,'$QR1',8,NULL),
      ('$T2','$GATH','$OWNER','$OWNER','table','ISSUED',0,'$QR2',10,NULL);
  " >/dev/null
}

# Build a sync_offline_scans call for one element. $3 (fp) is a LITERAL hex
# string fetched via `obs` beforehand (as postgres) — NOT a live subquery
# evaluated under `authenticated`, which the ticket table's RLS would blank
# out to NULL (observed during harness dry-run: silently degrades to
# TOKEN_NOT_FOUND/malformed_token, not an error — a real footgun for anyone
# copying this pattern).
sync_line() { # $1=session_id $2=pin $3=qr_token_fp(hex) $4=admitted_n $5=device_id $6=journal_seq
  echo "SET LOCAL ROLE authenticated; SELECT result, details FROM public.sync_offline_scans('$1'::uuid, '$2', jsonb_build_array(jsonb_build_object('scan_hash','$3','admitted_n',$4,'device_id','$5','journal_seq',$6)));"
}

RC=0
seed
FP1=$(obs "SELECT qr_token_fp FROM public.ticket WHERE id='$T1'")
FP2=$(obs "SELECT qr_token_fp FROM public.ticket WHERE id='$T2'")
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# =====================================================================
# [A] accrual race: SAME ticket, DIFFERENT (device,seq) — FOR UPDATE serialise
# =====================================================================
# S1 runs to completion (uncontested) but stays uncommitted, holding the
# ticket row's UPDATE lock. S2's real call is fired async; it must BLOCK
# inside the function at the ticket `... FOR UPDATE` lookup (same ticket row,
# different device -> no journal-index collision, so THIS is the only
# possible block point).
s1 "BEGIN;"; s1 "$(sync_line "$SESS_A" 654321 "$FP1" 5 "$D1" 1)"
s2 "BEGIN;"; s2_async "$(sync_line "$SESS_B" 111111 "$FP1" 3 "$D2" 1)"
if wait_blocked_by 2 1; then
  s1_commit
  for _ in $(seq 1 300); do sx_out 2 | grep -q 'CONFIRMED\|INVALID_STATE\|ALREADY_IN\|TOKEN_NOT_FOUND' && break; sleep 0.02; done
  s2_commit
  s1out=$(sx_out 1); s2out=$(sx_out 2)
  admits=$(obs "SELECT admits_count FROM public.ticket WHERE id='$T1'")
  status=$(obs "SELECT status FROM public.ticket WHERE id='$T1'")
  party1=$(grep -c '"party": true' <<<"$s1out" || true)
  party2=$(grep -c '"party": true' <<<"$s2out" || true)
  overadm=$(grep -ci 'over_admission' <<<"$s1out"$'\n'"$s2out" || true)
  if [[ "$admits" == "8" && "$status" == "CHECKED_IN" && "$party1" -ge 1 && "$party2" == "0" && "$overadm" == "0" ]]; then
    pass "[A] two concurrent partial admits (5,3) on the SAME 8-seat ticket via DIFFERENT (device,seq) SERIALISED on the ticket's FOR UPDATE lock (S2 blocked on S1, pg_blocking_pids confirmed) — final admits_count=8, status=CHECKED_IN, exactly one result carried the burn (party1=$party1 accrual-flags, party2=$party2), no over_admission"
  else
    fail "[A] expected admits=8 status=CHECKED_IN party1>=1 party2=0 overadm=0 (got admits=$admits status=$status party1=$party1 party2=$party2 overadm=$overadm; s1out=$s1out; s2out=$s2out)"; RC=1
  fi
else
  fail "[A] S2's concurrent partial-admit never blocked on S1's uncommitted ticket-row lock"; RC=1
  s1_rollback; s2_rollback
fi

# =====================================================================
# [B] journal-claim race: IDENTICAL (device,seq) via TWO DIFFERENT sessions
# =====================================================================
# S1 runs to completion (claims the journal slot, admits 2, uncommitted).
# S2 fires the IDENTICAL element (same device_id+journal_seq, different
# scanner session) — its claim INSERT (ON CONFLICT DO NOTHING against the
# gathering-scoped unique index) must BLOCK on S1's uncommitted claim row,
# then resolve to DUPLICATE (race:true) with ZERO ticket effect once S1
# commits. The batch must not abort (no unique_violation surfaced).
s1 "BEGIN;"; s1 "$(sync_line "$SESS_A" 654321 "$FP2" 2 "$D_SHARED" 7)"
s2 "BEGIN;"; s2_async "$(sync_line "$SESS_B" 111111 "$FP2" 2 "$D_SHARED" 7)"
if wait_blocked_by 2 1; then
  s1_commit
  for _ in $(seq 1 300); do sx_out 2 | grep -q 'DUPLICATE\|CONFIRMED' && break; sleep 0.02; done
  s2_commit
  s1out=$(sx_out 1); s2out=$(sx_out 2)
  admits=$(obs "SELECT admits_count FROM public.ticket WHERE id='$T2'")
  logn=$(obs "SELECT count(*) FROM public.offline_scan_log WHERE device_id='$D_SHARED' AND journal_seq=7")
  winner_result=$(obs "SELECT server_result FROM public.offline_scan_log WHERE device_id='$D_SHARED' AND journal_seq=7")
  if grep -q 'DUPLICATE' <<<"$s2out" && grep -q '"race": true' <<<"$s2out" \
     && [[ "$admits" == "2" && "$logn" == "1" && "$winner_result" == "CONFIRMED" ]]; then
    pass "[B] IDENTICAL (device,seq) submitted by two DIFFERENT scanner sessions concurrently: S2's claim INSERT BLOCKED on S1's uncommitted journal claim row (pg_blocking_pids confirmed), then resolved to DUPLICATE (race:true, zero ticket effects) once S1 committed — admits_count increased by exactly 2 (not 4), exactly 1 offline_scan_log row exists, batch did NOT abort"
  else
    fail "[B] expected S2=DUPLICATE(race:true), admits=2, logn=1, winner=CONFIRMED (got admits=$admits logn=$logn winner=$winner_result; s1out=$s1out; s2out=$s2out)"; RC=1
  fi
else
  fail "[B] S2's identical-journal-element resubmit never blocked on S1's uncommitted claim INSERT"; RC=1
  s1_rollback; s2_rollback
fi

exit $(( RC | _H_FAILED ))
