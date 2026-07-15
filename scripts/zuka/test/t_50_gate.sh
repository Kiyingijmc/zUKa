setup_fixture
# an already-delivered slug: archived session + DONE in _INDEX
archive_session "S034-2026-07-14-register-vendor-events"
index_done "S034|2026-07-14|register-vendor-events|infra"
backlog_row "register-vendor-events|S|inbox|review-carry|||2026-07-01|re-add of a shipped premise"
# promotion must be refused
zk backlog promote register-vendor-events S
assert_rc 1
assert_contains "already delivered by S034"
# a fresh slug promotes fine, minting the next id
backlog_row "brand-new-thing|S|inbox|founder|||2026-07-14|genuinely new backend work"
zk backlog promote brand-new-thing S
assert_rc 0
assert_contains "minted S035"
# zuka go picks the top-ranked ready item for a track and promotes it
setup_fixture
backlog_row "only-ready|F|inbox|founder|||2026-07-14|the one ready flutter item"
zk go F
assert_rc 0
assert_contains "only-ready"
assert_contains "minted F001"

setup_fixture
# suffix-collision guard: an unrelated archived slug that merely ENDS with
# the new slug ("vendor-console" ends with "console") must NOT false-block
# promotion of the genuinely-new, unrelated "console" slug (RS-task-6)
archive_session "S040-2026-07-01-vendor-console"
index_done "S040|2026-07-01|vendor-console|infra"
backlog_row "console|S|inbox|founder|||2026-07-15|new unrelated premise"
zk backlog promote console S
assert_rc 0
assert_contains "minted"
assert_not_contains "already delivered"
