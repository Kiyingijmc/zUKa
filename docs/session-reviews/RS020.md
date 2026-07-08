---
# ── MACHINE-READABLE PROVENANCE (the audit index reads this) ──
review_id:      "R020"
date:           "2026-07-06"
slug:           "review-of-S020"
parent_session: "S020"
status:         "DONE"
task_domain:    "meta_review"
review_target:  "S020"
target_state:   "EXECUTED_FINALIZED"     # committed 442431f (code) + 83a59cc (docs), _INDEX row present
resume_of:      "none"
verdict:        "PASS"
# ─────────────────────────────────────────────────────────────────
---

# ZUKA — Master Engineering Review · R020
### Review **R020** · 2026-07-06 · target = **S020** (`vendor-organiser-setup`)

## Ground truth
- **Review-debt gate: CLEAR.** R001–R019 reviewed S001–S019 in order; **S020 is the head
  of the queue.** No gap skipped, no waiver needed.
- **Target state: EXECUTED + FINALIZED.** Committed `442431f` (code — atomic: 2 migrations
  + `s017` test + Vol 14 Ch15 edit, verified `git show --stat`: exactly 4 files, +1412/−1,
  Flutter groundwork *not* swept in) and `83a59cc` (finalize docs). `status: DONE`, `_INDEX`
  row present, 6 backlog items logged, S021 prompt queued (`10b2cc7`).
- **Shipped scope == claimed scope.** Design §5/§7 SESSION D, Route A only. Four tables
  (`vendor_category`, `vendor_credential_fee`, `vendor_terms_template`,
  `vendor_terms_acceptance`) + nullable `gathering_tier.vendor_category_id` crosswalk + 3
  SECURITY DEFINER RPCs (`save_vendor_terms_template`, `accept_vendor_terms`,
  `register_vendor_credential`). Out-of-scope set (`vendor_feed`, `vendor_status_toggle`,
  `menu_template`, `check_in_ticket`, `reputation`) untouched — git diff = the 4 files only.

> **R020 is the first review in the vendor chain backed by an independent test RUN**, not
> source-of-truth reading alone. See **Empirical verification** below. This discharges,
> for S020, the five-session-standing R019/R010 complaint ("don't ship money-adjacent
> assertions on static review a fifth time") — for S020's *non-concurrent* assertions.

---

## Executive verdict — **PASS** · constitutional-conformance **PASS**

S020 is a disciplined, well-tested Session D. It resolves the long-carried **R019-F4
accrual-vs-prepay** question correctly and provably (Route A is prepaid; `register` writes
**no** `commission_debt_ledger` accrual — reads `fee_cleared` only; negative-tested at
`s017 [4]`), and it closes a real **consent-integrity gap the gates caught** (organiser-
binding: a vendor can no longer self-author permissive terms and register against them —
enforced in both `accept_vendor_terms` `…100001:166` and, defence-in-depth, in `register`
`…100001:348`, tested `[9]`). The "wrap the unchanged `initiate_ticket_purchase()` rail +
post-stamp the two vendor columns" pattern keeps the non-aggregator money path in one
place with zero duplicated payment logic. Grant hygiene is complete (all 3 RPCs REVOKE
PUBLIC/anon + GRANT authenticated; all 4 tables ENABLE+FORCE RLS + explicit write REVOKE),
traps #2/#3 and the ambiguous-column trap are handled, and `s017` has real teeth (20 pass
assertions / 26 `RAISE EXCEPTION` / 0 NOTICE-sinks) which I **ran green** (exit 0), plus a
**14/14** S004–s017 non-regression sweep I also ran green. **No CRITICAL, no HIGH.**

**The single most important next thing:** hold two forward lines the build correctly opened
but deliberately did not close — (1) **R020-F1** — when the crosswalk write-path lands
(S024), it must source the vendor-tier price from the platform `vendor_credential_fee`, not
let the organiser set it freely, or Ch 3H's "the platform sets a fixed per-category fee, the
organiser does not adjust it" is silently broken; and (2) **R020-F2** — S021 (concurrency
harness, the FIFTH deferral resting on it) must actually add the deferred partial-unique
index + reconcile `s016`, and no money session (S025 order-fulfilment) may land before it.

