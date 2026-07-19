#!/usr/bin/env bash
# =====================================================================
# s018 [12] — S030: EXPIRED-recovery vs live claim racing for the LAST slot
# =====================================================================
# CLAIM (S030 plan-gate ①, founder-ruled): confirm_ticket_payment's
# EXPIRED-recovery branch re-checks capacity under the SAME gathering_tier
# row FOR UPDATE the rest of the engine serializes on
# (initiate_ticket_purchase's check-and-reserve, the sweep's release, the
# failed-branch release). When a resurrection and a live purchase race for
# the last slot, EXACTLY ONE wins and the loser is routed correctly:
# the live claim aborts sold-out, or the recovery routes to REFUND_QUEUED —
# never an overcommit, never a silent drop.
#
#   [12a] REAL serialization (commit-free): S1's recovery (real RPC) holds the
#         tier row lock after re-reserving; S2's real initiate_ticket_purchase
#         BLOCKS on it (pg_blocking_pids names S1). Both rolled back — the
#         append-only store is never mutated.
#   [12b] OUTCOME, recovery loses: the live claim wins the last slot (raw
#         tickets_sold=1 under the same lock — no events, s018_06 discipline),
#         commits; the blocked recovery unblocks, re-reads full → returns
#         REFUND_QUEUED (loser routed to the human refund queue, never
#         silently dropped, never ISSUED past capacity). Rolled back.
#   [12c] OUTCOME, live claim loses: the recovery-shaped winner takes the last
#         slot raw and commits; the blocked initiate unblocks, re-reads full →
#         ABORTS 'sold out' (check_violation). Rolled back.
#   [12d] TEETH: the tier FOR UPDATE is stripped from the LIVE function body
#         (pg_get_functiondef twin). The identical [12b] sequence then decides
#         on a STALE read: the recovery no longer blocks at the decision
#         point, returns ISSUED (wrong route) and its snapshot shows
#         tickets_sold=2 > capacity=1 — the overcommit the lock prevents.
#         Twin restored from a snapshot of the LIVE function taken before the
#         strip (NEVER from a migration file — that silently reverted newer
#         migrations; S031 / trap-9 corollary), verified by md5 equality.
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/harness.sh"

AUTH_B1='a0000000-0000-5030-0000-000000000001'   # recovery-ticket owner
P_B1='b0000000-0000-5030-0000-000000000001'
AUTH_B2='a0000000-0000-5030-0000-000000000002'   # live buyer
P_B2='b0000000-0000-5030-0000-000000000002'
VENUE='c0000000-0000-5030-0000-000000000001'
GATH='d0000000-0000-5030-0000-000000000001'
TIER='e0000000-0000-5030-0000-000000000001'      # capacity 1, sold 0 (post-sweep shape)
TKT='f0000000-0000-5030-0000-000000000001'       # EXPIRED, tx_ref ZKA-CONC5030
TXREF='ZKA-CONC5030'
# NOTE (S031): the old MIG pin to 20260713100001 was REMOVED. The [12d] teeth
# case now snapshots the LIVE function and restores from that snapshot, so this
# harness never reverts a newer migration (trap-9 corollary / _TEMPLATE §4a).

purge() {
  obs "DELETE FROM public.ticket WHERE id='$TKT';
       DELETE FROM public.ticket WHERE gathering_id='$GATH';
       DELETE FROM public.gathering_tier WHERE id='$TIER';
       DELETE FROM public.gathering WHERE id='$GATH';
       DELETE FROM public.venue WHERE id='$VENUE';" >/dev/null 2>&1 || true
  obs "DELETE FROM public.person WHERE id IN ('$P_B1','$P_B2')
         AND NOT EXISTS (SELECT 1 FROM public.domain_events WHERE recorded_by IN ('$P_B1','$P_B2'));
       DELETE FROM auth.users WHERE id IN ('$AUTH_B1','$AUTH_B2')
         AND NOT EXISTS (SELECT 1 FROM public.person WHERE auth_user_id IN ('$AUTH_B1','$AUTH_B2'));" >/dev/null 2>&1 || true
}

