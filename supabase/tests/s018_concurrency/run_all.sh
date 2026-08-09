#!/usr/bin/env bash
# =====================================================================
# s018 (concurrency-test-harness) — suite runner
# =====================================================================
# Runs the five two-session contention proofs and prints a pass/fail table.
# Each proof is independently runnable and self-cleaning (fixtures purged,
# any teeth twin dropped, any swapped trigger/index restored — EXIT-guarded).
#
# Unlike s004-s017 (single-transaction .sql suites run via psql), s018 is a
# BASH-orchestrated suite: proving FOR UPDATE / advisory-lock / TOCTOU paths
# needs TWO real concurrent backends interleaved at a controlled barrier, which
# a single psql transaction cannot express. That is the whole reason this
# session exists (R010-F2 / R018-F2). Run it directly:
#
#     bash supabase/tests/s018_concurrency/run_all.sh
#
# Requires a reachable local DB (127.0.0.1:54322) with all migrations applied,
# incl. 20260706120000 (the Finding-B partial UNIQUE index).
# =====================================================================
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Per-proof wall clock. 150s is ample against a local DB; a remote target
# (ZUKA_DB_URL — see harness.sh) pays a TLS + pooler round trip on every
# observation and needs more. Override with ZUKA_S018_TIMEOUT.
_TIMEOUT="${ZUKA_S018_TIMEOUT:-${ZUKA_DB_URL:+300}}"
_TIMEOUT="${_TIMEOUT:-150}"

PROOFS=(
  "s018_01_s010_velocity.sh|S010 velocity advisory-lock"
  "s018_02_s013_pin_throttle.sh|S013 PIN-throttle advisory-lock"
  "s018_03_s018_commission.sh|S018 commission-debt FOR UPDATE"
  "s018_04_s009_expire.sh|S009 expire-vs-confirm FOR UPDATE"
  "s018_05_finding_b_double_issue.sh|S020 Finding B no-double-issue index"
  "s018_06_finding_f1_cap_race.sh|S024 Finding F1 shared 8-cap race"
  "s018_07_register_person_race.sh|F003 register_person concurrent-provisioning race"
  "s018_08_vendor_order_accrual_race.sh|S025 collect_vendor_order accrual FOR UPDATE"
  "s018_09_vendor_order_offline_sync_race.sh|S027 offline sync accrual FOR UPDATE"
  "s018_10_free_claim_cap_race.sh|S028 free-claim cap race + free/paid partition"
  "s018_11_engine_cap_zk410_race.sh|S029 paid-engine cap race, loser code ZK410"
  "s018_12_recovery_last_slot_race.sh|S030 EXPIRED-recovery vs live claim, last slot"
  "s018_13_create_gathering_idempotency_race.sh|S048 create_gathering idempotency double-tap race"
  "s018_14_create_tier_idempotency_race.sh|S048 create_tier idempotency double-tap race"
  "s018_15_amend_tier_capacity_race.sh|S059 amend_tier capacity-floor race + FOR UPDATE teeth"
  "s018_16_purchase_idempotency_race.sh|S074 initiate_ticket_purchase idempotency double-tap race"
  "s090_party_accrual_race.sh|S090 sync_offline_scans v2 party-accrual FOR UPDATE + journal-claim race"
  "s018_17_gathering_cap_race.sh|S093 exposure-cap purchase backstop race (level-3)"
  "s018_18_tier_cap_race.sh|S093 organiser-cap tier TOCTOU race (level-3, finding I4)"
  "s018_19_platform_ceiling_race.sh|S093 platform hard-ceiling race (level-4 advisory)"
)

fails=0; rows=""
for entry in "${PROOFS[@]}"; do
  script="${entry%%|*}"; label="${entry##*|}"
  out=$(timeout "$_TIMEOUT" bash "$HERE/$script" 2>&1); rc=$?
  if [[ $rc -eq 0 ]]; then
    verdict="PASS"; n=$(grep -c '^\[PASS\]' <<<"$out")
  else
    verdict="FAIL(rc=$rc)"; n=$(grep -c '^\[PASS\]' <<<"$out"); fails=$((fails+1))
    echo "----- $script output -----"; echo "$out"; echo "--------------------------"
  fi
  rows+=$(printf '  %-42s %-10s %s assertions\n' "$label" "$verdict" "$n")$'\n'
done

echo
echo "================ s018 concurrency suite ================"
printf '%s' "$rows"
echo "======================================================="
if [[ $fails -eq 0 ]]; then
  echo "s018: ALL PROOFS GREEN"
  exit 0
else
  echo "s018: $fails proof(s) FAILED"
  exit 1
fi
