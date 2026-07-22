#!/usr/bin/env bash
# =====================================================================
# s018 [5] — S020 Finding B: register_vendor_credential no-double-issue
# =====================================================================
# CLAIM (S020 security-F2 / backend-C2): register_vendor_credential()'s
# no-double-issue guard is a bare count(*) TOCTOU — two concurrent registers for
# one (vendor_team_id, gathering_id) can BOTH pass it. S021 adds the partial
# UNIQUE index (20260706120000) as the race-proof backstop. This proves it.
#
# ISOLATION: the two registers use TWO members of the team (different Persons →
# different velocity advisory keys) and TWO different vendor tiers (different
# categories → different capacity rows). So neither the S010 advisory lock nor
# the gathering_tier capacity-row lock can serialise them — the new UNIQUE index
# is the ONLY thing that can. The invariant is per (team, gathering), regardless
# of category, so two different-category registers for one team+gathering is
# exactly what must be forbidden.
#
#   [5a] REAL, via register: S2's register BLOCKS on S1's uncommitted index
#        tuple (pg_blocking_pids names S1) — the full RPC path reaches the index
#        under contention. Commit-free (both roll back).
#   [5b] OUTCOME (exactly one, loser aborts): two concurrent INSERTs of the
#        vendor credential row (what register's vendor-UPDATE does) — S2 blocks
#        on the index; committing S1 makes S2 abort unique_violation; exactly one
#        row survives. Event-store-clean: a raw ticket INSERT fires NO
#        domain_events (only set_updated_at), and the single committed ticket is
#        purged. This is the "loser aborts" the DoD requires, without appending.
#   [5c] TEETH, via register: DROP the index → the two registers run CONCURRENTLY
#        (no block) and BOTH issue a credential for one (team, gathering) — the
#        double-issue the index closes. Index recreated (EXIT-guarded).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

IDX='ticket_vendor_credential_one_active_per_team_gathering_uidx'
create_index() {
  obs "CREATE UNIQUE INDEX IF NOT EXISTS $IDX ON public.ticket (vendor_team_id, gathering_id)
       WHERE ticket_type='vendor' AND status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN');" >/dev/null
}
drop_index() { obs "DROP INDEX IF EXISTS public.$IDX;" >/dev/null; }

AUTH_O='a0000000-0c0d-e500-0000-0000000c0de5'   # organiser
AUTH_M1='a1111111-0c0d-e500-0000-0000000c0de5'  # owner/member 1 (registrant 1)
AUTH_M2='a2222222-0c0d-e500-0000-0000000c0de5'  # member 2 (registrant 2)
P_O='b0000000-0c0d-e500-0000-0000000c0de5'
P_M1='b1111111-0c0d-e500-0000-0000000c0de5'
P_M2='b2222222-0c0d-e500-0000-0000000c0de5'
VENUE='c0000000-0c0d-e500-0000-0000000c0de5'
GATH='d0000000-0c0d-e500-0000-0000000c0de5'
CAT1='ca100000-0c0d-e500-0000-0000000c0de5'
CAT2='ca200000-0c0d-e500-0000-0000000c0de5'
TIER1='e1000000-0c0d-e500-0000-0000000c0de5'
TIER2='e2000000-0c0d-e500-0000-0000000c0de5'
TK1='f1000000-0c0d-e500-0000-0000000c0de5'      # raw-insert outcome tickets
TK2='f2000000-0c0d-e500-0000-0000000c0de5'
QR1='19000000-0c0d-e500-0000-0000000c0de5'
QR2='29000000-0c0d-e500-0000-0000000c0de5'
# Vendor company/team/terms are seeded by DIRECT INSERT (NOT the S011/S020 RPCs)
# precisely so the seed emits NO domain_events — the harness must never mutate
# the append-only store. Fixed ids so no query-back is needed.
COMPANY='c1111111-0c0d-e500-0000-0000000c0de5'
TEAM='c2222222-0c0d-e500-0000-0000000c0de5'
TMPL='c3333333-0c0d-e500-0000-0000000c0de5'

