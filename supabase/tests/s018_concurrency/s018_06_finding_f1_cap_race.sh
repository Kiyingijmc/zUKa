#!/usr/bin/env bash
# =====================================================================
# s018 [6] — S024 Finding F-1: shared 8-tier cap cross-function race
# =====================================================================
# CLAIM (S024 plan-gate D2/F-1): attendee tiers (create_tier) and vendor tiers
# (create_vendor_tier) share ONE 8-tier ceiling on gathering_tier. A shared cap
# is race-safe ONLY IF the two functions serialize. Both take the SAME
# `SELECT ... FROM gathering WHERE id=$GATH FOR UPDATE` on the parent row BEFORE
# counting tiers, so a concurrent create on one gathering blocks until the other
# commits — the cap cannot be raced past. No advisory lock is needed; the row
# lock already serializes (same physics as create_tier's own 8-cap). This proves
# it under real contention (the only thing static review could not).
#
#   [6a] REAL, cross-function: gathering pre-loaded to 7 tiers. S1 create_tier
#        (the 8th, attendee) holds the gathering row lock; S2 create_vendor_tier
#        (the 8th, vendor) BLOCKS on it (pg_blocking_pids names S1). The two
#        different functions serialize on the same parent row. Commit-free path.
#   [6b] OUTCOME (exactly one 8th tier): S1 commits its attendee tier; S2 unblocks,
#        re-counts 8, and its create_vendor_tier ABORTS check_violation — exactly
#        8 tiers exist, the cap held. The loser aborts without appending.
#   [6c] TEETH: two sessions do the count-then-insert WITHOUT the gathering
#        FOR UPDATE (raw path) — both read 7, neither blocks, BOTH insert → 9 rows
#        past the cap. Proves the serializing lock is load-bearing. Raw rows purged
#        (a raw gathering_tier INSERT fires NO domain_events — store stays clean).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_O='a0000000-0f10-ca99-0000-0000000ca999'   # organiser
P_O='b0000000-0f10-ca99-0000-0000000ca999'
VENUE='c0000000-0f10-ca99-0000-0000000ca999'
GATH='d0000000-0f10-ca99-0000-0000000ca999'
CAT='ca000000-0f10-ca99-0000-0000000ca999'
RAW1='f1000000-0f10-ca99-0000-0000000ca999'      # teeth raw-insert rows
RAW2='f2000000-0f10-ca99-0000-0000000ca999'
RAW8='f8000000-0f10-ca99-0000-0000000ca999'      # [6b] winner's raw 8th tier (no event)

purge() {
  # Freely-deletable fixture — always cleaned (own obs so a later conditional
  # delete can never roll these back under ON_ERROR_STOP).
  obs "DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.vendor_credential_fee WHERE vendor_category_id='$CAT';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.vendor_category WHERE id='$CAT';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  # person/auth only if NOT FK-pinned by an immutable domain_event. Append-only
  # (ADR-015): a Person with events is correctly un-deletable — skip it; seed's
  # ON CONFLICT DO NOTHING tolerates the persisted row.
  obs "DELETE FROM public.person WHERE id='$P_O'
         AND NOT EXISTS (SELECT 1 FROM public.domain_events WHERE recorded_by='$P_O');
       DELETE FROM auth.users WHERE id='$AUTH_O'
         AND NOT EXISTS (SELECT 1 FROM public.person WHERE auth_user_id='$AUTH_O');" >/dev/null 2>&1 || true
}

# Seed by DIRECT INSERT — no RPC, so ZERO domain_events are committed (the harness
# must never mutate the append-only store). Gathering pre-loaded to exactly 7
# tiers so the 8th is the cap boundary.
reseed7() {
  obs "DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       INSERT INTO public.gathering_tier (gathering_id,tier_name,price_ugx,capacity)
       SELECT '$GATH','Preload '||g, 1000*g, 50 FROM generate_series(1,7) g;" >/dev/null
}
seed() {
  purge
  # auth.users + person use ON CONFLICT DO NOTHING: if a prior run committed a
  # domain_event referencing this test Person, the append-only store FK-pins it and
  # purge cannot remove it (correct ADR-015 behaviour — a Person with events is not
  # deletable). Tolerate the persisted row so the suite stays idempotent. (The
  # commit-free rewrite means new runs never create such an event.)
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_O') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing)
      VALUES ('$P_O','$AUTH_O','Conc Organiser F1','+256700000961',true) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue F1','conc-venue-ca999',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$P_O','Conc Finding F1', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.vendor_category (id,name,trackability_level,sort_order) VALUES ('$CAT','Food F1','fully',1);
    INSERT INTO public.vendor_credential_fee (vendor_category_id,trackability_tier,amount_ugx) VALUES ('$CAT','fully',100000);
  " >/dev/null
  reseed7
}