---

## Findings register (most-severe first)

### R020-F1 · MED · lens A/B (spec-vs-built, forward) · CONFIRMED · **NEW (not in backlog)**
**The credential fee is priced off the organiser-controlled `gathering_tier.price_ugx`, but
Ch 3H says the *platform* sets a fixed per-category fee the organiser does not adjust — and
the `vendor_credential_fee` table that exists to be that platform price is never bound to
the charged price.** The migration is explicit: "the authoritative charged price at issue
time is `gathering_tier.price_ugx` … register does not need to dereference this table"
(`…100000:94-98`), demoting `vendor_credential_fee` to "the pricing reference the organiser
prices against." That reinterprets Ch 3H's *"the PLATFORM sets a FIXED per-category
surcharge, the organiser does not adjust it"* (quoted in the same header, `…100000:49-50`)
into "platform provides a reference; organiser prices against it freely." That softening is
undocumented as a deviation, and it collides with the non-aggregator framing (R020-F5 /
`_INDEX:71`): if the credential fee is **Zuka's B2B revenue**, the organiser should not be
setting it.
- **Failure scenario (latent):** S024 wires `create_vendor_tier()` and lets an organiser set
  a vendor tier's `price_ugx` to any value. A vendor pays that; it lands as Zuka's B2B
  revenue (a `ticket_type='vendor'` row) — but the amount was chosen by the organiser, not
  the platform. Either Ch 3H is violated (organiser adjusted the platform fee) **or** the
  money is really organiser booth-revenue (which makes routing it through Zuka's rail the
  aggregator problem R020-F5 warns of). The design cannot have it both ways.
- **Fix:** the crosswalk write-path session (**S024**) must bind a vendor tier's price to the
  active `vendor_credential_fee` for its category (copy or assert-equal at tier creation),
  **or** the founder must rule that the credential fee is organiser-set booth revenue — in
  which case zuka-legal must re-examine the non-aggregator posture, because that is a
  different money model than "Zuka's B2B revenue." Add this constraint to the S024 prompt.
- **needs-ADR?** No — but needs a **founder/design ruling + zuka-legal re-look** before S024
  builds the write-path. Today it is unreachable (no write-path), so latent, not live.

### R020-F2 · MED · lens H/F (concurrency) · CONFIRMED · disposition upheld + **hold-condition**
The `register` no-double-issue guard is a TOCTOU `count(*)` with no DB backstop
(`…100001:383-394`): two concurrent registers for the same `(vendor_team_id, gathering_id)`
can both pass. Already logged (`_INDEX:68`) and **deferred with a true reason** — I verified
`s016` inserts credentials `…201`+`…202` (both `team_alpha`, gathering `…001`), so a partial
UNIQUE index would reject that committed fixture. The deferral is **acceptable**: S020 takes
no hard money lock (`fee_cleared` is an unlocked read, correct for Phase-1-never-accrues),
the exploit is bounded (each credential is paid + capacity-reserved + S010 velocity-capped),
and this is now the FIFTH deferral on the missing harness — correctly escalated to **S021**.
- **Hold-condition (this is the finding):** S021 **must** (a) reconcile `s016` (model the
  block path with a *second team of the same locked company*, the faithful shape, freeing the
  index) and (b) add the partial UNIQUE index `ticket(vendor_team_id, gathering_id) WHERE
  ticket_type='vendor' AND status IN (non-terminal)`. **No money session (S025) may land
  before S021 discharges this.** If S021's plan-gate finds it needs `dblink`/`pg_background`,
  that is an ADR (already flagged in the S021 prompt) — propose, don't silently adopt.
- **needs-ADR?** Possibly (test-infra extension) — resolved in S021's plan-gate.

