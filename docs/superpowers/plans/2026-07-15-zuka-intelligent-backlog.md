# ZUKA Intelligent Backlog Layer — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a hybrid intelligent-backlog layer to the `zuka` orchestrator — a deterministic ranking/routing/janitorial spine plus an opt-in, staging-file-only model advisor — so the founder gets ranked "build next", auto-cleaned backlog, an empty-session guard, track auto-routing, and a founder analytics digest.

**Architecture:** All deterministic work extends the existing single bash script `scripts/zuka/zuka` (Bash + `jq` + `git`, no new dependency), reusing its helpers (`_backlog_rows`, `_field`, `id_next`, `_is_risky`, `_fm`, `_state_get`). The model advisor shells out via the existing `ZUKA_RUNNER`/`ZUKA_CLAUDE_CMD` injection and writes **only** to a new `docs/sessions/_ADVISOR.md` staging file. A new bash test harness under `scripts/zuka/test/` runs each command against a throwaway git-repo fixture.

**Tech Stack:** Bash 5, `jq`, `git`, `awk`/`sed`/`sort` (POSIX-ish), `date -d`. No bats (not installed) — a hand-rolled assert harness.

## Global Constraints

- **No new dependency** — Bash + `jq` + `git` + `tmux` only (ADR-031 / CLAUDE.md §3). Copy exact values.
- **Invariant 1 — model writes only `docs/sessions/_ADVISOR.md`.** Never `_BACKLOG.md`, a pointer, `_INDEX.md`, or a migration.
- **Invariant 2 — every id-mint / backlog / pointer mutation is a deterministic command a human ran.** No auto-promote, no self-directed NDS build.
- **Invariant 3 — Category-1 auto-retire is the ONLY autonomous backlog write**, and only when the row is `status=done` AND its cited id shows `DONE` in `_INDEX.md`.
- **Invariant 4 — the Category-2 premise gate lives at promotion** (`cmd_session new`) and blocks the empty-session trap.
- **Invariant 5 — money/trust/NDS keep their existing human gates.** Adds no new autonomy near `payment_rails`/`trust_os`/founder-directed.
- **Commit conventions** — commit to `main` by explicit path; **no AI co-author trailer** (project convention). Session/tooling docs commit straight to main.
- **Backlog table columns** (1 empty)·2=slug·3=track·4=status·5=source·6=needs·7=unblocks·8=added·9=desc. Rows live between `<!-- ZUKA-BACKLOG-TABLE -->` and `<!-- /ZUKA-BACKLOG-TABLE -->`.
- **`_INDEX.md` build row format**: `| <id> | <date> | <slug> | <STATUS> | <domain> | <notes> | <parent> |` — col 3 = slug, col 4 = status (`DONE` when finalized).
- **Archive filename format**: `<ID>-<date>-<slug>.md` (e.g. `S034-2026-07-14-register-s011-vendor-events.md`).
- **`RISKY_DOMAINS`** = `payment_rails trust_os smart_bucket_qr schema_change` (existing, line ~415).

---

## File Structure

- `scripts/zuka/zuka` — **modify**. Add helpers + four new commands (`triage`, `go`, `digest`, `brainstorm`) + the Category-2 gate wired into `cmd_session new`. All additions grouped in a new `# ══ Intelligent backlog layer ══` section placed after `cmd_import` (~line 786) and before the ticker section; dispatch cases added to the main `case` block (~line 872).
- `scripts/zuka/test/lib.sh` — **create**. Fixture builder + assert helpers.
- `scripts/zuka/test/run.sh` — **create**. Test entrypoint; runs every `scripts/zuka/test/t_*.sh`.
- `scripts/zuka/test/t_*.sh` — **create** (one per feature task).
- `docs/sessions/_ADVISOR.md` — **created at runtime** by `zuka brainstorm` (a `.gitignore`d staging file; add to `.gitignore`).
- `docs/architecture/ADR-031-zuka-session-orchestrator.md` — **modify**. Append the amendment.
- `docs/sessions/README.md` — **modify**. Document the four new commands.

---

## Task 1: Test harness (fixture + asserts)

Locks the test rig before any feature. The real script derives `ROOT` from the cwd's git top-level and `SELF` from `$0`, so tests run the real script from inside a throwaway git repo seeded with a minimal `docs/sessions/` skeleton.

**Files:**
- Create: `scripts/zuka/test/lib.sh`
- Create: `scripts/zuka/test/run.sh`
- Create: `scripts/zuka/test/t_00_smoke.sh`

**Interfaces:**
- Produces (for all later test tasks):
  - `setup_fixture` — makes a temp git repo, exports `FIX` (its path), seeds `docs/sessions/{_BACKLOG.md,_INDEX.md,_TEMPLATE.md,NEXT.md,FLUTTER_NEXT.md,NEXT_DIRECTED.md}` and `docs/session-reviews/`, `.claude/state/`, `docs/sessions/archive/`. Leaves cwd = `$FIX`.
  - `zk <args…>` — runs the real script (`$REAL_ZUKA`) from `$FIX`, capturing combined output into `$OUT` and rc into `$RC`.
  - `backlog_row "<slug>|<track>|<status>|<source>|<needs>|<unblocks>|<added>|<desc>"` — appends one fixture backlog row.
  - `index_done "<id>|<date>|<slug>|<domain>"` — appends a `DONE` `_INDEX` row.
  - `archive_session "<id>-<date>-<slug>"` — touches an archive file.
  - `assert_contains "<needle>"`, `assert_not_contains "<needle>"` (check `$OUT`), `assert_file_contains <file> "<needle>"`, `assert_rc <n>`.
  - `report` — prints pass/fail totals; exits non-zero if any failed.

- [ ] **Step 1: Write `scripts/zuka/test/lib.sh`**

