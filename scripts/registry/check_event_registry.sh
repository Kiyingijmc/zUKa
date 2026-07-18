#!/usr/bin/env bash
# ZUKA — Event-registry completeness guard (S041).
#
# WHY: the append-only Event Store (ADR-015) is the source of truth, but the
# *catalog* of domain events lives in Bible-v4 markdown. Events are emitted in
# migration code; the two drift silently. RS034 caught two events emitted with
# no registry entry. This guard makes the catalog PROVABLY complete and keeps it
# that way: any future `event_type` emitted by a migration but absent from the
# Bible event registries FAILS CI.
#
# WHAT IT DOES:
#   1. Mechanically extracts every distinct event_type literal emitted by
#      `INSERT INTO public.domain_events (...)` across all migrations.
#   2. Self-checks coverage: the number of emission sites it parsed must equal
#      the number of INSERT sites — so a NEW emission FORM this script cannot
#      read fails loudly instead of silently under-counting.
#   3. Fails (exit 1) if any emitted event_type is not registered in any
#      Bible-v4 volume's event registry.
#
# It is a grep-diff guard, NOT a DB table / RPC / "registry engine" (that would
# fail ADR-027 §2a Rule-of-Three + the DRL floor). The registry is Bible
# markdown; this script is the mechanical diff.
#
# Usage:  bash scripts/registry/check_event_registry.sh
# Exit 0 = every emitted event is registered. Exit 1 = a gap (message says which).

set -uo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT" || exit 1

MIG_DIR="supabase/migrations"
BIBLE_DIR="docs/architecture/bible-v4"

# ---------------------------------------------------------------------------
# event_type is ALWAYS the 3rd column in `INSERT INTO public.domain_events`
# (column order is uniform across every emission site: aggregate_type,
# aggregate_id, event_type, event_version, ...), and event_version is ALWAYS an
# integer literal immediately after it. So the event_type slot is the token
# sitting immediately before that integer. Two emission forms exist:
#
#   A. a quoted literal          ...  'GatheringCreated', 1, ...
#   B. a CASE between literals    ...  CASE WHEN c THEN 'X' ELSE 'Y' END, 1, ...
#
# The `[A-Z][a-z]` head requires real PascalCase — this EXCLUDES the ALL-CAPS
# status literals ('ISSUED', 'PAID', 'CONFIRMED', 'MISMATCH', ...) that are NOT
# domain events. Form B is the one a hand-sweep misses: S041 found
# VendorCompanyLocked / VendorCompanyUnlocked emitted only via a CASE.
# ---------------------------------------------------------------------------

# Form A: quoted literal immediately before the integer version.
emitted_A="$(grep -rhaPzo "'[A-Z][a-z][A-Za-z0-9]+',[[:space:]]*[0-9]+" \
  "$MIG_DIR"/*.sql 2>/dev/null | tr '\0' '\n' \
  | grep -oaP "'[A-Z][a-z][A-Za-z0-9]+'" | tr -d "'")"

# Form B: CASE in the event_type slot (ends with `END, <int>`); every literal
# branch is a possible emitted event_type.
emitted_B="$(grep -rhaPzo ",[[:space:]]*CASE[[:space:]]+WHEN[\s\S]*?END,[[:space:]]*[0-9]+" \
  "$MIG_DIR"/*.sql 2>/dev/null | tr '\0' '\n' \
  | grep -oaP "'[A-Z][a-z][A-Za-z0-9]+'" | tr -d "'")"

EMITTED="$(printf '%s\n%s\n' "$emitted_A" "$emitted_B" | grep -v '^$' | sort -u)"

# ---------------------------------------------------------------------------
# Coverage self-check — the anti-rot teeth. Count emission SITES the extractor
# accounted for (Form-A literal matches + Form-B CASE blocks) and require it to
# equal the number of INSERT sites. If a future emission uses a form neither
# pattern reads, this trips — forcing the extractor to be updated rather than
# silently missing an event (the exact class of bug S041 was written to catch).
# ---------------------------------------------------------------------------
insert_count="$(grep -rhaP "INSERT INTO public\.domain_events" "$MIG_DIR"/*.sql 2>/dev/null | grep -c .)"

