#!/usr/bin/env bash
# Test harness for the zuka orchestrator. No bats — plain bash asserts against a
# throwaway git-repo fixture. The real script derives ROOT from `git rev-parse`,
# so we run it from inside $FIX.
set -uo pipefail
REAL_ZUKA="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/zuka"
PASS=0; FAIL=0
_ok()  { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
_no()  { FAIL=$((FAIL+1)); printf '  FAIL %s\n     |%s\n' "$1" "${2:-}"; }

setup_fixture() {
  FIX="$(mktemp -d)"; export FIX
  ( cd "$FIX"
    git init -q; git config user.email t@t; git config user.name t
    mkdir -p docs/sessions/archive docs/session-reviews .claude/state
    : > docs/sessions/_REVIEW_TEMPLATE.md
    cat > docs/sessions/_BACKLOG.md <<'EOF'
# backlog
<!-- ZUKA-BACKLOG-TABLE -->
| slug | track | status | source | needs | unblocks | added | desc |
|------|-------|--------|--------|-------|----------|-------|------|
<!-- /ZUKA-BACKLOG-TABLE -->
## Promoted
<!-- ZUKA-PROMOTED-LOG -->
<!-- /ZUKA-PROMOTED-LOG -->
EOF
    cat > docs/sessions/_INDEX.md <<'EOF'
# index
| ID | Date | Slug | Status | Domain | Notes | Parent |
|----|------|------|--------|--------|-------|--------|
<!-- ZUKA-BUILD-ROWS-END -->
## R-series
| ID | Date | Session | Status | Verdict | Report |
|----|------|---------|--------|---------|--------|
<!-- ZUKA-REVIEW-ROWS-END -->
EOF
    cat > docs/sessions/_TEMPLATE.md <<'EOF'
---
session_id:    "{{session_id}}"
date:          "{{date}}"
slug:          "{{slug}}"
parent_session: "{{parent_session}}"
task_domain:   ""
status:        "DRAFT"
---
# {{session_id}} — {{slug}}

## 2 · THE ONE TASK (scope is sacred)

**Task title:** {{ONE-LINE TASK TITLE}}

**Why it matters / what it unblocks:** {{1–2 lines}}

**Exact scope (what "doing this task" means):**
{{bullet the concrete deliverable(s). Be specific enough that "done" is testable.}}

**Explicitly OUT of scope (do NOT touch this session):**
{{list adjacent things you must resist. Scope creep ends the chain's value.}}

**Relevant Bible volume(s) / ADRs:** {{e.g. Vol 14 Ticketing; ADR-015}}

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

- [ ] {{concrete outcome 1 — e.g. "migration applies cleanly"}}
- [ ] {{concrete outcome 2 — e.g. "the flows touched still pass"}}
EOF
    : > docs/sessions/NEXT.md
    : > docs/sessions/FLUTTER_NEXT.md
    : > docs/sessions/NEXT_DIRECTED.md
    git add -A; git commit -qm seed
    git branch -M main )
  cd "$FIX" || return 1
}

# ── Phase-2 helpers ──────────────────────────────────────────────────────────
make_mock_runner() {  # writes $FIX/mock_runner.sh; behavior driven by MOCK_* env
  mkdir -p "$FIX/mock"; export MOCK_DIR="$FIX/mock"
  cat > "$FIX/mock_runner.sh" <<'EOF'
#!/usr/bin/env bash
# args: <role> <id> <wt|root> <promptfile> <logfile|outfile> [model]
role="$1" id="$2" wt="$3" logf="$5" model="${6:-}"
mkdir -p "$MOCK_DIR"; echo "$role:$model" >> "$MOCK_DIR/calls.log"
case "$role" in
  build)
    echo built > "$wt/artifact.txt" ;;
  review)
    n=$(( $(cat "$MOCK_DIR/reviews" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$MOCK_DIR/reviews"
    v="${MOCK_VERDICT_1:-PASS}"; [ "$n" -ge 2 ] && v="${MOCK_VERDICT_2:-${MOCK_VERDICT_1:-PASS}}"
    mkdir -p "$wt/docs/session-reviews"
    { echo "# mock review $n"; echo "ZUKA-VERDICT: $v"
      [ -n "${MOCK_REVIEW_BODY:-}" ] && printf '%s\n' "$MOCK_REVIEW_BODY"; } > "$wt/docs/session-reviews/R$id.md"
    [ -n "${MOCK_REVIEW_STRAY:-}" ] && echo hacked > "$wt/$MOCK_REVIEW_STRAY" ;;
  remediate)
    echo remediated >> "$wt/artifact.txt" ;;
  spec)
    if [ -n "${MOCK_SPEC_GARBAGE:-}" ]; then echo "free-form prose, no blocks" > "$logf"
    else cat > "$logf" <<'SPEC'
<<<ZUKA:TITLE>>>
Wire the frobnicator RPC
<<<ZUKA:END>>>
<<<ZUKA:WHY>>>
Unblocks the ticketing flow end-to-end.
<<<ZUKA:END>>>
<<<ZUKA:TASK>>>
- add the rpc
- add its pgTAP suite
<<<ZUKA:END>>>
<<<ZUKA:OUT>>>
- no UI changes
<<<ZUKA:END>>>
<<<ZUKA:DOD>>>
- [ ] rpc exists and is REVOKEd from anon
- [ ] pgTAP suite green
<<<ZUKA:END>>>
<<<ZUKA:VOLS>>>
Vol 14; ADR-015
<<<ZUKA:END>>>
<<<ZUKA:DOMAIN>>>
ticketing
<<<ZUKA:END>>>
SPEC
    fi ;;
esac
exit 0
EOF
  chmod +x "$FIX/mock_runner.sh"
}

phase2_fixture() {  # fresh fixture wired for headless-loop tests
  setup_fixture
  make_mock_runner
  export ZUKA_RUNNER="$FIX/mock_runner.sh"
}

seed_run_pointer() {  # <id> <slug> <domain> [spec_state] [track] — a filled, runnable pointer
  local id="$1" sl="$2" dm="$3" st="${4:-approved}" track="${5:-}"
  # default the track from the id prefix (mirrors _track_of_id in zuka)
  if [ -z "$track" ]; then
    case "$id" in NDS[0-9]*) track=NDS ;; F[0-9]*) track=F ;; *) track=S ;; esac
  fi
  # same three-file mapping as pointer_for() in zuka
  local ptr
  case "$track" in
    S)   ptr="$FIX/docs/sessions/NEXT.md" ;;
    F)   ptr="$FIX/docs/sessions/FLUTTER_NEXT.md" ;;
    NDS) ptr="$FIX/docs/sessions/NEXT_DIRECTED.md" ;;
    *)   ptr="$FIX/docs/sessions/NEXT.md" ;;
  esac
  cat > "$ptr" <<EOF
