#!/usr/bin/env bash
# =============================================================================
# ZUKA Orchestration Installer
# Verifies tooling state, backs up every file, then wires Superpowers-style
# governance + prompt frameworks into the global and project CLAUDE.md files.
#
# PHILOSOPHY: verify-then-act. This script NEVER asserts a tool is installed
# without checking. Unverified things are written as PENDING, never as done.
# Every file is backed up before it is touched. Re-runnable (idempotent).
#
#   Usage:
#     ./zuka_orchestration_install.sh --dry-run     # show what would happen
#     ./zuka_orchestration_install.sh               # do it (with confirmation)
#     ZUKA_ROOT=~/zuka ./zuka_orchestration_install.sh   # override project path
#
# Founder: Kiyingi James (Ying)
#
# GOVERNANCE (ADR-024, 2026-07-10): the tooling this script installs is
# ratified by docs/architecture/ADR-024.md. Any change to the layer set
# requires an ADR FIRST. After any re-run, RE-APPLY the agency-agents trim
# (232 -> the 16-agent keep set in ADR-024 / fable-bible 07 §4) — this script
# manages ~/.claude/agents/ outside git and will restore the full 232.
# =============================================================================
set -uo pipefail

# ---- config ----------------------------------------------------------------
ZUKA_ROOT="${ZUKA_ROOT:-$HOME/zuka}"
CLAUDE_HOME="${CLAUDE_HOME:-$HOME/.claude}"
GLOBAL_CLAUDE_MD="$CLAUDE_HOME/CLAUDE.md"
PROJECT_CLAUDE_MD="$ZUKA_ROOT/CLAUDE.md"
GLOBAL_AGENTS_DIR="$CLAUDE_HOME/agents"
GSTACK_DIR="$CLAUDE_HOME/skills/gstack"
PROJECT_AGENTS_DIR="$ZUKA_ROOT/.claude/agents"
PROJECT_SKILLS_DIR="$ZUKA_ROOT/docs/skills"
FRAMEWORKS_DOC="$ZUKA_ROOT/docs/ZUKA_Prompt_Frameworks.md"
CLAUDE_JSON="${CLAUDE_JSON:-$HOME/.claude.json}"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$ZUKA_ROOT/docs/_backups/orchestration-$TS"

DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1

# markers so re-runs replace, not duplicate
G_START="# >>> ZUKA SUPERPOWERS GOVERNANCE >>>"
G_END="# <<< ZUKA SUPERPOWERS GOVERNANCE <<<"
P_START="<!-- >>> ZUKA ORCHESTRATION (managed by installer) >>> -->"
P_END="<!-- <<< ZUKA ORCHESTRATION (managed by installer) <<< -->"

# ---- helpers (log to stderr so $() capture stays clean) --------------------
c_blue='\033[0;34m'; c_grn='\033[0;32m'; c_yel='\033[1;33m'; c_red='\033[0;31m'; c_rst='\033[0m'
log()  { printf "${c_blue}[*]${c_rst} %s\n" "$*" >&2; }
ok()   { printf "${c_grn}[ok]${c_rst} %s\n" "$*" >&2; }
warn() { printf "${c_yel}[!]${c_rst} %s\n" "$*" >&2; }
err()  { printf "${c_red}[x]${c_rst} %s\n" "$*" >&2; }
run()  { if [[ $DRY_RUN -eq 1 ]]; then printf "    would: %s\n" "$*" >&2; else eval "$*"; fi; }

backup() {  # backup $1 if it exists
  local f="$1"
  [[ -f "$f" ]] || return 0
  if [[ $DRY_RUN -eq 1 ]]; then printf "    would back up: %s\n" "$f" >&2; return 0; fi
  mkdir -p "$BACKUP_DIR"
  cp "$f" "$BACKUP_DIR/$(echo "$f" | sed 's#/#_#g')"
}

