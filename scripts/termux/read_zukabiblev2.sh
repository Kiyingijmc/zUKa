#!/bin/bash

# ============================================================
# ZUKA Bible V2 — Local Content Reader for Termux
# Reads every file in zuka-biblev2/ and outputs structured
# summaries you can paste directly into Claude.
#
# Run from inside the zukabible repo:
#   bash read_zukabiblev2.sh
#
# Or pipe to a file:
#   bash read_zukabiblev2.sh > zukav2_dump.txt
# ============================================================

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"

if [ -z "$REPO_ROOT" ]; then
  echo "ERROR: Not inside a git repo. cd into your zukabible folder first."
  exit 1
fi

SUBFOLDER="${REPO_ROOT}/zuka-biblev2"

if [ ! -d "$SUBFOLDER" ]; then
  echo "ERROR: zuka-biblev2/ not found at $REPO_ROOT"
  exit 1
fi

# Priority order — most architecturally significant first
PRIORITY_FILES=(
  "ZUKA_Master_Architecture_Index_and_Constitution_v1.0.md"
  "ZUKA_UNIFIED_ARCHIVE_MANIFEST.md"
  "ZUKA_Architecture_Bible_Volume_I_Vision_Philosophy_Human_Gatherings.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXVIII_Identity_OS_Identity_Lifecycle.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXIX_Memory_OS_Historical_Continuity.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXI_Canonical_Data_Model_Graph_Constitution.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXII_MVP_Architecture_Blueprint.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXIII_Canonical_API_Contracts_Event_Schemas.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXIV_Database_Graph_Storage_Architecture.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXXV_Discovery_Ranking_Attention_Economy.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXX_Relationship_OS_Social_Graph.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXIII_Security_Survival_Engineering.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXIV_Trust_Protection_AntiFraud.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXV_Testing_Chaos_Resilience.md"
  "ZUKA_FounderArchitect_BLACK_Edition_XXVI_Governance_Compliance_Risk.md"
  "ZUKA_FounderArchitect_Volume_VII.md"
  "ZUKA_FounderArchitect_Volume_VIII.md"
  "ZUKA_FounderArchitect_Volume_IX.md"
  "ZUKA_FounderArchitect_Volume_X.md"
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
  "ZUKA_FounderArchitect_DeepEdition_XXIII_Security_Survival.md"
  "ZUKA_FounderArchitect_DeepEdition_XXIV_AntiFraud.md"
  "ZUKA_FounderArchitect_DeepEdition_XXV_Resilience.md"
  "ZUKA_FounderArchitect_DeepEdition_XXVI_Governance_Risk.md"
  "ZUKA_Volume_VII_Temporal_Architecture.md"
  "ZUKA_Volume_VIII_Knowledge_Graph.md"
  "ZUKA_Volume_IX_AI_Twin_Architecture.md"
  "ZUKA_Volume_X_Distributed_Intelligence.md"
  "ZUKA_Architecture_Bible.md"
  "ZUKA_Architecture_Audit_Report_v1.0.md"
  "ZUKA_Constitutional_Reconciliation_Audit_Report_v1.0.md"
  "ZUKA_Founder_Executive_Overview_v1.0.md"
  "ZUKA_Plain_Language_Overview.md"
  "ZUKA_Architecture_Bible_Release_v1.0_README.md"
  "ZUKA_Master_Archive_Manifest.md"
  "ZUKA.md"
)

echo "================================================================"
echo "ZUKA BIBLE V2 — COMPLETE CONTENT DUMP"
echo "Repo: $REPO_ROOT"
echo "Date: $(date)"
echo "================================================================"
echo ""

PROCESSED=0
MISSING=0

for filename in "${PRIORITY_FILES[@]}"; do
  filepath="${SUBFOLDER}/${filename}"
  
  echo "================================================================"
  echo "FILE: $filename"
  echo "================================================================"
  
  if [ -f "$filepath" ]; then
    # Print first 200 lines — enough for Claude to understand content
    # without exceeding paste limits
    LINES=$(wc -l < "$filepath")
    echo "SIZE: $LINES lines"
    echo "---CONTENT START---"
    head -200 "$filepath"
    echo ""
    echo "---CONTENT END (showing first 200 of $LINES lines)---"
    PROCESSED=$((PROCESSED + 1))
  else
    echo "STATUS: FILE NOT FOUND"
    MISSING=$((MISSING + 1))
  fi
  echo ""
done

echo "================================================================"
echo "SUMMARY: $PROCESSED files read, $MISSING not found"
echo "================================================================"

# ================================================================
# ALTERNATIVE: Run this to get JUST the first 50 lines of each file
# (much shorter output — paste batch by batch into Claude)
# Usage: bash read_zukabiblev2.sh short
# ================================================================

if [ "$1" = "short" ]; then
  echo ""
  echo "=== SHORT MODE: 50 lines per file ==="
  for filename in "${PRIORITY_FILES[@]}"; do
    filepath="${SUBFOLDER}/${filename}"
    if [ -f "$filepath" ]; then
      echo ""
      echo "=== $filename ==="
      head -50 "$filepath"
    fi
  done
fi
