#!/usr/bin/env bash
# =====================================================================
# s018 [8] — S025 collect_vendor_order accrual under contention
# =====================================================================
# CLAIM (confirmatory, R018-F2 / S025 plan-gate housekeeping): two concurrent
# collect_vendor_order() calls that ACCRUE for the SAME vendor_company serialise
# on the commission_debt_ledger derivation trigger's `vendor_company ... FOR
# UPDATE` — i.e. the S025 fulfilment path inherits the S018 lock proven in
# s018_03. This is deliberately confirmatory: the lock itself (and its teeth —
# a FOR-UPDATE-stripped twin computing a stale balance) is already proven in
# s018_03 [3c]; here we prove the NEW caller (collect_vendor_order) reaches it.
#
#   [8a] same company: S2's collect (its accrual trigger) BLOCKS on S1's
#        vendor_company FOR UPDATE (pg_blocking_pids) → serialised.
#   [8b] different company: no contention (row-scoped lock).
#
# Commit-free / ADR-015-safe: both sessions ROLL BACK — no accrual row and no
# VendorOrderCollected / VendorCompany(Un)locked event is ever committed. The
# fee policy is activated then restored to launch-inert in an EXIT-guarded step.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_A='00000000-0250-e800-aaaa-00000000a025'   # owner A (company X)
AUTH_B='00000000-0250-e800-bbbb-00000000b025'   # owner B (company Y)
PERSON_A='11111111-0250-e800-aaaa-00000000a025'
PERSON_B='11111111-0250-e800-bbbb-00000000b025'
CO_X='cccccccc-0250-e800-aaaa-00000000a025'
CO_Y='cccccccc-0250-e800-bbbb-00000000b025'
TEAM_X='77777777-0250-e800-aaaa-00000000a025'
TEAM_Y='77777777-0250-e800-bbbb-00000000b025'
VENUE='dddddddd-0250-e800-0000-000000000025'
GATH='eeeeeeee-0250-e800-0000-000000000025'
TMPL_X='88888888-0250-e800-aaaa-00000000a025'
TMPL_Y='88888888-0250-e800-bbbb-00000000b025'
EM_X='99999999-0250-e800-aaaa-00000000a025'
EM_Y='99999999-0250-e800-bbbb-00000000b025'
O_X1='a0250e80-0000-0000-0001-00000000a025'   # order X-1 (S1)
O_X2='a0250e80-0000-0000-0002-00000000a025'   # order X-2 (S2, same company)
O_Y1='a0250e80-0000-0000-0003-00000000b025'   # order Y-1 (S2, different company)
T_X1='b0250e80-0000-0000-0001-00000000a025'
T_X2='b0250e80-0000-0000-0002-00000000a025'
T_Y1='b0250e80-0000-0000-0003-00000000b025'

