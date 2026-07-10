---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "F003"               # FLUTTER TRACK, session 3. A PARALLEL track,
                                    # NOT part of the vendor S-chain. F003 is a
                                    # MIXED session: it DOES touch supabase/
                                    # migrations/ (identity provisioning) as well
                                    # as lib/ — a deliberate, founder-directed
                                    # exception to the "Flutter = lib/ only" rule,
                                    # because F002 proved provisioning is the real
                                    # blocker. Use an S-chain-safe migration
                                    # timestamp; do NOT renumber the S-chain.
date:          "2026-07-08"
slug:          "organiser-identity-provisioning"
parent_session: "F002"             # grounded on F002 (Go Live proved with a dev seed)
status:        "DONE"              # PLANNED → IN_PROGRESS → DONE | BLOCKED
                                   #   (finalized by F003B — organiser-identity-finalize, 2026-07-10)
task_domain:   "trust_os"          # organiser identity provisioning — real auth→Person
touches_money: false               # no ticketing/payment; sign-up + provisioning only
touches_trust_or_identity: true    # THE identity session — creates the auth→Person
                                   #   binding F002 deferred. zuka-security MANDATORY.
drl_impact:    "none"              # provisioning a Person record; no prediction/scoring
touches_dormant_capability: "none" # real organiser identity is MVP, not Appendix J
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Flutter Track · F003 · 2026-07-08 · "organiser-identity-provisioning"

> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Lineage: written by session **F002** (60-second Go Live organiser flow).
>
> **This is the PARALLEL Flutter track. It is a MIXED session** — it touches
> both `lib/` (Flutter sign-up UI) AND `supabase/migrations/` (the Person-
> provisioning path). That migration touch is a **founder-directed exception**
> to the track's usual "Flutter = lib/ only" rule, made because F002 proved the
> provisioning gap is the real blocker to real organiser identity. Keep its own
> `F0NN` numbering and its own `docs/sessions/FLUTTER_NEXT.md` pointer; do NOT
> touch `docs/sessions/NEXT.md` (the vendor chain's) and do NOT renumber the
> S-chain. Use an S-chain-safe (later-than-latest) migration timestamp.
>
> **Why this session exists:** F002 shipped the 60-second Go Live loop and proved
> it on the real Infinix (create→discoverable = 1.7 s), but organiser identity is
> **A-minimal** — it works only because a committed **dev seed**
> (`supabase/dev_seed/`) hand-links one `auth.users` account to a `person` row.
> A real organiser signing up today gets `insufficient_privilege` from
> `create_gathering`, because the shipped schema has **no Person-provisioning
> path**: no `AFTER INSERT` trigger on `auth.users`, no signup/create-person RPC,
> and `person` has no INSERT RLS. F003 closes that gap — self-serve sign-up that
> **automatically provisions a linked Person** — and lands the auth/config
> **hardening** the F002 `zuka-security` gate flagged (open email signup, no
> confirmation, per-IP-only throttle). This retires the A-minimal deferral and
> makes the F002 dev seed unnecessary for real users.
>
> **Framework (reach-for):** **SOLVE** (constrained problem: provision a Person
> exactly once, safely, without opening an abuse surface) for the migration;
> **PACT** for the one genuine trade-off (provisioning MECHANISM — §1a); **RACE**
> for the thin sign-up UI on top.

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala,
Uganda; solo founder). Load and obey, in order:

1. `SOUL.md` — identity anchor, red lines. **Revocation/enforcement are human
   (ADR-014); trust is never a number; the three MVP proofs are sacred** — F003
   must not regress proof #1 (F002's Go Live), #2 (zero-login discovery), or #3.
2. `CLAUDE.md` — operating contract (locked Supabase-first stack; the WSL2
   `--ignore-health-check` + background-adb-server watch-outs).
3. `docs/architecture/ADR-028.md` (Flutter shell — reused) and
   `docs/architecture/` ADRs on **RLS (ADR-022)**, **append-only (ADR-015)**,
   **forward-only migrations**, and **auth binding (S005 `fn_rpc_auth_bind`)**.
