# Track-pointer reset on finalize. After ANY session finalizes, its track pointer must
# fall back to a no-session_id placeholder so `zuka status`/`zuka run <track>` stop
# treating the finished session as "next". NDS (NEXT_DIRECTED.md) awaits founder
# direction; S/F (NEXT.md / FLUTTER_NEXT.md) await an explicit promote. Under headless
# Phase-2 the orchestrator forbids the build job from doing §6's pointer refresh, so
# finalize owns this reset for every track (generalized from NDS-only, S047 2026-07-16).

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

# ── 2 · S-track finalize resets NEXT.md to the awaiting-promote placeholder ──
nptr="docs/sessions/NEXT.md"
phase2_fixture
seed_run_pointer S060 s-track infra approved
assert_file_contains "$FIX/$nptr" 'session_id:'         # seeded as a filled prompt
zk run S
assert_rc 0
assert_state S060 phase awaiting-gate
zk confirm S060
assert_rc 0
assert_contains "SESSION S060 — DONE"
# frontmatter reset to the awaiting-promote schema (S/F variant of block 1)
assert_file_contains "$FIX/$nptr" 'last_session:   "S060"'
assert_file_contains "$FIX/$nptr" 'last_status:    "DONE"'
assert_file_contains "$FIX/$nptr" 'next_mode:      "awaiting-promote"'
assert_file_contains "$FIX/$nptr" 'pointer_for:    "S-track (backend session chain)"'
# no leftover filled-prompt session_id — this is what makes status/run treat it as awaiting
assert_file_not_contains "$FIX/$nptr" 'session_id:'
# the mock review wrote RS060.md → review_owed recorded
assert_file_contains "$FIX/$nptr" 'review_owed:    "RS060"'
# founder-maintained prose body left intact
assert_file_contains "$FIX/$nptr" "# S060 — s-track"
# run refuses to re-run the finished session (no session_id in the awaiting schema)
zk run S
assert_rc 1
assert_contains "no session_id"
# the reset landed inside the finalize commit — pointer is clean in git afterwards
if [ -n "$(git -C "$FIX" status --porcelain "$nptr")" ]; then
  _no "S pointer committed by finalize (not left dirty)"
else _ok "S pointer committed by finalize (not left dirty)"; fi

# ── 3 · F-track finalize resets FLUTTER_NEXT.md to the awaiting-promote placeholder ──
# (RS047-F1: the F branch of _reset_directed_pointer was previously exercised by no
#  test — only S and NDS were. This closes the "assumed-safe-by-symmetry" gap.)
fptr="docs/sessions/FLUTTER_NEXT.md"
phase2_fixture
seed_run_pointer F060 f-track flutter_client approved F
assert_file_contains "$FIX/$fptr" 'session_id:'         # seeded as a filled prompt
zk run F
assert_rc 0
assert_state F060 phase awaiting-gate
zk confirm F060
assert_rc 0
assert_contains "SESSION F060 — DONE"
# frontmatter reset to the awaiting-promote schema (F variant of block 2)
assert_file_contains "$FIX/$fptr" 'last_session:   "F060"'
assert_file_contains "$FIX/$fptr" 'last_status:    "DONE"'
assert_file_contains "$FIX/$fptr" 'next_mode:      "awaiting-promote"'
assert_file_contains "$FIX/$fptr" 'pointer_for:    "F-track (Flutter session chain)"'
# no leftover filled-prompt session_id — this is what makes status/run treat it as awaiting
assert_file_not_contains "$FIX/$fptr" 'session_id:'
# the mock review wrote RF060.md → review_owed recorded
assert_file_contains "$FIX/$fptr" 'review_owed:    "RF060"'
# founder-maintained prose body left intact
assert_file_contains "$FIX/$fptr" "# F060 — f-track"
# run refuses to re-run the finished session (no session_id in the awaiting schema)
zk run F
assert_rc 1
assert_contains "no session_id"
# the reset landed inside the finalize commit — pointer is clean in git afterwards
if [ -n "$(git -C "$FIX" status --porcelain "$fptr")" ]; then
  _no "F pointer committed by finalize (not left dirty)"
else _ok "F pointer committed by finalize (not left dirty)"; fi

phase2_reset_env
