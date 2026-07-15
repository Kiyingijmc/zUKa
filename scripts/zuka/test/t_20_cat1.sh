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
# the retired slug's TABLE ROW must be gone. Check the table-row form '| slug |'
# (the audit line starts with '- retired', so it can't false-positive this).
assert_file_not_contains docs/sessions/_BACKLOG.md "| shipped-thing |"
