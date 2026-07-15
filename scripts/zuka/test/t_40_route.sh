setup_fixture
zk backlog add "write a forward-only migration adding an index" # no --track → infer S
assert_contains "[S/"
zk backlog add "a new flutter screen for the vendor console"    # infer F
assert_contains "[F/"
zk backlog add "please evaluate and recommend the next audit"   # infer NDS
assert_contains "[NDS/"
zk backlog add "a vague thing"                                  # ambiguous → ? (zero hits)
assert_contains "[?/"
# genuine S↔F tie (one strong keyword each) → ? (not an arbitrary winner)
zk backlog add "flutter migration"
assert_contains "[?/"
# regression: a common word containing 'ui'/'flow' must NOT falsely tie an S desc into ?
zk backlog add "write a quick forward-only migration"           # 'quick' must not hit UI → S
assert_contains "[S/"
zk backlog add "add an overflow guard to the ledger"            # 'overflow' must not hit flow → S
assert_contains "[S/"
# anchored UI/flow still match as real standalone tokens → F
zk backlog add "polish the UI flow on the ticket screen"
assert_contains "[F/"
# explicit route apply
backlog_row "fixme|?|inbox|brainstorm|||2026-07-14|placeholder"
zk route fixme F
assert_contains "routed: fixme → F"
assert_file_contains docs/sessions/_BACKLOG.md "| fixme | F |"