### R020-F3 · LOW · lens E/G (claim accuracy) · CONFIRMED · disposition upheld
"A real vendor credential now issues end-to-end" is true only via a **seeded** vendor tier;
the organiser-facing crosswalk write-path (`create_vendor_tier` / extend `create_tier`) is
not built. **Fully disclosed** — in the `_INDEX` row, the backlog (`_INDEX:69`), and the
prompt's own DoD (`archive/S020…:404`). Same seed-ahead pattern S019 used for
`ticket.vendor_team_id`. No silent overclaim; note only. Closes with **S024**.
- **needs-ADR?** No.

### R020-F4 · ADVISORY · lens E (scope) · CONFIRMED
The build shipped **3 RPCs** where the plan-gate/prompt centred on **1** (`register`). This is
**not creep** — `save_vendor_terms_template` and `accept_vendor_terms` are the *necessary,
minimal* write-paths for the session's own tables (all four are write-REVOKE'd, so a table
with no SECURITY DEFINER writer would be an orphan no client could populate). Good "no
orphan table without a writer" discipline. The prompt under-specified the write surface; the
build correctly expanded it. Note only; fold into lens G below.

### R020-F5 · ADVISORY · lens C (defence-in-depth) · CONFIRMED · disposition upheld
`anon` retains Supabase's default `SELECT` on the 4 new tables; reads are blocked by RLS
(no anon SELECT policy → 0 rows, proven `s017 [12a]`, which I ran green) — same posture as
every RLS-gated table, **not a leak**. An explicit `REVOKE SELECT … FROM anon` (so RLS is
not the sole backstop) is logged as a follow-on (`_INDEX:70`) that lands with its own test.
Acceptable. No action beyond keeping the follow-on (pairs with the pre-existing
`vendor_company`/`commission_debt_ledger` REVOKE-retrofit item).

### Disposition of carried items (R018/R019) — all correct
- **R019-F4 (accrual-vs-prepay):** ✅ **RESOLVED** — Route A prepaid; `register` writes no
  accrual (`…100001:295-308`), negative-tested `[4]`. The headline win of this session.
- **R019-F1 (blocked→reactivation):** ✅ correctly **deferred to Session F** on sound
  sequencing (only reachable once a Phase-2 accrual sets `fee_cleared=false`; Phase 1 never
  accrues) (`_INDEX:73`). Building it in D would build against a dormant trigger.
- **R018-F1 (settle PSP-amount assert):** ✅ correctly **NOT triggered** — D wires no
  settlement webhook; the credential fee rides `confirm_ticket_payment` (marks ISSUED,
  settles no debt). Stays owed to the order-fee settlement session (S025).
- **R018-F2 / R010-F2 (concurrency harness):** → became **R020-F2** (now S021).

---

## Empirical verification (what I ran — the distinguishing evidence of R020)
Local PG 17.6 reachable; S020 migrations already applied. `s017` is wrapped in a single
`BEGIN … ROLLBACK` (`s017:72/:693`) with `ON_ERROR_STOP on`, so runs are side-effect-free.
- **`s017` → EXIT 0**, 20/20 `[PASS]`, 0 `[FAIL]`/ERROR/EXCEPTION, clean ROLLBACK. The
  self-reported "20/20" is **confirmed by running**. (The "26 `RAISE EXCEPTION`" I counted
  statically are the fail-branch guards behind the 20 pass-scenarios — reconciled.)
- **Full S004–s017 sweep → 14/14 GREEN** (exit 0 each). No regression across the payments,
  rate-limit, vendor-foundation, ledger, and activation surfaces S020 could touch.
- **FORCE-RLS × SECURITY DEFINER resolved empirically:** all 3 RPCs are owned by `postgres`
  with `rolbypassrls = t`, so the definer writes into ENABLE+FORCE-RLS tables (which have no
  INSERT policy) succeed by owner bypass — no latent RLS-deny bug. Verified via `pg_proc ⋈
  pg_roles`, not assumed.