purge() {
  obs "DELETE FROM public.ticket WHERE gathering_id='$GATH';
       DELETE FROM public.vendor_terms_acceptance WHERE gathering_id='$GATH';
       DELETE FROM public.vendor_terms_template WHERE id='$TMPL';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.vendor_credential_fee WHERE vendor_category_id IN ('$CAT1','$CAT2');
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.vendor_category WHERE id IN ('$CAT1','$CAT2');
       DELETE FROM public.venue WHERE id='$VENUE';
       DELETE FROM public.vendor_team_member WHERE vendor_team_id='$TEAM';
       DELETE FROM public.vendor_team WHERE id='$TEAM';
       DELETE FROM public.vendor_company WHERE id='$COMPANY';
       DELETE FROM public.person WHERE id IN ('$P_O','$P_M1','$P_M2');
       DELETE FROM auth.users WHERE id IN ('$AUTH_O','$AUTH_M1','$AUTH_M2');" >/dev/null 2>&1 || true
}

# Seed entirely by DIRECT INSERT — NO RPC, so ZERO domain_events are committed
# (the S011/S020 RPCs emit VendorCompanyCreated / VendorTeamCreated /
# VendorTermsAccepted; using them here would pin the fixtures via
# domain_events.recorded_by and mutate the append-only store).
seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_O'),('$AUTH_M1'),('$AUTH_M2');
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing) VALUES
      ('$P_O','$AUTH_O','Conc Organiser B','+256700000951',true),
      ('$P_M1','$AUTH_M1','Conc Member 1','+256700000952',true),
      ('$P_M2','$AUTH_M2','Conc Member 2','+256700000953',true);
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue B','conc-venue-0c0de5',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$P_O','Conc Finding B', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.vendor_category (id,name,trackability_level,sort_order) VALUES
      ('$CAT1','Food B','fully',1),('$CAT2','Crafts B','fully',2);
    INSERT INTO public.vendor_credential_fee (vendor_category_id,trackability_tier,amount_ugx) VALUES
      ('$CAT1','fully',100000),('$CAT2','fully',100000);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,is_active,vendor_category_id) VALUES
      ('$TIER1','$GATH','Food Pitch B',100000,10,true,'$CAT1'),
      ('$TIER2','$GATH','Craft Pitch B',100000,10,true,'$CAT2');
    -- vendor company (owned by M1) + team + members M1(owner-covered)&M2, direct.
    INSERT INTO public.vendor_company (id,name,owner_person_id) VALUES ('$COMPANY','Conc Vendor Co B','$P_M1');
    INSERT INTO public.vendor_team (id,vendor_company_id,label) VALUES ('$TEAM','$COMPANY','Conc Crew B');
    INSERT INTO public.vendor_team_member (vendor_team_id,person_id) VALUES ('$TEAM','$P_M1'),('$TEAM','$P_M2');
    -- organiser terms template + the company's one acceptance for G1, direct.
    INSERT INTO public.vendor_terms_template (id,organiser_person_id,version,body,active)
      VALUES ('$TMPL','$P_O',1,'Conc Finding B terms',true);
    INSERT INTO public.vendor_terms_acceptance (vendor_company_id,gathering_id,terms_template_id,terms_version,accepted_by_person_id)
      VALUES ('$COMPANY','$GATH','$TMPL',1,'$P_M1');
  " >/dev/null
}

reg_line() { # $1=auth $2=tier
  echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$1'; SELECT 'REG='||ticket_id::text FROM public.register_vendor_credential('$GATH'::uuid,'$2'::uuid,'$TEAM'::uuid,'$TMPL'::uuid);"
}
raw_insert_line() { # $1=ticket_id $2=qr
  echo "INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,qr_token,vendor_team_id) VALUES ('$1','$GATH','$P_M1','$P_M1','vendor','ISSUED','vendor_listing_fee',0,'$2','$TEAM'); SELECT 'INSERTED=$1';"
}

RC=0
create_index
seed
trap 'harness_teardown; purge; create_index' EXIT INT TERM
harness_init

