setup_fixture
# strict-priority regression: a very old, low-source item must NOT outrank a
# recent higher-source item. Age is a within-tier tie-break only (clamped <1000).
backlog_row "ancient-nobody|S|inbox|brainstorm|||2019-01-01|an ancient low-source idea"
backlog_row "fresh-discovered|S|inbox|discovered|||2026-07-14|a recent higher-source idea"
zk triage S
assert_rc 0
python3 - "$OUT" <<'PY' || { echo "STRICT-TIER ORDER FAIL"; false; }
import sys
o=sys.argv[1]
# discovered (rank 1) must beat brainstorm/else (rank 0) regardless of age
assert o.index("fresh-discovered") < o.index("ancient-nobody"), o
PY
