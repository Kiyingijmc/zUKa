#!/usr/bin/env bash
# =====================================================================
# s018 [1] — S010 velocity advisory-lock contention proof
# =====================================================================
# CLAIM (R010-F2 / s010 header note): the purchase path guards its per-Person
# velocity COUNT with pg_advisory_xact_lock(hashtext(person)). Since S026 the lock
# lives in the _issue_pending_ticket engine (initiate_ticket_purchase is now a thin
# vendor-reject wrapper that delegates to it); the guarantee is unchanged. s010's
# sequential suite exercises that lock ~11 times but NEVER under real contention
# — so "two concurrent buys by one Person cannot both clear the boundary" was
# static-inferred only. This proves the lock actually serialises same-Person
# concurrent calls (mutual exclusion), and that removing it lets both proceed.
#
# HOW (commit-free, ADR-015-safe): fixtures (person/gathering/tier) are committed
# by the observer; the two sessions call the RPC but ALWAYS roll back, so no
# ticket and no PaymentIntentCreated event is ever committed. The invariant
# under test is mutual exclusion; the numeric 5th-vs-6th boundary is already
# proven sequentially by s010 [1]/[2]. Together = the full claim.
#
#   REAL: S1 enters initiate() (takes the advisory xact lock, completes, holds
#         txn open) -> S2's initiate() for the SAME Person BLOCKS (pg_blocking_pids
#         names S1). The loser cannot evaluate its COUNT until the winner's txn
#         ends -> serialisation. A DIFFERENT Person never blocks (per-key).
#   TEETH: a lock-stripped twin (built from the live body) -> S2 does NOT block;
#         both are simultaneously past the guard -> the TOCTOU the lock closes.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

# --- fixed fixture UUIDs (shared tag c0de10 so teardown is exact) ---
AUTH_A='aaaaaaaa-0c0d-e100-0000-0000000c0de1'   # buyer A (velocity subject)
AUTH_B='bbbbbbbb-0c0d-e100-0000-0000000c0de1'   # buyer B (different Person; must NOT contend)
AUTH_O='00000000-0c0d-e100-0000-0000000c0de1'   # organiser
PERSON_A='11111111-0c0d-e100-0000-0000000c0de1'
PERSON_B='22222222-0c0d-e100-0000-0000000c0de1'
PERSON_O='99999999-0c0d-e100-0000-0000000c0de1'
VENUE='44444444-0c0d-e100-0000-0000000c0de1'
GATH='55555555-0c0d-e100-0000-0000000c0de1'
TIER='66666666-0c0d-e100-0000-0000000c0de1'
TIER2='77777777-0c0d-e100-0000-0000000c0de1'   # 2nd tier: same-Person burst across tiers isolates the advisory lock from capacity-row contention

purge() {
  obs "DELETE FROM public.ticket        WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE gathering_id='$GATH';
       DELETE FROM public.gathering      WHERE id='$GATH';
       DELETE FROM public.venue          WHERE id='$VENUE';
       DELETE FROM public.person         WHERE id IN ('$PERSON_A','$PERSON_B','$PERSON_O');
       DELETE FROM auth.users            WHERE id IN ('$AUTH_A','$AUTH_B','$AUTH_O');
       DROP FUNCTION IF EXISTS public._issue_pending_ticket_teeth(uuid,uuid);" >/dev/null 2>&1 || true
}

seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_O'),('$AUTH_A'),('$AUTH_B');
    INSERT INTO public.person (id, auth_user_id, display_name, phone_e164, consent_data_processing) VALUES
      ('$PERSON_O','$AUTH_O','Concurrency Organiser','+256700000901',true),
      ('$PERSON_A','$AUTH_A','Concurrency Buyer A','+256700000902',true),
      ('$PERSON_B','$AUTH_B','Concurrency Buyer B','+256700000903',true);
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue','conc-venue-c0de1',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types)
      VALUES ('$GATH','$VENUE','$PERSON_O','Conc Velocity', now()+interval '2h', now()+interval '6h','LIVE',true,'physical',ARRAY['concert']);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,is_active)
      VALUES ('$TIER','$GATH','GA',5000,100,true),
             ('$TIER2','$GATH','VIP',9000,100,true);
  " >/dev/null
}

