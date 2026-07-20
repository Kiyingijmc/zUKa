# A `needs` slug that matches NO backlog row must NOT count as satisfied. The old
# guard compared the collected status to "inbox"; an absent dep collected the EMPTY
# string, which is != inbox, so a dangling dep silently passed and the row ranked
# ready. Grounds: statuspill-becomes-live-coral-pulse sat "ready" for days on
# `needs: feed-realtime-live-update-path` — a slug that exists nowhere in the board
# (founder ruling 2026-07-20: the dep was "satisfied in NAME ONLY").
# Absence is only satisfaction when the dep is ATTESTED delivered (archived session
# or a DONE _INDEX row), because Cat-1 auto-retire deletes delivered rows.
setup_fixture

# teeth: the dangling row out-sources the normal one (review-carry=3 > founder=2),
# so without the guard `zuka go` picks it.
backlog_row "statuspill-pulse|F|inbox|review-carry|feed-realtime-live-update-path||2026-07-16|StatusPill becomes-live coral pulse"
backlog_row "normal-ready|F|inbox|founder|||2026-07-16|a plain buildable flutter task"

# (a) a dangling dep blocks the row and triage explains why instead of vanishing it
zk triage F
assert_contains "BLOCKED"
assert_contains "feed-realtime-live-update-path"

zk go F
assert_contains "normal-ready"
assert_not_contains "statuspill-pulse"

# (b) a MINTED-but-unfinished dep is not delivery. Minting writes the archive file
#     immediately, so the file alone proves only that a session started — the dep
#     must stay blocked until its id is DONE in _INDEX (same bar as the Cat-2
#     premise gate, deliberately one definition of "delivered" for the whole tool).
archive_session "F030-2026-07-19-feed-realtime-live-update-path"
zk go F
assert_not_contains "statuspill-pulse"

# (c) archived + DONE in _INDEX = delivered → the dep clears and the row ranks again
index_done "F030|2026-07-19|feed-realtime-live-update-path|flutter_client"
zk go F
assert_contains "statuspill-pulse"

# (d) a dep row that is still inbox blocks even when a second row shares the slug
#     and is already done (the old guard's multi-row concatenation read as "not inbox")
setup_fixture
backlog_row "dependent|F|inbox|founder|hub||2026-07-16|depends on hub"
backlog_row "hub|F|done|discovered|||2026-07-16|an earlier hub attempt (F001)"
backlog_row "hub|F|inbox|discovered|||2026-07-16|the real hub work, not started"
zk triage F
assert_contains "BLOCKED"
zk go F
assert_not_contains "dependent"