```bash
#!/usr/bin/env bash
# Test harness for the zuka orchestrator. No bats — plain bash asserts against a
# throwaway git-repo fixture. The real script derives ROOT from `git rev-parse`,
# so we run it from inside $FIX.
set -uo pipefail
REAL_ZUKA="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/zuka"
PASS=0; FAIL=0
_ok()  { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
_no()  { FAIL=$((FAIL+1)); printf '  FAIL %s\n     |%s\n' "$1" "${2:-}"; }

setup_fixture() {
  FIX="$(mktemp -d)"; export FIX
  ( cd "$FIX"
    git init -q; git config user.email t@t; git config user.name t
    mkdir -p docs/sessions/archive docs/session-reviews .claude/state
    cat > docs/sessions/_BACKLOG.md <<'EOF'
# backlog
<!-- ZUKA-BACKLOG-TABLE -->
| slug | track | status | source | needs | unblocks | added | desc |
|------|-------|--------|--------|-------|----------|-------|------|
<!-- /ZUKA-BACKLOG-TABLE -->
## Promoted
<!-- ZUKA-PROMOTED-LOG -->
<!-- /ZUKA-PROMOTED-LOG -->
EOF
    cat > docs/sessions/_INDEX.md <<'EOF'
# index
| ID | Date | Slug | Status | Domain | Notes | Parent |
|----|------|------|--------|--------|-------|--------|
<!-- ZUKA-INDEX-BUILD -->
EOF
    cat > docs/sessions/_TEMPLATE.md <<'EOF'
---
session_id:    "{{session_id}}"
date:          "{{date}}"
slug:          "{{slug}}"
parent_session: "{{parent_session}}"
task_domain:   ""
status:        "DRAFT"
---
# {{session_id}} — {{slug}}
EOF
    : > docs/sessions/NEXT.md
    : > docs/sessions/FLUTTER_NEXT.md
    : > docs/sessions/NEXT_DIRECTED.md
    git add -A; git commit -qm seed )
  cd "$FIX" || return 1
}

zk() { OUT="$("$REAL_ZUKA" "$@" 2>&1)"; RC=$?; return 0; }

backlog_row() {  # pipe-delimited 8 fields
  local IFS='|'; read -r sl tr st so ne un ad de <<<"$1"
  local row="| $sl | $tr | $st | $so | $ne | $un | $ad | $de |"
  local f="$FIX/docs/sessions/_BACKLOG.md" tmp; tmp="$(mktemp)"
  awk -v row="$row" '/\/ZUKA-BACKLOG-TABLE/ && !i {print row; i=1} {print}' "$f" > "$tmp" && mv "$tmp" "$f"
}
index_done() {  # id|date|slug|domain
  local IFS='|'; read -r id dt sl dm <<<"$1"
  printf '| %s | %s | %s | DONE | %s | note | seed |\n' "$id" "$dt" "$sl" "$dm" \
    >> "$FIX/docs/sessions/_INDEX.md"
}
archive_session() { : > "$FIX/docs/sessions/archive/$1.md"; }

assert_contains()      { case "$OUT" in *"$1"*) _ok "contains: $1";; *) _no "contains: $1" "$OUT";; esac; }
assert_not_contains()  { case "$OUT" in *"$1"*) _no "absent: $1" "$OUT";; *) _ok "absent: $1";; esac; }
assert_file_contains() { if grep -qF -- "$2" "$1"; then _ok "file $1 ~ $2"; else _no "file $1 ~ $2" "$(cat "$1")"; fi; }
assert_rc()            { if [ "$RC" = "$1" ]; then _ok "rc=$1"; else _no "rc=$1 (got $RC)" "$OUT"; fi; }
report() { printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"; [ "$FAIL" = 0 ]; }
```

- [ ] **Step 2: Write `scripts/zuka/test/run.sh`**

```bash
#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")"
. ./lib.sh
for t in t_*.sh; do [ -e "$t" ] || continue; printf '\n=== %s ===\n' "$t"; . "./$t"; done
report
```

- [ ] **Step 3: Write `scripts/zuka/test/t_00_smoke.sh` (exercises the harness on an existing command)**

```bash
setup_fixture
zk backlog add "a test idea about a screen" --track F
assert_rc 0
assert_contains "added:"
zk backlog ls
assert_contains "a test idea about a screen"
```

- [ ] **Step 4: Run the suite — expect green on existing behavior**

Run: `bash scripts/zuka/test/run.sh`
Expected: ends with `... 0 failed` (rc 0). Proves the fixture drives the real script.

- [ ] **Step 5: Commit**

```bash
chmod +x scripts/zuka/test/run.sh
git add scripts/zuka/test/lib.sh scripts/zuka/test/run.sh scripts/zuka/test/t_00_smoke.sh
git commit -m "test(zuka): add fixture-based bash test harness for the orchestrator"
```

---

## Task 2: Scoring helpers + ranked READY in `zuka triage`

**Files:**
- Modify: `scripts/zuka/zuka` (add helpers + `cmd_triage` skeleton + dispatch)
- Test: `scripts/zuka/test/t_10_rank.sh`

**Interfaces:**
- Consumes: `_backlog_rows`, `_field`, `_row_slug/_row_track/_row_status/_row_needs`, `TODAY`.
- Produces:
  - `_row_source <row>` → col 5; `_row_added <row>` → col 8.
  - `_source_rank <source>` → int (`review-carry`=3, `founder`=2, `discovered`=1, else 0).
  - `_age_days <YYYY-MM-DD>` → integer days since date (0 if unparseable).
  - `_leverage <slug>` → count of backlog rows whose `needs` == slug.
  - `_ready <row>` → rc 0 if track-inbox with satisfied needs (a need is unsatisfied when the needed slug is still `inbox`).
  - `_score_row <row>` → int `leverage*1000000 + source_rank*1000 + age_days`.
  - `_ranked_ready <track>` → emits `score<TAB>slug` lines for that track's ready items, ranked score-descending (the shared ranking primitive reused by `cmd_go` and `cmd_digest`).
  - `cmd_triage [track]` → prints, per track, a "RANKED READY" block ordered by score desc. (Cat-1/3/route/risk added in Tasks 3–5.)

- [ ] **Step 1: Write the failing test `scripts/zuka/test/t_10_rank.sh`**

```bash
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
```

- [ ] **Step 2: Run it — expect fail (unknown command `triage`)**

Run: `bash scripts/zuka/test/run.sh`
Expected: FAIL on `t_10_rank.sh` — `zuka: unknown command 'triage'` (rc≠0).

- [ ] **Step 3: Add helpers + `cmd_triage` to `scripts/zuka/zuka`**

Insert after `cmd_import()` (after ~line 786), before the ticker section:

