#!/usr/bin/env bash
# =====================================================================
# ZUKA — master DB test runner  (RS021-F1)
# =====================================================================
# Runs EVERY database test suite in one pass and prints one pass/fail table:
#   1. the single-transaction .sql suites (s004..s018) via psql (each is
#      `\set ON_ERROR_STOP on` + BEGIN..ROLLBACK, so a RAISE EXCEPTION aborts
#      that suite non-zero and persists no data);
#   2. the two-session bash concurrency suite (s018_concurrency/run_all.sh),
#      which a single psql transaction cannot express.
#
# WHY THIS EXISTS (RS021-F1 / RS021-F3 / RS022-F4)
#   Before this, the .sql suites and the bash concurrency suite were each run
#   ad-hoc, with NO single path invoking both. A suite that no standing path
#   runs silently rots — and the concurrency harness exists precisely to be
#   reused before the next lock/money session (S025 order-fee accrual). This is
#   the one command that runs the whole thing. Wire it into any pre-ship / CI.
#   (Provenance + the s018 naming collision are documented in README.md.)
#
#   bash supabase/tests/run_all_tests.sh
#
# Requires the local DB up with all migrations applied. WSL2 watch-out: the
# supabase CLI shim is broken here — psql-direct at 127.0.0.1:54322. Gated on
# reachability FIRST (R017-F2: a non-zero exit on an UNREACHABLE db is a DB
# problem, not a code regression — exit 2, distinct from a real failure's 1).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PGHOST="${PGHOST:-127.0.0.1}"; PGPORT="${PGPORT:-54322}"
PGUSER="${PGUSER:-postgres}"; export PGPASSWORD="${PGPASSWORD:-postgres}"
PSQL=(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres -v ON_ERROR_STOP=1)

# --- DB reachability gate (R017-F2) ----------------------------------
if ! "${PSQL[@]}" -tAc 'SELECT 1' >/dev/null 2>&1; then
  echo "DB DOWN at ${PGHOST}:${PGPORT} — start it first" >&2
  echo "  (WSL2: supabase start --ignore-health-check). An unreachable DB is a" >&2
  echo "  DB problem, not a test regression — R017-F2." >&2
  exit 2
fi

fails=0; rows=""

# --- 1. single-transaction .sql suites (s004..s018 + f0NN client-track
#        verify suites, e.g. f006 skip-default-tier claimability) ------
for f in $(ls "$HERE"/s0*.sql "$HERE"/f0*.sql 2>/dev/null | sort); do
  b=$(basename "$f")
  if out=$("${PSQL[@]}" -f "$f" 2>&1); then
    # Count both assertion-tag dialects: the older `[PASS]` and the newer
    # `[N] PASS` (s023+) — a line carries exactly one, so no double count.
    n=$(grep -ciE '\[pass\]|\] +pass' <<<"$out" || true)
    rows+=$(printf '  %-46s %-9s %3s assertions\n' "$b" "PASS" "$n")$'\n'
  else
    fails=$((fails+1))
    rows+=$(printf '  %-46s %-9s\n' "$b" "FAIL")$'\n'
    echo "----- $b FAILED -----"
    grep -iE '\[fail\]|ERROR|psql:.*:[0-9]+:' <<<"$out" | head -20
    echo "---------------------"
  fi
done

# --- 2. two-session bash concurrency suite ---------------------------
cb="s018_concurrency/run_all.sh"
# WALL-CLOCK BUDGET. This was 320s, which could not cover the suite it wraps:
# run_all.sh runs 20 proofs at up to ZUKA_S018_TIMEOUT (default 150s) EACH. A
# healthy run takes ~300s, so 320s left essentially zero headroom and any
# slowdown turned a green suite red. Budget for real variance instead; the cap
# exists to stop a wedged run hanging CI forever, not to police performance.
s018_budget="${ZUKA_S018_SUITE_TIMEOUT:-1800}"
out=$(timeout "$s018_budget" bash "$HERE/s018_concurrency/run_all.sh" 2>&1); s018_rc=$?
# Count proof rows by shape ("PASS  <n> assertions"), not by a label prefix —
# the F003 register_person race row starts with F0, not S0, and was miscounted.
n=$(grep -cE 'PASS[[:space:]]+[0-9]+ assertions' <<<"$out" || true)
case $s018_rc in
  0) rows+=$(printf '  %-46s %-9s %3s proofs\n' "$cb" "PASS" "$n")$'\n' ;;
  124)
     # Distinguished from FAIL deliberately. A timeout previously rendered
     # identically to an assertion failure AND printed an empty tail (run_all.sh
     # buffers its table to the end), so a hung run looked like a broken proof.
     fails=$((fails+1))
     rows+=$(printf '  %-46s %-9s %3s proofs before cutoff\n' "$cb" "TIMEOUT" "$n")$'\n'
     echo "----- $cb TIMED OUT after ${s018_budget}s -----"
     echo "This is a wall-clock cutoff, NOT a failed assertion. Before suspecting"
     echo "the code under test, check whether the database is wedged — a Realtime"
     echo "NOTIFY-queue pile-up blocks every COMMIT and stalls this suite:"
     echo "    SELECT count(*) FROM pg_locks WHERE NOT granted;"
     echo "    SELECT pid, state, left(query,60), pg_blocking_pids(pid)"
     echo "      FROM pg_stat_activity WHERE cardinality(pg_blocking_pids(pid)) > 0;"
     echo "Raise the budget with ZUKA_S018_SUITE_TIMEOUT if the host is just slow."
     tail -25 <<<"$out"; echo "----------------------" ;;
  *) fails=$((fails+1))
     rows+=$(printf '  %-46s %-9s %3s proofs\n' "$cb" "FAIL" "$n")$'\n'
     echo "----- $cb FAILED (rc=$s018_rc) -----"; tail -25 <<<"$out"; echo "----------------------" ;;
esac

# --- 3. client-contract baseline check (ADR-039 §4) ------------------
# Registered EXPLICITLY: section 1 globs *.sql only, so a .sh suite is invisible
# to it. Exit 2 ("cannot check" — no baseline, or an incomplete apply the
# generator refused) is NOT a pass; it is reported distinctly from exit 1
# (real drift) so a red row is never misread as a broken contract.
ccb="contract_baseline_check.sh"
ccb_out=$(timeout 120 bash "$HERE/contract_baseline_check.sh" 2>&1); ccb_rc=$?
case $ccb_rc in
  0) n=$(wc -l < "$HERE/contract_baseline.txt")
     rows+=$(printf '  %-46s %-9s %3s surfaces\n' "$ccb" "PASS" "$n")$'\n' ;;
  2) fails=$((fails+1))
     rows+=$(printf '  %-46s %-9s\n' "$ccb" "NOCHECK")$'\n'
     echo "----- $ccb COULD NOT RUN -----"; printf '%s\n' "$ccb_out" | head -12
     echo "------------------------------" ;;
  *) fails=$((fails+1))
     rows+=$(printf '  %-46s %-9s\n' "$ccb" "DRIFT")$'\n'
     echo "----- $ccb DRIFT -----"; printf '%s\n' "$ccb_out" | head -40
     echo "----------------------" ;;
esac

echo
echo "===================== ZUKA test sweep ====================="
printf '%s' "$rows"
echo "==========================================================="
if [[ $fails -eq 0 ]]; then
  echo "ALL SUITES GREEN"
  exit 0
else
  echo "$fails suite(s) FAILED"
  exit 1
fi
