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
#
# EXTRACTION IS SCOPED TO THE STATEMENT, NOT THE FILE. The original version
# swept whole migration files, so ANY `'Pascalword', <int>` anywhere in a
# migration was read as an emitted event. 20260725100000_tier_class_lookup.sql
# seeds display labels — ('ordinary','Ordinary',10), ('table','Table',30), ... —
# which structurally mimic an event slot: they inflated the count by 3 and would
# have been reported as unregistered "events" named Ordinary and Table. Reading
# only the text between `INSERT INTO public.domain_events` and its terminating
# `;` removes that entire false-positive class at the source.
#
# Match counting uses NUL boundaries (`tr -cd '\0' | wc -c`), never line counts:
# a Form-A match spans a newline whenever the literal and its version integer
# sit on separate lines (the common formatting), so counting lines reports one
# slot as two.
# ---------------------------------------------------------------------------

SLOT_A="'[A-Z][a-z][A-Za-z0-9]+',[[:space:]]*[0-9]+"
SLOT_B="CASE[[:space:]]+WHEN[\s\S]*?END,[[:space:]]*[0-9]+"

# Raw site count — every line that OPENS an emission. Cross-checked below
# against the number of statements the extractor actually bounded, so an
# emission it cannot delimit (e.g. a missing terminating `;`) fails loudly
# instead of silently vanishing from the sweep.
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

# ---------------------------------------------------------------------------
# Per-statement extraction + coverage self-check — the anti-rot teeth.
#
# Every emission statement must yield EXACTLY ONE event_type slot: either one
# Form-A literal or one Form-B CASE block. This is strictly stronger than the
# previous whole-file tally, which compared only totals and so could cancel a
# miss against an over-match and still call itself exact.
# ---------------------------------------------------------------------------
emitted_raw=""
stmt_count=0
bad_slots=""

for f in "$MIG_DIR"/*.sql; do
  while IFS= read -r -d '' stmt; do
    stmt_count=$(( stmt_count + 1 ))
    a_slots="$(printf '%s' "$stmt" | grep -oaPz "$SLOT_A" 2>/dev/null | tr -cd '\0' | wc -c)"
    b_slots="$(printf '%s' "$stmt" | grep -oaPz "$SLOT_B" 2>/dev/null | tr -cd '\0' | wc -c)"
    if [ $(( a_slots + b_slots )) -ne 1 ]; then
      bad_slots="${bad_slots}  ${f}: ${a_slots} literal + ${b_slots} CASE slot(s), expected exactly 1"$'\n'
      continue
    fi
    emitted_raw="${emitted_raw}$(printf '%s' "$stmt" \
      | grep -oaPz "$SLOT_A|$SLOT_B" 2>/dev/null | tr '\0' '\n' \
      | grep -oaP "'[A-Z][a-z][A-Za-z0-9]+'" | tr -d "'")"$'\n'
  done < <(grep -haPzo "INSERT INTO public\.domain_events[\s\S]*?;" "$f" 2>/dev/null)
done

if [ -n "$bad_slots" ]; then
  echo "REGISTRY GUARD: EXTRACTOR COVERAGE MISMATCH"
  echo "  emission statement(s) did not yield exactly one event_type slot:"
  printf '%s' "$bad_slots"
  echo "  A domain_events emission uses a form this script does not recognise,"
  echo "  or a literal inside the statement is over-matching. Update the"
  echo "  extractor in scripts/registry/check_event_registry.sh."
  exit 1
fi

if [ "$stmt_count" -ne "$insert_count" ]; then
  echo "REGISTRY GUARD: EXTRACTOR COVERAGE MISMATCH"
  echo "  bounded $stmt_count statement(s) from $insert_count INSERT site(s)."
  echo "  An emission could not be delimited (a missing terminating ';' after"
  echo "  'INSERT INTO public.domain_events' is the usual cause). Update the"
  echo "  extractor in scripts/registry/check_event_registry.sh."
  exit 1
fi

EMITTED="$(printf '%s\n' "$emitted_raw" | grep -v '^$' | sort -u)"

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
