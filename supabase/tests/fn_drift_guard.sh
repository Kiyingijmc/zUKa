#!/usr/bin/env bash
# =====================================================================
# fn_drift_guard.sh — standing drift assert (RS031 innovation #1; S032 Q6)
# =====================================================================
# WHY: S031 found s018_12 restoring a stripped confirm_ticket_payment from a
# HARD-CODED historical migration file, silently REVERTING the newest migration
# of a money function in the LIVE db on every run — a green suite destroying the
# thing it proved. It was caught only because a security gate hashed prosrc on a
# hunch. This guard makes that failure LOUD and AUTOMATIC:
#
#   snapshot  — right after a clean apply (supabase db reset), record md5(prosrc)
#               of every public plpgsql/sql function. This is the correct state:
#               a clean apply IS the newest migration set, so live == migrations.
#   check     — after the whole test sweep (incl. the concurrency harness that
#               strips-and-restores functions), assert NOTHING drifted. A test
#               that mutates a function and fails to restore it — the exact
#               s018_12 class — leaves a different md5 and this goes RED.
#
# No hand-maintained hashes: the baseline is derived from the clean apply, so it
# never needs updating per migration. Generalises beyond confirm_ticket_payment
# to every function a test or concurrent session can mutate.
#
# Usage:
#   fn_drift_guard.sh snapshot <baseline_file>
#   fn_drift_guard.sh check    <baseline_file>
# =====================================================================
set -uo pipefail

MODE="${1:-}"
BASELINE="${2:-}"
PGHOST="${PGHOST:-127.0.0.1}"; PGPORT="${PGPORT:-54322}"
PGUSER="${PGUSER:-postgres}"; export PGPASSWORD="${PGPASSWORD:-postgres}"
PSQL=(psql -h "$PGHOST" -p "$PGPORT" -U "$PGUSER" -d postgres -tA -v ON_ERROR_STOP=1)

if [[ -z "$MODE" || -z "$BASELINE" ]]; then
  echo "usage: $0 {snapshot|check} <baseline_file>" >&2; exit 64
fi

# Every public plpgsql/sql function fingerprinted by body AND posture, stable
# order. (C/internal extension functions are excluded — no editable body.)
# The fingerprint is deliberately NOT md5(prosrc) alone: a drift that flipped
# SECURITY DEFINER→INVOKER, changed search_path, or altered the grants while
# keeping an identical body would be invisible to a body-only hash — and on a
# money function that is exactly the posture drift worth catching loud
# (zuka-security S032 LOW). So it also pins prosecdef (SECURITY DEFINER),
# proconfig (SET search_path=…), and proacl (the effective grants).
SNAP_SQL="SELECT p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ') = '
              || md5(p.prosrc)
              || ' secdef=' || p.prosecdef
              || ' cfg='    || COALESCE(array_to_string(p.proconfig, ','), '')
              || ' acl='    || COALESCE(array_to_string(p.proacl::text[], ','), '(owner-default)')
            FROM pg_proc p
            JOIN pg_namespace n ON n.oid = p.pronamespace
            JOIN pg_language  l ON l.oid = p.prolang
           WHERE n.nspname = 'public'
             AND l.lanname IN ('plpgsql', 'sql')
           ORDER BY 1;"

dump() { "${PSQL[@]}" -c "$SNAP_SQL"; }

case "$MODE" in
  snapshot)
    if ! dump > "$BASELINE"; then
      echo "fn_drift_guard: snapshot query failed (db unreachable?)" >&2; exit 2
    fi
    echo "fn_drift_guard: snapshot of $(wc -l < "$BASELINE") functions → $BASELINE"
    ;;
  check)
    if [[ ! -s "$BASELINE" ]]; then
      echo "fn_drift_guard: baseline $BASELINE missing/empty — run snapshot after 'db reset' first" >&2
      exit 2
    fi
    CURRENT="$(mktemp)"
    if ! dump > "$CURRENT"; then
      echo "fn_drift_guard: check query failed (db unreachable?)" >&2; rm -f "$CURRENT"; exit 2
    fi
    if diff -u "$BASELINE" "$CURRENT" > /dev/null; then
      echo "fn_drift_guard: PASS — no function drifted from the clean-apply baseline ($(wc -l < "$BASELINE") functions)"
      rm -f "$CURRENT"; exit 0
    fi
    echo "fn_drift_guard: FAIL — a function's live body drifted from the clean-apply baseline." >&2
    echo "This is the s018_12 class: a test or session mutated a function and did NOT restore it," >&2
    echo "leaving the LIVE db out of sync with the newest migration. Drifted functions (- baseline / + now):" >&2
    diff -u "$BASELINE" "$CURRENT" | grep -E '^[+-][a-z]' >&2
    rm -f "$CURRENT"
    exit 1
    ;;
  *)
    echo "usage: $0 {snapshot|check} <baseline_file>" >&2; exit 64
    ;;
esac
