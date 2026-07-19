# Phase-2 headless loop, end to end, on a mock runner (build → test(NONE) →
# review → [remediate → re-review] → gate → finalize). No live model, no DB.

# ── 1 · happy path: PASS verdict arms a COUNTDOWN gate; confirm ff-merges to main ──
phase2_fixture
seed_run_pointer S050 happy-path infra approved
zk run S
assert_rc 0
assert_contains "review verdict: PASS"
assert_contains "auto-proceeds in"
assert_state S050 phase awaiting-gate
assert_state S050 verdict PASS
if [ -f "$FIX/artifact.txt" ]; then _no "artifact stays off main until confirm"; else _ok "artifact stays off main until confirm"; fi
zk confirm S050
assert_rc 0
assert_contains "SESSION S050 — DONE"
assert_file_contains "$FIX/artifact.txt" "built"
assert_file_contains "$FIX/docs/sessions/_INDEX.md" "| S050 |"
assert_file_contains "$FIX/docs/sessions/_INDEX.md" "| RS050 |"
n="$(grep -c '^| S050 |' "$FIX/docs/sessions/_INDEX.md")"
if [ "$n" = 1 ]; then _ok "exactly one S050 build row"; else _no "exactly one S050 build row (got $n)"; fi
if [ -d "$FIX/.claude/worktrees/S050" ]; then _no "worktree removed after finalize"; else _ok "worktree removed after finalize"; fi

# ── 2 · CHANGES → remediation (escalated) → re-review PASS → countdown ──
phase2_fixture
seed_run_pointer S051 needs-fix infra approved
MOCK_VERDICT_1=CHANGES MOCK_VERDICT_2=PASS zk run S
assert_rc 0
assert_contains "remediation pass"
assert_contains "escalated re-review"
assert_contains "auto-proceeds in"
assert_state S051 verdict PASS
nrev="$(grep -c '^review:' "$MOCK_DIR/calls.log")"
if [ "$nrev" = 2 ]; then _ok "review ran twice (initial + re-review)"; else _no "review ran twice (got $nrev)"; fi
assert_file_contains "$FIX/.claude/worktrees/S051/artifact.txt" "remediated"
# model policy visible in the calls: review#1 on sonnet, re-review escalated to opus
assert_file_contains "$MOCK_DIR/calls.log" "review:sonnet"
assert_file_contains "$MOCK_DIR/calls.log" "review:opus"
assert_file_contains "$MOCK_DIR/calls.log" "build:opus"

# ── 3 · CHANGES that survives remediation+re-review → HOLD, never auto-proceeds ──
phase2_fixture
seed_run_pointer S052 still-broken infra approved
MOCK_VERDICT_1=CHANGES MOCK_VERDICT_2=CHANGES zk run S
assert_rc 0
assert_contains "HOLD"
assert_contains "review findings unresolved"
assert_state S052 gate_deadline 0
# a tick must NOT finalize a HOLD gate
zk tick
assert_state S052 phase awaiting-gate

# ── 4 · risky domain HOLDs even on a clean PASS ──
phase2_fixture
seed_run_pointer S053 momo-payouts payment_rails approved
zk run S
assert_rc 0
assert_contains "high-blast-radius domain"
assert_state S053 gate_deadline 0
# risky forces the STRONG model for build AND review
assert_file_contains "$MOCK_DIR/calls.log" "review:opus"
assert_file_contains "$MOCK_DIR/calls.log" "build:opus"

# ── 4b · COMPOUND risky domain ("schema_change / storage") HOLDs too ──
# regression: whole-string matching in _is_risky lost the exemption for any
# compound domain (S057 2026-07-19: schema_change/storage got risky=false)
phase2_fixture
seed_run_pointer S153 poster-pipeline "schema_change / storage" approved
zk run S
assert_rc 0
assert_contains "high-blast-radius domain"
assert_state S153 risky true
assert_state S153 gate_deadline 0
assert_file_contains "$MOCK_DIR/calls.log" "review:opus"
assert_file_contains "$MOCK_DIR/calls.log" "build:opus"

# ── 5 · tick auto-proceeds a due countdown gate ──
phase2_fixture
seed_run_pointer S054 auto-lands infra approved
ZUKA_GATE_SECONDS=1 zk run S
assert_rc 0
sleep 2
zk tick
assert_contains "auto-proceeding"
assert_state S054 phase done
assert_file_contains "$FIX/artifact.txt" "built"

# ── 6 · spec gate: run refuses an unapproved (draft) spec ──
phase2_fixture
seed_run_pointer S055 not-signed-off infra draft
zk run S
assert_rc 1
assert_contains "spec not approved"

# ── 7 · finalize refuses when root is not on main ──
phase2_fixture
seed_run_pointer S056 wrong-branch infra approved
zk run S
git -C "$FIX" checkout -qb sidetrack
zk confirm S056
assert_rc 1
assert_contains "not main"
assert_state S056 phase blocked
git -C "$FIX" checkout -q main

# ── 8 · reviewer containment: stray edits reverted, report kept ──
phase2_fixture
seed_run_pointer S057 contained infra approved
MOCK_REVIEW_STRAY=HACKED.txt zk run S
assert_rc 0
assert_contains "reviewer touched files outside its report"
wt="$FIX/.claude/worktrees/S057"
if [ -f "$wt/HACKED.txt" ]; then _no "stray reviewer file reverted"; else _ok "stray reviewer file reverted"; fi
if [ -f "$wt/docs/session-reviews/RS057.md" ]; then _ok "review report preserved"; else _no "review report preserved"; fi

# ── 9 · double-finalize lock: second entrant is a no-op ──
phase2_fixture
seed_run_pointer S058 locked infra approved
zk run S
mkdir "$FIX/.claude/state/S058.finalize.lock"
zk confirm S058
assert_contains "finalize already in progress"
assert_state S058 phase awaiting-gate
rmdir "$FIX/.claude/state/S058.finalize.lock"
zk confirm S058
assert_rc 0
assert_contains "SESSION S058 — DONE"

phase2_reset_env