4. The **F002 archive** `docs/sessions/archive/F002-2026-07-07-go-live-organiser-flow.md`
   — the whole point: what A-minimal deferred, the dev seed, the security MED
   notes carried here, and the `zuka-security` findings this session must close.
5. `docs/flutter/README.md` (dormant/deferred register — do not re-propose) +
   `docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md` (the wrapper + error language).
6. `docs/design/ZUKA_DESIGN_LIVING_DOC.md` §5 — the organiser flow; the sign-in
   screen is drafted, sign-**up** is NOT — a `zuka-designer` pass drafts it first.
7. `supabase/migrations/20260630130000_person.sql` + `20260630160001_rls_person.sql`
   + `20260630160004_fn_rpc_auth_bind.sql` — the exact Person shape, its RLS
   (select/update-own, **no INSERT**), and how the three Go-Live RPCs resolve
   `person.id` from `auth.uid()`. F003 adds the WRITE side they all assume exists.

Confirm in one line that you've loaded these and state ZUKA's identity in your
own words. Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Standard location/repo checks (real repo root, NOT `migmatNails/zukabible`; nine
`.claude/agents/`; DB reachable). Then these **F003-specific hard gates** —
report a pass/fail table:

```bash
# (a) THE provisioning gap still holds (F002's finding) — re-verify, don't assume:
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "
  SELECT tgname FROM pg_trigger WHERE tgrelid='auth.users'::regclass AND NOT tgisinternal;"  -- expect: none
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "
  SELECT policyname, cmd FROM pg_policies WHERE tablename='person';"                          -- expect: select/update-own only, NO insert
# THE DECISION (§1a — one-message PACT, do NOT pick for the founder):
#   A) AFTER INSERT trigger on auth.users → auto-creates a person row. Fully
#      automatic (works for magic-link / OAuth later too), but a trigger on the
#      auth schema is harder to test and reason about, and needs SECURITY DEFINER.
#   B) A SECURITY DEFINER `ensure_person_for_current_user(display_name)` RPC the
#      client calls right after sign-up/first-sign-in. Explicit, idempotent,
#      easy to test, lets the client pass a display name — but the client must
#      remember to call it (a missed call = the 42501 F002 saw).
#   Surface A-vs-B with your recommendation; wait. zuka-security + zuka-backend lead.

# (b) F002 shell present & builds; the dev seed still there (to be superseded, not deleted)
ls lib/features/organiser/go_live_screen.dart supabase/dev_seed/seed_dev_organiser.sh
~/development/flutter/bin/flutter analyze lib/                                                # clean before adding

# (c) The auth-hardening surface the F002 security gate flagged
grep -nE "enable_signup|enable_confirmations|minimum_password_length|sign_in_sign_ups" supabase/config.toml
```

Report the table + a one-line ground-truth summary (provisioning gap confirmed,
§1a mechanism verdict A/B with recommendation, F002 shell present + analyze
clean, config auth posture). **If the §1a mechanism decision is unresolved, mark
BLOCKED and stop** — do not write a migration against an unconfirmed model.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** Make organiser identity REAL — a forward-only Person-provisioning
path (per §1a) so a fresh `auth.users` account automatically has a linked
`person` row, a thin Flutter **sign-up** UI on top, and the auth/config
**hardening** the F002 security gate flagged — retiring the F002 dev-seed deferral.

**Exact scope — the concrete deliverables:**
1. **Provisioning migration (forward-only)** per §1a — a trigger OR a
   `SECURITY DEFINER` RPC that creates a `person` row bound to a fresh auth
   account, **idempotent** (never a duplicate Person), minimal columns
   (display_name + auth_user_id + DPPA consent defaults), no PII beyond what
   sign-up collects. Explicit `REVOKE`/`GRANT` per the S019/S020 convention.
2. **Flutter sign-UP UI** (`lib/features/organiser/`) — email + password + a
   display name, wired to Supabase Auth + the §1a provisioning path, reusing
   F002's `AuthRepository`/session providers and the living-doc components. On
   success the organiser lands in the Go-Live flow (F002) with a real Person.