# replace a marked block in a file, or append it if absent
upsert_block() {  # $1=file  $2=start  $3=end  $4=content
  local file="$1" start="$2" end="$3" content="$4"
  if [[ $DRY_RUN -eq 1 ]]; then
    if [[ -f "$file" ]] && grep -qF "$start" "$file"; then
      printf "    would REPLACE managed block in %s\n" "$file" >&2
    else
      printf "    would APPEND managed block to %s\n" "$file" >&2
    fi
    return 0
  fi
  mkdir -p "$(dirname "$file")"; touch "$file"
  if grep -qF "$start" "$file"; then
    # delete old block
    local tmp; tmp="$(mktemp)"
    awk -v s="$start" -v e="$end" '
      $0==s {skip=1} skip && $0==e {skip=0; next} !skip {print}
    ' "$file" > "$tmp" && mv "$tmp" "$file"
  fi
  { printf "\n%s\n" "$start"; printf "%s\n" "$content"; printf "%s\n" "$end"; } >> "$file"
}

# ===========================================================================
log "ZUKA Orchestration Installer  ($([[ $DRY_RUN -eq 1 ]] && echo DRY-RUN || echo LIVE))"
log "Project root: $ZUKA_ROOT"
echo >&2

# ---- 0. sanity -------------------------------------------------------------
if [[ ! -d "$ZUKA_ROOT" ]]; then
  err "ZUKA_ROOT not found: $ZUKA_ROOT"
  err "Run the workspace bootstrap first, or set ZUKA_ROOT=/path ./<script>"
  exit 1
fi

# ===========================================================================
# 1. VERIFY ACTUAL STATE (the honest inventory — no assumptions)
# ===========================================================================
log "Step 1 — Verifying actual installed state (not assuming)…"

detect() { [[ -e "$1" ]] && echo "yes" || echo "no"; }

HAS_GLOBAL_CLAUDE=$(detect "$GLOBAL_CLAUDE_MD")
HAS_PROJECT_CLAUDE=$(detect "$PROJECT_CLAUDE_MD")
HAS_GSTACK=$(detect "$GSTACK_DIR")
HAS_GLOBAL_AGENTS=$(detect "$GLOBAL_AGENTS_DIR")
HAS_CLAUDE_JSON=$(detect "$CLAUDE_JSON")

GLOBAL_AGENT_COUNT=0
[[ -d "$GLOBAL_AGENTS_DIR" ]] && GLOBAL_AGENT_COUNT=$(find "$GLOBAL_AGENTS_DIR" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l | tr -d ' ')

PROJECT_AGENT_COUNT=0
[[ -d "$PROJECT_AGENTS_DIR" ]] && PROJECT_AGENT_COUNT=$(find "$PROJECT_AGENTS_DIR" -maxdepth 1 -name '*.md' 2>/dev/null | wc -l | tr -d ' ')

# check official plugins by grepping ~/.claude.json (best-effort; may be absent)
plugin_present() {  # $1=plugin name
  [[ -f "$CLAUDE_JSON" ]] || { echo "unknown"; return; }
  grep -q "$1" "$CLAUDE_JSON" 2>/dev/null && echo "yes" || echo "no"
}
HAS_SUPABASE=$(plugin_present "supabase")
HAS_GITHUB=$(plugin_present "github")
HAS_SENTRY=$(plugin_present "sentry")
HAS_SUPERPOWERS=$(plugin_present "superpowers")
HAS_BUN="no"; command -v bun >/dev/null 2>&1 && HAS_BUN="yes"

# discover ACTUAL project agent filenames (so routing never points at ghosts)
PROJECT_AGENT_FILES=""
if [[ -d "$PROJECT_AGENTS_DIR" ]]; then
  PROJECT_AGENT_FILES=$(find "$PROJECT_AGENTS_DIR" -maxdepth 1 -name '*.md' -exec basename {} \; 2>/dev/null | sort | tr '\n' ' ')
fi

# count bible volumes for accurate references
BIBLE_DIR="$ZUKA_ROOT/docs/architecture/bible-v4"
BIBLE_VOL_COUNT=0
[[ -d "$BIBLE_DIR" ]] && BIBLE_VOL_COUNT=$(find "$BIBLE_DIR" -maxdepth 1 -name '[0-9]*.md' 2>/dev/null | wc -l | tr -d ' ')

