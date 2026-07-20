# zuka finalize must flip its OWN promoted backlog row → done + delivered-by:<id>
# (S062 root fix). Nothing ever set a row's status to `done`, so every finalized
# session left a stale `promoted` row that go/auto kept re-surfacing (11+ hand
# retires). Drives the REAL _finalize via the phase-2 mock loop, then proves the
# loop closes: triage's Cat-1 retires the flipped row on that very run.

# ── A · promoted row whose slug == the session slug → flipped, tagged, retired ──
phase2_fixture
backlog_row "flip-me|S|promoted|discovered|||2026-07-16|a promoted row that finalize must flip to done"
seed_run_pointer S160 flip-me infra approved
zk run S
assert_rc 0
zk confirm S160
assert_rc 0
assert_contains "SESSION S160 — DONE"
# status flipped and the deliverer credited on the row + a promoted-log audit line
assert_file_contains docs/sessions/_BACKLOG.md "| flip-me | S | done | discovered |"
assert_file_contains docs/sessions/_BACKLOG.md "delivered-by:S160"
assert_file_contains docs/sessions/_BACKLOG.md "flipped flip-me promoted"
# end-to-end: the row is now done + its cited id is DONE in _INDEX, so Cat-1
# auto-retires it on the very next triage — the starvation this session fixes.
zk triage S
assert_contains "retired: flip-me"
assert_file_not_contains docs/sessions/_BACKLOG.md "| flip-me |"

# ── B · session with NO backlog row → finalize clean, no spurious backlog edit ──
phase2_fixture
seed_run_pointer S161 no-backlog-row infra approved
zk run S
assert_rc 0
zk confirm S161
assert_rc 0
assert_contains "SESSION S161 — DONE"
assert_file_not_contains docs/sessions/_BACKLOG.md "flipped no-backlog-row"
assert_file_not_contains docs/sessions/_BACKLOG.md "delivered-by:S161"

# ── C · matching row already `done` (pre-tagged) → untouched, idempotent ────────
# proves the status≠promoted guard AND that a re-finalize never double-appends.
phase2_fixture
backlog_row "already-flipped|S|done|discovered|||2026-07-16|prior work delivered-by:S001"
seed_run_pointer S162 already-flipped infra approved
zk run S
assert_rc 0
zk confirm S162
assert_rc 0
assert_contains "SESSION S162 — DONE"
assert_file_contains docs/sessions/_BACKLOG.md "| already-flipped | S | done |"
assert_file_contains docs/sessions/_BACKLOG.md "delivered-by:S001"
assert_file_not_contains docs/sessions/_BACKLOG.md "delivered-by:S162"
assert_file_not_contains docs/sessions/_BACKLOG.md "flipped already-flipped"

# ── D · matching row still in `inbox` → left inbox, no flip, no audit line ──────
phase2_fixture
backlog_row "still-inbox-row|S|inbox|discovered|||2026-07-16|a live inbox idea"
seed_run_pointer S163 still-inbox-row infra approved
zk run S
assert_rc 0
zk confirm S163
assert_rc 0
assert_contains "SESSION S163 — DONE"
assert_file_contains docs/sessions/_BACKLOG.md "| still-inbox-row | S | inbox |"
assert_file_not_contains docs/sessions/_BACKLOG.md "flipped still-inbox-row"

# ── E · RS062-F1 provenance gate: a bare --slug that collides with an already
#        `promoted`, in-flight backlog row of a DIFFERENT session must be REJECTED
#        at mint time — otherwise this session's finalize flip would silently
#        claim + (via Cat-1) permanently delete that row on a string match alone.
setup_fixture
backlog_row "contested|S|promoted|discovered|||2026-07-16|in-flight, promoted for another session"
zk session new S --slug contested --domain infra
assert_rc 1
assert_contains "already a promoted, in-flight backlog row"
# the collided row is untouched (still promoted, no spurious mint/promoted-log line)
assert_file_contains docs/sessions/_BACKLOG.md "| contested | S | promoted |"
assert_file_not_contains docs/sessions/_BACKLOG.md "→ minted"

# ── F · guard is NARROW: a bare --slug against an `inbox` row (never flippable by
#        _finalize) is still allowed — only `promoted` collisions are gated. ─────
setup_fixture
backlog_row "loose-idea|S|inbox|discovered|||2026-07-16|an unclaimed inbox idea"
zk session new S --slug loose-idea --domain infra
assert_rc 0
assert_contains "minted S001"

# ── G · escape hatch: the explicit --from-backlog claim path IS accepted for the
#        promoted row (that is the sanctioned way to claim an in-flight item). ───
setup_fixture
backlog_row "contested|S|promoted|discovered|||2026-07-16|in-flight, promoted for another session"
zk session new S --from-backlog contested --domain infra
assert_rc 0
assert_contains "minted S001"

phase2_reset_env