# Build a lock-stripped twin from the LIVE body (faithful — no hand-copied logic;
# only the advisory-lock line is removed). S026 moved the velocity guard + advisory
# lock OUT of initiate_ticket_purchase (now a thin vendor-reject wrapper) and INTO
# _issue_pending_ticket (the engine). The teeth must therefore strip the lock from
# the ENGINE — where it now lives — or the twin would still serialise via the real
# lock and prove nothing. The [1a]/[1b] REAL proofs still exercise the public
# wrapper, which serialises correctly through the engine's lock.
build_teeth() {
  obs "DO \$outer\$
  DECLARE src text;
  BEGIN
    src := pg_get_functiondef('public._issue_pending_ticket(uuid,uuid,uuid)'::regprocedure);   -- S074: engine now carries p_idempotency_key
    src := replace(src,'FUNCTION public._issue_pending_ticket(','FUNCTION public._issue_pending_ticket_teeth(');
    src := regexp_replace(src,'PERFORM pg_advisory_xact_lock\\([^;]*\\);','-- [teeth] advisory lock removed','g');
    EXECUTE src;
  END \$outer\$;
  -- Lock the twin down to exactly the proof driver (authenticated), matching the
  -- real engine's grant posture. On a clean-apply DB a freshly-created function
  -- carries ONLY the PostgreSQL default EXECUTE-to-PUBLIC — there is no separate
  -- per-role grant to authenticated here — so authenticated's access runs THROUGH
  -- PUBLIC. Revoking PUBLIC alone therefore strips authenticated too, and the proof
  -- would drive a twin it cannot execute (permission-denied -> aborted txn -> the
  -- marker never prints -> harness timeout). So revoke anon+PUBLIC, then GRANT
  -- authenticated back explicitly. The engine body still guards on auth.uid(), so
  -- anon can't use it regardless.
  REVOKE EXECUTE ON FUNCTION public._issue_pending_ticket_teeth(uuid,uuid,uuid) FROM anon, PUBLIC;
  GRANT  EXECUTE ON FUNCTION public._issue_pending_ticket_teeth(uuid,uuid,uuid) TO authenticated;" >/dev/null
}

# Emit the auth+call preamble for a session (as authenticated Person p, calling
# fn against tier t). Different tiers => no shared capacity-row contention, so
# the advisory lock is the ONLY thing that can serialise two calls.
call_line() { # $1=auth_uid $2=fn $3=tier
  echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$1'; SELECT 'INTENT='||ticket_id::text FROM public.$2('$GATH','$3');"
}

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# ---------------------------------------------------------------------
# REAL [1a]: same-Person concurrent calls SERIALISE (S2 blocks on S1).
# ---------------------------------------------------------------------
s1 "BEGIN;"; s1 "$(call_line "$AUTH_A" initiate_ticket_purchase "$TIER")"
s2 "BEGIN;"; s2_async "$(call_line "$AUTH_A" initiate_ticket_purchase "$TIER2")"
if wait_blocked_by 2 1; then
  pass "[1a] same-Person concurrent initiate() SERIALISED — S2 blocked on S1's advisory lock (loser cannot evaluate its COUNT mid-flight)"
else
  RC=1
fi
s1_rollback                 # release the lock; S2's blocked call now proceeds
s2_rollback                 # drains S2 through the unblock (marker waits past it)

# ---------------------------------------------------------------------
# REAL [1b]: a DIFFERENT Person NEVER contends (per-Person key isolation).
# ---------------------------------------------------------------------
s1 "BEGIN;"; s1 "$(call_line "$AUTH_A" initiate_ticket_purchase "$TIER")"
# S2 as Buyer B on a different tier — must NOT block; sync send returns iff it did not block.
s2 "BEGIN;"
if s2 "$(call_line "$AUTH_B" initiate_ticket_purchase "$TIER2")"; then
  # confirm S2 was never blocked by S1
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  if [[ "$blk" == "0" ]]; then
    pass "[1b] different-Person concurrent initiate() did NOT contend (advisory key is per-Person) — no cross-Person serialisation"
  else
    fail "[1b] different Person unexpectedly blocked (blocking_pids len=$blk)"; RC=1
  fi
else
  fail "[1b] Buyer B call did not return (unexpected block across Persons)"; RC=1
fi
s1_rollback; s2_rollback

# ---------------------------------------------------------------------
# TEETH [1c]: strip the advisory lock -> same-Person calls DO NOT serialise.
# ---------------------------------------------------------------------
build_teeth
s1 "BEGIN;"; s1 "$(call_line "$AUTH_A" _issue_pending_ticket_teeth "$TIER")"
s2 "BEGIN;"
if s2 "$(call_line "$AUTH_A" _issue_pending_ticket_teeth "$TIER2")"; then
  s2bpid=$(_backend_pid "$_S2_APP")
  blk=$(obs "SELECT coalesce(array_length(pg_blocking_pids($s2bpid),1),0)")
  s1_has=$(sx_out 1 | grep -c 'INTENT=' || true)
  s2_has=$(sx_out 2 | grep -c 'INTENT=' || true)
  if [[ "$blk" == "0" && "$s1_has" -ge 1 && "$s2_has" -ge 1 ]]; then
    pass "[1c] TEETH: lock-stripped twin — same-Person calls ran CONCURRENTLY (no block), BOTH past the guard with an intent → the TOCTOU the advisory lock closes"
  else
    fail "[1c] teeth inconclusive (blk=$blk s1_intents=$s1_has s2_intents=$s2_has — expected 0/≥1/≥1)"; RC=1
  fi
else
  fail "[1c] teeth twin call blocked — lock-strip did not take effect"; RC=1
fi
s1_rollback; s2_rollback

exit $(( RC | _H_FAILED ))
