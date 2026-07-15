#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")"
. ./lib.sh
for t in t_*.sh; do [ -e "$t" ] || continue; printf '\n=== %s ===\n' "$t"; . "./$t"; done
report
