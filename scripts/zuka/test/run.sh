#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")"
TESTDIR="$(pwd)"
. ./lib.sh
for t in "$TESTDIR"/t_*.sh; do
  [ -e "$t" ] || continue
  cd "$TESTDIR"
  printf '\n=== %s ===\n' "$(basename "$t")"
  . "$t"
done
report
