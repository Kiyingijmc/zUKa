#!/usr/bin/env bash
# =============================================================================
# ZUKA — WORKSPACE BOOTSTRAP
# Populates the WSL ~/zuka working directory from the Windows-side document
# bundle, remapping each bundle folder into a clean working-repo layout.
#
# Source : D:\zuka\ZukaBibleV4_Complete\ZUKA_Complete_Work_Bundle\
#                                        ZUKA_Complete_Work_Bundle\
#          (seen from WSL as /mnt/d/zuka/...)
# Target : ~/zuka  (this WSL home folder)
#
# These are PLANNING / BRAINSTORMING / ARCHITECTURE documents — not application
# source code. The matching GitHub repo (github.com/migmatNails/zukabible) holds
# the same architecture bible and is NOT the project's code repository; it is the
# reference/planning repo. This folder is where the real ZUKA project gets built.
#
# Safe to re-run (idempotent). Does NOT run `git init` — that is your decision.
#
# Usage:
#   bash zuka_workspace_bootstrap.sh
#   bash zuka_workspace_bootstrap.sh --dry-run        # show actions, copy nothing
#   SOURCE_ROOT="/mnt/d/custom/path" bash zuka_workspace_bootstrap.sh
# =============================================================================

set -euo pipefail

# ── Colour output ─────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

