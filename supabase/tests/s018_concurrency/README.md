# s018 — Two-Session Concurrency Test Harness

**Session S021 · slug `concurrency-test-harness` · 2026-07-06**

Closes the standing **R010-F2 / R018-F2** gap: every `FOR UPDATE` /
`pg_advisory_xact_lock` / TOCTOU path in this codebase rested its race-safety
claim on **static review alone** — no test had ever interleaved two real
transactions. This harness opens two genuine backend sessions and forces them
into a controlled interleave, converting five money/lock race claims from
*static-inferred* to *contention-proven*, and closes **S020 Finding B**.

## Why bash, not a `.sql` suite

`s004`–`s017` are single-transaction `.sql` suites run via `psql`. Proving a
lock **serialises under contention** needs *two* concurrent backends held at a
controlled barrier — a single transaction cannot express that. That is the
entire reason this session exists.

## Harness technology — Shape (A), ADR-free (founder-ruled S021 plan-gate)

External two-`psql` orchestration, **no new Postgres extension**:

- `pg_background` is unavailable on this Supabase; `dblink` is available-but-
  uninstalled and enabling a contrib extension is a stack change needing an ADR.
  Shape (A) needs nothing new and matches the WSL2 `psql`-direct reality.
- It is not merely adequate but **correct**: these invariants are lock-based
  (serialise / block-and-abort), which is exactly what two real sessions show.
  `dblink` could not make two txns co-hold one advisory lock either.

## The barrier is deterministic (not `pg_sleep`-flaky)

- A session at **`idle in transaction`** (`pg_stat_activity`) has provably
  finished its last statement and is holding its txn open (lock held).
- A session **blocked** on another's lock is confirmed by
  **`pg_blocking_pids()`** naming the exact holder PID.

Both are hard state signals. The 20 ms poll tick only yields the CPU between
checks; correctness comes from the state transition, never the delay. Sync
completion is detected by a per-statement **output marker** (psql is line-
buffered via `stdbuf` so markers flush promptly).

## Constitutional posture — the harness never mutates the event store (ADR-015)

Every proof is **commit-free for business data**: the race-safety property is
proven by *mutual exclusion* (session 2 physically **blocks**, then both
**roll back**). Nothing is committed to `domain_events`, `ticket`, or the ledger
during a proof; only mutable **fixtures** are committed by the observer and
purged in teardown, and fixtures are seeded by **direct INSERT** (never the
event-emitting RPCs). Teeth twins built from live bodies are dropped; swapped
triggers/indexes are restored (EXIT-guarded). Net effect on the append-only
store: **zero**. (The one committed row in `[5b]` is a single mutable `ticket`
with no trigger that writes events; it is deleted immediately.)

## Files

| File | Proves |
|------|--------|
| `harness.sh` | reusable library: two FIFO-driven backends + observer; `s1/s2/s1_async/wait_blocked_by/…` |
| `s018_01_s010_velocity.sh` | S010 `initiate_ticket_purchase` velocity advisory lock |
| `s018_02_s013_pin_throttle.sh` | S013 `_pin_throttle_assert` advisory lock |
| `s018_03_s018_commission.sh` | S018 commission-debt derivation-trigger `FOR UPDATE` |
| `s018_04_s009_expire.sh` | S009 `expire_pending_tickets` vs `confirm_ticket_payment` `FOR UPDATE` |
| `s018_05_finding_b_double_issue.sh` | S020 Finding B — `register_vendor_credential` no-double-issue index |
| `_build_expire_teeth.sql` | helper: builds the FOR-UPDATE-stripped expire twin for `s018_04` teeth |
| `run_all.sh` | runs all five, prints a pass/fail table |

Each proof shows the lock **serialises** AND has **teeth** — a demonstrated
failure when the lock/index is removed or reordered (then reverted).

## Run

```bash
# DB must be up (127.0.0.1:54322) with all migrations applied, incl.
# 20260706120000 (the Finding-B partial UNIQUE index).
bash supabase/tests/s018_concurrency/run_all.sh
```

Each script is independently runnable and self-cleaning (fixtures purged, teeth
twins dropped, swapped trigger/index restored — even on timeout, via `EXIT INT
TERM` traps that also terminate the tagged backends).
