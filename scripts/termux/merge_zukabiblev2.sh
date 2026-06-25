#!/bin/bash

# ============================================================
# ZUKA Bible V2 — Unity Merger
# Merges all zuka-biblev2/ files into a single unified file
# Output: /storage/emulated/0/zuka/zuka-biblev2/zuka-biblev2-Unity.md
#
# Usage:
#   bash merge_zukabiblev2.sh
#
# Requirements:
#   - Run from inside the zukabible repo directory
#   - Storage permission granted to Termux:
#       termux-setup-storage   (run once if not done yet)
# ============================================================

# ── CONFIG ──────────────────────────────────────────────────
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"
SUBFOLDER="${REPO_ROOT}/zuka-biblev2"
OUTPUT_DIR="/storage/emulated/0/zuka/zuka-biblev2"
OUTPUT_FILE="${OUTPUT_DIR}/zuka-biblev2-Unity.md"

# ── CHECKS ──────────────────────────────────────────────────
if [ -z "$REPO_ROOT" ]; then
  echo "ERROR: Not inside a git repository."
  echo "Navigate to your zukabible repo first:"
  echo "  cd ~/zukabible"
  exit 1
fi

if [ ! -d "$SUBFOLDER" ]; then
  echo "ERROR: zuka-biblev2/ subfolder not found at:"
  echo "  $SUBFOLDER"
  echo ""
  echo "Searching repo for zuka-biblev2..."
  FOUND=$(find "$REPO_ROOT" -type d -name "zuka-biblev2" 2>/dev/null)
  if [ -n "$FOUND" ]; then
    echo "Found at: $FOUND"
    SUBFOLDER="$FOUND"
  else
    echo "Could not locate zuka-biblev2/ anywhere in the repo."
    exit 1
  fi
fi

# ── CREATE OUTPUT DIRECTORY ─────────────────────────────────
if [ ! -d "$OUTPUT_DIR" ]; then
  echo "Creating output directory: $OUTPUT_DIR"
  mkdir -p "$OUTPUT_DIR"
  if [ $? -ne 0 ]; then
    echo ""
    echo "ERROR: Could not create $OUTPUT_DIR"
    echo "This usually means Termux storage permission is not granted."
    echo "Fix with:"
    echo "  termux-setup-storage"
    echo "Then re-run this script."
    exit 1
  fi
fi

# ── FILE ORDER ───────────────────────────────────────────────
# Constitutional and index files first, then volumes in
# logical reading order, then audits and overviews last.