---
session_id:    "$id"
date:          "2026-07-16"
slug:          "$sl"
task_domain:   "$dm"
spec_state:    "$st"
status:        "READY"
---
# $id — $sl
Do the one task.
EOF
}

state_get() { jq -r --arg k "$2" '.[$k] // ""' "$FIX/.claude/state/$1.json" 2>/dev/null; }
assert_state() {  # <id> <key> <expected>
  local got; got="$(state_get "$1" "$2")"
  if [ "$got" = "$3" ]; then _ok "state $1.$2=$3"; else _no "state $1.$2=$3 (got '$got')" "$OUT"; fi
}
phase2_reset_env() { unset ZUKA_RUNNER MOCK_DIR MOCK_REVIEW_STRAY MOCK_REVIEW_BODY MOCK_SPEC_GARBAGE MOCK_VERDICT_1 MOCK_VERDICT_2 2>/dev/null; }

zk() { OUT="$("$REAL_ZUKA" "$@" 2>&1)"; RC=$?; return 0; }

backlog_row() {  # pipe-delimited 8 fields
  local IFS='|'; read -r sl tr st so ne un ad de <<<"$1"
  local row="| $sl | $tr | $st | $so | $ne | $un | $ad | $de |"
  local f="$FIX/docs/sessions/_BACKLOG.md" tmp; tmp="$(mktemp)"
  awk -v row="$row" '/\/ZUKA-BACKLOG-TABLE/ && !i {print row; i=1} {print}' "$f" > "$tmp" && mv "$tmp" "$f"
}
index_done() {  # id|date|slug|domain
  local IFS='|'; read -r id dt sl dm <<<"$1"
  printf '| %s | %s | %s | DONE | %s | note | seed |\n' "$id" "$dt" "$sl" "$dm" \
    >> "$FIX/docs/sessions/_INDEX.md"
}
archive_session() { : > "$FIX/docs/sessions/archive/$1.md"; }

assert_contains()      { case "$OUT" in *"$1"*) _ok "contains: $1";; *) _no "contains: $1" "$OUT";; esac; }
assert_not_contains()  { case "$OUT" in *"$1"*) _no "absent: $1" "$OUT";; *) _ok "absent: $1";; esac; }
assert_file_contains() { if grep -qF -- "$2" "$1"; then _ok "file $1 ~ $2"; else _no "file $1 ~ $2" "$(cat "$1")"; fi; }
assert_file_not_contains() { if grep -qF -- "$2" "$1"; then _no "file $1 !~ $2" "$(cat "$1")"; else _ok "file $1 !~ $2"; fi; }
assert_rc()            { if [ "$RC" = "$1" ]; then _ok "rc=$1"; else _no "rc=$1 (got $RC)" "$OUT"; fi; }
report() { printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]; }
