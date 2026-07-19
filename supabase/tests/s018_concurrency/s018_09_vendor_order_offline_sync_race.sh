#!/usr/bin/env bash
# =====================================================================
# s018 [9] — S027 sync_vendor_order_collections accrual under contention
# =====================================================================
# CLAIM (confirmatory, S027 DoD): two concurrent OFFLINE syncs whose wrapped
# collect_vendor_order() ACCRUE for the SAME vendor_company serialise on the
# commission_debt_ledger derivation trigger's `vendor_company ... FOR UPDATE` —
# i.e. the S027 offline path inherits the S018 lock (proven in s018_03, reached
# by collect in s018_08). Here we prove the NEWEST caller
# (sync_vendor_order_collections, which WRAPS collect) reaches the same lock, so
# a re-connected batch cannot double-post an accrual by racing itself.
#
#   [9a] same company: S2's sync (its wrapped accrual trigger) BLOCKS on S1's
#        vendor_company FOR UPDATE (pg_blocking_pids) → serialised.
#   [9b] different company: no contention (row-scoped lock).
#
# Commit-free / ADR-015-safe: both sessions ROLL BACK — no accrual row and no
# VendorOrderCollected / VendorCompany(Un)locked event is ever committed. The
# fee policy is activated then restored to launch-inert in an EXIT-guarded step.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_A='00000000-0270-e800-aaaa-00000000a027'   # owner A (company X)
AUTH_B='00000000-0270-e800-bbbb-00000000b027'   # owner B (company Y)
PERSON_A='11111111-0270-e800-aaaa-00000000a027'
PERSON_B='11111111-0270-e800-bbbb-00000000b027'
CO_X='cccccccc-0270-e800-aaaa-00000000a027'
CO_Y='cccccccc-0270-e800-bbbb-00000000b027'
TEAM_X='77777777-0270-e800-aaaa-00000000a027'
TEAM_Y='77777777-0270-e800-bbbb-00000000b027'
VENUE='dddddddd-0270-e800-0000-000000000027'
GATH='eeeeeeee-0270-e800-0000-000000000027'
TMPL_X='88888888-0270-e800-aaaa-00000000a027'
TMPL_Y='88888888-0270-e800-bbbb-00000000b027'
EM_X='99999999-0270-e800-aaaa-00000000a027'
EM_Y='99999999-0270-e800-bbbb-00000000b027'
MAN_X='55555555-0270-e800-aaaa-00000000a027'   # team X fulfilment manifest
MAN_Y='55555555-0270-e800-bbbb-00000000b027'   # team Y fulfilment manifest
O_X1='a0270e80-0000-0000-0001-00000000a027'   # order X-1 (S1)
O_X2='a0270e80-0000-0000-0002-00000000a027'   # order X-2 (S2, same company)
O_Y1='a0270e80-0000-0000-0003-00000000b027'   # order Y-1 (S2, different company)
T_X1='b0270e80-0000-0000-0001-00000000a027'
T_X2='b0270e80-0000-0000-0002-00000000a027'
T_Y1='b0270e80-0000-0000-0003-00000000b027'

purge() {
  obs "DELETE FROM public.vendor_order_offline_scan_log WHERE vendor_team_id IN ('$TEAM_X','$TEAM_Y');
       DELETE FROM public.vendor_fulfilment_manifest WHERE id IN ('$MAN_X','$MAN_Y');
       DELETE FROM public.commission_debt_ledger WHERE vendor_company_id IN ('$CO_X','$CO_Y');
       DELETE FROM public.vendor_order WHERE vendor_company_id IN ('$CO_X','$CO_Y');
       DELETE FROM public.vendor_event_menu WHERE id IN ('$EM_X','$EM_Y');
       DELETE FROM public.menu_template WHERE id IN ('$TMPL_X','$TMPL_Y');
       DELETE FROM public.vendor_team WHERE id IN ('$TEAM_X','$TEAM_Y');
       DELETE FROM public.vendor_company WHERE id IN ('$CO_X','$CO_Y');
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';
       DELETE FROM public.person WHERE id IN ('$PERSON_A','$PERSON_B');
       DELETE FROM auth.users WHERE id IN ('$AUTH_A','$AUTH_B');" >/dev/null 2>&1 || true
}

seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_A'),('$AUTH_B');
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing) VALUES
      ('$PERSON_A','$AUTH_A','Owner A 09','+256700000911',true),
      ('$PERSON_B','$AUTH_B','Owner B 09','+256700000912',true);
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Venue 09','venue-09',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$PERSON_A','Gath 09', now()-interval '1h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.vendor_company (id,name,owner_person_id) VALUES ('$CO_X','Co X 09','$PERSON_A'),('$CO_Y','Co Y 09','$PERSON_B');
    INSERT INTO public.vendor_team (id,vendor_company_id,label) VALUES ('$TEAM_X','$CO_X','Crew X 09'),('$TEAM_Y','$CO_Y','Crew Y 09');
    INSERT INTO public.menu_template (id,vendor_company_id,name,version,active) VALUES
      ('$TMPL_X','$CO_X','M X 09',1,true),('$TMPL_Y','$CO_Y','M Y 09',1,true);
    INSERT INTO public.vendor_event_menu (id,vendor_team_id,gathering_id,source_template_id,source_template_version,items,imported_by_person_id) VALUES
      ('$EM_X','$TEAM_X','$GATH','$TMPL_X',1,'[{\"name\":\"Rolex\",\"price_ugx\":5000,\"available\":true,\"sort_order\":1}]'::jsonb,'$PERSON_A'),
      ('$EM_Y','$TEAM_Y','$GATH','$TMPL_Y',1,'[{\"name\":\"Rolex\",\"price_ugx\":5000,\"available\":true,\"sort_order\":1}]'::jsonb,'$PERSON_B');
    -- Two READY orders for company X, one for company Y (seeded directly).
    INSERT INTO public.vendor_order
      (id,gathering_id,vendor_team_id,vendor_company_id,buyer_person_id,source_event_menu_id,status,items,listed_value_ugx,order_qr_token,ready_at) VALUES
      ('$O_X1','$GATH','$TEAM_X','$CO_X','$PERSON_A','$EM_X','READY','[{\"name\":\"Rolex\",\"unit_price_ugx\":5000,\"quantity\":1,\"line_value_ugx\":5000}]'::jsonb,5000,'$T_X1',now()),
      ('$O_X2','$GATH','$TEAM_X','$CO_X','$PERSON_A','$EM_X','READY','[{\"name\":\"Rolex\",\"unit_price_ugx\":5000,\"quantity\":1,\"line_value_ugx\":5000}]'::jsonb,5000,'$T_X2',now()),
      ('$O_Y1','$GATH','$TEAM_Y','$CO_Y','$PERSON_B','$EM_Y','READY','[{\"name\":\"Rolex\",\"unit_price_ugx\":5000,\"quantity\":1,\"line_value_ugx\":5000}]'::jsonb,5000,'$T_Y1',now());
    -- Team-scoped fulfilment manifests (the sync batch's team-binding handle).
    INSERT INTO public.vendor_fulfilment_manifest
      (id,gathering_id,vendor_team_id,vendor_company_id,bloom_filter,bloom_m,bloom_k,order_hashes,actual_n,valid_until) VALUES
      ('$MAN_X','$GATH','$TEAM_X','$CO_X','\\x00'::bytea,1,1,'{}',0,now()+interval '24h'),
      ('$MAN_Y','$GATH','$TEAM_Y','$CO_Y','\\x00'::bytea,1,1,'{}',0,now()+interval '24h');
    -- Activate the fee policy so a COLLECTED order writes an accrual (inert
    -- launch policy would write no row → no lock to contend on).
    UPDATE public.vendor_order_fee_policy SET rate_bps=200, tier0_threshold_ugx=0 WHERE id=true;" >/dev/null
}

restore_policy() {
  obs "UPDATE public.vendor_order_fee_policy SET rate_bps=0, tier0_threshold_ugx=9223372036854775807 WHERE id=true;" >/dev/null 2>&1 || true
}

# sync one buffered scan as a given authenticated owner (claim + role in-txn).
sync_as() { # $1=auth_uid $2=manifest_id $3=token
  echo "SELECT set_config('request.jwt.claim.sub','$1',true); SET LOCAL ROLE authenticated;
        SELECT result FROM public.sync_vendor_order_collections('$2',
          jsonb_build_array(jsonb_build_object('order_qr_token','$3','scanned_at',now(),'local_result','ADMITTED')));"
}

RC=0
seed
trap 'restore_policy; harness_teardown; purge' EXIT INT TERM
harness_init

# --- [9a] same company -> SERIALISE on vendor_company FOR UPDATE ---
s1 "BEGIN;"; s1 "$(sync_as "$AUTH_A" "$MAN_X" "$T_X1")"
s2 "BEGIN;"; s2_async "$(sync_as "$AUTH_A" "$MAN_X" "$T_X2")"
if wait_blocked_by 2 1; then
  pass "[9a] same-company concurrent offline sync SERIALISED — S2's wrapped accrual trigger blocked on S1's vendor_company FOR UPDATE (S027 sync inherits the S018/S025 lock)"
else RC=1; fi
s1_rollback; s2_rollback

# --- [9b] different company -> NO contention (row-scoped lock) ---
s1 "BEGIN;"; s1 "$(sync_as "$AUTH_A" "$MAN_X" "$T_X1")"
s2 "BEGIN;"
if s2 "$(sync_as "$AUTH_B" "$MAN_Y" "$T_Y1")"; then
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  if [[ "$blk" == "0" ]]; then
    pass "[9b] different-company concurrent offline sync did NOT contend (row-scoped lock)"
  else fail "[9b] different company unexpectedly blocked (len=$blk)"; RC=1; fi
else fail "[9b] different-company sync did not return"; RC=1; fi
s1_rollback; s2_rollback

exit $(( RC | _H_FAILED ))