ORDERED_FILES=(
  # Index & Constitution
  "ZUKA_Master_Architecture_Index_and_Constitution_v1.0.md"
  "ZUKA_UNIFIED_ARCHIVE_MANIFEST.md"
  "ZUKA_Master_Archive_Manifest.md"
  "ZUKA_Architecture_Bible_Release_v1.0_README.md"
  "ZUKA_Plain_Language_Overview.md"
  "ZUKA_Founder_Executive_Overview_v1.0.md"

  # Root / Foundational
  "ZUKA.md"
  "ZUKA_Architecture_Bible.md"
  "ZUKA_Architecture_Bible_Volume_I_Vision_Philosophy_Human_Gatherings.md"

  # FounderArchitect Core Volumes VII-XXVII
  "ZUKA_FounderArchitect_Volume_VII.md"
  "ZUKA_Volume_VII_Temporal_Architecture.md"
  "ZUKA_FounderArchitect_Volume_VIII.md"
  "ZUKA_Volume_VIII_Knowledge_Graph.md"
  "ZUKA_FounderArchitect_Volume_IX.md"
  "ZUKA_Volume_IX_AI_Twin_Architecture.md"
  "ZUKA_FounderArchitect_Volume_X.md"
  "ZUKA_Volume_X_Distributed_Intelligence.md"
  "ZUKA_FounderArchitect_Volume_XI_Infrastructure_Architecture.md"
  "ZUKA_FounderArchitect_Volume_XII_Data_Architecture_and_Governance.md"
  "ZUKA_FounderArchitect_Volume_XII_Expanded_Data_Architecture_Knowledge_Graph.md"
  "ZUKA_FounderArchitect_Volume_XIII_Trust_Infrastructure_and_Governance.md"
  "ZUKA_FounderArchitect_Volume_XIII_Expanded_Trust_Infrastructure.md"
  "ZUKA_FounderArchitect_Volume_XIV_Capability_Readiness_Architecture.md"
  "ZUKA_FounderArchitect_Volume_XIV_Expanded_CRL_MRL.md"
  "ZUKA_FounderArchitect_Volume_XV_Opportunity_Infrastructure.md"
  "ZUKA_FounderArchitect_Volume_XV_Expanded_Opportunity_Infrastructure.md"
  "ZUKA_FounderArchitect_Volume_XVI_Community_OS_Architecture.md"
  "ZUKA_FounderArchitect_Volume_XVI_Expanded_Community_OS.md"
  "ZUKA_FounderArchitect_Volume_XVII_Civilization_Architecture.md"
  "ZUKA_FounderArchitect_Volume_XVIII_Ecosystem_Federation_Docking.md"
  "ZUKA_FounderArchitect_Volume_XVIII_Expanded_Ecosystem_Federation_Docking.md"
  "ZUKA_FounderArchitect_Volume_XIX_AI_Governance_Intelligence.md"
  "ZUKA_FounderArchitect_Volume_XIX_Expanded_AI_Governance_Intelligence.md"
  "ZUKA_FounderArchitect_Volume_XX_Monetization_Capital_Flywheels.md"
  "ZUKA_FounderArchitect_Volume_XX_Expanded_Monetization_Capital_Flywheels.md"
  "ZUKA_FounderArchitect_Volume_XXI_Global_Scaling_Expansion.md"
  "ZUKA_FounderArchitect_Volume_XXI_Expanded_Global_Scaling_Expansion.md"
  "ZUKA_FounderArchitect_Volume_XXII_Digital_Gathering_Hybrid_Presence.md"
  "ZUKA_FounderArchitect_Volume_XXIII_Security_Architecture_Survival_Engineering.md"
  "ZUKA_FounderArchitect_Volume_XXIII_Expanded_Security_Survival_Engineering.md"
  "ZUKA_FounderArchitect_Volume_XXIV_Trust_Protection_Anti_Fraud.md"
  "ZUKA_FounderArchitect_Volume_XXIV_Expanded_Trust_Protection_Anti_Fraud.md"
  "ZUKA_FounderArchitect_Volume_XXV_Testing_Chaos_Resilience.md"
  "ZUKA_FounderArchitect_Volume_XXV_Expanded_Testing_Chaos_Resilience.md"
  "ZUKA_FounderArchitect_Volume_XXVI_Governance_Compliance_Risk.md"
  "ZUKA_FounderArchitect_Volume_XXVI_Expanded_Governance_Compliance_Risk.md"
  "ZUKA_FounderArchitect_Volume_XXVII_Expanded_Experience_Architecture_Dashboard_Constitution.md"

  # BLACK Edition Series (XXIII-XXXV)
  "ZUKA_FounderArchitect_BLACK_Edition_XXIII_Security_Survival_Engineering.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXIV_Trust_Protection_AntiFraud.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXV_Testing_Chaos_Resilience.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXVI_Governance_Compliance_Risk.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXVIII_Identity_OS_Identity_Lifecycle.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXIX_Memory_OS_Historical_Continuity.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXX_Relationship_OS_Social_Graph.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXI_Canonical_Data_Model_Graph_Constitution.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXII_MVP_Architecture_Blueprint.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXIII_Canonical_API_Contracts_Event_Schemas.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXIV_Database_Graph_Storage_Architecture.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXV_Discovery_Ranking_Attention_Economy.md"

  # Deep Edition Series
  "ZUKA_FounderArchitect_DeepEdition_XXIII_Security_Survival.md"
  "ZUKA_FounderArchitect_DeepEdition_XXIV_AntiFraud.md"
  "ZUKA_FounderArchitect_DeepEdition_XXV_Resilience.md"
  "ZUKA_FounderArchitect_DeepEdition_XXVI_Governance_Risk.md"

  # Audit & Reconciliation Reports (last)
  "ZUKA_Architecture_Audit_Report_v1.0.md"
  "ZUKA_Constitutional_Reconciliation_Audit_Report_v1.0.md"
)

# ── BUILD THE UNITY FILE ─────────────────────────────────────
echo "Starting merge..."
echo ""

# Write the master header
cat > "$OUTPUT_FILE" << HEADER
# ZUKA BIBLE V2 — UNITY
# Complete Merged Archive of the zuka-biblev2/ Subfolder
#
# Generated: $(date)
# Source:    ${SUBFOLDER}
# Output:    ${OUTPUT_FILE}
#
# This file merges all $(ls "$SUBFOLDER"/*.md 2>/dev/null | wc -l) markdown files
# from the zuka-biblev2 subfolder into a single navigable document.
#
# FILE ORDER: Constitutional & Index → Core Volumes VII-XXVII →
#             BLACK Edition XXIII-XXXV → Deep Editions → Audits
#
# ================================================================
# TABLE OF CONTENTS
# ================================================================

