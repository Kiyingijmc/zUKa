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

# ── tag-over-bare-token attribution (S063) ──────────────────────────────────
# A done row whose desc has an EARLIER bare id token (S024, NOT DONE in _INDEX)
# followed by an explicit `delivered-by:<id>` tag whose id (S065) IS DONE. The tag
# must win: retire the row and credit S065, never the incidental referenced token.
# With the old first-token reader this row is (mis)cited to S024 — not DONE — so it
# would NOT be retired at all; the new reader retires it and credits S065.
setup_fixture
backlog_row "tagged-thing|S|done|discovered|||2026-07-01|review of [S024 F-③] path — delivered-by:S065 (ADR-026 addendum, finalized)"
index_done "S065|2026-07-20|root-fix|infra"
zk triage S
assert_rc 0
assert_contains "retired: tagged-thing (delivered by S065)"
assert_not_contains "delivered by S024"
assert_file_not_contains docs/sessions/_BACKLOG.md "| tagged-thing |"
# the promoted-log audit line must credit the tagged id
assert_file_contains docs/sessions/_BACKLOG.md "delivered by S065, confirmed DONE"