# --- [5a] REAL via register: S2 register blocks on the index (isolated) ---
s1 "BEGIN;"; s1 "$(reg_line "$AUTH_M1" "$TIER1")"
s2 "BEGIN;"; s2_async "$(reg_line "$AUTH_M2" "$TIER2")"
if wait_blocked_by 2 1; then
  s1_reg=$(sx_out 1 | grep -c 'REG=' || true)
  [[ "$s1_reg" -ge 1 ]] && pass "[5a] two concurrent registers for one (team,gathering) SERIALISED on the partial UNIQUE index — S2's register blocked on S1's uncommitted credential (isolated: different Persons + different tiers)" || { fail "[5a] S1 register produced no credential"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback

# --- [5b] OUTCOME: exactly one credential, loser aborts unique_violation ---
s1 "BEGIN;"; s1 "$(raw_insert_line "$TK1" "$QR1")"
s2 "BEGIN;"; s2_async "$(raw_insert_line "$TK2" "$QR2")"
if wait_blocked_by 2 1; then
  s1_commit                      # winner commits its single credential -> S2's blocked insert now fails
  # S2's insert fails unique_violation; its txn is now aborted (further stmts are
  # ignored until ROLLBACK), so poll its output for the error rather than syncing.
  s2_err=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -i 'unique\|duplicate key'; then s2_err=1; break; fi
    sleep 0.02
  done
  n=$(obs "SELECT count(*) FROM public.ticket WHERE gathering_id='$GATH' AND vendor_team_id='$TEAM' AND ticket_type='vendor' AND status IN ('PAYMENT_PENDING','ISSUED','CHECKED_IN')")
  s2_rollback
  if [[ "$s2_err" -ge 1 && "$n" == "1" ]]; then
    pass "[5b] OUTCOME: winner committed exactly ONE credential; the loser ABORTED unique_violation (index count for (team,gathering)=$n)"
  else fail "[5b] expected loser unique_violation + exactly 1 row (got err_hits=$s2_err count=$n)"; RC=1; fi
  obs "DELETE FROM public.ticket WHERE id IN ('$TK1','$TK2');" >/dev/null   # purge the one committed (mutable) ticket — no events written
else fail "[5b] second raw insert did not block on the index"; RC=1; s1_rollback; s2_rollback; fi

# --- [5c] TEETH: drop the index -> both registers succeed (double-issue) ---
drop_index
# S075 (ADR-035): register_vendor_credential now flips vendor_company.vendor_status
# false->true on the first issue, taking a row lock on the SHARED company row for the
# duration of the txn. With the index dropped, that lock (not the index) would serialise
# the two registers below and mask the teeth (S2 blocks on vendor_status, not on nothing).
# Pre-set vendor_status=true so both registers' idempotent UPDATE matches no row (no lock),
# isolating the partial UNIQUE index as the SOLE double-issue backstop under test.
obs "UPDATE public.vendor_company SET vendor_status = true WHERE id='$COMPANY';" >/dev/null
s1 "BEGIN;"; s1 "$(reg_line "$AUTH_M1" "$TIER1")"
s2 "BEGIN;"
if s2 "$(reg_line "$AUTH_M2" "$TIER2")"; then
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  s1_reg=$(sx_out 1 | grep -c 'REG=' || true)
  s2_reg=$(sx_out 2 | grep -c 'REG=' || true)
  if [[ "$blk" == "0" && "$s1_reg" -ge 1 && "$s2_reg" -ge 1 ]]; then
    pass "[5c] TEETH: index dropped — both registers ran CONCURRENTLY (no block) and BOTH issued a credential for one (team,gathering) → the double-issue the index closes"
  else fail "[5c] teeth inconclusive (blk=$blk s1=$s1_reg s2=$s2_reg)"; RC=1; fi
else fail "[5c] teeth register blocked unexpectedly (index still present?)"; RC=1; fi
s1_rollback; s2_rollback
create_index
# verify the index is back
has=$(obs "SELECT count(*) FROM pg_indexes WHERE indexname='$IDX'")
[[ "$has" == "1" ]] && pass "[5d] partial UNIQUE index restored after teeth" || { fail "[5d] index NOT restored"; RC=1; }

exit $(( RC | _H_FAILED ))