HEADER

# Write TOC
echo "## TABLE OF CONTENTS" >> "$OUTPUT_FILE"
echo "" >> "$OUTPUT_FILE"
FILE_NUM=0
for filename in "${ORDERED_FILES[@]}"; do
  filepath="${SUBFOLDER}/${filename}"
  if [ -f "$filepath" ]; then
    FILE_NUM=$((FILE_NUM + 1))
    # Strip .md and underscores for readable TOC entry
    DISPLAY=$(echo "$filename" | sed 's/\.md$//' | sed 's/_/ /g')
    echo "${FILE_NUM}. ${DISPLAY}" >> "$OUTPUT_FILE"
  fi
done
echo "" >> "$OUTPUT_FILE"
echo "---" >> "$OUTPUT_FILE"
echo "" >> "$OUTPUT_FILE"

# Write each file's content
MERGED=0
SKIPPED=0

for filename in "${ORDERED_FILES[@]}"; do
  filepath="${SUBFOLDER}/${filename}"

  if [ -f "$filepath" ]; then
    LINES=$(wc -l < "$filepath")
    MERGED=$((MERGED + 1))

    # Section divider
    cat >> "$OUTPUT_FILE" << DIVIDER

================================================================
SOURCE FILE ${MERGED}: ${filename}
Lines: ${LINES}
================================================================

DIVIDER

    # Append full file content
    cat "$filepath" >> "$OUTPUT_FILE"

    # Ensure clean separation between files
    echo "" >> "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"

    echo "  [${MERGED}] ✓  ${filename} (${LINES} lines)"
  else
    SKIPPED=$((SKIPPED + 1))
    echo "  [SKIP] ✗  ${filename} — not found"
  fi
done

# ── ANY REMAINING .md FILES NOT IN THE ORDERED LIST ──────────
echo ""
echo "Checking for unlisted .md files..."
EXTRA=0
while IFS= read -r -d '' filepath; do
  filename=$(basename "$filepath")
  # Check if already processed
  FOUND_IN_LIST=false
  for listed in "${ORDERED_FILES[@]}"; do
    if [ "$listed" = "$filename" ]; then
      FOUND_IN_LIST=true
      break
    fi
  done

  if [ "$FOUND_IN_LIST" = false ]; then
    EXTRA=$((EXTRA + 1))
    LINES=$(wc -l < "$filepath")
    cat >> "$OUTPUT_FILE" << EXTRADIVIDER

================================================================
EXTRA FILE: ${filename}
Lines: ${LINES}
================================================================

EXTRADIVIDER
    cat "$filepath" >> "$OUTPUT_FILE"
    echo "" >> "$OUTPUT_FILE"
    echo "  [EXTRA] +  ${filename} (${LINES} lines)"
  fi
done < <(find "$SUBFOLDER" -maxdepth 1 -name "*.md" -print0 | sort -z)

# ── FOOTER ───────────────────────────────────────────────────
TOTAL_LINES=$(wc -l < "$OUTPUT_FILE")
TOTAL_SIZE=$(du -sh "$OUTPUT_FILE" | cut -f1)

cat >> "$OUTPUT_FILE" << FOOTER


================================================================
END OF ZUKA BIBLE V2 — UNITY
================================================================
Files merged:   ${MERGED}
Files skipped:  ${SKIPPED}
Extra files:    ${EXTRA}
Total lines:    ${TOTAL_LINES}
File size:      ${TOTAL_SIZE}
Generated:      $(date)
================================================================
FOOTER

# ── SUMMARY ──────────────────────────────────────────────────
echo ""
echo "================================================================"
echo "MERGE COMPLETE"
echo "================================================================"
echo "Output file : $OUTPUT_FILE"
echo "Files merged: $MERGED"
echo "Files skipped: $SKIPPED (not found in subfolder)"
echo "Extra files : $EXTRA (found but not in priority list)"
echo "Total lines : $TOTAL_LINES"
echo "File size   : $TOTAL_SIZE"
echo ""
echo "NEXT STEP:"
echo "Open the file or copy its path to share with Claude:"
echo "  cat \"$OUTPUT_FILE\""
echo "  wc -l \"$OUTPUT_FILE\""
echo "================================================================"