```bash
# ══ Intelligent backlog layer (ADR-031 + amendment) ══════════════════════════
_row_source() { _field "$1" 5; }
_row_added()  { _field "$1" 8; }

_source_rank() { case "$1" in review-carry) echo 3;; founder) echo 2;; discovered) echo 1;; *) echo 0;; esac; }

_age_days() {  # YYYY-MM-DD → whole days since; 0 if unparseable
  local e n; e="$(date -d "$1" +%s 2>/dev/null)" || { echo 0; return; }
  n="$(date +%s)"; echo $(( (n - e) / 86400 ))
}

_leverage() {  # count backlog rows whose needs == $1
  local slug="$1" c=0 r
  while read -r r; do [ "$(_row_needs "$r")" = "$slug" ] && c=$((c+1)); done < <(_backlog_rows)
  echo "$c"
}

_ready() {  # rc0 if inbox + needs satisfied (needed slug not still inbox)
  local r="$1" ne ns
  [ "$(_row_status "$r")" = inbox ] || return 1
  ne="$(_row_needs "$r")"; [ -z "$ne" ] && return 0
  ns="$(_backlog_rows | while read -r x; do [ "$(_row_slug "$x")" = "$ne" ] && _row_status "$x"; done)"
  [ "$ns" = inbox ] && return 1 || return 0
}

_score_row() {  # int composite: leverage ≫ source ≫ age
  local r="$1" lev src age
  lev="$(_leverage "$(_row_slug "$r")")"; src="$(_source_rank "$(_row_source "$r")")"; age="$(_age_days "$(_row_added "$r")")"
  echo $(( lev*1000000 + src*1000 + age ))
}

_ranked_ready() {  # track → "score<TAB>slug" lines, ranked desc (shared by go/digest)
  local track="$1" r
  _backlog_rows | while read -r r; do
    [ "$(_row_track "$r")" = "$track" ] || continue
    _ready "$r" || continue
    printf '%d\t%s\n' "$(_score_row "$r")" "$(_row_slug "$r")"
  done | sort -rn
}

cmd_triage() {
  local only="${1:-}"; local tracks="S F NDS"; [ -n "$only" ] && { valid_track "$only" || die "triage [S|F|NDS]"; tracks="$only"; }
  echo "ZUKA triage — board brain  ($TODAY)"
  local track
  for track in $tracks; do
    echo "──────────────────────────────────────────────"
    echo "[$track] RANKED READY:"
    _ranked_ready "$track" | while IFS=$'\t' read -r sc sl; do
      printf '    • %-36s (score %s)  → zuka go %s\n' "$sl" "$sc" "$track"
    done
  done
  return 0
}
```

(Note for Task 4: the RANKED-READY block gains a 🔒 risk tag, so `cmd_triage` there keeps its own annotated loop rather than `_ranked_ready`; `cmd_go` and `cmd_digest` reuse `_ranked_ready` as-is.)

Add the dispatch case in the main `case "$cmd"` block (near `plan)` ~line 889):

```bash
    triage)  cmd_triage "$@" ;;
```

- [ ] **Step 4: Run it — expect pass**

Run: `bash scripts/zuka/test/run.sh`
Expected: `t_10_rank.sh` passes; `hub` printed before `leaf-old`; ends `0 failed`.

- [ ] **Step 5: Commit**

```bash
git add scripts/zuka/zuka scripts/zuka/test/t_10_rank.sh
git commit -m "feat(zuka): ranked READY in 'zuka triage' (leverage > source > age)"
```

---

## Task 3: Category-1 auto-retire (the only autonomous write)

**Files:**
- Modify: `scripts/zuka/zuka` (add `_row_cited_id`, `_index_status`, `_retire_cat1`; call it at the top of `cmd_triage`)
- Test: `scripts/zuka/test/t_20_cat1.sh`

**Interfaces:**
- Consumes: `_backlog_rows`, `_row_status`, `_row_desc`, `_row_slug`, `BACKLOG`, `INDEX`, `TODAY`, `log`.
- Produces:
  - `_row_cited_id <desc>` → first `(S|F|NDS)[0-9]{3}[A-Z]?` token in the text (empty if none).
  - `_index_status <id>` → the status cell (col 4) for that id in `_INDEX.md` (empty if absent).
  - `_retire_cat1` → deletes every inbox-table row that is `status=done` AND whose cited id has `_index_status = DONE`; appends an audit line to the promoted-log; echoes `retired: <slug> (delivered by <id>)` per removal. Returns count via stdout lines.

- [ ] **Step 1: Write the failing test `scripts/zuka/test/t_20_cat1.sh`**

```bash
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
grep -q "shipped-thing" docs/sessions/_BACKLOG.md && { echo "NOT RETIRED"; false; } || echo "retired ok"
```

- [ ] **Step 2: Run it — expect fail (no retire yet)**

Run: `bash scripts/zuka/test/run.sh`
Expected: FAIL — `retired: shipped-thing` absent; `shipped-thing` still in the file.

- [ ] **Step 3: Add helpers + wire into `cmd_triage`**

Add helpers in the intelligent-backlog section (before `cmd_triage`):

```bash
_row_cited_id() { echo "$1" | grep -oE '(S|F|NDS)[0-9]{3}[A-Z]?' | head -1; }

_index_status() {  # id → status cell (col 4) in _INDEX, empty if absent
  [ -f "$INDEX" ] || { echo ""; return; }
  awk -F'|' -v id="$1" 'NF>=5 {g=$2; gsub(/[[:space:]]/,"",g); if (g==id) {s=$5; gsub(/^[[:space:]]+|[[:space:]]+$/,"",s); print s; exit}}' "$INDEX"
}

_retire_cat1() {  # invariant 3: delete done-rows whose cited id is DONE in _INDEX
  [ -f "$BACKLOG" ] || return 0
  local r sl cid removed=""
  while read -r r; do
    [ "$(_row_status "$r")" = done ] || continue
    sl="$(_row_slug "$r")"; cid="$(_row_cited_id "$(_row_desc "$r")")"
    [ -n "$cid" ] || continue
    [ "$(_index_status "$cid")" = DONE ] || continue
    # delete the exact table row for this slug (between the markers)
    local tmp; tmp="$(mktemp)"
    awk -v slug="$sl" '
      /ZUKA-BACKLOG-TABLE/ && !/\/ZUKA-BACKLOG-TABLE/ {inb=1}
      /\/ZUKA-BACKLOG-TABLE/ {inb=0}
      inb && /^\|/ { s=$0; n=split(s,a,"|"); c=a[2]; gsub(/^[[:space:]]+|[[:space:]]+$/,"",c); if (c==slug) next }
      {print}
    ' "$BACKLOG" > "$tmp" && mv "$tmp" "$BACKLOG"
    # audit line into the promoted-log
    tmp="$(mktemp)"
    awk -v line="- retired $sl (delivered by $cid, confirmed DONE in _INDEX) — zuka triage $TODAY" \
      '/\/ZUKA-PROMOTED-LOG/ && !ins {print line; ins=1} {print}' "$BACKLOG" > "$tmp" && mv "$tmp" "$BACKLOG"
    echo "retired: $sl (delivered by $cid)"
    removed="$removed $sl"
  done < <(_backlog_rows)
  [ -n "$removed" ] && log "[triage] Cat-1 auto-retired:$removed"
  return 0
}
```

At the very top of `cmd_triage` body (right after the header `echo`), add:

```bash
  echo "Category-1 auto-retire (done + _INDEX-confirmed):"
  _retire_cat1
```

