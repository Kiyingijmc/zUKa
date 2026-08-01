#!/usr/bin/env bash
# S091 review-repair regression sweep (scratch — not committed).
DB="postgresql://postgres:postgres@127.0.0.1:54322/postgres"
pass=0; fail=0
for f in supabase/tests/*.sql; do
  if timeout 300 psql "$DB" -q -v ON_ERROR_STOP=1 -f "$f" > /dev/null 2> wip_sweep_err.txt; then
    pass=$((pass+1))
  else
    fail=$((fail+1))
    echo "FAIL $(basename "$f") :: $(grep -m1 -E 'ERROR' wip_sweep_err.txt | cut -c1-160)"
  fi
done
echo "SWEEP: $pass passed, $fail failed"