# Direct-INSERT seed — no RPC, ZERO domain_events committed. The EXPIRED
# ticket is exactly the post-sweep shape: status EXPIRED, tx_ref + tier_id in
# attributes, slot already released (tickets_sold=0).
seed() {
  purge
  obs "
    INSERT INTO auth.users (id) VALUES ('$AUTH_B1'),('$AUTH_B2') ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.person (id,auth_user_id,display_name,phone_e164,consent_data_processing) VALUES
      ('$P_B1','$AUTH_B1','Conc Recovery Owner S030','+256700005301',true),
      ('$P_B2','$AUTH_B2','Conc Live Buyer S030','+256700005302',true)
      ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.venue (id,name,slug,is_active) VALUES ('$VENUE','Conc Venue S030','conc-venue-5030',true);
    INSERT INTO public.gathering (id,venue_id,organiser_id,title,starts_at,ends_at,status,is_discoverable,gathering_medium,gathering_types,max_capacity)
      VALUES ('$GATH','$VENUE','$P_B1','Conc Last Slot S030', now()-interval '1h', now()+interval '4h','LIVE',true,'physical',ARRAY['concert'],NULL);
    INSERT INTO public.gathering_tier (id,gathering_id,tier_name,price_ugx,capacity,tickets_sold,is_active)
      VALUES ('$TIER','$GATH','Last Slot',5000,1,0,true);
    INSERT INTO public.ticket (id,gathering_id,owner_id,original_purchaser_id,ticket_type,status,provenance_origin,price_ugx,attributes)
      VALUES ('$TKT','$GATH','$P_B1','$P_B1','standard','EXPIRED','purchase',5000,
              jsonb_build_object('tx_ref','$TXREF','tier_id','$TIER'));
  " >/dev/null
}
reset_slot() { obs "UPDATE public.gathering_tier SET tickets_sold=0 WHERE id='$TIER';" >/dev/null; }

recovery_line() { echo "SELECT 'RES='||cp.status FROM public.confirm_ticket_payment('$TXREF','flw-conc-5030','successful',5000,'UGX') cp;"; }
initiate_line() { echo "SET LOCAL ROLE authenticated; SET LOCAL \"request.jwt.claim.sub\" TO '$AUTH_B2'; SELECT 'MK='||ticket_id::text FROM public.initiate_ticket_purchase('$GATH'::uuid,'$TIER'::uuid);"; }
# Raw winner: the SAME tier row lock the RPCs take, then a raw slot-take —
# no events committed (the harness never mutates the append-only store).
rawwin_line()   { echo "SELECT id FROM public.gathering_tier WHERE id='$TIER' FOR UPDATE; UPDATE public.gathering_tier SET tickets_sold=1 WHERE id='$TIER'; SELECT 'RAWWIN';"; }

poll_out() { # $1=session $2=pattern → 0 if seen within ~6s
  for _ in $(seq 1 300); do
    if sx_out "$1" | grep -q "$2"; then return 0; fi
    sleep 0.02
  done
  return 1
}

RC=0
seed
trap 'harness_teardown; purge' EXIT INT TERM
harness_init

# --- [12a] REAL serialization, commit-free: recovery holds the tier lock,
#     the live initiate blocks on it. Both real RPCs; both rolled back. ---
s1 "BEGIN;"; s1 "$(recovery_line)"
s2 "BEGIN;"; s2_async "$(initiate_line)"
if wait_blocked_by 2 1; then
  if sx_out 1 | grep -q 'RES=ISSUED'; then
    pass "[12a] recovery (real RPC, re-reserved uncommitted) and live initiate_ticket_purchase SERIALISED on the tier row lock — the live claim blocked on the uncommitted resurrection"
  else fail "[12a] S1 recovery did not resurrect (no RES=ISSUED in its output)"; RC=1; fi
else fail "[12a] live initiate did not block on the recovery's tier lock"; RC=1; fi
s1_rollback; s2_rollback
reset_slot

# --- [12b] OUTCOME: recovery LOSES the last slot → REFUND_QUEUED, never a
#     silent drop, never an overcommit. ---
s1 "BEGIN;"; s1 "$(rawwin_line)"
s2 "BEGIN;"; s2_async "$(recovery_line)"
if wait_blocked_by 2 1; then
  s1_commit                                    # live claim wins (raw, no events)
  if poll_out 2 'RES='; then
    if sx_out 2 | grep -q 'RES=REFUND_QUEUED'; then
      n=$(obs "SELECT tickets_sold FROM public.gathering_tier WHERE id='$TIER'")
      [[ "$n" == "1" ]] \
        && pass "[12b] OUTCOME: live claim won the last slot; the unblocked recovery re-read full and routed to REFUND_QUEUED (tickets_sold=$n, no overcommit, paid ticket queued for the human refund — never dropped)" \
        || { fail "[12b] capacity wrong after race: tickets_sold=$n (want 1)"; RC=1; }
    else fail "[12b] recovery loser mis-routed: $(sx_out 2 | grep 'RES=' | tail -1)"; RC=1; fi
  else fail "[12b] recovery never completed after the winner committed"; RC=1; fi
