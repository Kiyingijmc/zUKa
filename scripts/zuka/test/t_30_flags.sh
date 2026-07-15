setup_fixture
backlog_row "money-item|S|inbox|founder|||2026-07-14|add a momo payout settle path"
backlog_row "dusty|S|inbox|brainstorm|||2026-01-01|an ancient idea"
backlog_row "who-knows|?|inbox|brainstorm|||2026-07-14|something with no clear home"
ZUKA_STALE_DAYS=21 zk triage S
assert_contains "🔒"
assert_contains "CAT-3 STALE"
assert_contains "dusty"
assert_not_contains "AMBIGUOUS TRACK"   # single-track query must NOT print it (guard: [ -z "$only" ])
zk triage        # all tracks → ambiguous block shows the ? item
assert_contains "AMBIGUOUS TRACK"
assert_contains "who-knows"
