#!/bin/bash

# ============================================================
# ZUKA Bible V2 — GitHub URL Generator
# Run this in Termux inside the zukabible repo directory
# Usage: bash generate_zukabible_urls.sh
# ============================================================

# Configuration — adjust if your repo path differs
REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"

if [ -z "$REPO_ROOT" ]; then
  echo "ERROR: Not inside a git repository."
  echo "Navigate to your zukabible repo folder first:"
  echo "  cd ~/zukabible   (or wherever you cloned it)"
  exit 1
fi

# GitHub repo details
GITHUB_USER="migmatNails"
GITHUB_REPO="zukabible"
BRANCH="main"
SUBFOLDER="zuka-biblev2"

BASE_URL="https://github.com/${GITHUB_USER}/${GITHUB_REPO}/blob/${BRANCH}/${SUBFOLDER}"

echo "============================================================"
echo "ZUKA Bible V2 — GitHub Blob URLs"
echo "Repo root: $REPO_ROOT"
echo "Subfolder: $SUBFOLDER"
echo "============================================================"
echo ""

SUBFOLDER_PATH="${REPO_ROOT}/${SUBFOLDER}"

if [ ! -d "$SUBFOLDER_PATH" ]; then
  echo "ERROR: Subfolder not found at: $SUBFOLDER_PATH"
  echo ""
  echo "Searching for zuka-biblev2 anywhere in the repo..."
  FOUND=$(find "$REPO_ROOT" -type d -name "zuka-biblev2" 2>/dev/null)
  if [ -n "$FOUND" ]; then
    echo "Found at: $FOUND"
    SUBFOLDER_PATH="$FOUND"
  else
    echo "Could not find zuka-biblev2 folder. Check your repo structure."
    exit 1
  fi
fi

# Count files
TOTAL=$(find "$SUBFOLDER_PATH" -maxdepth 1 -type f -name "*.md" | wc -l)
echo "Found $TOTAL markdown files in $SUBFOLDER"
echo ""
echo "--- COPY EVERYTHING BELOW THIS LINE ---"
echo ""

# Generate URLs for all .md files, sorted
find "$SUBFOLDER_PATH" -maxdepth 1 -type f -name "*.md" | sort | while read -r filepath; do
  filename=$(basename "$filepath")
  echo "${BASE_URL}/${filename}"
done

echo ""
echo "--- END OF URLS ---"
echo ""
echo "Total URLs generated: $TOTAL"
echo ""
echo "NEXT STEP: Copy all URLs above and paste them into your"
echo "Claude conversation so Claude can read each file."