---

## Prompt-hardening (lens G)
The S020 prompt held up well — mandatory plan-gate with the three money-model questions
pre-posed (`archive/S020…:178`), explicit out-of-scope set, honest DoD that itself disclosed
the seeded-tier limitation (`:404`). Two small hardenings for the template / future sessions:
```diff
+ When a session creates tables whose writes are REVOKE'd (SECURITY DEFINER-only), the prompt
+ MUST enumerate the full write surface — every such table needs its definer RPC named. Name
+ them, or the DoD's RPC list is incomplete (S020 shipped 3 RPCs where the prompt named 1).
+
+ When a session adds a column/table that a LATER session will price or enforce against,
+ state the binding constraint IN THIS prompt's follow-on note (e.g. "the crosswalk write-path
+ MUST source price from vendor_credential_fee") so it cannot be discovered late (R020-F1).
```

## Tooling / agent / framework optimization (lens H)
All 6 gates ran, and they earned their keep: `zuka-security`/`zuka-backend` caught the
**consent-binding MED** (organiser-binding) and **version-race LOW**, both fixed in-session
— this is the good case (gates catching real bugs), and it closes the R001–R011 `zuka-legal`
money-routing blind spot for a *second* consecutive vendor session (S018 was the first).
`zuka-tester` added coverage `[10]–[13]` (membership guard, consent-record immutability,
anon lockout, inactive-template reject) — genuinely adversarial. **Standing optimization,
now URGENT (ranked #1):** the dblink/pg_background concurrency harness is the FIFTH money/
lock deferral resting on it (S009/S010/S013/S018 + S020-F2). It is finally the *named* next
session (S021) — the right call. R020's own contribution to the toolchain: I demonstrated
that **running the committed suite against the live DB is cheap and safe** (transaction-
wrapped, ~seconds) — future reviews of money-path sessions should run it as standard, not
treat static review as the ceiling.

## Innovation register (lens J)
- **Harden-now:** R020-F1 (price authority) and R020-F2 (index + `s016` reconcile) — both
  close real forward gaps, both DRL-safe (no dormant activation).
- **Innovate-when-ready:** an explicit **`VendorCredentialIssued`** event is *not* in the
  Ch 7 registry and was correctly omitted; today the credential is legible via the ticket row
  + inherited `PaymentIntentCreated` + `VendorTermsAccepted`. If audit legibility ever needs a
  first-class "credential issued" marker, add it then (registry + Vol 14 same-commit) — not now.
- **Good pattern to carry:** "wrap the unchanged money RPC + post-stamp the specialised
  columns it can't set" — issues a new ticket class through the single payment path with zero
  duplicated logic. Reusable for any future specialised-ticket issuance. Already well-documented
  in the migration header; no concept doc needed.

## Durable docs authored — **none** (justified, guardrail §5)
Every reusable item is already captured: the vendor marketplace concept doc owns the design
space, the 6 backlog items are in `_INDEX`, the plan-gate rulings are baked into the migration
headers. R020-F1 is a forward *constraint* on an already-scheduled session (S024), best carried
in that prompt + the vendor design's open questions, not a new doc. No orphaned concept to persist.

## ADRs this implies — **none new**
R020-F1's resolution is a design/legal ruling, not a stack change. R020-F2's harness *may*
imply a test-infra ADR (dblink/pg_background) — that is S021's plan-gate call, already flagged.
The settlement/exclusion thread (R020-F5 / `_INDEX:71`) belongs to the existing **ADR-026**
(R007-F1 ticket-settlement/subaccounts) — S020 correctly adds "exclude `ticket_type='vendor'`"
to that in-flight ADR's scope rather than opening a new one.

## Coverage statement — all lenses run
A (constitutional: ADR-015 — consent immutable as the `VendorTermsAccepted` event, acceptance
table an INSERT-only projection, no UPDATE/DELETE on the store; terminology Gathering/Person;
money UGX integer minor units `amount_ugx BIGINT CHECK ≥0`; non-aggregator held at
implementation; DPPA person_id retention logged `_INDEX:72`; DRL none; **F1 raises a Ch 3H
price-authority tension**) ✓ · B (correctness: wrap+post-stamp, all guards + negatives, no
free-listing — unpaid credential can't activate a presence) ✓ · C (security: grant hygiene on
3 RPCs, ENABLE+FORCE RLS + write-REVOKE on 4 tables, traps #2/#3/ambiguous-col, F5 anon
defence-in-depth) ✓ · D (Supabase-native, forward-only, follows S018/S019 conventions +
ADR-022 helper) ✓ · E (scope: F3 seeded-tier, F4 3-vs-1 RPC — both benign) ✓ · F (teeth +
**ran green** s017 20/20 + 14/14 sweep) ✓ · G (prompt strong; 2 template hardenings) ✓ ·
H (6 gates caught real bugs; harness now S021) ✓ · I (Africa-first: register is off the
common attendee path — no added go-live/discovery/3-tap latency; 3 MVP proofs intact; rate-
limit inherited, tested `[8]`) ✓ · J (F1/F2 forward; no dormant over-build; good reusable
pattern) ✓. Two-pass adversarial applied to the money/consent path ("can a vendor list
without paying / self-author terms / set Zuka's fee / double-issue" → free-listing clean,
self-author blocked `[9]`, **fee-authority = F1**, double-issue bounded = F2).

## Review-debt reconciliation
S020 was the oldest un-reviewed session — no waiver needed. **Debt is now CLEAR through S020.**
Next review owed: **R021**, when S021 (concurrency-test-harness) lands.

> **Ledger-drift fixed during finalize (same class as R019-F3):** the R-series ledger table
> in `_INDEX.md` was missing **both** the R019 and R020 rows — S020's finalize should have
> backfilled R019's row per the "build session adds the prior review's row" convention
> (R019-F3). Both rows added here. Benign audit-ledger correction, disclosed not silent. **Carried open items**
for R021/future sessions to consume: R020-F1 (price authority → S024), R020-F2 (index +
`s016` reconcile → S021, hold before S025), R018-F1 (settle PSP-amount assert → S025),
R020-F5 / R007-F1 (settlement excludes `ticket_type='vendor'` → ADR-026 + S025 + counsel),
R019-F1 (reactivation → S023/F), DPPA vendor-acceptance retention (→ DPPA register when
erasure is built).

---

## Hand-off

```
REVIEW R020 — DONE  (target S020 — vendor-organiser-setup)
Verdict:    PASS · Session D clean + provably tested; resolves R019-F4 (Route A prepaid, no
            accrual, tested [4]); closes consent-integrity gap (organiser-binding, tested [9])
Findings:   0 CRIT / 0 HIGH / 2 MED / 1 LOW / 2 ADVISORY → docs/session-reviews/S020_review.md
            F1 (NEW) Ch 3H price authority — organiser-set gathering_tier.price_ugx vs "platform
               sets fixed fee"; vendor_credential_fee unbound. Rule + bind in S024.
            F2 TOCTOU double-issue index deferred (s016 fixture) — S021 must add it; hold before S025
Verified:   RAN s017 green (exit 0, 20/20) + full S004–s017 sweep 14/14 green + FORCE-RLS×definer
            resolved empirically (postgres rolbypassrls=t). First run-verified review in the chain.
Prompt:     strong as-is; 2 template hardenings (enumerate REVOKE'd-table write RPCs; state
            later-binding constraints in the follow-on note)
Tooling:    concurrency harness is the 5th deferral on it — correctly named as S021 (urgent)
Authored:   none (all reusable items already in concept doc / _INDEX backlog / migration headers)
Next build: S021 — concurrency-test-harness (must discharge F2; land before S025 order-fulfilment)
Debt:       none un-reviewed; caught up through S020
Resume:     none
```
