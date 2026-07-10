#!/usr/bin/env bash
# =====================================================================
# s018 [7] — F003 register_person: concurrent provisioning race
# =====================================================================
# CLAIM (F003 §1a Option B): a fresh auth account may call register_person twice
# concurrently (double-tapped sign-up, a retry mid-flight). The provisioning path
# must NEVER create two Persons for one account. The guard is the existing
# UNIQUE(person.auth_user_id) + INSERT ... ON CONFLICT (auth_user_id) DO NOTHING:
# the two calls serialize on the unique index, and the loser takes register_person's
# no-op branch — re-SELECTing the winner's id and returning it. Exactly one Person,
# one trust_profile, one event; the loser returns the SAME id with no error. This
# proves it under real contention (the only thing static review could not).
#
#   [7a] REAL contention: S1 register_person holds the just-inserted row's unique-
#        index entry (uncommitted); S2 register_person (SAME auth.uid()) BLOCKS on
#        it (pg_blocking_pids names S1). The two provisioning calls serialize.
#        Both rolled back — no domain_events committed (store never mutated).
#   [7b] OUTCOME (loser idempotent-returns the winner's id): the winner takes the
#        SAME unique-index entry via a RAW person insert (no event — store stays
#        clean), commits; S2's real register_person unblocks, hits ON CONFLICT
#        DO NOTHING, re-SELECTs and RETURNS the winner's id — exactly ONE Person,
#        ZERO PersonRegistered/TrustProfileSeeded emitted by the loser, no error.
#   [7c] TEETH: the same race WITHOUT ON CONFLICT (a naive raw double-insert) →
#        the loser hard-errors 23505 unique_violation. Proves (i) the UNIQUE
#        constraint makes a duplicate impossible and (ii) register_person's
#        ON CONFLICT DO NOTHING is load-bearing for the graceful same-id return
#        in [7b]. Raw rows purged (raw inserts fire NO domain_events).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH='a7000000-0f70-4e50-0000-0000000e7007'    # the one auth account both calls share
P_RAW='b7000000-0f70-4e50-0000-0000000e7007'   # [7b] winner's raw person (no event)
P_T1='c7000000-0f70-4e50-0000-0000000e7007'    # [7c] teeth raw rows (same auth_user_id)
P_T2='d7000000-0f70-4e50-0000-0000000e7007'

purge() {
  # person is deletable ONLY if no append-only domain_event FK-pins it (ADR-015).
  # This suite is commit-free (raw inserts emit nothing), so the guard is belt-and-
  # suspenders; it also tolerates a Person left by an aborted prior run.
  obs "DELETE FROM public.trust_profile
         WHERE subject_id IN (SELECT id FROM public.person WHERE auth_user_id='$AUTH');
       DELETE FROM public.person WHERE auth_user_id='$AUTH'
         AND NOT EXISTS (SELECT 1 FROM public.domain_events
                         WHERE recorded_by = public.person.id);
       DELETE FROM auth.users WHERE id='$AUTH'
         AND NOT EXISTS (SELECT 1 FROM public.person WHERE auth_user_id='$AUTH');" >/dev/null 2>&1 || true
}

seed() {
  purge
  # The auth account exists; NO person yet — register_person (or the raw winner)
  # is what provisions it.
  obs "INSERT INTO auth.users (id) VALUES ('$AUTH') ON CONFLICT (id) DO NOTHING;" >/dev/null
}

# register_person as the authenticated account, inside the open txn.
reg_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH'; SELECT 'MK='||public.register_person('Race Organiser', true)::text;"; }
# RAW person insert (no RPC → ZERO domain_events). $1 = person.id; auth_user_id is
# always $AUTH so the UNIQUE(auth_user_id) is what contends.
raw_person_line() { echo "INSERT INTO public.person (id,auth_user_id,display_name,consent_data_processing) VALUES ('$1','$AUTH','Raw Winner',true); SELECT 'RAWINS=$1';"; }

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [7a] REAL contention: S2 register_person blocks on S1's uncommitted row.
#     Both real RPCs, same auth.uid(). Rolled back so no event is committed. ---
s1 "BEGIN;"; s1 "$(reg_line)"
s2 "BEGIN;"; s2_async "$(reg_line)"
if wait_blocked_by 2 1; then
  s1_mk=$(sx_out 1 | grep -c 'MK=' || true)
  [[ "$s1_mk" -ge 1 ]] && pass "[7a] two register_person calls with the SAME auth.uid() SERIALISED on UNIQUE(auth_user_id) — S2 blocked on S1's uncommitted Person row (pg_blocking_pids named S1)" || { fail "[7a] S1 register_person produced no id"; RC=1; }
