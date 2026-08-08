# RF044-1 — the review-carry harvester must mint ONLY from a deliberately emitted
# carry line, never from a later review's prose that QUOTES the carry it just closed.
#
# Observed 2026-08-08: RF042 closed `ZUKA-CARRY: F RF037-F` and narrated that in its
# own §Claimed-scope prose as inline `` `ZUKA-CARRY: F RF037-F` `` — twice, on two
# wrapped lines. The old unanchored `grep -E 'ZUKA-CARRY:'` matched both, and each
# match yielded only the fragment of the sentence that fitted on that line, so
# _BACKLOG.md gained two mid-clause `inbox` rows (`rf037-f-from`,
# `rf037-f-executed-directly-from-the`) for work that had just finished. The identical
# pair appeared for RF037-D out of RF043. F044 was then minted against one of them and
# shipped nothing, because there was no task. Teeth for both halves of the fix.

# ── A · a genuine, column-0 carry is still harvested (the fix must not be a mute) ──
phase2_fixture
export MOCK_REVIEW_BODY='ZUKA-CARRY: F RF090-A — the widget rebuilds on every frame; hoist the controller'
seed_run_pointer S170 real-carry infra approved
zk run S
assert_rc 0
zk confirm S170
assert_rc 0
assert_file_contains docs/sessions/_BACKLOG.md "| rf090-a-the-widget-rebuilds-on | F | inbox | review-carry |"
assert_file_contains docs/sessions/_BACKLOG.md "hoist the controller (from RS170)"

# ── B · the exact prose shape that minted the phantoms is NOT harvested ───────────
phase2_fixture
export MOCK_REVIEW_BODY='**Claimed scope:** close the carry `ZUKA-CARRY: F RF037-F` from
`docs/session-reviews/RF037.md:586` — give the shape refusal its own subtype.

The remediation for that carry (`ZUKA-CARRY: F RF037-F`) executed directly from the
review finding'"'"'s stated fix, so nothing further is owed.'
seed_run_pointer S171 quoted-carry-prose infra approved
zk run S
assert_rc 0
zk confirm S171
assert_rc 0
assert_file_not_contains docs/sessions/_BACKLOG.md "review-carry"
assert_file_not_contains docs/sessions/_BACKLOG.md "rf037-f-from"
assert_file_not_contains docs/sessions/_BACKLOG.md "rf037-f-executed-directly-from-the"

# ── C · marker dedupe: an already-tracked carry id is not re-minted even when the
#        wording differs and the line IS at column 0 (second tooth, independent of A/B)
phase2_fixture
backlog_row "rf037-d-credential-screen-brightness-burns|F|done|review-carry|||2026-08-05|RF037-D — credential-screen brightness burns BRIGHTNESS_OVERRIDE_FULL in UPCOMING delivered-by:F043"
export MOCK_REVIEW_BODY='ZUKA-CARRY: F RF037-D — scope the credential brightness boost to READY'
seed_run_pointer S172 marker-dedupe infra approved
zk run S
assert_rc 0
zk confirm S172
assert_rc 0
assert_contains "carry RF037-D is already tracked"
assert_file_not_contains docs/sessions/_BACKLOG.md "rf037-d-scope-the-credential-brightness"

# ── D · marker dedupe is NARROW: a DIFFERENT carry id from the same review still
#        mints, and a markerless carry keeps the old desc-only path ───────────────
phase2_fixture
backlog_row "rf037-d-something|F|done|review-carry|||2026-08-05|RF037-D — an earlier carry, closed"
export MOCK_REVIEW_BODY='ZUKA-CARRY: F RF037-G — apply the four unactioned designer rulings
ZUKA-CARRY: F Cold-start latency on the discovery feed is unmeasured'
seed_run_pointer S173 narrow-dedupe infra approved
zk run S
assert_rc 0
zk confirm S173
assert_rc 0
assert_file_contains docs/sessions/_BACKLOG.md "rf037-g-apply-the-four-unactioned"
assert_file_contains docs/sessions/_BACKLOG.md "cold-start-latency-on-the-discovery"

# ── E · a column-0 carry inside a ``` FENCE is documentation, not an emission ─────
#        RF038 §5 documents the hardened carry template in a fenced block; its
#        placeholder line is column-0, so the anchor alone still minted it —
#        _BACKLOG.md:139 (`track-one-sentence-behaviour-to-guarantee`) is that row.
phase2_fixture
export MOCK_REVIEW_BODY='Hardened template for a review-carry line that specifies a detector:

```
ZUKA-CARRY: <track> <one-sentence behaviour to guarantee>.
  Signal (provisional): <the mechanism the reviewer believes will work>.
```

ZUKA-CARRY: F RF091-B — a real carry after the fence still harvests'
seed_run_pointer S174 fenced-template infra approved
zk run S
assert_rc 0
zk confirm S174
assert_rc 0
assert_file_not_contains docs/sessions/_BACKLOG.md "track-one-sentence-behaviour-to-guarantee"
assert_file_contains docs/sessions/_BACKLOG.md "rf091-b-a-real-carry-after-the"

phase2_reset_env
