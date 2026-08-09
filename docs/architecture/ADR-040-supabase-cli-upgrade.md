# ADR-040 — Supabase CLI upgrade (v2.108.0 → v2.113.0) to restore local stack provisioning

```
Status:   ACCEPTED then ROLLED BACK  2026-08-09 — upgrade performed, acceptance
                    test NEVER COMPLETED, binary restored to v2.108.0 on
                    founder instruction. See §Outcome.
                    THE HYPOTHESIS REMAINS UNTESTED — this ADR is NOT
                    superseded and NOT confirmed. Do not cite the rollback as
                    evidence that v2.113.0 fails to fix the provisioning bugs;
                    it was never given the chance to try.
Date:     2026-08-09 (drafted + accepted + rolled back)
Deciders: Kiyingi James (founder) — ACCEPTED, then rollback directed
Amends:   ADR-024 (Development-Tooling Ratification) §1 — "any tooling change
          (add/remove/UPGRADE of a layer) ⇒ ADR first". This is that record.
Context:  Sub-project B (ORR §2.1) blocked on generating the contract baseline,
          which requires a complete migration apply, which requires the Storage
          service, which requires a working local stack.
Relates:  CLAUDE.md "Watch out" (the --ignore-health-check guidance) ·
          supabase/tests/README.md (psql-direct practice on this host) ·
          memory: project_wsl2_db_reset_death_spiral,
          project_zuka_run_path_shim_env
```

## Context

The local Supabase stack **cannot be provisioned on this host** with the
installed CLI. Two failures, each reproduced, each preceded by the CLI
restarting itself mid-run ("Stopping containers...").

**Failure 1 — container name conflict (3 occurrences).**

```
Starting database from backup...
Stopping containers...
failed to create docker container: Error response from daemon: Conflict.
  The container name "/supabase_db_zuka" is already in use by container "…"
```

`supabase start` creates the db container, restarts, then tries to recreate the
same name without removing it first. It also reports *"Starting database from
backup…"* even when the preceding `supabase stop` was given `--no-backup`.

**Failure 2 — migrations applied twice in one run (2 occurrences).**

```
NOTICE (42P07): relation "domain_events" already exists, skipping
Stopping containers...
ERROR: trigger "domain_events_no_update" for relation "domain_events"
       already exists (SQLSTATE 42710)
```

The same self-restart re-runs the migration set. Idempotent statements skip;
non-idempotent ones fail (see §Related defect).

**Isolation performed.** The stack was started with the migration directory
emptied. Failure 1 still occurred. **ZUKA's migrations are therefore not the
cause of failure 1** — it is the CLI.

Docker itself is healthy: images pull, `docker rm -f` succeeds, and twelve
containers ran simultaneously earlier in the session. This is not the WSL2
daemon wedge previously assumed.

### What this blocks

- `storage.buckets` is never created (the Storage service never initialises
  against a working stack), so `20260718120000_gathering_poster_media.sql`
  cannot apply, so `public.gathering_detail` is never created.
- The **contract baseline** (ADR-039 §4) cannot be generated — its generator
  deliberately refuses on an incomplete database rather than baking in a
  partial contract.
- The **clean-apply grant oracle** — which project memory records as the *only*
  trustworthy check for grant drift and duplicate migration timestamps — cannot
  be run at all.

## Decision

Upgrade the Supabase CLI from **v2.108.0** to **v2.113.0** (the version the CLI
itself advertises on every invocation).

### This is a hypothesis, not a known fix

**Neither failure has been traced to a specific CLI bug, and no release note has
been read confirming either is fixed in v2.113.0.** The reasoning is:

- both failures are in CLI-owned orchestration, not in ZUKA's code or Docker;
- five releases separate the versions;
- the alternative is hand-rolling container orchestration the CLI exists to do.

If the upgrade does not fix it, **that is a valid outcome** and this ADR should
be marked superseded rather than quietly retried. Do not treat the upgrade as
having succeeded because the ADR was accepted.

### Acceptance test (run in this order, stop at the first failure)

```bash
export PATH="$HOME/.local/bin:$HOME/.local/share/supabase:$PATH"
supabase --version                      # expect 2.113.0
supabase stop --no-backup
supabase start --ignore-health-check    # expect exit 0, no name conflict
docker ps --format '{{.Names}}' | grep -c supabase   # expect 12-13

psql … -c "SELECT to_regclass('storage.buckets');"   # must NOT be null
```

Only if `storage.buckets` exists does the upgrade count as successful — that is
the object whose absence blocks everything downstream.

### Rollback

The CLI is a standalone binary at `~/.local/bin/supabase` (109 MB, not
npm-managed), so rollback is a file copy:

```bash
cp ~/.local/bin/supabase ~/.local/bin/supabase-2.108.0.bak   # BEFORE upgrading
# to roll back:
cp ~/.local/bin/supabase-2.108.0.bak ~/.local/bin/supabase
```

Take that backup **before** the upgrade. Reversibility is what makes this a low
-risk Adaptive-Zone decision rather than a one-way door.

## Consequences