else fail "[12b] recovery did not block on the winner's tier lock"; RC=1; s1_rollback; fi
s2_rollback
reset_slot

# --- [12c] OUTCOME: live claim LOSES the last slot → sold-out abort. ---
s1 "BEGIN;"; s1 "$(rawwin_line)"
s2 "BEGIN;"; s2_async "$(initiate_line)"
if wait_blocked_by 2 1; then
  s1_commit
  if poll_out 2 'sold out\|MK='; then
    if sx_out 2 | grep -qi 'sold out'; then
      pass "[12c] OUTCOME: recovery-shaped winner took the last slot; the unblocked live initiate re-read full and ABORTED sold-out — exactly one winner both directions"
    else fail "[12c] live initiate WON a slot that was already taken: $(sx_out 2 | grep 'MK=' | tail -1)"; RC=1; fi
  else fail "[12c] live initiate never completed after the winner committed"; RC=1; fi
else fail "[12c] live initiate did not block on the winner's tier lock"; RC=1; s1_rollback; fi
s2_rollback
reset_slot

# --- [12d] TEETH: strip the recovery's tier FOR UPDATE from the LIVE function
#     → the identical [12b] sequence decides on a stale read and mis-issues
#     past capacity. The LIVE function is snapshotted first and restored from
#     that snapshot afterwards (see [12d-restore]). ---
#
# S031 FIX (trap-9 corollary / _TEMPLATE §4a): this harness used to restore the
# stripped function by re-applying a HARD-CODED historical migration file
# (20260713100001, S030). That silently REVERTED any newer migration to
# confirm_ticket_payment — S031's gathering-terminal guard was stripped from the
# live DB by every run of this suite, and the old check ("is FOR UPDATE back?")
# could not detect it. The restore is now derived from the LIVE function, never
# from a cited file, and is verified by md5 equality. This keeps the harness
# correct for every future session that touches this function (S032 included).
# PRECONDITION (fail-fast): never snapshot an ALREADY-STRIPPED body. If a prior
# run died between the strip and the restore, the live function still lacks the
# tier FOR UPDATE — and without this assert the next run would snapshot that
# broken body as its "known-good" baseline, then faithfully restore it and print
# [12d-restore] ... byte-identical PASS. The md5 check would agree with itself
# and the suite would certify a corrupt money function. Refuse to run instead.
# (zuka-security S031 MED.)
#
# The assert matches the EXACT tier-lock anchor the strip below removes — NOT a
# bare `position('FOR UPDATE' …)`. That weaker form is VACUOUS here: this
# function holds TWO FOR UPDATE clauses (the ticket lock and the tier lock), so
# a body with its tier lock stripped still contains the string 'FOR UPDATE' and
# the check would pass on a corrupt body. (The old [12d-restore] check had
# exactly this flaw.) Anchor on the tier lock or the assert proves nothing.
PRE_HAS_LOCK=$(obs "SELECT position('WHERE gt.id = v_tier_id' || E'\n' || '               FOR UPDATE' in prosrc) > 0 FROM pg_proc WHERE oid='public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)'::regprocedure")
if [[ "$PRE_HAS_LOCK" != "t" ]]; then
  fail "[12d-pre] live confirm_ticket_payment is ALREADY stripped of its tier FOR UPDATE — refusing to snapshot a corrupt body as the restore baseline. A previous run likely died mid-teeth: re-apply the newest confirm_ticket_payment migration, then re-run."
  exit 1
fi

PRE_MD5=$(obs "SELECT md5(prosrc) FROM pg_proc WHERE oid='public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)'::regprocedure")
SNAP="$(mktemp)"
"${_PSQL_OBS[@]}" -tA -c "SELECT pg_get_functiondef('public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)'::regprocedure);" > "$SNAP"
printf '\n;\n' >> "$SNAP"

