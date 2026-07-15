setup_fixture
# a mock runner that emits two candidate lines — proves we never call a live model
cat > "$FIX/mock_advise.sh" <<'EOF'
#!/usr/bin/env bash
echo "[S] add a tx_ref payments index — mechanical, no money logic"
echo "[F] vendor console live-status toggle screen"
EOF
chmod +x "$FIX/mock_advise.sh"
# snapshot authoritative files to prove they are untouched (invariant 1)
cp docs/sessions/_BACKLOG.md /tmp/bl.before
ZUKA_RUNNER="$FIX/mock_advise.sh" zk brainstorm S
assert_rc 0
assert_contains "_ADVISOR.md"
assert_file_contains docs/sessions/_ADVISOR.md "tx_ref payments index"
# invariant 1: authoritative backlog byte-identical
diff -q /tmp/bl.before docs/sessions/_BACKLOG.md >/dev/null && echo "backlog untouched ok" || { echo "BACKLOG MUTATED"; false; }
# and it feeds the existing importer cleanly
zk backlog import docs/sessions/_ADVISOR.md
assert_contains "imported"