purge() {
  obs "DELETE FROM public.commission_debt_ledger WHERE vendor_company_id IN ('$CO_X','$CO_Y');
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
      ('$PERSON_A','$AUTH_A','Owner A 08','+256700000811',true),
      ('$PERSON_B','$AUTH_B','Owner B 08','+256700000812',true);
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Venue 08','venue-08',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$PERSON_A','Gath 08', now()-interval '1h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.vendor_company (id,name,owner_person_id) VALUES ('$CO_X','Co X 08','$PERSON_A'),('$CO_Y','Co Y 08','$PERSON_B');
    INSERT INTO public.vendor_team (id,vendor_company_id,label) VALUES ('$TEAM_X','$CO_X','Crew X 08'),('$TEAM_Y','$CO_Y','Crew Y 08');
    INSERT INTO public.menu_template (id,vendor_company_id,name,version,active) VALUES
      ('$TMPL_X','$CO_X','M X 08',1,true),('$TMPL_Y','$CO_Y','M Y 08',1,true);
    INSERT INTO public.vendor_event_menu (id,vendor_team_id,gathering_id,source_template_id,source_template_version,items,imported_by_person_id) VALUES
      ('$EM_X','$TEAM_X','$GATH','$TMPL_X',1,'[{\"name\":\"Rolex\",\"price_ugx\":5000,\"available\":true,\"sort_order\":1}]'::jsonb,'$PERSON_A'),
      ('$EM_Y','$TEAM_Y','$GATH','$TMPL_Y',1,'[{\"name\":\"Rolex\",\"price_ugx\":5000,\"available\":true,\"sort_order\":1}]'::jsonb,'$PERSON_B');
    -- Two READY orders for company X, one for company Y (seeded directly; a
    -- concurrency fixture does not need the place/accept/ready RPC chain).
    INSERT INTO public.vendor_order
      (id,gathering_id,vendor_team_id,vendor_company_id,buyer_person_id,source_event_menu_id,status,items,listed_value_ugx,order_qr_token,ready_at) VALUES
      ('$O_X1','$GATH','$TEAM_X','$CO_X','$PERSON_A','$EM_X','READY','[{\"name\":\"Rolex\",\"unit_price_ugx\":5000,\"quantity\":1,\"line_value_ugx\":5000}]'::jsonb,5000,'$T_X1',now()),
      ('$O_X2','$GATH','$TEAM_X','$CO_X','$PERSON_A','$EM_X','READY','[{\"name\":\"Rolex\",\"unit_price_ugx\":5000,\"quantity\":1,\"line_value_ugx\":5000}]'::jsonb,5000,'$T_X2',now()),
      ('$O_Y1','$GATH','$TEAM_Y','$CO_Y','$PERSON_B','$EM_Y','READY','[{\"name\":\"Rolex\",\"unit_price_ugx\":5000,\"quantity\":1,\"line_value_ugx\":5000}]'::jsonb,5000,'$T_Y1',now());
    -- Activate the fee policy so a COLLECTED order actually writes an accrual
    -- (inert launch policy would write no row → no lock to contend on).
    UPDATE public.vendor_order_fee_policy SET rate_bps=200, tier0_threshold_ugx=0 WHERE id=true;" >/dev/null
}

restore_policy() {
  obs "UPDATE public.vendor_order_fee_policy SET rate_bps=0, tier0_threshold_ugx=9223372036854775807 WHERE id=true;" >/dev/null 2>&1 || true
}

# collect as a given authenticated owner (claim + role set inside the txn).
collect_as() { # $1=auth_uid $2=token
  echo "SELECT set_config('request.jwt.claim.sub','$1',true); SET LOCAL ROLE authenticated;
        SELECT status FROM public.collect_vendor_order('$2');"
}

RC=0
seed
trap 'restore_policy; harness_teardown; purge' EXIT INT TERM
harness_init

# --- [8a] same company -> SERIALISE on vendor_company FOR UPDATE ---
s1 "BEGIN;"; s1 "$(collect_as "$AUTH_A" "$T_X1")"
s2 "BEGIN;"; s2_async "$(collect_as "$AUTH_A" "$T_X2")"
if wait_blocked_by 2 1; then
  pass "[8a] same-company concurrent collect SERIALISED — S2's accrual trigger blocked on S1's vendor_company FOR UPDATE (S025 collect inherits the S018 lock)"
else RC=1; fi
s1_rollback; s2_rollback

# --- [8b] different company -> NO contention (row-scoped lock) ---
s1 "BEGIN;"; s1 "$(collect_as "$AUTH_A" "$T_X1")"
s2 "BEGIN;"
if s2 "$(collect_as "$AUTH_B" "$T_Y1")"; then
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  if [[ "$blk" == "0" ]]; then
    pass "[8b] different-company concurrent collect did NOT contend (row-scoped lock)"
  else fail "[8b] different company unexpectedly blocked (len=$blk)"; RC=1; fi
else fail "[8b] different-company collect did not return"; RC=1; fi
s1_rollback; s2_rollback

exit $(( RC | _H_FAILED ))
