#!/bin/bash
# Usage: bash read_single_zukav2.sh FILENAME.md
# Example: bash read_single_zukav2.sh ZUKA_FounderArchitect_BLACK_Edition_XXXI_Canonical_Data_Model_Graph_Constitution.md

REPO_ROOT="$(git rev-parse --show-toplevel 2>/dev/null)"
SUBFOLDER="${REPO_ROOT}/zuka-biblev2"
TARGET="${SUBFOLDER}/$1"

if [ -z "$1" ]; then
  echo "Usage: bash read_single_zukav2.sh FILENAME.md"
  echo ""
  echo "Available files:"
  ls "${SUBFOLDER}"/*.md | xargs -I{} basename {}
  exit 0
fi

if [ ! -f "$TARGET" ]; then
  echo "File not found: $TARGET"
  exit 1
fi

LINES=$(wc -l < "$TARGET")
echo "=== $1 ($LINES lines) ==="
cat "$TARGET"
