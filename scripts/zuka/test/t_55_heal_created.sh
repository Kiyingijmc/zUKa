# t_55_heal_created — _heal_supabase_db must recover a `Created` container and, when it
# cannot recover at all, FAIL LOUDLY instead of returning 0.
#
# Regression: backlog `orchestrator-heal-misses-the-created-container` (2026-08-07).
# The old implementation filtered `status=exited` only. A `supabase db reset` killed by its
# own deadline (rc=124, at "Recreating database…") leaves the container in `Created` — built,
# never started — so the filter matched nothing, heal printed "nothing to heal", returned 0,
# and `_run_tests` recorded a bare SKIP while Postgres stayed DOWN.
#
# docker + psql are MOCKED here: the failure this guards is a Docker-daemon state, and a test
# that needed a real wedged daemon could never run. The mocks are driven by MOCK_* env vars.

_heal_fixture() {                       # fresh mock bin dir on PATH, per case
  HEALFIX="$(mktemp -d)"; mkdir -p "$HEALFIX/bin"
  cat > "$HEALFIX/bin/psql" <<'EOF'
#!/usr/bin/env bash
# reachable when MOCK_PSQL_OK=1, or when MOCK_PSQL_AFTER_START=1 and a start has happened
[ "${MOCK_PSQL_OK:-0}" = 1 ] && exit 0
[ "${MOCK_PSQL_AFTER_START:-0}" = 1 ] && [ -f "$MOCK_MARK/started" ] && exit 0
exit 1
EOF
  # The docker mock HONOURS --filter status=… and --format. That fidelity is the whole
  # point: a mock that ignores them lets the OLD `status=exited`-only implementation pass
  # case [2] by accident, and the regression test would be decorative.
  cat > "$HEALFIX/bin/docker" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  start) echo "$2" > "$MOCK_MARK/started"; exit "${MOCK_DOCKER_START_RC:-0}" ;;
  ps) : ;;
  *) exit 0 ;;
esac
shift
want=""; fmt=""
while [ $# -gt 0 ]; do
  case "$1" in
    --filter) case "$2" in status=*) want="$want ${2#status=}" ;; esac; shift 2 ;;
    --format) fmt="$2"; shift 2 ;;
    *) shift ;;
  esac
done
printf '%b' "${MOCK_DOCKER_PS:-}" | while IFS="$(printf '\t')" read -r st nm; do
  [ -n "${nm:-}" ] || continue
  if [ -n "$want" ]; then                      # docker filters on container STATE
    state="$(printf '%s' "$st" | awk '{print tolower($1)}')"
    [ "$state" = "up" ] && state="running"
    m=0; for w in $want; do [ "$w" = "$state" ] && m=1; done
    [ "$m" = 1 ] || continue
  fi
  case "$fmt" in
    *'{{.Status}}'*'{{.Names}}'*) printf '%s\t%s\n' "$st" "$nm" ;;
    *'{{.Names}}'*)               printf '%s\n' "$nm" ;;
    *'{{.Status}}'*)              printf '%s\n' "$st" ;;
    *)                            printf '%s\n' "$nm" ;;
  esac
done
exit 0
EOF
  chmod +x "$HEALFIX/bin/psql" "$HEALFIX/bin/docker"
  export MOCK_MARK="$HEALFIX"; export PATH="$HEALFIX/bin:$PATH"
  # bind the test to the REAL source: extract the function as it actually ships
  sed -n '/^_heal_supabase_db()/,/^}/p' "$REAL_ZUKA" > "$HEALFIX/fn.sh"
  . "$HEALFIX/fn.sh"
}
_heal_teardown() {
  PATH="${PATH#$HEALFIX/bin:}"
  unset MOCK_PSQL_OK MOCK_PSQL_AFTER_START MOCK_DOCKER_PS MOCK_DOCKER_START_RC MOCK_MARK
  rm -rf "$HEALFIX"
}
_heal_call() { HEAL_OUT="$(_heal_supabase_db 2>&1)"; HEAL_RC=$?; }

# ── [1] nothing to do: the DB answers ───────────────────────────────────────
_heal_fixture
export MOCK_PSQL_OK=1 MOCK_DOCKER_PS='Up 5 days (healthy)\tsupabase_db_zuka\n'
_heal_call
[ "$HEAL_RC" = 0 ] && _ok "heal[1] reachable DB → rc=0" || _no "heal[1] reachable DB → rc=0" "$HEAL_OUT"
[ -z "$HEAL_OUT" ] && _ok "heal[1] reachable DB → silent" || _no "heal[1] reachable DB → silent" "$HEAL_OUT"
_heal_teardown

