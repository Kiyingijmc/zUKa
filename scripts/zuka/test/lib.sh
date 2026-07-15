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
<!-- ZUKA-INDEX-BUILD -->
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
EOF
    : > docs/sessions/NEXT.md
    : > docs/sessions/FLUTTER_NEXT.md
    : > docs/sessions/NEXT_DIRECTED.md
    git add -A; git commit -qm seed )
  cd "$FIX" || return 1
}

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
