# Conditional (trigger-not-met) backlog rows must be flagged, segregated, and kept
# out of the ranked-ready pool cmd_go promotes from — until the author appends the
# trigger-met marker. Grounds: the 2026-07-17 reduce-motion-flag miss (S066).
setup_fixture

# a conditional row whose trigger is NOT met — verbatim shape of the real F011 desc.
# Higher source rank (review-carry=3 > founder=2) so that WITHOUT the exclusion it
# would out-rank the normal row and `zuka go` WOULD pick it — gives the test teeth.
backlog_row "reduce-motion-provider|F|inbox|review-carry|||2026-07-17|Promote to a Riverpod provider IF the pattern spreads beyond motion — not before"
backlog_row "normal-ready|F|inbox|founder|||2026-07-17|a plain buildable flutter task"

# (a) triage segregates it under CONDITIONAL and keeps it out of RANKED READY
zk triage F
assert_contains "CONDITIONAL"
assert_contains "reduce-motion-provider"

# (b) go must never select the conditional row — it picks the normal one instead
zk go F
assert_contains "normal-ready"
assert_not_contains "reduce-motion-provider"

# (c) appending the trigger-met marker restores normal ranked-ready eligibility, and
# now the (higher-source) conditional row out-ranks normal-ready and `go` picks it.
setup_fixture
backlog_row "reduce-motion-provider|F|inbox|review-carry|||2026-07-17|Promote to a Riverpod provider IF the pattern spreads beyond motion — not before [TRIGGER MET]"
backlog_row "normal-ready|F|inbox|founder|||2026-07-17|a plain buildable flutter task"
zk triage F
assert_contains "reduce-motion-provider"   # now under RANKED READY, not CONDITIONAL
zk go F
assert_contains "reduce-motion-provider"    # trigger met → now selectable and top-ranked