# ── [2] THE REGRESSION: container left `Created`, start works ───────────────
_heal_fixture
export MOCK_PSQL_OK=0 MOCK_PSQL_AFTER_START=1 MOCK_DOCKER_PS='Created\tsupabase_db_zuka\n' MOCK_DOCKER_START_RC=0
_heal_call
[ "$HEAL_RC" = 0 ] && _ok "heal[2] Created container → healed, rc=0" || _no "heal[2] Created container → healed, rc=0" "$HEAL_OUT"
[ -f "$MOCK_MARK/started" ] && _ok "heal[2] docker start was actually called" || _no "heal[2] docker start was actually called" "$HEAL_OUT"
case "$HEAL_OUT" in *"back up"*) _ok "heal[2] reports recovery";; *) _no "heal[2] reports recovery" "$HEAL_OUT";; esac
_heal_teardown

# ── [3] same, but `Exited` — the state the ORIGINAL code handled, still works ─
_heal_fixture
export MOCK_PSQL_OK=0 MOCK_PSQL_AFTER_START=1 MOCK_DOCKER_PS='Exited (1) 2 minutes ago\tsupabase_db_zuka\n' MOCK_DOCKER_START_RC=0
_heal_call
[ "$HEAL_RC" = 0 ] && _ok "heal[3] Exited container still healed (no regression)" || _no "heal[3] Exited container still healed" "$HEAL_OUT"
_heal_teardown

# ── [4] cannot start → must FAIL LOUD, not return 0 ─────────────────────────
_heal_fixture
export MOCK_PSQL_OK=0 MOCK_PSQL_AFTER_START=0 MOCK_DOCKER_PS='Created\tsupabase_db_zuka\n' MOCK_DOCKER_START_RC=1
_heal_call
[ "$HEAL_RC" = 1 ] && _ok "heal[4] start fails → rc=1 (fail loud)" || _no "heal[4] start fails → rc=1 (fail loud)" "$HEAL_OUT"
case "$HEAL_OUT" in *"MANUAL RECOVERY NEEDED"*) _ok "heal[4] names manual recovery";; *) _no "heal[4] names manual recovery" "$HEAL_OUT";; esac
_heal_teardown

# ── [5] DB down and no container to restart (wedged daemon) → rc=1 ──────────
_heal_fixture
export MOCK_PSQL_OK=0 MOCK_PSQL_AFTER_START=0 MOCK_DOCKER_PS=''
_heal_call
[ "$HEAL_RC" = 1 ] && _ok "heal[5] no container + DB down → rc=1" || _no "heal[5] no container + DB down → rc=1" "$HEAL_OUT"
case "$HEAL_OUT" in *"wsl --shutdown"*) _ok "heal[5] names the WSL2 escape";; *) _no "heal[5] names the WSL2 escape" "$HEAL_OUT";; esac
_heal_teardown

# ── [6] MIS-TARGETING GUARD: live DB up, stale sibling exited → touch nothing ─
_heal_fixture
export MOCK_PSQL_OK=1 MOCK_DOCKER_PS='Up 5 days (healthy)\tsupabase_db_zuka\nExited (0) 3 days ago\tsupabase_db_other\n'
_heal_call
[ "$HEAL_RC" = 0 ] && _ok "heal[6] healthy DB + stale sibling → rc=0" || _no "heal[6] healthy DB + stale sibling → rc=0" "$HEAL_OUT"
[ ! -f "$MOCK_MARK/started" ] && _ok "heal[6] did NOT start the unrelated stale container" || _no "heal[6] did NOT start the unrelated stale container" "started $(cat "$MOCK_MARK/started" 2>/dev/null)"
_heal_teardown

# ── [teeth] the mock itself is not vacuous ──────────────────────────────────
_heal_fixture
export MOCK_PSQL_OK=0 MOCK_PSQL_AFTER_START=0 MOCK_DOCKER_PS='Created\tsupabase_db_zuka\n' MOCK_DOCKER_START_RC=0
_heal_call
# start succeeds but psql never comes back → the wait loop must expire and fail loud
[ "$HEAL_RC" = 1 ] && _ok "heal[teeth] started-but-unreachable → rc=1, not a false success" || _no "heal[teeth] started-but-unreachable → rc=1" "$HEAL_OUT"
_heal_teardown