# The 8th tier via each function, organiser-authenticated, inside the open txn.
attendee_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_O'; SELECT 'MK='||public.create_tier('$GATH'::uuid,'Attendee 8',8000,50,gen_random_uuid())::text;"; }
vendor_line()   { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_O'; SELECT 'MK='||public.create_vendor_tier('$GATH'::uuid,'$CAT'::uuid,'Vendor 8',2)::text;"; }
# [6b] winner: take the SAME gathering row lock the RPCs take, then RAW-insert the
# 8th tier. Raw so NO domain_events is committed (harness never mutates the
# append-only store — same discipline as s018_05's raw-insert outcome proof); the
# FOR UPDATE is what create_vendor_tier will block on.
lock_insert8_line() { echo "SELECT id FROM public.gathering WHERE id='$GATH' FOR UPDATE; INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity) VALUES ('$RAW8','$GATH','Raw 8th',8000,50); SELECT 'INS8';"; }
raw_line()      { echo "SELECT 'CNT='||count(*)::text FROM public.gathering_tier WHERE gathering_id='$GATH'; INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity) VALUES ('$1','$GATH','Race $1',1000,10); SELECT 'INS=$1';"; }

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [6a] REAL cross-function serialization (COMMIT-FREE): S2 create_vendor_tier
#     blocks on S1 create_tier's gathering row lock. BOTH real RPCs — this is the
#     cross-function serialization claim. Rolled back so S1's create_tier event is
#     DISCARDED (the store is never mutated). ---
s1 "BEGIN;"; s1 "$(attendee_line)"
s2 "BEGIN;"; s2_async "$(vendor_line)"
if wait_blocked_by 2 1; then
  s1_mk=$(sx_out 1 | grep -c 'MK=' || true)
  [[ "$s1_mk" -ge 1 ]] && pass "[6a] create_tier (attendee) and create_vendor_tier (vendor) SERIALISED on the shared gathering row lock — S2's vendor create blocked on S1's uncommitted attendee tier (cross-function, one gathering)" || { fail "[6a] S1 create_tier produced no tier"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback   # discard both — no domain_events committed

# --- [6b] OUTCOME (loser aborts on the cap): the winner takes the SAME gathering
#     lock via a RAW insert of the 8th tier (no event committed — store stays
#     clean), so S2's real create_vendor_tier blocks, then on commit re-counts 8
#     and ABORTS check_violation. Proves the lock doesn't just serialize — the
#     unblocked loser sees the updated count and rejects. ---
s1 "BEGIN;"; s1 "$(lock_insert8_line)"
s2 "BEGIN;"; s2_async "$(vendor_line)"
if wait_blocked_by 2 1; then
  s1_commit                    # commit the raw 8th tier (NO domain_events)
  s2_err=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -i 'max 8\|check_violation\|already has'; then s2_err=1; break; fi
    sleep 0.02
  done
  n=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH'")
  s2_rollback
  obs "DELETE FROM public.gathering_tier WHERE id='$RAW8';" >/dev/null  # purge the one committed raw tier
  if [[ "$s2_err" -ge 1 && "$n" == "8" ]]; then
    pass "[6b] OUTCOME: winner committed exactly the 8th tier (raw, no event); S2's create_vendor_tier unblocked, re-counted 8, and ABORTED the cap (check_violation). Final tier count=$n — shared cap held under contention"
  else fail "[6b] expected S2 cap-abort + exactly 8 tiers (got err_hits=$s2_err count=$n)"; RC=1; fi
else fail "[6b] S2 create_vendor_tier did not block on the raw 8th-tier lock"; RC=1; s1_rollback; s2_rollback; fi

# --- [6c] TEETH: raw count-then-insert w/o the gathering lock -> both pass ---
reseed7
s1 "BEGIN;"; s1 "$(raw_line "$RAW1")"      # S1 reads 7, inserts (uncommitted)
s2 "BEGIN;"; s2 "$(raw_line "$RAW2")"      # S2 reads 7 too (no lock, no block), inserts
s1_c=$(sx_out 1 | grep -o 'CNT=[0-9]*' | tail -1 | cut -d= -f2)
s2_c=$(sx_out 2 | grep -o 'CNT=[0-9]*' | tail -1 | cut -d= -f2)
s1_commit; s2_commit
n2=$(obs "SELECT count(*) FROM public.gathering_tier WHERE gathering_id='$GATH'")
obs "DELETE FROM public.gathering_tier WHERE id IN ('$RAW1','$RAW2');" >/dev/null
if [[ "$s1_c" == "7" && "$s2_c" == "7" && "$n2" == "9" ]]; then
  pass "[6c] TEETH: without the gathering FOR UPDATE, both sessions read 7 (no block) and BOTH inserted → 9 tiers past the cap. The serializing row lock is load-bearing."
else fail "[6c] teeth inconclusive (s1_cnt=$s1_c s2_cnt=$s2_c final=$n2; want 7,7,9)"; RC=1; fi

exit $(( RC | _H_FAILED ))
