# ZUKA database tests

Two kinds of suite live here, both run against the local Supabase Postgres
(`127.0.0.1:54322` — WSL2 watch-out: the `supabase` CLI shim is broken on this
host, so everything is **psql-direct**):

- **Single-transaction `.sql` suites** (`s004…s018_*.sql`) — each is
  `\set ON_ERROR_STOP on` + `BEGIN … ROLLBACK`, so a `RAISE EXCEPTION '[FAIL]…'`
  aborts the suite non-zero and no test data persists. Assertions **enforce**
  (they raise on failure); `[PASS]` lines are informational.
- **Two-session bash concurrency suite** (`s018_concurrency/`) — drives two real
  psql backends to a deterministic barrier to prove `FOR UPDATE` /
  advisory-lock / TOCTOU paths under real contention, which one psql transaction
  cannot express (built by S021; see its own README).

## Running

```bash
# Everything, one pass/fail table (needs the local DB up, migrations applied):
bash supabase/tests/run_all_tests.sh

# A single .sql suite:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres \
  -f supabase/tests/s018_vendor_menu_templates.sql

# Just the concurrency proofs:
bash supabase/tests/s018_concurrency/run_all.sh
```

`run_all_tests.sh` gates on DB reachability first (**exit 2** = DB down, distinct
from **exit 1** = a real test failure — R017-F2: a non-zero exit on an
unreachable DB is a DB problem, not a code regression).

## Suite → authoring session (provenance)

> **The test-file number is a sequential FILE counter, NOT the session id.** They
> line up 1:1 through `s014`, then **diverge from `s015` on** (sessions S015–S017
> added to existing suites / migrations rather than minting a new suite file, so
> the file counter ran ahead of the session numbers). And **`s018` is claimed by
> two different artifacts.** Always resolve a suite by this table, not by its
> filename number or its header comment (RS021-F3 / RS022-F4).

| Test artifact | Kind | Authoring session |
|---|---|---|
| `s004_go_live_slice_verify.sql` | .sql | S004 |
| `s005_rls_verification.sql` | .sql | S005 |
| `s006_scanner_checkin.sql` | .sql | S006 |
| `s007_payments_flutterwave.sql` | .sql | S007 |
| `s008_discovery_tiers_geo.sql` | .sql | S008 |
| `s009_payment_expiry_sweep.sql` | .sql | S009 |
| `s010_rate_limiting.sql` | .sql | S010 |
| `s011_vendor_marketplace_foundation.sql` | .sql | S011 |
| `s012_offline_scanner_foundation.sql` | .sql | S012 |
| `s013_offline_scanner_hardening.sql` | .sql | S013 |
| `s014_discovery_feed_anon_caps.sql` | .sql | S014 |
| `s015_commission_debt_ledger.sql` | .sql | **S018** |
| `s016_vendor_credential_activation.sql` | .sql | **S019** |
| `s017_vendor_organiser_setup.sql` | .sql | **S020** |
| `s018_vendor_menu_templates.sql` | .sql | **S022** |
| `s018_concurrency/` | bash | **S021** |
| `s019_vendor_feed_and_console.sql` | .sql | **S023** |
| `s020_crosswalk_write_path.sql` | .sql | **S024** |
| `s021_vendor_tier_read_surface_isolation.sql` | .sql | **S026** |
| `s022_register_person.sql` | .sql | **F003** (Flutter track) |
| `s023_vendor_order_fulfilment.sql` | .sql | **S025** |
| `s024_vendor_order_offline_manifest.sql` | .sql | **S027** |
| `s025_free_ticket_claim.sql` | .sql | **S028** |
| `s026_purchase_prereqs.sql` | .sql | **S029** |
| `s027_settlement_webhook_expired_recovery.sql` | .sql | **S030** |
| *`s028`–`s061`* | .sql | *not yet backfilled into this table — resolve by slug against `_INDEX.md`* |
| `s062_settlement_vendor_ticket_exclusion.sql` | .sql | **S067** |
| *`s063`–`s091`* | .sql | *not yet backfilled into this table — resolve by slug against `_INDEX.md`* |
| `s092_client_contract.sql` | .sql | **N-1 client compatibility, detective slice** (ORR §2.1) |

`s018_vendor_menu_templates.sql` also carries the RS022-F1 snapshot-cap
assertions (`[10]–[13]`, migration `20260708100002`).

> **Backfill gap (pre-existing, not S067):** rows `s028`–`s061` exist on disk but
> were never added to this table. S067 added only its own `s062` row; cataloguing
> the intervening files is separate debt.

> **The file↔session mapping has fully DECOUPLED — resolve only by this table
> (RS029-F5).** The offset is no longer monotonic: `s021` = **S026**, but `s023`
> = **S025** and `s024` = **S027**. Worse, several suite **headers self-mislabel**
> their session (e.g. `s021_vendor_tier_read_surface_isolation.sql`'s header says
> "S021", but its slug and RS026 confirm it is **S026**). When a header and this
> table disagree, **this table wins** — it is reconciled against the `_INDEX.md`
> ledger by slug. `s022_register_person.sql` belongs to the **Flutter track**
> (F003), not the S-chain.

## Adding a suite

The next free file number is **`s093`** (`s004`–`s092` are taken on disk —
**verified against disk 2026-08-08, not against this table**). Name it
`s093_<slug>.sql`, add a header comment naming **your session id** (not just the
file number), keep the `ON_ERROR_STOP` + `BEGIN…ROLLBACK` + enforcing-`[FAIL]`
convention, add the row above (session resolved by slug against `_INDEX.md`), and
confirm `run_all_tests.sh` picks it up (the `s0*.sql` glob is automatic).

> **ALWAYS CHECK DISK, NOT THIS LINE.** This said `s063` until 2026-08-08 while
> the tree already held `s092` — thirty numbers stale, because the table above
> stopped being backfilled at `s062`. A suite minted from that number would
> silently collide with an existing file. This is not hypothetical: the N-1
> suite was first written as `s091`, which `s091_remove_vendor.sql` already
> owned, and had to be renumbered (`50eb766`). One command settles it:
>
> ```bash
> ls supabase/tests/s0*.sql | sed 's/.*\/s0*\([0-9]*\)_.*/\1/' | sort -n | tail -1
> ```