# Non-zero site floor — the anti-vacuous-pass teeth (RS041-A1). If NO emission
# sites are found, everything downstream is trivially zero: accounted (0) equals
# insert_count (0), the coverage self-check passes, and the guard would print
# "OK — all 0 ... registered" and exit 0 — a FALSE GREEN that silently disables
# the very guard this script exists to be. A repo that has emitted domain events
# for years cannot legitimately have zero sites; zero means MIG_DIR was renamed,
# emptied, or the glob broke. Treat it as a guard FAILURE, not a pass.
if [ "$insert_count" -eq 0 ]; then
  echo "REGISTRY GUARD FAIL — no 'INSERT INTO public.domain_events' emission sites found"
  echo "  in ${MIG_DIR}. The Event Store (ADR-015) has domain events; zero sites means"
  echo "  the migrations dir was moved/renamed/emptied or the file glob is broken."
  echo "  This is treated as a guard FAILURE (a vacuous zero-site run must not pass),"
  echo "  NOT the coverage mismatch above and NOT an 'all registered' OK."
  exit 1
fi

a_count="$(printf '%s\n' "$emitted_A" | grep -c .)"
b_count="$(grep -rhaPzo ",[[:space:]]*CASE[[:space:]]+WHEN[\s\S]*?END,[[:space:]]*[0-9]+" \
  "$MIG_DIR"/*.sql 2>/dev/null | tr '\0' '\n' | grep -ca 'CASE')"
accounted=$(( a_count + b_count ))

if [ "$accounted" -ne "$insert_count" ]; then
  echo "REGISTRY GUARD: EXTRACTOR COVERAGE MISMATCH"
  echo "  parsed $accounted event_type slot(s) from $insert_count INSERT site(s)."
  echo "  A domain_events emission uses a form this script does not recognise"
  echo "  (or a payload literal is over-matching). Update the extractor in"
  echo "  scripts/registry/check_event_registry.sh so coverage is exact again."
  exit 1
fi

# ---------------------------------------------------------------------------
# Diff: an event is REGISTERED if its name appears (as a whole token) in ANY
# canonical Bible-v4 volume. The registry is deliberately spread across volumes
# — Gathering* in Vol 13, Ticket*/Vendor* in Vol 14, Person*/Trust* in Vol 08 —
# so an OR across all volumes is the correct membership test. The word-boundary
# lookarounds stop a shorter name from matching inside a longer one
# (e.g. GatheringCreated must NOT be satisfied by CommunityGatheringCreated).
#
# The single-file mirror (ZukaBibleV4_Complete_SingleFile.md) is a DERIVED
# artifact that already lags the volumes; it is excluded so registration must
# live in a canonical volume, never only in the mirror.
# ---------------------------------------------------------------------------
BIBLE_EXCLUDE="ZukaBibleV4_Complete_SingleFile.md"
missing=""
while IFS= read -r evt; do
  [ -z "$evt" ] && continue
  if ! grep -rqaP --include='*.md' --exclude="$BIBLE_EXCLUDE" \
       "(?<![A-Za-z0-9])${evt}(?![A-Za-z0-9])" "$BIBLE_DIR" 2>/dev/null; then
    missing="${missing}${evt}"$'\n'
  fi
done <<EOF
$EMITTED
EOF

emitted_n="$(printf '%s\n' "$EMITTED" | grep -c .)"

if [ -n "$missing" ]; then
  echo "REGISTRY GUARD FAIL — emitted domain event(s) NOT in any Bible-v4 event registry:"
  printf '%s' "$missing" | grep -v '^$' | sed 's/^/  - /'
  echo
  echo "Register each in the appropriate volume's event-registry chapter:"
  echo "  Vol 08 (Identity) · Vol 13 (Gatherings) · Vol 14 (Ticketing & Commerce)."
  echo "An unregistered event is an undocumented contract (ADR-015)."
  exit 1
fi

echo "REGISTRY GUARD OK — all ${emitted_n} emitted domain event(s) are registered (${insert_count} emission sites)."
exit 0
