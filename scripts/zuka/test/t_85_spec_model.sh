# Spec gate (draft → validate → splice → approve → run) + doctor preflight.

# ── 1 · promote mints a draft (spec_state=draft), spec fills §2/§4, approve unlocks run ──
phase2_fixture
backlog_row "frobnicator-rpc|S|inbox|founder|||2026-07-16|wire the frobnicator rpc for ticketing"
zk backlog promote frobnicator-rpc S
assert_rc 0
assert_contains "minted S001"
arch="$(ls "$FIX"/docs/sessions/archive/S001-*.md)"
assert_file_contains "$arch" 'spec_state:    "draft"'
assert_file_contains "$arch" '{{ONE-LINE TASK TITLE}}'

zk spec S001
assert_rc 0
assert_contains "spec drafted for S001"
assert_file_contains "$arch" "Wire the frobnicator RPC"
assert_file_contains "$arch" "- [ ] rpc exists and is REVOKEd from anon"
assert_file_contains "$arch" "no UI changes"
assert_file_contains "$arch" 'task_domain:   "ticketing"'
assert_file_not_contains "$arch" '{{ONE-LINE TASK TITLE}}'
assert_file_not_contains "$arch" '{{concrete outcome'
assert_file_contains "$FIX/docs/sessions/NEXT.md" "Wire the frobnicator RPC"

# still a draft → run must refuse
zk run S
assert_rc 1
assert_contains "spec not approved"

zk approve S001
assert_rc 0
assert_file_contains "$FIX/docs/sessions/NEXT.md" 'spec_state:    "approved"'
zk run S
assert_rc 0
assert_contains "review verdict: PASS"

# spec on an already-filled prompt refuses (nothing to draft)
zk spec S001
assert_rc 1
assert_contains "already filled"

# ── 2 · malformed model output leaves the prompt untouched ──
phase2_fixture
backlog_row "bad-draft|S|inbox|founder|||2026-07-16|an idea whose draft goes wrong"
zk backlog promote bad-draft S
arch="$(ls "$FIX"/docs/sessions/archive/S001-*.md)"
MOCK_SPEC_GARBAGE=1 zk spec S001
assert_rc 1
assert_contains "spec draft invalid"
assert_file_contains "$arch" '{{ONE-LINE TASK TITLE}}'
assert_file_contains "$arch" 'spec_state:    "draft"'

# approve refuses a placeholder-ridden spec
zk approve S001
assert_rc 1
assert_contains "still holds template placeholders"

# ── 3 · zuka auto: promote the top-ranked ready idea + draft its spec in one move ──
phase2_fixture
backlog_row "auto-idea|S|inbox|founder|||2026-07-16|one ready idea for the auto path"
zk auto S
assert_rc 0
assert_contains "minted S001"
assert_contains "spec drafted for S001"
assert_contains "zuka approve S001"
assert_file_contains "$MOCK_DIR/calls.log" "spec:sonnet"

# ── 4 · doctor: OK on a sane fixture; hard-fails on a broken ledger marker ──
phase2_fixture
zk doctor
assert_rc 0
assert_contains "doctor: OK"
sed -i 's/ZUKA-BUILD-ROWS-END/BROKEN-MARKER/' "$FIX/docs/sessions/_INDEX.md"
zk doctor
assert_rc 1
assert_contains "lacks the ZUKA-BUILD-ROWS-END marker"
# and run's preflight refuses too
seed_run_pointer S060 blocked-by-doctor infra approved
zk run S
assert_rc 1
assert_contains "preflight failed"

phase2_reset_env
