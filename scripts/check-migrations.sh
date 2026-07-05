#!/usr/bin/env bash
# ZUKA — shared enforcement checks for ADR-027.
# Single source of truth for the three checks; called by BOTH
# scripts/hooks/pre-commit (installed at .git/hooks/pre-commit) and the
# .github/workflows CI job. Do not duplicate this logic anywhere else.
#
# Usage:
#   scripts/check-migrations.sh            # CI mode: scan the whole tree
#   scripts/check-migrations.sh --staged   # pre-commit mode: staged files only
#
# Checks (see ADR-027 Decision §1):
#   (a) NOTICE-only test-sink check
#   (b) Untested-privileged-RPC check
#   (c) Dormant-collision check
#
# Exit 0 = all checks pass. Exit 1 = at least one check failed (message says which).

set -u
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$REPO_ROOT" || exit 1

MODE="full"
if [[ "${1:-}" == "--staged" ]]; then
  MODE="staged"
fi

fail_count=0

fail() {
  echo "FAIL: $*" >&2
  fail_count=$((fail_count + 1))
}

# Which migration files are in scope for this run.
if [[ "$MODE" == "staged" ]]; then
  mapfile -t MIGRATION_FILES < <(git diff --cached --name-only --diff-filter=ACM -- 'supabase/migrations/*.sql' 2>/dev/null)
else
  mapfile -t MIGRATION_FILES < <(find supabase/migrations -maxdepth 1 -name '*.sql' 2>/dev/null | sort)
fi