- [ ] **Step 4: Run it — expect pass**

Run: `bash scripts/zuka/test/run.sh`
Expected: `t_20_cat1.sh` green; `shipped-thing` gone, `claimed-thing` + `live-thing` retained; audit line present.

- [ ] **Step 5: Commit**

```bash
git add scripts/zuka/zuka scripts/zuka/test/t_20_cat1.sh
git commit -m "feat(zuka): Category-1 auto-retire in triage (done + _INDEX-DONE only)"
```

---

## Task 4: Category-3 stale flag, risk 🔒 tag, ambiguous-track list

**Files:**
- Modify: `scripts/zuka/zuka` (add `_infer_risky`, `STALE_DAYS`; extend `cmd_triage`)
- Test: `scripts/zuka/test/t_30_flags.sh`

**Interfaces:**
- Consumes: `_backlog_rows`, `_row_*`, `_age_days`, `_ready`, `_score_row`.
- Produces:
  - `STALE_DAYS="${ZUKA_STALE_DAYS:-21}"` (module-level).
  - `_infer_risky <desc>` → emits a domain tag (`payment_rails`|`trust_os`|`schema_change`) or empty, by keyword. Keywords: payment_rails ← `momo|flutterwave|payout|settle|commission|payment`; trust_os ← `trust|dimension`; schema_change ← `RLS|REVOKE|GRANT|SECURITY DEFINER|policy`.
  - `cmd_triage` gains, per track: a 🔒 tag next to ranked items whose desc infers risky; a `CAT-3 STALE (>Nd)` block; and (once, not per track) an `AMBIGUOUS TRACK (?)` block listing `?` rows.

- [ ] **Step 1: Write the failing test `scripts/zuka/test/t_30_flags.sh`**

```bash
setup_fixture
backlog_row "money-item|S|inbox|founder|||2026-07-14|add a momo payout settle path"
backlog_row "dusty|S|inbox|brainstorm|||2026-01-01|an ancient idea"
backlog_row "who-knows|?|inbox|brainstorm|||2026-07-14|something with no clear home"
ZUKA_STALE_DAYS=21 zk triage S
assert_contains "🔒"
assert_contains "CAT-3 STALE"
assert_contains "dusty"
zk triage        # all tracks → ambiguous block shows the ? item
assert_contains "AMBIGUOUS TRACK"
assert_contains "who-knows"
```

Note: `zk` runs the real script; to pass `ZUKA_STALE_DAYS` extend the harness `zk` to forward the environment — it already does (env inherits). The `ZUKA_STALE_DAYS=21 zk …` form sets it for that call.

- [ ] **Step 2: Run it — expect fail (no flags yet)**

Run: `bash scripts/zuka/test/run.sh`
Expected: FAIL — `🔒`, `CAT-3 STALE`, `AMBIGUOUS TRACK` all absent.

- [ ] **Step 3: Add `_infer_risky` + `STALE_DAYS` and extend `cmd_triage`**

Add near the other helpers:

```bash
STALE_DAYS="${ZUKA_STALE_DAYS:-21}"
_infer_risky() {  # desc → risk domain tag or empty
  local d="$1"
  echo "$d" | grep -qiE 'momo|flutterwave|payout|settle|commission|payment' && { echo payment_rails; return; }
  echo "$d" | grep -qiE '\btrust\b|dimension' && { echo trust_os; return; }
  echo "$d" | grep -qiE 'RLS|REVOKE|GRANT|SECURITY DEFINER|policy' && { echo schema_change; return; }
  echo ""
}
```

Replace the RANKED-READY printing loop in `cmd_triage` so it tags risk, and add the Cat-3 + ambiguous blocks. The per-track loop becomes:

```bash
  for track in $tracks; do
    echo "──────────────────────────────────────────────"
    echo "[$track] RANKED READY:"
    _backlog_rows | while read -r r; do
      [ "$(_row_track "$r")" = "$track" ] || continue
      _ready "$r" || continue
      local sl de risk lock; sl="$(_row_slug "$r")"; de="$(_row_desc "$r")"
      risk="$(_infer_risky "$de")"; lock=""; [ -n "$risk" ] && lock="🔒$risk "
      printf '%d\t%s\t%s\n' "$(_score_row "$r")" "$sl" "$lock"
    done | sort -rn | while IFS=$'\t' read -r sc sl lock; do
      printf '    • %s%-34s (score %s)  → zuka go %s\n' "$lock" "$sl" "$sc" "$track"
    done
    echo "[$track] CAT-3 STALE (>${STALE_DAYS}d, still relevant?):"
    _backlog_rows | while read -r r; do
      [ "$(_row_track "$r")" = "$track" ] && [ "$(_row_status "$r")" = inbox ] || continue
      [ "$(_age_days "$(_row_added "$r")")" -gt "$STALE_DAYS" ] && printf '    ~ %-34s (added %s)\n' "$(_row_slug "$r")" "$(_row_added "$r")"
    done
  done
  # ambiguous-track block: only when scanning all tracks
  if [ -z "$only" ]; then
    echo "──────────────────────────────────────────────"
    echo "AMBIGUOUS TRACK (?) — set one with: zuka route <slug> <S|F|NDS>"
    _backlog_rows | while read -r r; do
      [ "$(_row_track "$r")" = "?" ] && [ "$(_row_status "$r")" = inbox ] && printf '    ? %-34s %s\n' "$(_row_slug "$r")" "$(_row_desc "$r")"
    done
  fi
  return 0
```

(Remove the old simpler per-track `for` loop from Task 2/3 — this replaces it. Keep the Cat-1 call and header above it.)

- [ ] **Step 4: Run it — expect pass**

Run: `bash scripts/zuka/test/run.sh`
Expected: all `t_30_flags.sh` asserts green; earlier tests still green.

- [ ] **Step 5: Commit**

```bash
git add scripts/zuka/zuka scripts/zuka/test/t_30_flags.sh
git commit -m "feat(zuka): triage Cat-3 stale flag, 🔒 risk tag, ambiguous-track list"
```

---

## Task 5: Deterministic routing — `_infer_track` + `zuka route`

**Files:**
- Modify: `scripts/zuka/zuka` (add `_infer_track`, `cmd_route`; use `_infer_track` to auto-fill on `backlog add` when track is `?`; dispatch `route`)
- Test: `scripts/zuka/test/t_40_route.sh`

