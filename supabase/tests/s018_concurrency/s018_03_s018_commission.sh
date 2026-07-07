#!/usr/bin/env bash
# =====================================================================
# s018 [3] — S018 commission-debt FOR UPDATE contention proof
# =====================================================================
# CLAIM (R018-F2): the fee_cleared derivation trigger locks the vendor_company
# row (SELECT fee_cleared ... FOR UPDATE) BEFORE summing the ledger, so two
# concurrent ledger writes for one company serialise and neither computes the
# balance from a stale view (no lost update / no unlock-without-paying). s015
# proves the SEQUENTIAL multi-write recompute; the CONTENTION was static only.
#
#   [3a] same company: S2's accrual trigger BLOCKS on S1's vendor_company FOR
#        UPDATE (pg_blocking_pids) -> serialised.
#   [3b] different company: no contention (row-scoped lock).
#   [3c] TEETH: a FOR-UPDATE-stripped trigger twin — S2's trigger computes the
#        outstanding balance from a STALE view that MISSES S1's concurrent
#        uncommitted accrual (proven by the twin's NOTICE), i.e. the lost-update
#        the lock prevents. The trigger is restored immediately after.
#
# Commit-free / ADR-015-safe: both sessions ROLL BACK — no ledger row and no
# VendorCompany(Un)locked event is ever committed. The teeth twin only flips the
# trigger BINDING (the original derivation function is never altered) and is
# restored in an EXIT-guarded step.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_O='00000000-0c0d-e300-0000-0000000c0de3'
PERSON_O='11111111-0c0d-e300-0000-0000000c0de3'
CO_X='cccccccc-0c0d-e300-aaaa-0000000c0de3'
CO_Y='cccccccc-0c0d-e300-bbbb-0000000c0de3'
TRIG='commission_debt_ledger_recompute_fee_cleared'

purge() {
  obs "DELETE FROM public.commission_debt_ledger WHERE vendor_company_id IN ('$CO_X','$CO_Y');
       DELETE FROM public.vendor_company WHERE id IN ('$CO_X','$CO_Y');
       DELETE FROM public.person WHERE id='$PERSON_O';
       DELETE FROM auth.users WHERE id='$AUTH_O';" >/dev/null 2>&1 || true
}
seed() {
  purge
  obs "INSERT INTO auth.users (id) VALUES ('$AUTH_O');
       INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
         VALUES ('$PERSON_O','$AUTH_O','Conc Vendor Owner','+256700000931',true);
       INSERT INTO public.vendor_company (id,name,owner_person_id) VALUES
         ('$CO_X','Conc Co X','$PERSON_O'),('$CO_Y','Conc Co Y','$PERSON_O');" >/dev/null
}

# Restore the trigger to the ORIGINAL derivation function and drop the twin.
restore_trigger() {
  obs "DROP TRIGGER IF EXISTS $TRIG ON public.commission_debt_ledger;
       CREATE TRIGGER $TRIG AFTER INSERT ON public.commission_debt_ledger
         FOR EACH ROW EXECUTE FUNCTION public._commission_debt_ledger_recompute_fee_cleared();
       DROP FUNCTION IF EXISTS public._commission_debt_ledger_recompute_fee_cleared_teeth();" >/dev/null 2>&1 || true
}
# Build a FOR-UPDATE-stripped twin that NOTICEs its computed outstanding, and
# point the trigger at it.
install_teeth_trigger() {
  obs "DO \$outer\$
  DECLARE src text;
  BEGIN
    src := pg_get_functiondef('public._commission_debt_ledger_recompute_fee_cleared()'::regprocedure);
    src := replace(src,'FUNCTION public._commission_debt_ledger_recompute_fee_cleared()','FUNCTION public._commission_debt_ledger_recompute_fee_cleared_teeth()');
    src := replace(src,'FOR UPDATE;',';  -- [teeth] FOR UPDATE removed');
    src := replace(src,'v_new_fee_cleared := (v_outstanding_ugx <= 0);',
                       'RAISE NOTICE ''TEETH_OUTSTANDING=%'', v_outstanding_ugx; v_new_fee_cleared := (v_outstanding_ugx <= 0);');
    EXECUTE src;
  END \$outer\$;
  -- Close the Supabase auto-EXECUTE-grant trap on the twin (zuka-security S021):
  -- mirror the original derivation function's REVOKE (it fires as a trigger, not
  -- via a client EXECUTE, so full revoke is safe and convention-matching).
  REVOKE EXECUTE ON FUNCTION public._commission_debt_ledger_recompute_fee_cleared_teeth() FROM anon, authenticated, PUBLIC;
  DROP TRIGGER IF EXISTS $TRIG ON public.commission_debt_ledger;
  CREATE TRIGGER $TRIG AFTER INSERT ON public.commission_debt_ledger
    FOR EACH ROW EXECUTE FUNCTION public._commission_debt_ledger_recompute_fee_cleared_teeth();" >/dev/null
}