3. **Auth/config hardening** (the F002 `zuka-security` MED notes) — disable open
   email signup where it should be gated / require email confirmation for the
   hosted posture / a password policy / document the Cloudflare edge throttle on
   `/auth/v1/token` as the pre-deploy checklist. Local-dev stays usable.
4. **Retire the A-minimal deferral** — the F002 dev seed becomes a convenience,
   not a requirement; note it. Real users provision themselves.

**Explicitly OUT of scope (do NOT touch this session):**
- **Any ticketing / payment / money** (proof #3), the scanner/check-in, and any
  vendor-chain migration or RPC.
- **Full account management** — profile edit, avatar, org settings, password
  reset flows beyond the minimum, multi-organiser. Sign-up → provisioned →
  can host, nothing more. (Corrections append, ADR-015; no destructive edit UI.)
- **The actual hosted deploy** — F003 lands the hardening *config + checklist*,
  it does not push to a hosted Supabase project.
- **New dependencies** beyond ADR-028's set; **new discovery/second screens**.

> Scope discipline (ADR-027): if you're tempted to build a full account system,
> OAuth/social login, or a generic identity framework — stop. One provisioning
> path + one sign-up screen + the flagged hardening. Log follow-ons as F004.

**Relevant references:** S005 `fn_rpc_auth_bind` (the read side F003 completes),
ADR-022 (RLS), ADR-015 (append-only), the F002 security findings, Vol 08
(Person identity lifecycle), living-doc §5.

---

## 3 · EXECUTION RULES

- **`touches_trust_or_identity: true` → plan before code.** State the §1a
  mechanism, the migration's REVOKE/GRANT + idempotency design, and the RLS
  implications; wait for founder go-ahead before the migration.
- **`zuka-security` is MANDATORY and leads** (identity provisioning + the auth
  hardening). `zuka-backend` + `zuka-reviewer` on the migration (schema_change).
  `zuka-designer` drafts the sign-up screen into the living doc first.
- **Forward-only, idempotent, provable.** The provisioning path must never
  create two Persons for one account (prove it under the S021 concurrency
  harness if a trigger/RPC race is possible). Add pgTAP/hard-fail tests.
- **Reuse F002.** `AuthRepository`, the session providers, the sign-in screen,
  the living-doc components — extend, don't reinvent.
- **Prove it end-to-end on the real Infinix** (the F002 harness + `adb reverse`):
  a fresh sign-up → provisioned Person → creates & goes live, no dev seed.

---

## 4 · DEFINITION OF DONE (testable checklist for THIS task)

> Filled at finalization by **F003B** (organiser-identity-finalize, 2026-07-10),
> which closed the RF003 findings. See `docs/session-reviews/RF003.md` and the
> F003B build row in `_INDEX.md`.

- [x] Provisioning path (§1a **Option B** — `register_person` SECURITY DEFINER
      RPC) landed forward-only, idempotent (`ON CONFLICT(auth_user_id)`),
      REVOKE PUBLIC+anon / GRANT authenticated; a fresh auth account gets exactly
      one linked `person` row. **s022 10/10 PASS; s018_07 race 7a/7b/7c PASS with
      teeth** (2026-07-10, live DB).
- [x] Flutter sign-up builds & runs; a brand-new organiser signs up (§5D) and
      reaches the Go-Live flow with a real Person — **no dev seed**. Local
      no-confirm posture proven on Infinix in F003; **F003B added the hosted
      confirm-then-provision path** (RF003-F1): consent stashed at sign-up, first
      confirmed sign-in provisions via the idempotent RPC (Flutter tests prove
      provision-once + legacy-no-consent honest dead-end).
- [x] Auth/config hardening landed: `config.toml` `minimum_password_length 6→8`
      + `password_requirements="letters_digits"` (matches the §5D UI);
      `docs/architecture/ZUKA_AUTH_HARDENING_CHECKLIST.md` is the pre-deploy gate
      (confirmation + SMTP + CAPTCHA + Cloudflare `/auth/v1/token` throttle).
- [x] `create_gathering`/`publish_gathering`/`go_live` succeed for the
      self-provisioned organiser and still reject a caller with no Person
      (s022 [9]/[10]).
- [x] Tests: provisioning idempotency + concurrency (s022, s018_07), sign-up +
      confirm-then-provision + `40001` retry-once states (Flutter); **flutter
      analyze clean, flutter test 44/44, SQL sweep green**.
- [x] Only ADR-028 deps; no vendor-chain files touched; migration timestamp
      `20260710090000` S-chain-safe (past S026's `20260709120000`); env via
      dart-define; no secrets committed.
- [x] Proofs #1/#2/#3 not regressed (identity-only; discovery/Go-Live untouched).
- [x] **Gates** (F003B): `zuka-security`, `zuka-tester`, `zuka-reviewer`
      performed **inline by the finalizing session** (contained client-orchestration
      + one error-mapping change; no schema/RLS/migration change) — verdicts in the
      F003B hand-off; independent subagent passes available on founder request.
      `zuka-designer` §5D pass present in the living doc; `zuka-reality-checker`:
      in-scope (RF003 closure, no new capability).
- [x] Forward-only commit(s), no AI trailer, explicit-staged (F003/F003B paths
      only; co-resident S025 + FDES files named-and-excluded).

---

## 5 · CONCLUSION GATE

Not `DONE` until (a) committed forward-only (no AI trailer, explicit-staged);
(b) recorded — this file's front-matter `status: DONE` + filled §4 appended;
(c) indexed — a build row in `docs/sessions/_INDEX.md` flagged **Flutter track
F003**. Show the filled §4, a 4–6 line summary (real organiser identity, the
§1a mechanism taken, hardening landed, dev seed retired, proofs intact, on-Infinix
evidence), then **ask the founder to confirm conclusion explicitly** and wait.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)

Finalise this record, append the `_INDEX.md` Flutter-track row, and write the
**F004** prompt (founder picks: the **3-tap ticket** / proof #3 — the last sacred
proof, ADR-026 money gates + `zuka-security`/`zuka-legal`; **Nearby/Map** §2 —
needs a Mapbox/geolocation ADR; or **organiser account depth**). Set
`session_id`=F004, `parent_session`=F003, `date`=today. **Do NOT touch
`docs/sessions/NEXT.md`.** Use this file (`FLUTTER_NEXT.md`) for the pointer.

> **When the F-track builds any ticket / Smart-Bucket / check-in UI** (the 3-tap
> ticket candidate above, or a later scanner-facing screen), it MUST follow the
> client reveal-discipline hardened on 2026-07-09:
> - `docs/concepts/CONCEPT_Smart_Bucket_Reconciliation.md` **§8** — the QR
>   freshness cue is a **cosmetic, constant-rate** animation: **no countdown, no
>   next-rotation time, no manual-rotate control**; "QR-optional" (ambient/device
>   access) is allowed **only for low-stakes self-reads**, never for admission or
>   any value-bearing action; **presence** shown to the holder is **cosmetic-only**
>   (the client never treats a proximity signal as a check-in).
> - `docs/concepts/CONCEPT_Scanner_Pro_Capability_Model.md` **§11** — the scanner
>   app is a **thin client of the server-side resolver**: it asks, the server
>   decides context and authority; the app must **never** decide which credential
>   kind it may inspect or render a "wrong kind" distinction (one bit out:
>   admit-here / not-for-you). The backend `authorized_kinds` enforcement is the
>   queued S-track candidate in `_INDEX.md`.

---

## 7 · HAND-OFF SUMMARY (last thing you print)

```
FLUTTER F003 — <status>
Did:        <one line — real organiser identity: provisioning + sign-up + hardening>
Changed:    <supabase/migrations + lib/features/organiser + config + docs>
Commit:     <sha>
Next:       FLUTTER F004 — "<slug>"  (docs/sessions/FLUTTER_NEXT.md)
Audit:      docs/sessions/_INDEX.md updated (Flutter track) · review owed (RF003)
Watch-outs: <esp. the §1a mechanism; migration timestamp S-chain-safe; RF002 on-3G timing still owed>
```

Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*The vendor chain runs in parallel and untouched. Subordinate to SOUL.md and*
*ZukaBibleV4. F002 proved a hand can make the city come alive with a dev seed;*
*F003 makes that hand a real, self-provisioned organiser.*