echo >&2
printf "  %-26s %s\n" "global CLAUDE.md:"      "$HAS_GLOBAL_CLAUDE" >&2
printf "  %-26s %s\n" "project CLAUDE.md:"     "$HAS_PROJECT_CLAUDE" >&2
printf "  %-26s %s (%s agents)\n" "global agency-agents:" "$HAS_GLOBAL_AGENTS" "$GLOBAL_AGENT_COUNT" >&2
printf "  %-26s %s\n" "gstack:"                "$HAS_GSTACK" >&2
printf "  %-26s %s\n" "bun (for gstack):"      "$HAS_BUN" >&2
printf "  %-26s %s\n" "supabase plugin:"       "$HAS_SUPABASE" >&2
printf "  %-26s %s\n" "github plugin:"         "$HAS_GITHUB" >&2
printf "  %-26s %s\n" "sentry plugin:"         "$HAS_SENTRY" >&2
printf "  %-26s %s\n" "superpowers:"           "$HAS_SUPERPOWERS" >&2
printf "  %-26s %s (%s found)\n" "ZUKA project agents:" "$([[ $PROJECT_AGENT_COUNT -gt 0 ]] && echo yes || echo no)" "$PROJECT_AGENT_COUNT" >&2
printf "  %-26s %s\n" "  → files:"             "${PROJECT_AGENT_FILES:-none}" >&2
printf "  %-26s %s volumes\n" "ZukaBibleV4:"   "$BIBLE_VOL_COUNT" >&2
echo >&2

# ===========================================================================
# 2. CONFIRM (skip in dry-run)
# ===========================================================================
if [[ $DRY_RUN -eq 0 ]]; then
  warn "This will MODIFY: $GLOBAL_CLAUDE_MD and $PROJECT_CLAUDE_MD"
  warn "Backups go to: $BACKUP_DIR"
  printf "${c_yel}Proceed? [y/N] ${c_rst}" >&2
  read -r reply
  [[ "$reply" =~ ^[Yy]$ ]] || { err "Aborted."; exit 1; }
fi

# ===========================================================================
# 3. BACK UP everything we touch
# ===========================================================================
log "Step 3 — Backing up files…"
backup "$GLOBAL_CLAUDE_MD"
backup "$PROJECT_CLAUDE_MD"
ok "Backups staged → $BACKUP_DIR"

# ===========================================================================
# 4. BUILD the honest status line for the governance block
# ===========================================================================
status_line() {  # $1=label $2=flag
  case "$2" in
    yes)     echo "$1: ACTIVE" ;;
    no)      echo "$1: PENDING (not detected — install then re-run)" ;;
    unknown) echo "$1: UNVERIFIED (~/.claude.json not readable)" ;;
  esac
}

# ===========================================================================
# 5. GLOBAL CLAUDE.md — Superpowers governance block (verified state)
# ===========================================================================
log "Step 5 — Writing global governance block…"

read -r -d '' GLOBAL_BLOCK <<EOF || true
# ── SUPERPOWERS GOVERNANCE (managed by zuka_orchestration_install.sh) ──
# Generated $TS. Re-run the installer to refresh. State below is VERIFIED,
# not assumed: PENDING means 'not detected on this machine'.

## Active Tooling Layers (detected state)
- L5 Governance  : $(status_line "Superpowers" "$HAS_SUPERPOWERS")
- L4 Lifecycle   : $(status_line "gstack" "$HAS_GSTACK")  [bun: $HAS_BUN]
- L4 Personas    : $(status_line "agency-agents" "$HAS_GLOBAL_AGENTS") ($GLOBAL_AGENT_COUNT agents)
- L4 Integrations: $(status_line "supabase" "$HAS_SUPABASE") · $(status_line "github" "$HAS_GITHUB") · $(status_line "sentry" "$HAS_SENTRY")
- L3 Project     : ZUKA project agents ($PROJECT_AGENT_COUNT in \$ZUKA_ROOT/.claude/agents/)
- L2 Authority   : ZUKA CLAUDE.md + ZukaBibleV4 ($BIBLE_VOL_COUNT volumes)
- L1 Domain      : ZUKA project skills (\$ZUKA_ROOT/docs/skills/)