**Interfaces:**
- Consumes: `_backlog_rows`, `_row_*`, `BACKLOG`, `valid_track`, `die`.
- Produces:
  - `_infer_track <desc>` → `S`|`F`|`NDS`|`?`. Counts keyword hits per set; the strict single winner wins; tie or zero → `?`.
    - S ← `migration|RLS|RPC|schema|event store|ledger|REVOKE|GRANT|SECURITY DEFINER|index|pgTAP|trigger|edge function|pgmq|postgres`
    - F ← `screen|widget|flutter|lib/|navigation|design token|console|UI|flow|app screen|riverpod`
    - NDS ← `audit|evaluate|recommend|strategy|founder-directed|roadmap`
  - `cmd_route <slug> <track>` → sets col 3 of that backlog row to `<track>` (deterministic, human-run); prints `routed: <slug> → <track>`.
  - `cmd_backlog add`: when the caller did not pass `--track` (track still `?`), fill it via `_infer_track "$desc"` and print the inferred value; leave `?` if inference is `?`.

- [ ] **Step 1: Write the failing test `scripts/zuka/test/t_40_route.sh`**

```bash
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
```

- [ ] **Step 2: Run it — expect fail (no inference, no `route`)**

Run: `bash scripts/zuka/test/run.sh`
Expected: FAIL — adds show `[?/…]`; `route` is an unknown backlog subcommand.

- [ ] **Step 3: Add `_infer_track`, `cmd_route`, and auto-fill in `cmd_backlog add`**

Add helpers:

```bash
_kw_count() { echo "$1" | grep -oiE "$2" | wc -l | tr -d ' '; }
_infer_track() {  # desc → S|F|NDS|? (strict single winner)
  local d="$1" s f n
  s="$(_kw_count "$d" 'migration|RLS|RPC|schema|ledger|REVOKE|GRANT|SECURITY DEFINER|index|pgTAP|trigger|edge function|pgmq|postgres')"
  f="$(_kw_count "$d" 'screen|widget|flutter|lib/|navigation|design token|console|UI|flow|riverpod')"
  n="$(_kw_count "$d" 'audit|evaluate|recommend|strategy|founder-directed|roadmap')"
  # strict winner: exactly one set has the unique max and it's > 0
  local max=$s; [ "$f" -gt "$max" ] && max=$f; [ "$n" -gt "$max" ] && max=$n
  [ "$max" -eq 0 ] && { echo "?"; return; }
  local hits=0 who="?"
  [ "$s" -eq "$max" ] && { hits=$((hits+1)); who=S; }
  [ "$f" -eq "$max" ] && { hits=$((hits+1)); who=F; }
  [ "$n" -eq "$max" ] && { hits=$((hits+1)); who=NDS; }
  [ "$hits" -eq 1 ] && echo "$who" || echo "?"
}

cmd_route() {  # deterministic, human-run track set
  local slug="${1:-}" track="${2:-}"
  [ -n "$slug" ] && valid_track "$track" || die "route <slug> <S|F|NDS>"
  _slug_exists "$slug" || die "no backlog slug '$slug'"
  local tmp; tmp="$(mktemp)"
  awk -v slug="$slug" -v tr="$track" '
    /ZUKA-BACKLOG-TABLE/ && !/\/ZUKA-BACKLOG-TABLE/ {inb=1}
    /\/ZUKA-BACKLOG-TABLE/ {inb=0}
    inb && /^\|/ { s=$0; n=split(s,a,"|"); c=a[2]; gsub(/^[[:space:]]+|[[:space:]]+$/,"",c);
      if (c==slug) { a[3]=" " tr " "; out=a[1]; for(i=2;i<=n;i++) out=out "|" a[i]; print out; next } }
    {print}
  ' "$BACKLOG" > "$tmp" && mv "$tmp" "$BACKLOG"
  echo "routed: $slug → $track"
}
```

In `cmd_backlog add`, after `track` is parsed and before building the row, add inference when the flag was not supplied. Change the default sentinel: initialize `track=""`, and after the arg loop:

```bash
      # infer track when the caller didn't pass one
      if [ -z "$track" ]; then track="$(_infer_track "$desc")"; fi
```

(Keep the row build using `$track`; `?` remains valid.) Add the dispatch case in `cmd_backlog`'s `case`:

```bash
    route) cmd_route "$@" ;;
```

and a top-level dispatch alias near `plan)`:

```bash
    route)   cmd_route "$@" ;;
```

Update the `cmd_backlog` unknown-subcommand `die` string to include `route`.

- [ ] **Step 4: Run it — expect pass**

Run: `bash scripts/zuka/test/run.sh`
Expected: all `t_40_route.sh` asserts green; the four adds show `[S/`, `[F/`, `[NDS/`, `[?/`.

- [ ] **Step 5: Commit**

```bash
git add scripts/zuka/zuka scripts/zuka/test/t_40_route.sh
git commit -m "feat(zuka): deterministic track inference on 'backlog add' + 'zuka route'"
```

---

## Task 6: Category-2 premise gate + `zuka go`

**Files:**
- Modify: `scripts/zuka/zuka` (add `_slug_delivered`; gate in `cmd_session new`; add `cmd_go`; dispatch `go`)
- Test: `scripts/zuka/test/t_50_gate.sh`

**Interfaces:**
- Consumes: `_all_id_tokens` sources, `ARCHIVE`, `INDEX`, `_index_status`, `id_next`, `pointer_for`, `cmd_session`, `cmd_triage` scoring.
- Produces:
  - `_slug_delivered <slug>` → rc 0 (and echoes the delivering id) if an archived session file `*-<slug>.md` exists whose id is `DONE` in `_INDEX.md`.
  - `cmd_session new` gains a pre-mint guard: if `_slug_delivered "$SLUG"` and `ZUKA_FORCE` unset → `die` with `already delivered by <id> — no build (retire via: zuka triage). Override: ZUKA_FORCE=1`.
  - `cmd_go <track>` → picks that track's top-ranked ready slug (reusing the Task-2/4 scoring), then calls `cmd_promote <slug> <track>` (which runs the gate). Prints the pick first.

- [ ] **Step 1: Write the failing test `scripts/zuka/test/t_50_gate.sh`**

```bash
setup_fixture
# an already-delivered slug: archived session + DONE in _INDEX
archive_session "S034-2026-07-14-register-vendor-events"
index_done "S034|2026-07-14|register-vendor-events|infra"
backlog_row "register-vendor-events|S|inbox|review-carry|||2026-07-01|re-add of a shipped premise"
# promotion must be refused
zk backlog promote register-vendor-events S
assert_rc 1
assert_contains "already delivered by S034"
# a fresh slug promotes fine, minting the next id
backlog_row "brand-new-thing|S|inbox|founder|||2026-07-14|genuinely new backend work"
zk backlog promote brand-new-thing S
assert_rc 0
assert_contains "minted S035"
# zuka go picks the top-ranked ready item for a track and promotes it
setup_fixture
backlog_row "only-ready|F|inbox|founder|||2026-07-14|the one ready flutter item"
zk go F
assert_rc 0
assert_contains "only-ready"
assert_contains "minted F001"
```

