setup_fixture
# leaf (unblocks nothing), old brainstorm
backlog_row "leaf-old|S|inbox|brainstorm|||2026-06-01|a lone old idea"
# high-leverage review-carry (two items need it) — should rank first
backlog_row "hub|S|inbox|review-carry|||2026-07-10|a hub others need"
backlog_row "dep1|S|inbox|discovered|hub||2026-07-11|needs hub"
backlog_row "dep2|S|inbox|discovered|hub||2026-07-11|also needs hub"
zk triage S
assert_rc 0
assert_contains "RANKED READY"
# hub must appear before leaf-old in the output
python3 - "$OUT" <<'PY' || { echo "ORDER FAIL"; false; }
import sys
o=sys.argv[1]
assert o.index("hub") < o.index("leaf-old"), o
PY