## Universal Policies
- ALWAYS load the project CLAUDE.md before any L1–L4 tool.
- ALWAYS prefer the most SPECIFIC layer: a ZUKA project agent (L3) overrides an
  equivalent global agency-agents persona (L4) whenever the domain is ZUKA-specific.
- Global agency-agents personas default to generic patterns (microservices, k8s).
  They MUST NOT override ZUKA's locked Supabase-first stack (ADR-016). Use them
  for inspiration; defer to the ZUKA agent and the Bible for decisions.
- NEVER ship payment/trust/smart-bucket changes without the ZUKA security agent.
- ANY new dependency or stack change requires a formal ADR first (gstack, Ruflo,
  agency-agents included — if adopted, record the ADR).

## Prompt Framework Conventions
When a task arrives without explicit structure, reach for (not mandatory):
  RACE feature work · SOLVE constrained problem · TAG quick task · RTF agent work
  DREAM strategy/sprint · PACT trade-off/debug · CARE match-a-style · RISE notes→spec
See \$ZUKA_ROOT/docs/ZUKA_Prompt_Frameworks.md for the full reference.
EOF

upsert_block "$GLOBAL_CLAUDE_MD" "$G_START" "$G_END" "$GLOBAL_BLOCK"
ok "Global governance block written ($([[ $DRY_RUN -eq 1 ]] && echo dry-run))"

# ===========================================================================
# 6. PROJECT CLAUDE.md — orchestration routing (uses REAL agent filenames)
# ===========================================================================
log "Step 6 — Writing project orchestration block (routing to real agents)…"

# map a logical role to an actual file if present, else mark PENDING
agent_ref() {  # $1=substring to match in filename
  local match
  match=$(echo "$PROJECT_AGENT_FILES" | tr ' ' '\n' | grep -i "$1" | head -1)
  [[ -n "$match" ]] && echo "$match" || echo "($1 — PENDING: agent file not found)"
}

A_BACKEND=$(agent_ref "backend")
A_SECURITY=$(agent_ref "security")
A_REVIEWER=$(agent_ref "reviewer")
A_TESTER=$(agent_ref "tester")
A_LEGAL=$(agent_ref "legal")
A_GROWTH=$(agent_ref "growth")
A_DESIGNER=$(agent_ref "designer")
A_RESEARCHER=$(agent_ref "researcher")
A_REALITY=$(agent_ref "reality")

read -r -d '' PROJECT_BLOCK <<EOF || true
<!-- Generated $TS. Routing points at ACTUAL agent files detected at install. -->

## Superpowers Orchestration Rules

Routing maps a task domain to a ZUKA project agent (L3, Bible-aware) and any
global persona/plugin used for support. The ZUKA agent leads; the global persona
assists and never overrides the locked stack or the Bible.