- [ ] **Step 2: Run it — expect fail (no gate, no `go`)**

Run: `bash scripts/zuka/test/run.sh`
Expected: FAIL — promote of `register-vendor-events` succeeds (mints an id) instead of being refused; `go` unknown.

- [ ] **Step 3: Add `_slug_delivered`, the gate, and `cmd_go`**

Add helper:

```bash
_slug_delivered() {  # echoes delivering id + rc0 if slug shipped as a DONE session
  local slug="$1" f base id
  for f in "$ARCHIVE"/*-"$slug".md; do
    [ -e "$f" ] || continue
    base="$(basename "$f" .md)"; id="$(echo "$base" | grep -oE '^(S|F|NDS)[0-9]{3}[A-Z]?')"
    [ -n "$id" ] || continue
    if [ "$(_index_status "$id")" = DONE ]; then echo "$id"; return 0; fi
  done
  return 1
}
```

In `cmd_session new`, immediately after `[ -n "$SLUG" ] || die …` and before minting `ID`, insert the gate:

```bash
  local _dlv; if [ -z "${ZUKA_FORCE:-}" ] && _dlv="$(_slug_delivered "$SLUG")"; then
    die "premise gate: '$SLUG' already delivered by $_dlv — no build (retire via: zuka triage). Override with ZUKA_FORCE=1"
  fi
```

Add `cmd_go`:

```bash
cmd_go() {
  local track="${1:-}"; valid_track "$track" || die "go <S|F|NDS>"
  local top; top="$(_ranked_ready "$track" | head -1 | cut -f2)"
  [ -n "$top" ] || die "no ready item for track $track (see: zuka triage $track)"
  echo "top-ranked ready for $track: $top → promoting…"
  cmd_promote "$top" "$track"
}
```

(`_ranked_ready` is defined in Task 2; `cmd_go` consumes it.)

Add dispatch near `plan)`:

```bash
    go)      cmd_go "$@" ;;
```

- [ ] **Step 4: Run it — expect pass**

Run: `bash scripts/zuka/test/run.sh`
Expected: `t_50_gate.sh` green — refusal on the delivered slug (rc 1), clean mint on the fresh one, `zuka go F` promotes `only-ready` as `F001`.

- [ ] **Step 5: Commit**

```bash
git add scripts/zuka/zuka scripts/zuka/test/t_50_gate.sh
git commit -m "feat(zuka): Category-2 premise gate at promotion + 'zuka go' one-command activate"
```

---

## Task 7: `zuka digest` — founder analytics

**Files:**
- Modify: `scripts/zuka/zuka` (add `cmd_digest`; dispatch)
- Test: `scripts/zuka/test/t_60_digest.sh`