log()     { echo -e "${CYAN}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
header()  { echo -e "\n${BOLD}${BLUE}══ $* ══${NC}"; }
die()     { echo -e "${RED}[ERROR]${NC} $*" >&2; exit 1; }

# ── Args ──────────────────────────────────────────────────────────────────────
DRY_RUN=0
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=1 && warn "DRY-RUN MODE: no files will be copied."

# ── Paths ─────────────────────────────────────────────────────────────────────
# The Windows path D:\zuka\... maps to /mnt/d/zuka/... inside WSL.
# Note the bundle is double-nested (folder repeated) in the path you gave.
SOURCE_ROOT="${SOURCE_ROOT:-/mnt/d/zuka/ZukaBibleV4_Complete/ZUKA_Complete_Work_Bundle/ZUKA_Complete_Work_Bundle}"
TARGET_ROOT="${TARGET_ROOT:-$HOME/zuka}"

# Counters
COPIED=0
SKIPPED=0

# ── Preflight ─────────────────────────────────────────────────────────────────
header "PREFLIGHT"

log "Source: $SOURCE_ROOT"
log "Target: $TARGET_ROOT"

if [[ ! -d "$SOURCE_ROOT" ]]; then
  warn "Source folder not found at the expected path."
  warn "Checking common alternatives..."
  # Try the single-nested variant in case the path wasn't doubled
  ALT1="/mnt/d/zuka/ZukaBibleV4_Complete/ZUKA_Complete_Work_Bundle"
  ALT2="/mnt/d/zuka/ZUKA_Complete_Work_Bundle"
  if [[ -d "$ALT1/1_ZukaBibleV4_Unified" ]]; then
    SOURCE_ROOT="$ALT1"; success "Found bundle at: $SOURCE_ROOT"
  elif [[ -d "$ALT2/1_ZukaBibleV4_Unified" ]]; then
    SOURCE_ROOT="$ALT2"; success "Found bundle at: $SOURCE_ROOT"
  else
    echo ""
    die "Could not locate the bundle. Verify the D: drive is mounted in WSL and the path is correct.
    Tried:
      $SOURCE_ROOT
      $ALT1
      $ALT2
    If your path differs, run:
      SOURCE_ROOT=\"/mnt/d/your/path\" bash $(basename "$0")"
  fi
fi

# Sanity: confirm it actually looks like the bundle
[[ -d "$SOURCE_ROOT/1_ZukaBibleV4_Unified" ]] \
  || warn "Source exists but '1_ZukaBibleV4_Unified' is missing — folder may be incomplete. Continuing anyway."

mkdir -p "$TARGET_ROOT"
success "Target directory ready: $TARGET_ROOT"

# ── Helpers ───────────────────────────────────────────────────────────────────
make_dir() {
  local d="$1"
  if [[ $DRY_RUN -eq 1 ]]; then echo "    mkdir -p $d"; return; fi
  mkdir -p "$d"
}

# Copy a whole folder's contents into a destination dir.
copy_tree() {
  local src="$1" dest="$2" label="$3"
  if [[ ! -d "$src" ]]; then
    warn "$label: source missing ($src) — skipping"
    return
  fi
  make_dir "$dest"
  local n
  n=$(find "$src" -type f | wc -l)
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "    cp -r $src/* -> $dest/   ($n files)"
    SKIPPED=$((SKIPPED + n))
    return
  fi
  # -n = no-clobber so re-runs never overwrite local edits
  cp -rn "$src/." "$dest/" 2>/dev/null || cp -r "$src/." "$dest/"
  success "$label: $n files -> $dest"
  COPIED=$((COPIED + n))
}

# Copy a single file to a specific destination path.
copy_file() {
  local src="$1" dest="$2" label="$3"
  if [[ ! -f "$src" ]]; then
    warn "$label: source file missing ($src) — skipping"
    return
  fi
  make_dir "$(dirname "$dest")"
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "    cp $src -> $dest"
    SKIPPED=$((SKIPPED + 1))
    return
  fi
  if [[ -f "$dest" ]]; then
    warn "$label: already exists, skipping ($dest)"
  else
    cp "$src" "$dest"
    success "$label -> $dest"
    COPIED=$((COPIED + 1))
  fi
}

# ── Build the working-repo skeleton ───────────────────────────────────────────
header "CREATING WORKING-REPO SKELETON"

for d in \
  "$TARGET_ROOT/docs/architecture/bible-v4" \
  "$TARGET_ROOT/docs/architecture/canonical-volumes" \
  "$TARGET_ROOT/docs/architecture/books-appendices" \
  "$TARGET_ROOT/docs/design" \
  "$TARGET_ROOT/docs/archive" \
  "$TARGET_ROOT/.claude/agents" \
  "$TARGET_ROOT/scripts/termux" \
  "$TARGET_ROOT/brand"
do
  make_dir "$d"
done
success "Skeleton created."

# ── Copy & remap each bundle folder ───────────────────────────────────────────
header "COPYING DOCUMENTS INTO DEDICATED LOCATIONS"

# 1 — Unified ZukaBibleV4 (the flagship architecture)
copy_tree "$SOURCE_ROOT/1_ZukaBibleV4_Unified" \
          "$TARGET_ROOT/docs/architecture/bible-v4" \
          "ZukaBibleV4 (unified)"

# 2 — Canonical operational volumes + constitution
copy_tree "$SOURCE_ROOT/2_Canonical_Volumes_and_Constitution" \
          "$TARGET_ROOT/docs/architecture/canonical-volumes" \
          "Canonical volumes & constitution"

# 3 — Root Books & Appendices
copy_tree "$SOURCE_ROOT/3_Books_and_Appendices" \
          "$TARGET_ROOT/docs/architecture/books-appendices" \
          "Books & appendices"

# 4 — Claude Code tooling (remapped to where Claude Code expects them)
header "PLACING CLAUDE CODE TOOLING"
copy_file "$SOURCE_ROOT/4_Claude_Code_Tooling/zuka-designer.md" \
          "$TARGET_ROOT/.claude/agents/zuka-designer.md" \
          "Design subagent"
copy_file "$SOURCE_ROOT/4_Claude_Code_Tooling/ZUKA_DESIGN_LIVING_DOC.md" \
          "$TARGET_ROOT/docs/design/ZUKA_DESIGN_LIVING_DOC.md" \
          "Living design doc"
copy_file "$SOURCE_ROOT/4_Claude_Code_Tooling/zuka_arsenal_install.sh" \
          "$TARGET_ROOT/scripts/zuka_arsenal_install.sh" \
          "Arsenal install script"

# 5 — Termux scripts
copy_tree "$SOURCE_ROOT/5_Termux_Scripts" \
          "$TARGET_ROOT/scripts/termux" \
          "Termux scripts"

# 6 — Brand + archived snapshots
header "PLACING BRAND & ARCHIVE"
copy_file "$SOURCE_ROOT/6_Prior_Artifacts_and_Brand/zuka-brand-identity.html" \
          "$TARGET_ROOT/brand/zuka-brand-identity.html" \
          "Brand identity"
# Any zip snapshots -> docs/archive
if [[ -d "$SOURCE_ROOT/6_Prior_Artifacts_and_Brand" ]]; then
  shopt -s nullglob
  for z in "$SOURCE_ROOT/6_Prior_Artifacts_and_Brand"/*.zip; do
    copy_file "$z" "$TARGET_ROOT/docs/archive/$(basename "$z")" "Archive snapshot"
  done
  shopt -u nullglob
fi

# Bundle README -> docs (renamed so it doesn't shadow the new top-level README)
copy_file "$SOURCE_ROOT/README_START_HERE.md" \
          "$TARGET_ROOT/docs/README_BUNDLE.md" \
          "Bundle manifest"

# Make shell scripts executable
if [[ $DRY_RUN -eq 0 ]]; then
  chmod +x "$TARGET_ROOT/scripts/"*.sh 2>/dev/null || true
  chmod +x "$TARGET_ROOT/scripts/termux/"*.sh 2>/dev/null || true
fi

# ── Write the top-level README (the explicit repo-relationship note) ──────────
header "WRITING TOP-LEVEL README"

README="$TARGET_ROOT/README.md"
if [[ -f "$README" ]]; then
  warn "Top-level README.md already exists — leaving it untouched."
else
  if [[ $DRY_RUN -eq 1 ]]; then
    echo "    would write $README"
  else
    cat > "$README" << 'READMEEOF'
# ZUKA — Project Workspace

**ZUKA is Human Participation Infrastructure.** *The city just came alive.*
Founder: Kiyingi James · Kampala, Uganda.

---

## ⚠ What this folder is — and what it is not

This directory currently holds **planning, brainstorming, and architecture
documentation** — the thinking that precedes the build. It is **not yet the
application codebase**; it is the workspace in which the real ZUKA project will
be built, with the full architecture available alongside the code as it is written.

### Relationship to the GitHub repo

The architecture documents here mirror the reference repository:

> **github.com/migmatNails/zukabible**

That GitHub repository is the **architecture bible / planning repo**. It contains
the initial planning, brainstorming, and architecture documents — the same
material reproduced under `docs/architecture/` here.

**That repo is NOT the actual ZUKA project git repository.** It is a reference and
planning archive only. The real application code — Flutter app, Supabase backend,
Cloud functions — is **not** stored there. When this workspace becomes the live
project, its own git history (and its own remote, separate from `zukabible`)
should track the application code. Keep the two mentally separate:

```
github.com/migmatNails/zukabible   →  planning & architecture (reference only)
this workspace (~/zuka)            →  where the real project is built
                                      (its own future repo, NOT zukabible)
```

This script intentionally does **not** run `git init`, so you can decide
deliberately how to version the actual project.

---

## Directory layout

```
~/zuka/
├── README.md                      ← you are here
├── .claude/
│   └── agents/
│       └── zuka-designer.md       ← UX/UI design subagent (maintains the living doc)
├── docs/
│   ├── README_BUNDLE.md           ← original bundle manifest
│   ├── architecture/
│   │   ├── bible-v4/              ← ZukaBibleV4 — THE unified source of truth (24 vols)
│   │   ├── canonical-volumes/     ← canonical operational volumes II–XXII + constitution
│   │   └── books-appendices/      ← root Books II–XII + Master Registries A–J
│   ├── design/
│   │   └── ZUKA_DESIGN_LIVING_DOC.md  ← living UX/UI spec (grows as backend grows)
│   └── archive/                   ← intermediate zip snapshots (historical)
├── brand/
│   └── zuka-brand-identity.html   ← brand identity (open in a browser)
└── scripts/
    ├── zuka_arsenal_install.sh    ← Claude Code setup (SOUL, agents, plugins, aliases)
    └── termux/                    ← Android/Termux repo-access utilities
```

---

## Where to start

1. **`docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md`** — the map of the
   entire architecture. ZukaBibleV4 supersedes the canonical-volumes and
   books-appendices folders (those are the source material it was built from).
2. **`scripts/zuka_arsenal_install.sh`** — run to set up your Claude Code
   environment (SOUL files, subagents, security baseline, bible-fetch aliases).
3. **`docs/design/ZUKA_DESIGN_LIVING_DOC.md`** — the design spec the
   `zuka-designer` agent appends to as you build each backend capability.

---

## The one action no document can substitute for

Engage qualified Ugandan legal counsel for **DPPA 2019** compliance before
significant user growth. The DPPA applies from the first user. See
`docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md`.

---

*Built in Kampala. Built for Africa. Built for the world.*
READMEEOF
    success "Top-level README.md written."
    COPIED=$((COPIED + 1))
  fi
fi

# ── Summary ───────────────────────────────────────────────────────────────────
header "DONE — SUMMARY"

if [[ $DRY_RUN -eq 1 ]]; then
  echo ""
  warn "DRY-RUN complete. $SKIPPED files WOULD be copied. Re-run without --dry-run to apply."
else
  echo ""
  success "$COPIED files/documents placed into $TARGET_ROOT"
  [[ $SKIPPED -gt 0 ]] && warn "$SKIPPED files skipped (already existed — local copies preserved)"
  echo ""
  echo -e "${BOLD}Final structure:${NC}"
  if command -v tree &>/dev/null; then
    tree -L 3 -a --dirsfirst "$TARGET_ROOT" 2>/dev/null | head -50
  else
    find "$TARGET_ROOT" -maxdepth 3 -not -path '*/.git/*' | sort | sed "s|$TARGET_ROOT|.|"
  fi
fi

echo ""
echo -e "${BOLD}Next steps:${NC}"
echo -e "  ${YELLOW}1.${NC} Read  docs/architecture/bible-v4/00_ZukaBibleV4_Master_Index.md"
echo -e "  ${YELLOW}2.${NC} Run   bash scripts/zuka_arsenal_install.sh   (sets up Claude Code)"
echo -e "  ${YELLOW}3.${NC} Decide how to version the REAL project (this is not the zukabible repo)"
echo -e "  ${YELLOW}4.${NC} Engage Ugandan legal counsel — DPPA 2019"
echo ""