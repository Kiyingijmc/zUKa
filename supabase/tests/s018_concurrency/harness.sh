#!/usr/bin/env bash
# =====================================================================
# S018 (concurrency-test-harness) — reusable two-session barrier library
# =====================================================================
# Authored by: Session S021 (concurrency-test-harness).
#
# WHY THIS EXISTS
#   Every FOR UPDATE / pg_advisory_xact_lock / TOCTOU path in this codebase
#   (S009, S010, S013, S018 + the S020 Finding-B guard) rested its race-safety
#   claim on STATIC REVIEW ALONE — no test had ever interleaved two real
#   transactions. This library opens two genuine backend sessions and forces
#   them into a controlled interleave so those claims become CONTENTION-PROVEN.
#
# WHY SHAPE (A) — external two-psql, ADR-free (founder-ruled S021 plan-gate)
#   pg_background is unavailable on this Supabase; dblink is available-but-
#   uninstalled and enabling a contrib extension is a stack change needing an
#   ADR. Shape (A) needs nothing new and matches the WSL2 psql-direct reality
#   (the supabase CLI shim is broken here). Crucially it is not merely adequate
#   but CORRECT: these invariants are lock-based (serialize / block-and-abort),
#   which is exactly what two real sessions demonstrate. dblink could not make
#   two txns co-hold one advisory lock either — same physics.
#
# THE BARRIER IS DETERMINISTIC, NOT pg_sleep-FLAKY
#   * A session reaching "idle in transaction" (via pg_stat_activity) is a hard
#     signal that its last statement COMPLETED and it is holding its txn open
#     (lock held). We poll that transition, we do not guess timing.
#   * A session BLOCKED on another's lock is confirmed via pg_blocking_pids()
#     naming the exact holder PID — again a hard signal, not a sleep.
#   Polls use a short 20ms tick purely to yield the CPU between hard-state
#   checks; correctness comes from the state transition, never from the delay.
#
# MECHANISM
#   Two FIFO-driven psql backends (S1/S2), each tagged via application_name so
#   an independent OBSERVER connection can find its PID and inspect its state.
#   The bash driver writes statements into each FIFO and observes the result
#   through the observer. READ COMMITTED is Postgres' default isolation.
#
# PUBLIC API (source this file, then):
#   harness_init                      # start S1, S2, observer; must pair with harness_teardown (trap it)
#   s1 "SQL"        / s2 "SQL"        # send a statement and WAIT until the session is idle-in-txn again
#   s1_async "SQL"  / s2_async "SQL"  # send a statement expected to BLOCK; returns immediately
#   wait_blocked_by  <b> <h>          # assert session <b> is blocked by session <h> (1|2); fails loud on timeout
#   s1_commit/s2_commit/s1_rollback/s2_rollback
#   sx_out <1|2>                      # echo everything a session has printed so far
#   obs "SQL"                         # one-shot query on the observer connection (unaligned, tuples-only)
#   fail "msg" / pass "msg"           # test-side reporting; fail exits non-zero
# =====================================================================
set -uo pipefail

# ── CONNECTION TARGET (S093) ────────────────────────────────────────────────
# Default is unchanged: the local dev DB every s018 proof was written against.
#
# Set ZUKA_DB_URL to any psql conninfo (URI or keyword/value) to point the suite
# somewhere else — e.g. a hosted staging project on a machine where local Docker
# cannot start. NO credential is ever baked into this file: supply the password
# through PGPASSWORD, or point ZUKA_DB_PASSWORD_FILE at a file containing it
# (read at runtime, and only if the file is actually readable). With neither
# variable set the block below is inert and behaviour is byte-identical to
# before.
#
# _H_REMOTE also switches `obs` to a PERSISTENT observer session (see
# _obs_persistent). Over a local unix-ish loopback a fresh psql per observation
# costs ~15ms and the one-shot form is simpler; over a TLS + pooler hop it costs
# 2-4 SECONDS, and wait_blocked_by alone makes three observations per poll —
# enough to blow the suite runner's timeout before any contention is detected.
if [[ -n "${ZUKA_DB_URL:-}" ]]; then
  if [[ -n "${ZUKA_DB_PASSWORD_FILE:-}" && -r "${ZUKA_DB_PASSWORD_FILE}" ]]; then
    PGPASSWORD="$(tr -d '\r\n' < "${ZUKA_DB_PASSWORD_FILE}")"
  fi
  export PGPASSWORD
  _PSQL_BASE=(psql -X -q -d "${ZUKA_DB_URL}" -A -t)
  _H_REMOTE=1
else
  export PGPASSWORD=postgres
  _PSQL_BASE=(psql -X -q -h 127.0.0.1 -p 54322 -U postgres -d postgres -A -t)
  _H_REMOTE=0