- **Local dev and the clean-apply oracle become available again** if it works.
- **A newer CLI may change behaviours this project depends on** — the
  `--ignore-health-check` guidance in CLAUDE.md exists because of a WSL2
  health-check quirk, and the config already warns that `[inbucket]` is
  deprecated in favour of `[local_smtp]`. Watch for config-schema changes on
  first run.
- **Nothing about the hosted environment changes.** `zuka-staging` is healthy
  and untouched; this is a local developer tool only.
- **No production or shipped-artifact risk.** The CLI does not run in CI or on
  a device.

## Related defect (NOT fixed by this ADR)

`supabase/migrations/20260630120001_event_store.sql` is **partially
idempotent**:

```sql
CREATE TABLE IF NOT EXISTS public.domain_events (...)   -- guarded
CREATE TRIGGER domain_events_no_update ...              -- NOT guarded
```

Re-applying the file fails at the trigger. The CLI's double-apply exposed it,
but the file would fail on any re-run.

**Deliberately left alone.** Adding `DROP TRIGGER IF EXISTS` would edit an
already-applied historical migration, and CLAUDE.md §5 locks *forward-only*.
The founder chose (2026-08-09) to avoid the CLI's migration runner and apply
by psql instead — the practice `supabase/tests/README.md` already prescribes
for this host — which sidesteps re-application entirely. Recorded here so the
next person who meets `42710` knows it is known and why it was not "fixed".

## Alternatives rejected

**Hand-roll the containers** (`docker compose` directly). Reimplements what the
CLI exists to do, and diverges from every other environment.

**Work only against hosted `zuka-staging`.** It is healthy and reachable, but
schema writes need credentials beyond the anon key, and using staging as a
scratch database for a clean-apply oracle is the wrong blast radius.

**Edit the historical migration to be idempotent.** Founder-declined; see above.

**Do nothing.** Leaves the clean-apply oracle permanently unavailable — the one
check memory records as the only reliable detector of grant drift and duplicate
migration timestamps. That is a standing correctness gap, not just an
inconvenience.

## Outcome (2026-08-09) — upgraded, never tested, rolled back

**Performed:** backup taken and verified byte-for-byte (109,734,208 both files)
→ v2.113.0 downloaded → verified in scratch before install (`2.113.0`) →
installed → `supabase stop --no-backup` **exit 0**.

**Then the acceptance test never reached its subject.** `supabase start` failed
during image pull, before any container was created:

```
LegacyImagePrepullError: failed to pull docker image from all registries
  dial tcp: lookup registry-1.docker.io: no such host
  lookup ghcr.io: getaddrinfow: ... no response from an authoritative server
  lookup http.docker.internal on 192.168.65.7:53: i/o timeout
  WSL ERROR: UtilAcceptVsock:273: accept4 failed 110
  error getting credentials - err: exit status 1
  short read: expected 48626899 bytes but got 13905984: unexpected EOF
```

**DNS inside Docker Desktop's WSL VM is broken.** Every registry —
`registry-1.docker.io`, `ghcr.io`, `public.ecr.aws`, and Docker's own
`http.docker.internal` — failed to resolve across three attempts each. A
subsequent `docker run --rm alpine` could not fetch alpine either. Some images
DID pull (realtime, logflare), so it is an intermittent resolver failure, not a
dead link.

**Neither failure mode was exercised.** No container was created, so the name
conflict never had the chance to occur; no migration ran, so the double-apply
never had the chance to occur. **The hypothesis in §Decision is untested.**

**An unanticipated cost of upgrading, and the reason for rollback:** v2.113.0
pins DIFFERENT image versions from v2.108.0. A host whose stack images were
already cached suddenly needed the entire set re-downloaded — over a connection
that cannot reliably resolve a registry. v2.108.0's images remain cached
locally, so rolling back restores the ability to provision WITHOUT the network.
Rollback does not fix DNS; it removes the dependency on it.

**Rolled back** by restoring `~/.local/bin/supabase-2.108.0.bak`, on founder
instruction. The reversible-by-file-copy property in §Rollback is what made
this cheap, and it earned its place.

### If this is retried

1. Fix Docker Desktop VM DNS first (`wsl --shutdown` from Windows, restart
   Docker Desktop) and confirm with `docker run --rm alpine nslookup
   registry-1.docker.io` BEFORE upgrading.
2. Pre-pull the v2.113.0 image set while DNS is healthy, so the acceptance test
   is not gated on the network.
3. Only then upgrade and run the §Decision acceptance test, which terminates on
   `storage.buckets` existing.

Re-reading the ADR's own §Alternatives: "do nothing" was rejected because it
leaves the clean-apply oracle unavailable. That remains true, and remains the
open cost.

## Open items

1. The upgrade is unverified against either failure (see §Decision).
2. `20260630120001` remains non-idempotent by choice.
3. If v2.113.0 does not fix it, the next diagnostic is `supabase start --debug`,
   which was not run before proposing this.

---

*Proposed under ADR-024 §1. Adaptive Zone — reversible by binary restore.*
