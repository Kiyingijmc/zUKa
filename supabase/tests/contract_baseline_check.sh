#!/usr/bin/env bash
# Client-contract drift check (ADR-039 §4).
#
#   bash supabase/tests/contract_baseline_check.sh
#
# Compares the live client-reachable surface against the committed baseline and
# FAILS on drift. This is the PREVENTIVE half of ORR §2.1: slice 1 reports an
# out-of-date client honestly at runtime; this stops the breaking change landing
# in the first place.
#
# WHAT COUNTS AS BREAKING (ADR-039 §2). The check reports every difference; the
# reviewer classifies. Removals and narrowings are breaking. Additions are not,
# provided new parameters are appended WITH DEFAULTS.
#
#   REMOVED      a function the shipped client can call is gone or renamed
#   ARITY/TYPE   identity arguments changed — note this is exactly the case that
#                does NOT error in Postgres: CREATE OR REPLACE at a different
#                arity creates an OVERLOAD, leaving the original live and
#                granted. Two such errors occurred while building slice 1
#                (324eda0), caught only by reading live pg_proc.
#   GRANT LOST   anon/authenticated EXECUTE revoked — the shipped client gets
#                42501, which the Flutter error map renders as the generic
#                "Something went wrong", indistinguishable from a real bug.
#   RETURN       return signature changed — a dropped column breaks a client
#                that reads it.
#
# EXIT: 0 clean · 1 drift · 2 cannot check (missing baseline / incomplete DB)
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASELINE="$HERE/contract_baseline.txt"

if [ ! -f "$BASELINE" ]; then
  echo "CANNOT CHECK: no committed baseline at $BASELINE"
  echo
  echo "Generate one FROM A CLEAN, COMPLETE APPLY (never a half-migrated dev DB):"
  echo "    bash $HERE/contract_baseline_generate.sh > $BASELINE"
  echo
  echo "The generator refuses to run on an incomplete database — it checks for"
  echo "public.gathering_detail, whose migration sits after the storage.buckets"
  echo "halt point. See ADR-039 §4."
  exit 2
fi

live="$(bash "$HERE/contract_baseline_generate.sh")" || {
  echo "CANNOT CHECK: baseline generation refused (see message above)."
  exit 2
}

if diff_out=$(diff <(sort "$BASELINE") <(printf '%s\n' "$live" | sort)); then
  n=$(wc -l < "$BASELINE")
  echo "[PASS] client contract unchanged — $n surfaces match the baseline"
  exit 0
fi

echo "[FAIL] CLIENT CONTRACT DRIFT — the surface a shipped app can reach changed."
echo
echo "  < committed baseline (what installed apps expect)"
echo "  > live database       (what this branch produces)"
echo
printf '%s\n' "$diff_out"
echo
echo "A '<' line with no matching '>' means a surface installed apps rely on is"
echo "GONE or CHANGED. You cannot force-update a phone in Kampala, so this breaks"
echo "real users until they update — and migrations are forward-only, so there is"
echo "no server-side retreat."
echo
echo "If the change is genuinely necessary, ADR-039 §3 applies: bump"
echo "kZukaContractVersion, dual-publish old and new for one release cycle, and"
echo "only raise client_contract_policy.min_contract once a header-sending build"
echo "is observed to be widely installed. NEVER bump the contract and the floor"
echo "in the same change."
echo
echo "If the change is purely additive, regenerate the baseline and say so in the"
echo "commit — do not regenerate silently."
exit 1
