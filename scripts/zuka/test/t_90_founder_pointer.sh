# Founder-directed (NDS) pointer reset on finalize. After an NDS session finalizes,
# its pointer (NEXT_DIRECTED.md) must fall back to the awaiting-direction schema so
# `zuka status`/`zuka run NDS` stop treating the finished session as "next". The
# auto-chained S/F pointers must be left untouched (that refresh is the session's §6
# job, not the orchestrator's).

ptr="docs/sessions/NEXT_DIRECTED.md"

# ── 1 · NDS finalize resets NEXT_DIRECTED.md to the awaiting-direction schema ──
phase2_fixture
seed_run_pointer NDS002 directed-task infra approved NDS
assert_file_contains "$FIX/$ptr" 'session_id:'          # seeded as a filled prompt
zk run NDS
assert_rc 0
assert_state NDS002 phase awaiting-gate
zk confirm NDS002
assert_rc 0
assert_contains "SESSION NDS002 — DONE"
# frontmatter reset to awaiting-direction
assert_file_contains "$FIX/$ptr" 'last_session:   "NDS002"'
assert_file_contains "$FIX/$ptr" 'last_status:    "DONE"'
assert_file_contains "$FIX/$ptr" 'next_mode:      "founder-directed"'
# no leftover filled-prompt session_id — this is what makes status/run treat it as awaiting
assert_file_not_contains "$FIX/$ptr" 'session_id:'
# the mock review wrote RNDS002.md → review_owed recorded
assert_file_contains "$FIX/$ptr" 'review_owed:    "RNDS002"'
# founder-maintained prose body left intact
assert_file_contains "$FIX/$ptr" "# NDS002 — directed-task"
# status now shows (awaits direction), not a stale next: row for the finished id
zk status
assert_contains "awaits direction"
# run refuses to re-run the finished session (no session_id in the awaiting schema)
zk run NDS
assert_rc 1
assert_contains "no session_id"
# the reset landed inside the finalize commit — pointer is clean in git afterwards
if [ -n "$(git -C "$FIX" status --porcelain "$ptr")" ]; then
  _no "NDS pointer committed by finalize (not left dirty)"
else _ok "NDS pointer committed by finalize (not left dirty)"; fi

# ── 2 · S-track finalize leaves NEXT.md untouched (orchestrator must not reset it) ──
phase2_fixture
seed_run_pointer S060 s-track infra approved
zk run S
assert_rc 0
zk confirm S060
assert_rc 0
assert_contains "SESSION S060 — DONE"
# NEXT.md keeps its filled-prompt schema; finalize did NOT rewrite it to awaiting-direction
assert_file_contains "$FIX/docs/sessions/NEXT.md" 'session_id:'
assert_file_not_contains "$FIX/docs/sessions/NEXT.md" 'next_mode:'
assert_file_not_contains "$FIX/docs/sessions/NEXT.md" 'last_session:'

phase2_reset_env
