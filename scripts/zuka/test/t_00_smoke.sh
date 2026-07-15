setup_fixture
zk backlog add "a test idea about a screen" --track F
assert_rc 0
assert_contains "added:"
zk backlog ls
assert_contains "a test idea about a screen"
