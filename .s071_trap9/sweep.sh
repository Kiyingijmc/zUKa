#!/usr/bin/env bash
# Throwaway non-regression sweep for S071 (not committed).
cd "$(dirname "$0")/../supabase/tests" || exit 1
pass=0; fail=0; failed=""
for f in *.sql; do
  if PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
       -v ON_ERROR_STOP=1 -f "$f" >/tmp/s071_out_$$ 2>&1; then
    pass=$((pass+1))
  else
    fail=$((fail+1)); failed="$failed $f"
    echo "=== FAIL: $f ==="; tail -6 /tmp/s071_out_$$
  fi
done
echo "SUITES PASS=$pass FAIL=$fail"
echo "FAILED:$failed"
