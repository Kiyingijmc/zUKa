#!/usr/bin/env bash
# ZUKA — LDS register completeness + fail-closed guard (LDS Session 1).
#
# WHY: the Legal Document System register (docs/legal/lds/LDS_REGISTER.md) governs
# every legal instrument ZUKA issues. The spec's section 9 invariants must hold
# mechanically, or a launch-blocking gap (an uncovered matter, an uncleared document
# leaking into the manifest, an unresolved placeholder) ships silently. This is a
# grep/awk diff guard, NOT a table/engine (ADR-027 Rule-of-Three + DRL floor), exactly
# like scripts/registry/check_event_registry.sh.
#
# Usage: bash scripts/registry/check_lds_register.sh [REGISTER] [MATTERS] [MANIFEST]
# Exit 0 = all invariants hold. Exit 1 = a violation (message says which).
set -uo pipefail
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT" || exit 1

REGISTER="${1:-docs/legal/lds/LDS_REGISTER.md}"
MATTERS="${2:-docs/legal/lds/DOCUMENT_SHAPED_MATTERS.txt}"
MANIFEST="${3:-docs/legal/lds/manifest/legal_manifest.json}"

fail() { echo "LDS-GUARD FAIL: $*" >&2; exit 1; }
[ -f "$REGISTER" ] || fail "register not found: $REGISTER"

# Extract the machine block between ```lds-register and the next ```
block="$(awk '/^```lds-register$/{f=1;next} /^```$/{if(f){f=0}} f' "$REGISTER")"
[ -n "$block" ] || fail "no lds-register block in $REGISTER"

# Drop comments (# ...) and blank lines
rows="$(printf '%s\n' "$block" | grep -vE '^[[:space:]]*#' | grep -vE '^[[:space:]]*$')"
[ -n "$rows" ] || fail "register block is empty"

# Self-check: every row is exactly 8 pipe-fields (a malformed row fails loudly)
bad_arity="$(printf '%s\n' "$rows" | awk -F'|' 'NF!=8{print NR": "$0}')"
[ -z "$bad_arity" ] || fail "row(s) not 8 fields:
$bad_arity"

# Invariant 1: id uniqueness
dupes="$(printf '%s\n' "$rows" | awk -F'|' '{gsub(/[[:space:]]/,"",$1); print $1}' | sort | uniq -d)"
[ -z "$dupes" ] || fail "duplicate lds_id: $dupes"

# Per-row invariants
printf '%s\n' "$rows" | while IFS='|' read -r id aud status trig cstat reqacc matters body; do
  id="${id//[[:space:]]/}"; status="${status//[[:space:]]/}"; cstat="${cstat//[[:space:]]/}"
  reqacc="${reqacc//[[:space:]]/}"; trig="$(echo "$trig" | sed -E 's/^ +| +$//g')"
  matters="${matters//[[:space:]]/}"; body="$(echo "$body" | sed -E 's/^ +| +$//g')"

  # Invariant 2: back-reference (>=1 cl matter)
  { [ -n "$matters" ] && [ "$matters" != "-" ]; } || fail "$id: no cl_matters"
  # Invariant 3: vocab
  case "$status" in NOW|TRIGGERED|DORMANT|TRACK|ACT) ;; *) fail "$id: bad status '$status'";; esac
  case "$cstat" in DRAFT|WITH-COUNSEL|INTERIM|CLEARED|SUPERSEDED) ;; *) fail "$id: bad counsel_status '$cstat'";; esac
  # Invariant 4: TRIGGERED => a trigger
  if [ "$status" = "TRIGGERED" ] && { [ -z "$trig" ] || [ "$trig" = "-" ]; }; then
    fail "$id: TRIGGERED without a trigger"
  fi
  # Invariant 5: DORMANT => no drafted body
  if [ "$status" = "DORMANT" ] && [ "$body" != "-" ]; then
    fail "$id: DORMANT must not have a drafted body ($body)"
  fi
  # Invariant 6: INTERIM may never require acceptance
  if [ "$cstat" = "INTERIM" ] && [ "$reqacc" = "true" ]; then
    fail "$id: INTERIM may never requires_acceptance"
  fi
  # Invariant 7: CLEARED => body exists, no placeholder, present in manifest
  if [ "$cstat" = "CLEARED" ]; then
    { [ "$body" != "-" ] && [ -f "$body" ]; } || fail "$id: CLEARED but body missing"
    grep -q '\[\[' "$body" && fail "$id: CLEARED body has unresolved [[placeholder]]"
    grep -q "\"$id\"" "$MANIFEST" 2>/dev/null || fail "$id: CLEARED but absent from manifest"
  fi
done || exit 1

# Invariant 8: coverage — every document-shaped matter is referenced by >=1 row
if [ -f "$MATTERS" ] && [ -s "$MATTERS" ]; then
  all_matters="$(printf '%s\n' "$rows" | awk -F'|' '{print $7}' | tr ',' '\n' | tr -d '[:blank:]' | sort -u)"
  while IFS= read -r m; do
    m="${m//[[:space:]]/}"
    [ -z "$m" ] && continue
    case "$m" in \#*) continue;; esac
    printf '%s\n' "$all_matters" | grep -qx "$m" || fail "coverage: matter $m has no instrument"
  done < "$MATTERS"
fi

# Invariant 9: manifest purity — every manifest id is a CLEARED row
if [ -f "$MANIFEST" ]; then
  cleared="$(printf '%s\n' "$rows" | awk -F'|' '{gsub(/[[:space:]]/,"",$1);gsub(/[[:space:]]/,"",$5); if($5=="CLEARED")print $1}')"
  man_ids="$(grep -oE '"LDS-[A-Z0-9-]+"' "$MANIFEST" 2>/dev/null | tr -d '"' | sort -u)"
  while IFS= read -r mid; do
    [ -z "$mid" ] && continue
    printf '%s\n' "$cleared" | grep -qx "$mid" || fail "manifest holds non-CLEARED id: $mid"
  done <<< "$man_ids"
fi

echo "LDS-GUARD OK: $(printf '%s\n' "$rows" | wc -l | tr -d ' ') rows; all invariants hold."
