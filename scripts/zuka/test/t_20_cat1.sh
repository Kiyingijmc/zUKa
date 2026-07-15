setup_fixture
# done row whose cited id IS done in _INDEX → must be retired
backlog_row "shipped-thing|S|done|review-carry|||2026-07-01|DONE — delivered by S030 (abc123) real work"
index_done "S030|2026-07-13|settle-commission|payment_rails"
# done row whose cited id is NOT in _INDEX → must be KEPT (uncertain)
backlog_row "claimed-thing|S|done|review-carry|||2026-07-01|DONE — delivered by S099 (not real)"
# inbox row → never touched
backlog_row "live-thing|S|inbox|founder|||2026-07-12|a live idea"
zk triage S
assert_rc 0
assert_contains "retired: shipped-thing"
# authoritative file must no longer contain the retired slug's row, but keep the others
assert_file_contains docs/sessions/_BACKLOG.md "claimed-thing"
assert_file_contains docs/sessions/_BACKLOG.md "live-thing"
grep -q "shipped-thing" docs/sessions/_BACKLOG.md && { echo "NOT RETIRED"; false; } || echo "retired ok"