**Interfaces:**
- Consumes: `INDEX`, `STATE_DIR`, `_state_get`, `pointer_for`, `_backlog_rows`, `_ready`, `cmd_status` conventions, `date`.
- Produces:
  - `cmd_digest` → prints five sections: (1) ARMED GATES (from `$STATE_DIR/*.json` where phase=`awaiting-gate`, with remaining seconds or `no-countdown` when `gate_deadline=0`); (2) RECENTLY DONE (last 5 `DONE` build rows from `_INDEX`, excluding `R`-series); (3) PER-TRACK (each track's pointer id/slug/status + top ready slug); (4) BACKLOG HEALTH (counts: inbox / ready / blocked / stale / `?`); (5) THROUGHPUT (DONE rows in the last 7 days by track).
  - Opt-in push: when `ZUKA_DIGEST_INTERVAL` is set and > 0, the ticker writes `cmd_digest` output to `$STATE_DIR/DIGEST.md` (wired in Task-7 ticker note below); default off.

- [ ] **Step 1: Write the failing test `scripts/zuka/test/t_60_digest.sh`**

```bash
setup_fixture
index_done "S010|$(date +%F)|recent-win|ticketing"
backlog_row "ready-1|S|inbox|founder|||2026-07-14|a ready item"
backlog_row "blocked-1|S|inbox|discovered|ready-x||2026-07-14|blocked on a missing slug"
backlog_row "ready-x|S|inbox|founder|||2026-07-14|the blocker (still inbox)"
zk digest
assert_rc 0
assert_contains "ARMED GATES"
assert_contains "RECENTLY DONE"
assert_contains "recent-win"
assert_contains "BACKLOG HEALTH"
assert_contains "THROUGHPUT"
```

- [ ] **Step 2: Run it — expect fail (unknown command)**

Run: `bash scripts/zuka/test/run.sh`
Expected: FAIL — `zuka: unknown command 'digest'`.

- [ ] **Step 3: Add `cmd_digest`**

```bash
cmd_digest() {
  echo "ZUKA digest — founder board  ($TODAY)"
  echo "════════════════════════════════════════════════"
  echo "ARMED GATES:"
  local any=0 f jid ph dl now left
  if [ -d "$STATE_DIR" ]; then
    for f in "$STATE_DIR"/*.json; do
      [ -e "$f" ] || continue
      jid="$(basename "$f" .json)"; ph="$(_state_get "$jid" phase)"
      [ "$ph" = awaiting-gate ] || continue
      any=1; dl="$(_state_get "$jid" gate_deadline)"
      if [ "$dl" = 0 ]; then left="no-countdown (money/trust — zuka confirm $jid)";
      else now="$(date +%s)"; left="$(( dl - now ))s left"; fi
      printf '    %-8s %-14s %s\n' "$jid" "$(_state_get "$jid" slug)" "$left"
    done
  fi
  [ "$any" = 0 ] && echo "    (none armed)"
  echo "────────────────────────────────────────────────"
  echo "RECENTLY DONE (last 5):"
  awk -F'|' 'NF>=5 {id=$2; st=$5; gsub(/[[:space:]]/,"",id); gsub(/^[ \t]+|[ \t]+$/,"",st);
    if (st=="DONE" && id ~ /^(S|F|NDS)[0-9]/) print $2"|"$3"|"$4}' "$INDEX" 2>/dev/null | tail -5 |
    while IFS='|' read -r id dt sl; do printf '    %s %s %s\n' "$id" "$dt" "$sl"; done
  echo "────────────────────────────────────────────────"
  echo "PER-TRACK:"
  local track ptr sid slug top
  for track in S F NDS; do
    ptr="$(pointer_for "$track")"; sid=""; slug=""
    [ -f "$ptr" ] && { sid="$(_fm "$ptr" session_id)"; slug="$(_fm "$ptr" slug)"; }
    top="$(_ranked_ready "$track" | head -1 | cut -f2)"
    printf '    %-4s next-ptr: %-8s %-24s  top-ready: %s\n' "$track" "${sid:-–}" "${slug:-–}" "${top:-–}"
  done
  echo "────────────────────────────────────────────────"
  echo "BACKLOG HEALTH:"
  local nin=0 nready=0 nblk=0 nstale=0 namb=0 r
  while read -r r; do
    [ "$(_row_status "$r")" = inbox ] || continue
    nin=$((nin+1))
    [ "$(_row_track "$r")" = "?" ] && namb=$((namb+1))
    if _ready "$r"; then nready=$((nready+1)); else [ -n "$(_row_needs "$r")" ] && nblk=$((nblk+1)); fi
    [ "$(_age_days "$(_row_added "$r")")" -gt "$STALE_DAYS" ] && nstale=$((nstale+1))
  done < <(_backlog_rows)
  printf '    inbox:%d  ready:%d  blocked:%d  stale(>%dd):%d  no-track:%d\n' "$nin" "$nready" "$nblk" "$STALE_DAYS" "$nstale" "$namb"
  echo "────────────────────────────────────────────────"
  echo "THROUGHPUT (DONE in last 7 days):"
  local cutoff; cutoff="$(date -d '7 days ago' +%s 2>/dev/null || echo 0)"
  for track in S F NDS; do
    local c
    c="$(awk -F'|' -v tr="$track" -v cut="$cutoff" 'NF>=5{id=$2;dt=$3;st=$5;
      gsub(/[[:space:]]/,"",id);gsub(/^[ \t]+|[ \t]+$/,"",dt);gsub(/^[ \t]+|[ \t]+$/,"",st);
      if(st=="DONE" && id ~ "^"tr"[0-9]"){cmd="date -d \""dt"\" +%s"; cmd|getline e; close(cmd); if(e>=cut)n++}} END{print n+0}' "$INDEX" 2>/dev/null)"
    printf '    %-4s %s\n' "$track" "$c"
  done
  return 0
}
```

Add dispatch near `plan)`:

```bash
    digest)  cmd_digest "$@" ;;
```

- [ ] **Step 4: Run it — expect pass**

Run: `bash scripts/zuka/test/run.sh`
Expected: `t_60_digest.sh` green — all five section headers present, `recent-win` in RECENTLY DONE.

- [ ] **Step 5: Wire opt-in push into the ticker**

In `cmd_ticker` (the background loop that calls `cmd_tick`), add — guarded — after each tick:

```bash
    if [ -n "${ZUKA_DIGEST_INTERVAL:-}" ] && [ "${ZUKA_DIGEST_INTERVAL:-0}" -gt 0 ]; then
      "$SELF" digest > "$STATE_DIR/DIGEST.md" 2>/dev/null || true
    fi
```

(If `cmd_ticker`'s loop structure differs, place the write once per loop iteration. Default: env unset → no push.)

- [ ] **Step 6: Commit**

```bash
git add scripts/zuka/zuka scripts/zuka/test/t_60_digest.sh
git commit -m "feat(zuka): 'zuka digest' founder analytics + opt-in ticker push"
```

---

## Task 8: Model advisor — `zuka brainstorm` (staging-file-only)

**Files:**
- Modify: `scripts/zuka/zuka` (add `cmd_brainstorm`; dispatch; `.gitignore` `_ADVISOR.md`)
- Modify: `.gitignore`
- Test: `scripts/zuka/test/t_70_advisor.sh`

**Interfaces:**
- Consumes: `ZUKA_RUNNER`/`ZUKA_CLAUDE_CMD` injection pattern (mirror `_run_job` at ~line 430), `SESS`, `valid_track`.
- Produces:
  - `ADVISOR="$SESS/_ADVISOR.md"` (module-level path).
  - `cmd_brainstorm [track]` → builds a prompt (repo state + backlog + Bible pointers) and invokes the model **whose only permitted output target is `$ADVISOR`**. In real mode the model is instructed to print candidate rows; the command writes model stdout to `$ADVISOR`. With `ZUKA_RUNNER` set (tests/CI), the runner is called `advise <track> <cwd> <promptfile> <outfile>` and its output is redirected to `$ADVISOR`. **The command touches no other file** (invariant 1). For `NDS`, the header notes "founder approval required before promote" (invariant 5).

- [ ] **Step 1: Write the failing test `scripts/zuka/test/t_70_advisor.sh`**

```bash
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
```

Note: `_ADVISOR.md` lines use the `[S|F|NDS] desc` shape `cmd_import` already parses.

- [ ] **Step 2: Run it — expect fail (unknown command)**

Run: `bash scripts/zuka/test/run.sh`
Expected: FAIL — `zuka: unknown command 'brainstorm'`.

- [ ] **Step 3: Add `cmd_brainstorm`**

```bash
ADVISOR="$SESS/_ADVISOR.md"
cmd_brainstorm() {
  local track="${1:-}"; [ -n "$track" ] && { valid_track "$track" || die "brainstorm [S|F|NDS]"; }
  local promptf outf; promptf="$(mktemp)"; outf="$(mktemp)"
  {
    echo "You are the ZUKA orchestrator's planning advisor. Propose NEW candidate session ideas."
    echo "OUTPUT CONTRACT: emit ONLY lines of the form '[S|F|NDS] <one-line idea>'. No prose, no code."
    echo "Ground them in the current backlog and the Bible; do not repeat an existing backlog slug."
    [ -n "$track" ] && echo "Bias toward track: $track."
    echo "--- CURRENT BACKLOG ---"; _backlog_rows
  } > "$promptf"
  # Invariant 1: the model's output goes ONLY to $ADVISOR. Injectable runner for tests/CI.
  if [ -n "${ZUKA_RUNNER:-}" ]; then
    "$ZUKA_RUNNER" advise "${track:-all}" "$ROOT" "$promptf" "$outf" > "$outf" 2>/dev/null || true
  else
    ( cd "$ROOT" && ${ZUKA_CLAUDE_CMD:-claude} ${ZUKA_CLAUDE_FLAGS:--p --permission-mode plan} < "$promptf" ) > "$outf" 2>/dev/null || true
  fi
  {
    echo "# ZUKA advisor — candidate ideas (staging only; import to accept)"
    echo "# generated $TODAY by 'zuka brainstorm ${track:-all}'. Model output NEVER touches authoritative state."
    [ "${track:-}" = NDS ] && echo "# NDS: founder approval required before promote (§6 gate)."
    echo
    grep -E '^\[(S|F|NDS)\]' "$outf" || cat "$outf"
  } > "$ADVISOR"
  echo "advisor wrote $(basename "$ADVISOR") — review, then: zuka backlog import docs/sessions/_ADVISOR.md"
}
```

Note the real-mode flag default is `--permission-mode plan` (read-only), reinforcing invariant 1 even for a live model.

Add dispatch near `plan)`:

```bash
    brainstorm) cmd_brainstorm "$@" ;;
```

- [ ] **Step 4: Add `_ADVISOR.md` to `.gitignore`**

Append to `.gitignore`:

```
docs/sessions/_ADVISOR.md
```

- [ ] **Step 5: Run it — expect pass**

Run: `bash scripts/zuka/test/run.sh`
Expected: `t_70_advisor.sh` green — `_ADVISOR.md` written with the candidate line, backlog byte-identical (invariant 1), importer consumes it.

- [ ] **Step 6: Commit**

```bash
git add scripts/zuka/zuka .gitignore scripts/zuka/test/t_70_advisor.sh
git commit -m "feat(zuka): 'zuka brainstorm' model advisor — staging-file-only (invariant 1)"
```

---

## Task 9: ADR-031 amendment + README docs

**Files:**
- Modify: `docs/architecture/ADR-031-zuka-session-orchestrator.md` (append amendment)
- Modify: `docs/sessions/README.md` (document `triage`/`go`/`digest`/`brainstorm`/`route`)

**Interfaces:** none (docs only). No code, no test cycle — this is the governance record required by CLAUDE.md §3 for putting a model in the planning layer.

- [ ] **Step 1: Append the amendment to ADR-031**

Add a new section at the end of `docs/architecture/ADR-031-zuka-session-orchestrator.md`:

```markdown
## Amendment — model-assisted planning (2026-07-15)

**Status:** ACCEPTED (founder, brainstorm 2026-07-15). Spec:
`docs/superpowers/specs/2026-07-15-zuka-intelligent-backlog-design.md`.

The orchestrator gains an intelligent backlog layer. The deterministic spine
(`zuka triage` ranking/routing/Cat-1 retire, `zuka go`, `zuka route`,
`zuka digest`) is a pure extension of existing file-based commands — no new
dependency — and needs no separate ADR. Putting a model in the **planning**
layer (`zuka brainstorm` + the NDS auto-recommend step, both via `claude -p`)
is the Adaptive-Zone move this amendment records, under five binding invariants:

1. **The model writes only `docs/sessions/_ADVISOR.md`** — never `_BACKLOG.md`,
   a pointer, `_INDEX.md`, or a migration. Real-mode runs use `--permission-mode
   plan` (read-only) as defense in depth.
2. **Every id-mint / backlog / pointer mutation is a deterministic command a
   human ran** (`zuka go`, `zuka backlog import/promote`, the `triage` Cat-1
   sweep). No auto-promote; no self-directed NDS build.
3. **Category-1 auto-retire is the only autonomous backlog write**, gated on
   `status=done` AND the cited id showing `DONE` in `_INDEX.md` — mechanically
   certain and git-reversible.
4. **The Category-2 premise gate lives at promotion** and refuses to mint an id
   for a slug already delivered as a `DONE` session (closes the F004/F005
   empty-session trap from the scheduling side; overridable only via
   `ZUKA_FORCE=1`).
5. **Money/trust/NDS keep their existing gates** — the Phase-2 money/trust
   exemption and the NDS §6 founder-approval gate are untouched; the layer adds
   no autonomy near them.

**Reversibility:** disabling `zuka brainstorm` and the NDS auto-recommend leaves
the deterministic spine fully functional; the amendment adds no dependency.
```

- [ ] **Step 2: Document the commands in `docs/sessions/README.md`**

Under the `## The zuka orchestrator` section, add a subsection:

```markdown
### Intelligent backlog (ADR-031 amendment, 2026-07-15)
- `zuka triage [track]` — the board brain: auto-retires delivered rows (Cat-1),
  ranks READY (leverage > source > age), flags stale (Cat-3) and 🔒 risk items,
  lists ambiguous-track (`?`) rows. Model-free, safe to run anytime.
- `zuka go <track>` — activate the top-ranked ready item (mints id + scaffolds
  the prompt); runs the Category-2 premise gate first.
- `zuka route <slug> <track>` — set a `?` row's track by hand.
- `zuka digest` — founder analytics: armed-gate countdowns, recently DONE,
  per-track state, backlog health, 7-day throughput. Opt-in ticker push via
  `ZUKA_DIGEST_INTERVAL`.
- `zuka brainstorm [track]` — opt-in model advisor; proposes candidate ideas into
  `docs/sessions/_ADVISOR.md` (staging only — never authoritative state). Accept
  via `zuka backlog import docs/sessions/_ADVISOR.md`.
```

- [ ] **Step 3: Run the full suite once more — expect all green**

Run: `bash scripts/zuka/test/run.sh`
Expected: `0 failed`.

- [ ] **Step 4: Commit**

```bash
git add docs/architecture/ADR-031-zuka-session-orchestrator.md docs/sessions/README.md
git commit -m "docs(ADR-031): amendment — model-assisted planning (staging-only, human-gated) + README commands"
```

---

## Self-Review (author checklist — completed)

**Spec coverage:** §3.1 triage ranking → Task 2; Cat-1 → Task 3; Cat-3 + 🔒 + ambiguous → Task 4; §3.2 routing → Task 5; §3.3 `go` + Cat-2 gate → Task 6; §3.4 advisor → Task 8; §3.5 NDS approval note → Task 8 header + Task 9 amendment; §3.6 digest → Task 7; §4 ADR amendment → Task 9; §5 testing → harness Task 1 + one `t_*.sh` per feature. No gaps.

**Placeholder scan:** every code step shows complete bash; no TBD/TODO/"handle edge cases". Clean.

**Type/name consistency:** helper names are stable across tasks — `_score_row`, `_ready`, `_leverage`, `_source_rank`, `_age_days`, `_row_source`, `_row_added`, `_infer_track`, `_infer_risky`, `_row_cited_id`, `_index_status`, `_slug_delivered` — each defined once (Tasks 2–6) and reused by `cmd_triage`/`cmd_go`/`cmd_digest` with matching signatures.

**Known caveat for the implementer:** `_infer_risky`'s `schema_change` keyword set (`RLS|REVOKE|GRANT|SECURITY DEFINER|policy`) is deliberately narrow to avoid tagging every migration 🔒; it is tunable. The Cat-2 gate matches on **exact slug** against archived DONE sessions (per spec §3.3 pinned to exact-slug); fuzzy-desc matching is explicitly out of scope.