fi
# Sessions tolerate errors (ON_ERROR_STOP=0) so a deliberately-rejected
# statement (e.g. an expected ZK429) does not kill the backend mid-proof.
# stdbuf -oL forces line-buffered stdout: psql block-buffers when its stdout is
# a file (not a tty), which would keep our completion markers trapped in libc's
# buffer and never reach the output file — the sync barrier depends on markers
# appearing promptly, so line-buffering is load-bearing here.
_PSQL_SESSION=(stdbuf -oL -eL "${_PSQL_BASE[@]}" -v ON_ERROR_STOP=0)
_PSQL_OBS=("${_PSQL_BASE[@]}" -v ON_ERROR_STOP=1)

_H_WORK=""; _S1_FIFO=""; _S2_FIFO=""; _S1_OUT=""; _S2_OUT=""
_S1_PROC=""; _S2_PROC=""; _S1_APP="s018h_s1_$$"; _S2_APP="s018h_s2_$$"
_OB_FIFO=""; _OB_OUT=""; _OB_PROC=""; _OB_APP="s018h_ob_$$"
_H_FAILED=0; _MK=0

# One-shot observer: a fresh backend per observation. Original behaviour, and
# still the local default — it cannot leak state between observations.
_obs_oneshot() { "${_PSQL_OBS[@]}" -c "$1"; }

# Persistent observer (remote targets only): one long-lived backend fed through
# a FIFO, exactly like S1/S2. The statement is bracketed by two marker SELECTs
# so its rows can be sliced out of the shared output file; the closing marker
# printing is what proves the statement finished (same reasoning as
# _send_sync). ON_ERROR_STOP is 0 on session backends, so a rejected
# observation prints its error and the backend survives — callers that could
# provoke one already write `obs "..." || true`.
#
# Deliberately NOT wrapped in a transaction: every observation must see the
# committed present, which is the whole point of an observer.
_obs_persistent() {
  # The marker must be unique WITHOUT shared state: obs is almost always called
  # inside `$( )`, and a command substitution is a subshell — an incrementing
  # counter would reset there, so two consecutive observations would reuse the
  # same marker and the slice below would return BOTH their result sets
  # concatenated (observed: two pids fused into one bogus bigint).
  local mk="__OBSMK_${RANDOM}${RANDOM}${RANDOM}__"
  printf "SELECT '%sS';\n%s\n;\nSELECT '%sE';\n" "$mk" "$1" "$mk" >&6
  _wait_marker "$_OB_OUT" "${mk}E" || return 1
  awk -v s="${mk}S" -v e="${mk}E" '$0==e{f=0} f; $0==s{f=1}' "$_OB_OUT"
}

obs() {
  if [[ "$_H_REMOTE" == "1" && -n "$_OB_PROC" ]]; then _obs_persistent "$1"
  else _obs_oneshot "$1"; fi
}

_backend_pid() { # $1=app_name
  obs "SELECT pid FROM pg_stat_activity WHERE application_name='$1' ORDER BY backend_start DESC LIMIT 1" | tr -d '[:space:]'
}

# Robust sync-completion: after a statement we append a unique marker SELECT and
# wait for it to appear in the session's output file. Because psql executes the
# FIFO stream strictly in order, the marker printing PROVES the preceding
# statement finished — true for a normal statement, a COMMIT/ROLLBACK (backend
# then shows plain 'idle', not 'idle in transaction'), or an ON_ERROR_STOP=0
# rejection alike. State-polling is reserved for BLOCK detection only.
_wait_marker() { # $1=outfile $2=marker
  for _ in $(seq 1 750); do
    grep -q "$2" "$1" && return 0
    sleep 0.02
  done
  echo "HARNESS TIMEOUT: marker $2 never printed (session stuck/blocked?)" >&2
  return 1
}

harness_init() {
  _H_WORK=$(mktemp -d "${TMPDIR:-/tmp}/s018h.XXXXXX")
  _S1_FIFO="$_H_WORK/s1_in"; _S2_FIFO="$_H_WORK/s2_in"
  _S1_OUT="$_H_WORK/s1_out"; _S2_OUT="$_H_WORK/s2_out"
  mkfifo "$_S1_FIFO" "$_S2_FIFO"
  "${_PSQL_SESSION[@]}" < "$_S1_FIFO" > "$_S1_OUT" 2>&1 & _S1_PROC=$!
  "${_PSQL_SESSION[@]}" < "$_S2_FIFO" > "$_S2_OUT" 2>&1 & _S2_PROC=$!
  exec 8>"$_S1_FIFO"; exec 9>"$_S2_FIFO"   # hold write ends open (no EOF)
  # Remote targets: bring the persistent observer up FIRST — everything below
  # (including the pid settle loop) observes through it.
  if [[ "$_H_REMOTE" == "1" ]]; then
    _OB_FIFO="$_H_WORK/ob_in"; _OB_OUT="$_H_WORK/ob_out"
    mkfifo "$_OB_FIFO"
    "${_PSQL_SESSION[@]}" < "$_OB_FIFO" > "$_OB_OUT" 2>&1 & _OB_PROC=$!
    exec 6>"$_OB_FIFO"
    printf "SET application_name='%s';\n" "$_OB_APP" >&6
    if ! _obs_persistent "SELECT 1" >/dev/null; then
      echo "HARNESS: persistent observer failed to start" >&2; return 1
    fi
  fi
  # Tag both backends and settle them to a known idle state.
  printf "SET application_name='%s';\n" "$_S1_APP" >&8
  printf "SET application_name='%s';\n" "$_S2_APP" >&9
  local ok1=0 ok2=0
  for _ in $(seq 1 500); do
    [[ -n "$(_backend_pid "$_S1_APP")" ]] && ok1=1
    [[ -n "$(_backend_pid "$_S2_APP")" ]] && ok2=1
    [[ $ok1 == 1 && $ok2 == 1 ]] && break
    sleep 0.02
  done
  [[ $ok1 == 1 && $ok2 == 1 ]] || { echo "HARNESS: sessions failed to start" >&2; return 1; }
}

