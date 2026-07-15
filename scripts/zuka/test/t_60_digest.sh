setup_fixture
index_done "S010|$(date +%F)|recent-win|ticketing"
backlog_row "ready-1|S|inbox|founder|||2026-07-14|a ready item"
backlog_row "blocked-1|S|inbox|discovered|ready-x||2026-07-14|blocked on a missing slug"
backlog_row "ready-x|S|inbox|founder|||2026-07-14|the blocker (still inbox)"
zk digest
assert_rc 0
assert_contains "ARMED GATES"
assert_contains "RECENTLY DONE"
assert_contains "recent-win"
assert_contains "BACKLOG HEALTH"
assert_contains "THROUGHPUT"