else RC=1; fi
s1_rollback; s2_rollback   # discard both — no domain_events committed
n0=$(obs "SELECT count(*) FROM public.person WHERE auth_user_id='$AUTH'")
[[ "$n0" == "0" ]] || { fail "[7a] rollback left % Person rows (expected 0)"; RC=1; }

# --- [7b] OUTCOME: winner = RAW person (no event), commits; loser's real
#     register_person unblocks, hits ON CONFLICT DO NOTHING, and RETURNS the
#     winner's id — one Person, zero events emitted by the loser. ---
seed
s1 "BEGIN;"; s1 "$(raw_person_line "$P_RAW")"
s2 "BEGIN;"; s2_async "$(reg_line)"
if wait_blocked_by 2 1; then
  s1_commit                                  # commit the raw winner (NO domain_events)
  # Wait for S2's register_person to return its id.
  s2_ok=0
  for _ in $(seq 1 300); do
    sx_out 2 | grep -q 'MK=' && { s2_ok=1; break; }
    sleep 0.02
  done
  s2_id=$(sx_out 2 | grep -o 'MK=[0-9a-f-]\+' | tail -1 | cut -d= -f2)
  n1=$(obs "SELECT count(*) FROM public.person WHERE auth_user_id='$AUTH'")
  ev=$(obs "SELECT count(*) FROM public.domain_events WHERE event_type='PersonRegistered' AND payload->>'auth_user_id'='$AUTH'")
  s2_rollback
  obs "DELETE FROM public.person WHERE id='$P_RAW';" >/dev/null   # purge the raw winner (no event pins it)
  if [[ "$s2_ok" == "1" && "$s2_id" == "$P_RAW" && "$n1" == "1" && "$ev" == "0" ]]; then
    pass "[7b] OUTCOME: loser's register_person returned the winner's id ($s2_id), exactly 1 Person exists, and the loser emitted 0 PersonRegistered — no duplicate, no error, no spurious event"
  else fail "[7b] expected loser id=$P_RAW, 1 Person, 0 events (got ok=$s2_ok id=$s2_id persons=$n1 events=$ev)"; RC=1; fi
else fail "[7b] S2 register_person did not block on the raw winner"; RC=1; s1_rollback; s2_rollback; fi

# --- [7c] TEETH: naive raw double-insert (NO ON CONFLICT) → loser 23505. ---
seed
s1 "BEGIN;"; s1 "$(raw_person_line "$P_T1")"
s2 "BEGIN;"; s2_async "$(raw_person_line "$P_T2")"
if wait_blocked_by 2 1; then
  s1_commit
  s2_err=0
  for _ in $(seq 1 300); do
    if sx_out 2 | grep -q -iE '23505|duplicate key|unique'; then s2_err=1; break; fi
    sleep 0.02
  done
  n2=$(obs "SELECT count(*) FROM public.person WHERE auth_user_id='$AUTH'")
  s2_rollback
  obs "DELETE FROM public.person WHERE id IN ('$P_T1','$P_T2');" >/dev/null
  if [[ "$s2_err" == "1" && "$n2" == "1" ]]; then
    pass "[7c] TEETH: without ON CONFLICT the losing insert hard-errored 23505 unique_violation and exactly 1 Person exists — the UNIQUE constraint + register_person's ON CONFLICT DO NOTHING are load-bearing for the graceful [7b] return"
  else fail "[7c] teeth inconclusive (s2_err=$s2_err persons=$n2; want 1,1)"; RC=1; fi
else fail "[7c] S2 raw insert did not block on S1's uncommitted row"; RC=1; s1_rollback; s2_rollback; fi

exit $(( RC | _H_FAILED ))