### Domain → Agent Routing (real files)
| Domain | Gate | Plugin | ZUKA agent (leads) |
|---|---|---|---|
| payment_rails | careful + freeze payments/ | supabase | $A_SECURITY + $A_LEGAL |
| trust_os | freeze trust-os/ | supabase | $A_SECURITY + $A_REVIEWER |
| smart_bucket_qr | guard | — | $A_SECURITY |
| event_discovery | autoplan | supabase | $A_BACKEND |
| ticketing | autoplan | supabase | $A_BACKEND + $A_TESTER |
| offline_sync | careful | — | $A_BACKEND |
| schema_change | careful | supabase | $A_REVIEWER + $A_BACKEND |
| revenue_model | autoplan | — | $A_GROWTH |
| legal_compliance | careful | — | $A_LEGAL |
| ui_ux | — | — | $A_DESIGNER |
| research | — | — | $A_RESEARCHER |
| scope_check | — | — | $A_REALITY |
| error_triage | — | sentry | $A_TESTER |
| flutter_client | — | — | inline verify: \`flutter analyze\` + \`flutter test\` + mutation-teeth on the changed invariant · $A_REVIEWER (ADR-028 conformance) · $A_DESIGNER when pixels change (adopted 2026-07-13, RF004→F005→F004B thrice-validated) |

### Prompt Framework → Domain (reach-for, not mandatory)
payments→PACT · trust_os→PACT · offline_sync→SOLVE · event_discovery→DREAM
new_feature→RACE · schema_change→SOLVE · sprint→DREAM · agent_authoring→RTF
revenue→DREAM · design→CARE · research→RISE · legal→SOLVE · debug→PACT
(full reference: docs/ZUKA_Prompt_Frameworks.md)

### Hard Constraints (never override)
- ZUKA Wallet: implementation frozen pending NPS Act 2020 clearance.
- Payments (MTN MoMo / Airtel via Flutterwave): ZUKA security agent reviews
  before any ship. Vendor order money is VENDOR-DIRECT (Zuka is not an aggregator).
- Trust OS: raw trust dimensions are an RLS invariant — readable by no client role.
- Three MVP proofs: 60-second Go Live · zero-login discovery · 3-tap ticket —
  never regress; the reality-checker confirms before ship.
- ADR requirement: no new dependency or stack change without a formal ADR —
  this includes gstack, Superpowers, agency-agents, Ruflo if adopted.
EOF

upsert_block "$PROJECT_CLAUDE_MD" "$P_START" "$P_END" "$PROJECT_BLOCK"
ok "Project orchestration block written ($([[ $DRY_RUN -eq 1 ]] && echo dry-run))"

# ===========================================================================
# 7. Install the prompt-frameworks reference doc + skills scaffold
# ===========================================================================
log "Step 7 — Installing frameworks reference + skills scaffold…"
if [[ $DRY_RUN -eq 0 ]]; then
  mkdir -p "$PROJECT_SKILLS_DIR"
  if [[ -f "$(dirname "$0")/ZUKA_Prompt_Frameworks.md" ]]; then
    cp "$(dirname "$0")/ZUKA_Prompt_Frameworks.md" "$FRAMEWORKS_DOC"
    ok "Frameworks reference → $FRAMEWORKS_DOC"
  else
    warn "ZUKA_Prompt_Frameworks.md not next to installer; skipping copy."
  fi
  for s in payments trust-os offline-sync smart-bucket-qr ticketing event-discovery schema-contracts; do
    [[ -f "$PROJECT_SKILLS_DIR/$s.md" ]] || printf "# %s — domain skill (stub)\n\n> Author from the relevant ZukaBibleV4 volume.\n" "$s" > "$PROJECT_SKILLS_DIR/$s.md"
  done
  ok "Skills scaffold ensured → $PROJECT_SKILLS_DIR"
else
  run "mkdir -p $PROJECT_SKILLS_DIR && copy frameworks doc + 7 skill stubs"
fi

# ===========================================================================
# 8. gstack hint (don't auto-run external setup; just guide)
# ===========================================================================
if [[ "$HAS_GSTACK" == "yes" && "$HAS_BUN" == "no" ]]; then
  warn "gstack present but bun not found. To finish gstack setup yourself:"
  warn "  source ~/.bashrc && cd $GSTACK_DIR && ./setup"
fi
if [[ "$HAS_SUPABASE" != "yes" || "$HAS_GITHUB" != "yes" || "$HAS_SENTRY" != "yes" ]]; then
  warn "One or more official plugins not detected. Activate them in Claude Code's"
  warn "plugins panel, then re-run this installer to refresh the verified state."
fi

# ===========================================================================
# 9. done
# ===========================================================================
echo >&2
ok "Orchestration install complete ($([[ $DRY_RUN -eq 1 ]] && echo DRY-RUN — nothing changed || echo live))."
[[ $DRY_RUN -eq 0 ]] && log "Backups: $BACKUP_DIR"
log "Re-run any time; managed blocks are replaced, not duplicated."
echo >&2
warn "REALITY CHECK: you now have 5 tooling layers for a pre-launch product."
warn "Recommend running your highest-value concept through the reality-checker"
warn "and shipping one vertical slice before leaning hard on the full stack."