harness_teardown() {
  { printf "ROLLBACK;\n\\q\n" >&8; } 2>/dev/null || true
  { printf "ROLLBACK;\n\\q\n" >&9; } 2>/dev/null || true
  exec 8>&- 2>/dev/null || true; exec 9>&- 2>/dev/null || true
  # Belt-and-suspenders: never leave an orphaned backend holding row locks if a
  # session was killed/timed-out mid-transaction. Terminate our tagged backends
  # server-side, then hard-kill the client procs. Uses a ONE-SHOT connection
  # deliberately: the persistent observer is one of the backends being torn
  # down, so it cannot be the one issuing the terminate.
  _obs_oneshot "SELECT pg_terminate_backend(pid) FROM pg_stat_activity
     WHERE application_name IN ('$_S1_APP','$_S2_APP','$_OB_APP') AND pid <> pg_backend_pid();" >/dev/null 2>&1 || true
  if [[ -n "$_OB_PROC" ]]; then
    { printf "\\q\n" >&6; } 2>/dev/null || true
    exec 6>&- 2>/dev/null || true
    kill -9 "$_OB_PROC" 2>/dev/null || true
    wait "$_OB_PROC" 2>/dev/null || true
    _OB_PROC=""
  fi
  [[ -n "$_S1_PROC" ]] && kill -9 "$_S1_PROC" 2>/dev/null || true
  [[ -n "$_S2_PROC" ]] && kill -9 "$_S2_PROC" 2>/dev/null || true
  wait "$_S1_PROC" "$_S2_PROC" 2>/dev/null || true
  [[ -n "$_H_WORK" && -d "$_H_WORK" ]] && rm -rf "$_H_WORK"
}

_send_sync() { # $1=fd $2=outfile $3=SQL
  local mk="__S018MK_$((++_MK))__"
  printf "%s\nSELECT '%s';\n" "$3" "$mk" >&"$1"
  _wait_marker "$2" "$mk"
}
s1() { _send_sync 8 "$_S1_OUT" "$1"; }
s2() { _send_sync 9 "$_S2_OUT" "$1"; }
# Async: fire and return; caller then asserts the block via wait_blocked_by.
s1_async() { printf "%s\n" "$1" >&8; }
s2_async() { printf "%s\n" "$1" >&9; }

s1_commit()   { s1 "COMMIT;"; }
s2_commit()   { s2 "COMMIT;"; }
s1_rollback() { s1 "ROLLBACK;"; }
s2_rollback() { s2 "ROLLBACK;"; }

_app_for() { [[ "$1" == "1" ]] && echo "$_S1_APP" || echo "$_S2_APP"; }

wait_blocked_by() { # $1=blocked session(1|2) $2=holder session(1|2)
  local bapp happ bpid hpid r
  bapp=$(_app_for "$1"); happ=$(_app_for "$2")
  # holder pid is stable (idle in txn); blocked pid appears once its stmt runs.
  for _ in $(seq 1 500); do
    hpid=$(_backend_pid "$happ"); bpid=$(_backend_pid "$bapp")
    if [[ -n "$hpid" && -n "$bpid" ]]; then
      r=$(obs "SELECT '$hpid' = ANY(pg_blocking_pids($bpid))")
      [[ "$r" == "t" ]] && return 0
    fi
    sleep 0.02
  done
  fail "session $1 was never blocked by session $2 (blocking_pids=$(obs "SELECT pg_blocking_pids($(_backend_pid "$bapp"))"))"
}

sx_out() { [[ "$1" == "1" ]] && cat "$_S1_OUT" || cat "$_S2_OUT"; }

pass() { echo "[PASS] $1"; }
fail() { echo "[FAIL] $1" >&2; _H_FAILED=1; return 1; }
