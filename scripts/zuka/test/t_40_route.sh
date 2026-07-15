setup_fixture
zk backlog add "write a forward-only migration adding an index" # no --track → infer S
assert_contains "[S/"
zk backlog add "a new flutter screen for the vendor console"    # infer F
assert_contains "[F/"
zk backlog add "please evaluate and recommend the next audit"   # infer NDS
assert_contains "[NDS/"
zk backlog add "a vague thing"                                  # ambiguous → ?
assert_contains "[?/"
# explicit route apply
backlog_row "fixme|?|inbox|brainstorm|||2026-07-14|placeholder"
zk route fixme F
assert_contains "routed: fixme → F"
assert_file_contains docs/sessions/_BACKLOG.md "| fixme | F |"