accrual_line() { # $1=company $2=amount
  echo "INSERT INTO public.commission_debt_ledger (vendor_company_id, entry_type, amount_ugx) VALUES ('$1','accrual',$2); SELECT 'ACCRUED';"
}

RC=0
seed
trap 'restore_trigger; harness_teardown; purge' EXIT INT TERM
harness_init

# --- [3a] same company -> SERIALISE on vendor_company FOR UPDATE ---
s1 "BEGIN;"; s1 "$(accrual_line "$CO_X" 50000)"
s2 "BEGIN;"; s2_async "$(accrual_line "$CO_X" 30000)"
if wait_blocked_by 2 1; then
  pass "[3a] same-company concurrent accrual SERIALISED — S2's derivation trigger blocked on S1's vendor_company FOR UPDATE"
else RC=1; fi
s1_rollback; s2_rollback

# --- [3b] different company -> NO contention ---
s1 "BEGIN;"; s1 "$(accrual_line "$CO_X" 50000)"
s2 "BEGIN;"
if s2 "$(accrual_line "$CO_Y" 30000)"; then
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  if [[ "$blk" == "0" ]]; then
    pass "[3b] different-company concurrent accrual did NOT contend (row-scoped lock)"
  else fail "[3b] different company unexpectedly blocked (len=$blk)"; RC=1; fi
else fail "[3b] different-company accrual did not return"; RC=1; fi
s1_rollback; s2_rollback

# --- [3c] TEETH: strip FOR UPDATE -> S2 computes a STALE outstanding ---
install_teeth_trigger
s1 "BEGIN;"; s1 "$(accrual_line "$CO_X" 50000)"     # uncommitted +50000 for X
s2 "BEGIN;"; s2_async "$(accrual_line "$CO_X" 30000)"  # trigger reads SUM (stale) then blocks at the UPDATE
# The twin RAISE NOTICEs its computed outstanding BEFORE the row-UPDATE block,
# so it appears in S2's output even though S2 then blocks at the flag UPDATE.
teeth_val=""
for _ in $(seq 1 300); do
  teeth_val=$(grep -oE 'TEETH_OUTSTANDING=[0-9]+' "$_S2_OUT" | tail -1 | cut -d= -f2)
  [[ -n "$teeth_val" ]] && break
  sleep 0.02
done
if [[ "$teeth_val" == "30000" ]]; then
  pass "[3c] TEETH: FOR-UPDATE-stripped trigger — S2 computed outstanding=30000, a STALE balance MISSING S1's concurrent uncommitted +50000 (true total 80000) → the lost-update the FOR UPDATE prevents"
elif [[ -n "$teeth_val" ]]; then
  fail "[3c] teeth computed outstanding=$teeth_val (expected the stale 30000)"; RC=1
else
  fail "[3c] teeth NOTICE never observed (twin not installed?)"; RC=1
fi
s1_rollback; s2_rollback
restore_trigger
# Verify the trigger is back on the ORIGINAL function (guards against a botched restore).
back=$(obs "SELECT p.proname FROM pg_trigger t JOIN pg_proc p ON p.oid=t.tgfoid WHERE t.tgname='$TRIG'")
if [[ "$back" == "_commission_debt_ledger_recompute_fee_cleared" ]]; then
  pass "[3d] trigger restored to the original FOR-UPDATE derivation function"
else fail "[3d] trigger NOT restored (points at '$back')"; RC=1; fi

exit $(( RC | _H_FAILED ))