# Crash-safety: if this run dies between the strip and the restore, the live
# function would otherwise be left STRIPPED — the same live-DB corruption class
# this fix exists to eliminate, entering through a different door.
#
# CHAINED into the harness trap, not registered as a second one: bash REPLACES a
# trap for a given signal, it does not chain, so a bare `trap … EXIT` here would
# silently disable `harness_teardown; purge` (line 101) and leak this suite's
# committed fixtures into the dev DB after every run. Registered for INT/TERM as
# well, so a Ctrl-C between the strip and the restore cannot leave a money
# function stripped either. Follows the house pattern in this directory
# (cf. s018_03 `restore_trigger`, s018_08/09 `restore_policy`).
#
# The happy path rm's $SNAP after a verified restore, so on a clean run this is a
# no-op and only harness_teardown/purge do work.
restore_stripped_fn() {
  [[ -n "${SNAP:-}" && -f "$SNAP" ]] || return 0
  "${_PSQL_OBS[@]}" -f "$SNAP" >/dev/null 2>&1
  rm -f "$SNAP"
}
trap 'restore_stripped_fn; harness_teardown; purge' EXIT INT TERM

obs "DO \$\$
DECLARE v_def TEXT; v_new TEXT;
BEGIN
    SELECT pg_get_functiondef('public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)'::regprocedure) INTO v_def;
    v_new := replace(v_def,
        'WHERE gt.id = v_tier_id' || E'\n' || '               FOR UPDATE',
        'WHERE gt.id = v_tier_id');
    IF v_new = v_def THEN
        RAISE EXCEPTION 'teeth strip did not match the tier FOR UPDATE — refusing to run a vacuous teeth case';
    END IF;
    EXECUTE v_new;
END \$\$;" >/dev/null

s1 "BEGIN;"; s1 "$(rawwin_line)"
s2 "BEGIN;"; s2_async "$(recovery_line)"
# The stripped recovery no longer blocks at the DECISION point — it reads the
# stale tickets_sold=0, decides "room", and only its slot UPDATE queues on the
# row lock. Once the winner commits, it mis-issues.
# DETERMINISM (harness law — no timing luck): wait until s2 has actually
# QUEUED on the winner's row lock BEFORE committing. Without this barrier a
# fast s1_commit lands before s2's stale decision read, s2 then reads the
# committed sold=1 and correctly REFUND_QUEUEs — the teeth case degenerates
# into [12b] and fails "inconclusive" (the 2026-07-13 CI flake, run
# 29250859449). By the time s2 blocks, its stale read has already happened.
if wait_blocked_by 2 1; then
  s1_commit
  if poll_out 2 'RES='; then
    s2 "SELECT 'SOLD='||tickets_sold::text FROM public.gathering_tier WHERE id='$TIER';"
    if sx_out 2 | grep -q 'RES=ISSUED' && sx_out 2 | grep -q 'SOLD=2'; then
      pass "[12d] TEETH: without the tier FOR UPDATE the same race mis-resurrects — recovery returned ISSUED on a stale read and tickets_sold hit 2 past capacity 1. The lock is load-bearing."
    else fail "[12d] teeth inconclusive: $(sx_out 2 | grep -E 'RES=|SOLD=' | tail -2 | tr '\n' ' ')"; RC=1; fi
  else fail "[12d] stripped recovery never completed"; RC=1; fi
else fail "[12d] stripped recovery never queued on the winner's row lock"; RC=1; s1_rollback; fi
s2_rollback
reset_slot

# Restore the twin from the LIVE-function snapshot taken before the strip (NOT
# from a migration file — trap-9 corollary) and verify EXACT restoration by md5.
# md5 equality proves the whole body came back, not merely that 'FOR UPDATE'
# reappeared — the weaker substring check could not see a reverted migration.
"${_PSQL_OBS[@]}" -f "$SNAP" >/dev/null
POST_MD5=$(obs "SELECT md5(prosrc) FROM pg_proc WHERE oid='public.confirm_ticket_payment(TEXT,TEXT,TEXT,BIGINT,TEXT)'::regprocedure")
if [[ "$POST_MD5" == "$PRE_MD5" ]]; then
  rm -f "$SNAP"
  pass "[12d-restore] live confirm_ticket_payment restored EXACTLY from its pre-strip snapshot (md5 ${PRE_MD5:0:12}… — byte-identical, no migration reverted)"
else
  # Keep $SNAP and say where it is: it holds the only copy of the good body.
  fail "[12d-restore] RESTORATION FAILED — live md5 ${POST_MD5:0:12}… != pre-strip ${PRE_MD5:0:12}…. The live confirm_ticket_payment may still be STRIPPED. Good body preserved at: $SNAP  (psql -f it, or re-apply the newest confirm_ticket_payment migration)"
  RC=1
fi

exit $(( RC | _H_FAILED ))