TEST_FILES=(supabase/tests/*.sql)

# ── (a) NOTICE-only test-sink check ─────────────────────────────────────────
# Convention (s004..s018): a failed assertion is ALWAYS `RAISE EXCEPTION
# '[FAIL]...'`. `RAISE NOTICE` is only ever used for [PASS]/[SETUP]. A
# '[FAIL]' marker on a RAISE NOTICE line means the assertion can never fail
# the suite — this is the exact bug that took S010->S017 (7 sessions) to
# retire project-wide (R005-F1 .. R010-F1).
check_notice_only_sinks() {
  local hits
  hits=$(grep -n "RAISE NOTICE" supabase/tests/*.sql 2>/dev/null | grep -i '\[FAIL\]')
  if [[ -n "$hits" ]]; then
    fail "NOTICE-only test sink(s) found — a '[FAIL]' marker must be RAISE EXCEPTION, never RAISE NOTICE:"
    echo "$hits" >&2
  fi
}

# ── (b) Untested-privileged-RPC check ───────────────────────────────────────
# Every SECURITY DEFINER function that is an independently-reachable RPC
# surface must be named in at least one test file. Two classes are exempt
# because they are NOT independently reachable regardless of test coverage:
#   - trigger functions (RETURNS trigger — Postgres refuses to call these
#     outside trigger context; PostgREST can't expose them either)
#   - internal helpers fully REVOKEd from PUBLIC, anon, AND authenticated
#     (e.g. _pin_throttle_assert/_pin_throttle_note_failure, S013) — callable
#     only via PERFORM from within another function's body, which is what
#     that OTHER function's test already exercises.
# Closes the class of bug behind the S004 PUBLIC-grant trap (a privileged RPC
# shipping with no test to catch a privilege regression).
is_fully_revoked_helper() {
  local name="$1"
  grep -qiE "REVOKE[[:space:]]+EXECUTE[[:space:]]+ON[[:space:]]+FUNCTION[[:space:]]+public\.${name}\(" supabase/migrations/*.sql 2>/dev/null \
    && grep -iE "REVOKE[[:space:]]+EXECUTE[[:space:]]+ON[[:space:]]+FUNCTION[[:space:]]+public\.${name}\(" supabase/migrations/*.sql 2>/dev/null \
       | grep -qi "anon" \
    && grep -iE "REVOKE[[:space:]]+EXECUTE[[:space:]]+ON[[:space:]]+FUNCTION[[:space:]]+public\.${name}\(" supabase/migrations/*.sql 2>/dev/null \
       | grep -qi "authenticated"
}

check_untested_privileged_rpcs() {
  local files=("supabase/migrations"/*.sql)
  [[ -e "${files[0]}" ]] || return 0

  local fn_name is_trigger_fn is_security_definer
  fn_name=""
  is_trigger_fn=0
  is_security_definer=0

  flush_fn() {
    if [[ -n "$fn_name" && "$is_security_definer" -eq 1 && "$is_trigger_fn" -eq 0 ]]; then
      if ! grep -qw "$fn_name" supabase/tests/*.sql 2>/dev/null; then
        if ! is_fully_revoked_helper "$fn_name"; then
          fail "SECURITY DEFINER function '$fn_name' has no test in supabase/tests/*.sql (and is not a fully-REVOKEd internal helper)"
        fi
      fi
    fi
    fn_name=""
    is_trigger_fn=0
    is_security_definer=0
  }

  while IFS= read -r line; do
    if [[ "$line" =~ CREATE\ (OR\ REPLACE\ )?FUNCTION\ public\.([a-zA-Z0-9_]+) ]]; then
      flush_fn
      fn_name="${BASH_REMATCH[2]}"
    elif [[ -n "$fn_name" ]]; then
      if [[ "$line" =~ RETURNS[[:space:]]+trigger ]]; then
        is_trigger_fn=1
      fi
      if [[ "$line" =~ SECURITY[[:space:]]+DEFINER ]]; then
        is_security_definer=1
      fi
      # A ';' at the start of a line loosely marks end-of-statement in this
      # codebase's formatting; not bulletproof, but good enough alongside the
      # next CREATE FUNCTION acting as the real flush trigger below.
    fi
  done < <(cat "${files[@]}")
  flush_fn
}

# ── (c) Dormant-collision check ─────────────────────────────────────────────
# Names below are the snake_case slugs of Appendix J's Dormant Capability
# Registry entries (docs/architecture/books-appendices/
# ZUKA_Appendix_J_Dormant_Capability_Registry.md). KEEP IN SYNC with that
# file — this list is intentionally explicit rather than parsed from markdown
# so a false negative here is visible and fixable, not silently stale.
DORMANT_SLUGS=(
  memory_historian family_historian community_historian relationship_historian
  legacy_historian personal_historian city_historian
  personal_twin family_twin community_twin gathering_twin opportunity_twin city_twin
  trust_agent opportunity_agent community_agent historian_agent tradition_agent
  community_copilot gathering_copilot
  semantic_enrichment_engine community_intelligence_layer opportunity_intelligence_layer
  community_genome digital_presence_graph knowledge_federation
  sponsorship_engine mentorship_engine scholarship_engine creator_economy_engine
  community_treasury community_wallet community_knowledge_layer community_app_store
  community_maturity_score
  anniversary_engine memory_federation tradition_detection memory_time_machine
  family_archive community_archive
  trust_os graph_topology_anomaly content_pattern_match collusion_detection
)

check_dormant_collisions() {
  [[ ${#MIGRATION_FILES[@]} -eq 0 ]] && return 0
  local f slug header has_citation
  for f in "${MIGRATION_FILES[@]}"; do
    [[ -f "$f" ]] || continue
    header=$(head -n 15 "$f")
    has_citation=0
    if grep -qE -- '--.*ADR-[0-9]+' <<<"$header"; then
      has_citation=1
    fi
    for slug in "${DORMANT_SLUGS[@]}"; do
      if grep -qiE "CREATE (OR REPLACE )?(TABLE|FUNCTION) public\.${slug}\b" "$f"; then
        if [[ "$has_citation" -eq 0 ]]; then
          fail "$f defines '${slug}' — this name matches Appendix J's Dormant Capability Registry. Cite the graduating ADR in the file header (e.g. '-- ADR-XXX: <capability> graduated') or rename."
        fi
      fi
    done
  done
}

check_notice_only_sinks
check_untested_privileged_rpcs
check_dormant_collisions

if [[ "$fail_count" -gt 0 ]]; then
  echo "" >&2
  echo "check-migrations.sh: $fail_count check(s) failed. See ADR-027." >&2
  exit 1
fi

echo "check-migrations.sh: all checks passed ($MODE mode)."
exit 0
