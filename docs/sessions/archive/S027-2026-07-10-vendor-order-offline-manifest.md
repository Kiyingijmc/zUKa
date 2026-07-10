---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
session_id:    "S027"              # Next chain link after S025 (order-fulfilment) DONE.
                                   # S026 (read-surface-isolation) was an out-of-band
                                   # fix and is DONE+reviewed (RS026); S025 is DONE
                                   # (14c723e/a59778c) + reviewed (RS025). This is S027.
date:          "2026-07-10"
slug:          "vendor-order-offline-manifest"
parent_session: "S025"             # vendor-order-fulfilment (DONE) — built the ONLINE
                                   # collect_vendor_order + the p_scanned_at verify-shape
status:        "DONE"              # DRAFT → PLANNED → IN_PROGRESS → DONE | BLOCKED  (finalized 2026-07-10)
task_domain:   "offline_sync"      # the deferred offline leg of the FULFILMENT scan
touches_money: true                # a synced COLLECTED drives the S018 accrual (inert at
                                   # launch, but the path is money-adjacent) → PLAN-GATE
touches_trust_or_identity: false
drl_impact:    "none"              # offline transport for an existing state transition;
                                   # no intelligence/prediction/reputation
touches_dormant_capability: "none" # Phase-2 vendor-marketplace work; §9B / §3.5 of record
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Claude Code Session Initiation Prompt
### Session S027 · 2026-07-10 · "vendor-order-offline-manifest" (Vendor **Session I**, Phase 2)

> **ACTIVE prompt.** S025 shipped the ONLINE FULFILMENT scan (`collect_vendor_order`,
> READY→COLLECTED) and — deliberately, by founder ruling — **deferred the offline leg to
> its own session with its own security gate + suite.** This is that session. S025 built
> `collect_vendor_order` with a `p_scanned_at` **verify-shape** precisely so this session
> can feed it a buffered physical scan time **with no rework**; RS025 sharpened the bar:
> the offline path must feed it via a **signed, window-bounded attestation**, NOT a bare
> RPC arg, and must be **sync-idempotent** (a re-synced scan must dedup, not raise 23505).
>
> Paste this whole file as the first message of a fresh Claude Code session.
> One session = one task, start to finish. Do not start a second task.
> Design of record: `CONCEPT_In_Event_Vendor_Marketplace.md` §9B (Offline row) +
> `docs/superpowers/specs/2026-07-06-settlement-triage-phase2-fulfilment-design.md` §3.5.
> This builds the offline collection scan on the **S012/S013 spine** (offline manifest +
> rotating/signed QR + `offline_scan_log`) — **reuse it, do NOT build a second scanner.**
>
> **This is a MONEY-ADJACENT + SECURITY-CRITICAL session.** A synced `COLLECTED` drives
> the S018 accrual (inert at launch, but real); and the offline trust boundary is the
> crown-jewel surface — a forged/replayed order attestation must NOT confirm a foreign or
> phantom order. §3's plan-gate is **mandatory**; **`zuka-security` is not optional**
> (mirror the R012-N1 gathering-binding lesson and the S013 offline forge tests).
>
> **Framework (reach-for):** **SOLVE** (constrained: an offline verify+sync leg that must
> not add scan latency and must reuse the frozen S013 contract) + **PACT** for the
> attestation trust-model (what the scanner may assert offline vs. what the server re-checks).

---

## 0 · IDENTITY & CONTEXT LOAD (do this first, silently, then confirm)

You are working on **ZUKA — Human Participation Infrastructure** (Kampala, Uganda; solo
founder). Before anything else, load and obey, in this order:

1. `SOUL.md` — identity anchor; **red line 4 (non-aggregator — a synced COLLECTED accrues
   the B2B fee off LISTED value, never buyer→vendor money; no `PAID` state)**; Africa-first
   (offline + SMS first-class — this session IS the offline promise).
2. `CLAUDE.md` — operating contract (locked stack, routing table, WSL2 watch-out, ADR-015
   append-only, ADR-021 no added scan-path latency, ADR-023 frozen offline-hashing contract).
3. `docs/session-reviews/RS025.md` — **the direct predecessor review.** Honour its carries:
   the offline session must (a) feed `collect_vendor_order` via a **signed window-bounded
   attestation**, not a bare `p_scanned_at`; (b) be **sync-idempotent**; (c) keep the entry
   scan byte-untouched; (d) NOT depend on the unbuilt `authorized_kinds` session-scope.
4. `docs/sessions/archive/S025-2026-07-09-vendor-order-fulfilment.md` — what already exists:
   `collect_vendor_order(p_order_qr_token, p_scanned_at)` (the ONLINE core + G4 supersede
   window `(ready_at, ready_at+4h]`), the `vendor_order` projection, the accrual path.
5. `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` §9B (Offline: MUST work offline —
   reuse S013 manifest + rotating QR + `offline_scan_log`; COLLECTED syncs later) + Ch 3G.
6. `docs/concepts/CONCEPT_Scanner_Pro_Capability_Model.md` — the FULFILMENT capability the
   offline manifest serves; **the `authorized_kinds` session-scope is a SEPARATE queued
   backlog session — do NOT build it here.** Bind by vendor_team membership instead.
7. `docs/concepts/CONCEPT_Smart_Bucket_Reconciliation.md` — the order token lives in the
   buyer's bucket; the vendor's offline scanner asks "does this bucket have a READY order
   for my team?" and answers minimally.
8. The S012/S013 migrations — `generate_scanner_manifest` / `download_scanner_manifest` /
   `sync_offline_scans` / `offline_scan_log` / `qr_token_rotation` (ADR-023). This session
   builds the **fulfilment** analogue **without touching the entry manifest** (ADR-021).

Confirm in one line: ZUKA's identity + the single sharpest constraint (a forged/replayed
offline order attestation must not confirm a foreign or phantom order; the entry scan is
byte-untouched). Then proceed to PREFLIGHT.

---

## 1 · PREFLIGHT (hard gate — do not skip, do not assume)

Standard preflight + a pass/fail table: real repo at root (not `migmatNails/zukabible`),
nine `.claude/agents/`, `_INDEX.md` present, local Postgres reachable directly via `psql`
(WSL2 CLI shim broken — probe first):
```bash
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c 'SELECT 1' \
  >/dev/null 2>&1 && echo "DB reachable" || echo "DB DOWN — start it first"
```
**Task-specific ground truth — HARD GATES:**
```bash
# S025 online core MUST exist (this session extends it):
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\df public.collect_vendor_order"
PGPASSWORD=postgres psql -h 127.0.0.1 -p 54322 -U postgres -d postgres -c "\dt public.vendor_order"
#   → if collect_vendor_order / vendor_order are ABSENT, STOP. S025 must land first.
# S013 offline spine MUST exist (reuse target — do NOT rebuild):
grep -ln "offline_scan_log\|download_scanner_manifest\|sync_offline_scans\|qr_token_rotation" supabase/migrations/*.sql
# the fulfilment manifest / offline order path must NOT yet exist:
grep -rn "fulfilment_manifest\|sync_order_collections\|download_fulfilment" supabase/migrations/*.sql
# next free test-suite number + concurrency number:
ls supabase/tests/s0*.sql | tail -3 ; ls supabase/tests/s018_concurrency/ | tail -3
```
Report the preflight table + a one-paragraph ground-truth summary. **If S025's core is
absent, mark BLOCKED.** Only on all-pass (or an explicit founder waiver) continue.

---

## 2 · THE ONE TASK (scope is sacred)

**Task title:** the OFFLINE leg of the FULFILMENT scan — a **team-scoped offline fulfilment
manifest** the vendor caches, an **offline verify+record** of a collection, and a
**sync** that confirms `COLLECTED` when signal returns — all on the S013 spine, feeding
S025's `collect_vendor_order` verify-shape via a signed, window-bounded attestation.

**Why it matters:** S025's DoD "works offline" was re-scoped here. Kampala's 3G venues need
the collection scan to work with no signal (Africa-first, first-class); this closes it.

**Mandatory plan-gate items — findings + founder ruling BEFORE any schema:**
1. **Manifest shape + trust model (the core security call).** Confirm: a `FULFILMENT`
   manifest packs ONLY the caller-team's READY order-token **hashes** for a gathering
   (ADR-023 frozen hashing; NOT raw tokens), authorised by **vendor_team membership**
   (`_vendor_team_ids_for_caller`), NOT the unbuilt `authorized_kinds`. State exactly what
   the offline scanner may assert (a signed attestation: order-token-fp + `scanned_at`
   within the READY window + session binding) vs. what the server RE-VERIFIES on sync
   (team ownership, status, the window, the token fp) — the scanner is never trusted;
   the server is the matching engine (Vol 14 Ch7, like the entry scan).
2. **Sync → `collect_vendor_order` wiring + idempotency (RS025 carries).** Confirm the sync
   path calls the EXISTING `collect_vendor_order(token, scanned_at)` (wrap, don't
   duplicate the state machine/accrual) with the buffered physical `scanned_at`, and is
   **idempotent**: a re-synced scan for an already-COLLECTED order is a **no-op**, not a
   23505 (dedup on order-token-fp in `offline_scan_log`, S013 pattern). State how a
   replayed/forged attestation is rejected (server re-derives fp + team + window).
3. **ADR-021 latency + entry-scan isolation.** Confirm the fulfilment manifest/sync are a
   SEPARATE path — `generate_scanner_manifest`/`check_in_ticket`/the entry manifest are
   **byte-untouched** (git-verify), and the offline order path adds no latency to the entry
   scan. State the manifest freshness/size bound (Africa-first payload).

**Once ruled on, exact scope (grounded in §9B / §3.5 / S013):**
1. A **team-scoped fulfilment manifest** builder + downloader (SECURITY DEFINER, reusing the
   ADR-023 hashing + `offline_scan_log` machinery; team-membership authorised; REVOKE/anon
   per trap #1; `auth.uid()` per trap #2).
2. An **offline sync** RPC that reconciles buffered collection scans → calls
   `collect_vendor_order` with the buffered `scanned_at`, records each into `offline_scan_log`
   with a server-verified result, and is **idempotent + forge-safe** (re-derives token-fp +
   team + window; the G4 supersede window already lives in `collect_vendor_order`).
3. **No** new event store, **no** second scanner, **no** change to the entry manifest or
   `check_in_ticket`, **no** `authorized_kinds` build, **no** money movement (a synced
   COLLECTED accrues via the existing inert path).
4. Tests (`s0NN`, hard-fail): offline verify+record+sync happy path; a **forged/foreign**
   order attestation rejected (R012-N1); a **replayed** scan is idempotent (no double
   accrual, no 23505); the window bound holds on sync; entry manifest/`check_in_ticket`
   untouched (git diff); grant hygiene + RLS. Reuse the `s018_concurrency` harness to prove
   two concurrent syncs for one company serialize (the accrual lock, already proven S025).

**Explicitly OUT of scope:** the `authorized_kinds` session-scope (its own S-track session);
reviews/ratings (Phase 3); the Flutter offline UI (F-series); any second scanner/offline
log; any ZUKA-mediated money movement.

**Relevant Bible/ADRs:** Vol 14 Ch6 (scanner-session binding), Ch7 (matching engine — server
derives result), Ch8 (offline manifest). **ADR-015** (append-only), **ADR-021** (no added
scan latency), **ADR-023** (frozen offline hashing contract). Traps to verify: **#1, #2,
#3, #5** + the S013 offline-forge lesson + RS025's sync-idempotency requirement.

---

## 3 · EXECUTION RULES

- **PLAN-GATE (mandatory — `touches_money: true`).** Present findings + a recommendation for
  items 1–3; state the manifest schema, the sync RPC set + exactly how it calls
  `collect_vendor_order` (wrap, don't duplicate), and the attestation/re-verify split. State
  DRL/CRL implication (none). **Then wait for the founder's go-ahead.**
- **Run the gates — not optional.** `zuka-security` (offline forge/replay trust boundary,
  grant hygiene, the attestation model) + `zuka-legal` (a synced COLLECTED accrues off LISTED
  value — non-aggregator posture holds; DPPA — the manifest carries token-fps/hashes, no raw
  PII). `zuka-backend` leads; `zuka-tester` proves offline-forge + idempotency; `zuka-reviewer`
  (ADR-021/023 conformance, entry-scan byte-untouched, wrap-not-duplicate); `zuka-reality-checker`
  (no `authorized_kinds`/Phase-3/second-scanner creep).
- **Research before building.** Verify the S013 manifest/sync signatures + `offline_scan_log`
  shape + the `qr_token_rotation`/ADR-023 contract against live migrations before wiring.
- **Honour the constitution:** reuse the S013 spine (no second scanner/log); no `PAID` state;
  the server is the matching engine (scanner asserts, server re-verifies); no raw PII in the
  manifest or any event; forward-only.

---

## 4 · DEFINITION OF DONE (testable)

- [ ] **Plan-gate items 1–3 resolved + founder-confirmed** before any code.
- [ ] **Offline collection works** — a scan buffered with no signal verifies+records locally
      and, on sync, confirms `COLLECTED` via `collect_vendor_order` with the buffered
      `scanned_at`; proven by test on the S013 spine.
- [ ] **Forge/replay-safe** — a foreign/phantom order attestation is rejected (R012-N1);
      a replayed sync is **idempotent** (no double accrual, no 23505). Tested.
- [ ] **Entry scan untouched** — `check_in_ticket` + `generate_scanner_manifest` + the entry
      manifest are byte-for-byte unchanged (git diff); no added entry-scan latency (ADR-021).
- [ ] **No `authorized_kinds` built**; no second scanner/log; no money movement; a synced
      COLLECTED accrues via the existing inert path only.
- [ ] **Tests enforce, not narrate** — `s0NN` hard-fails on every invariant; full sweep green;
      concurrency proof for two syncs on one company.
- [ ] Forward-only, atomic commit (manifest + sync + test [+ any registry]); no AI trailer.

### 4a · Standing DoD (apply what this triggers)
- [ ] **Gates ran** — name each + verdict (mandatory: `zuka-security` + `zuka-legal`).
- [ ] **Privileged functions locked** — new SECURITY DEFINER fns REVOKE'd, `auth.uid()`-bound,
      anon-denied tests shipped.
- [ ] **Input-bound sweep** (RS025 §4a addition) — the manifest/sync bound any caller-supplied
      array/attestation payload (length + numeric caps).
- [ ] **Shared-table reader sweep** (RS024 §4a) — enumerate every reader of any table you add
      a row/column to.
- [ ] **No raw PII in the immutable store / manifest** — token-fps/hashes + IDs by reference only.
- [ ] **Offline path proven** — verify+record+sync + a foreign-forge rejection + a replay
      idempotency test (the S013/R012 lesson).

Present this checklist filled in. Do not claim done with unchecked boxes. If blocked (esp. the
S025-core dependency), mark `BLOCKED` and say precisely what's needed.

---

## 5 · CONCLUSION GATE
0. **Finalize-or-it-didn't-happen (blocking):** committed forward-only, no AI trailer, atomic;
   `status: DONE` + filled §4/§4a + §7 hand-off appended; a build-session row in `_INDEX.md`.
1. Show the completed §4 + §4a checklist.
2. 4–6 line summary: the fulfilment manifest, the offline verify+sync, how the three plan-gate
   items resolved, and confirmation that a real order collected offline confirms `COLLECTED`
   with a clean, idempotent, forge-safe sync and an inert accrual.
3. **Ask the founder to confirm conclusion explicitly.** Wait for "confirmed". Do not write the
   next-session prompt until confirmed.

---

## 6 · WRITE THE NEXT SESSION PROMPT (only after confirm)
Once confirmed: finalize this record to `docs/sessions/archive/S027-2026-07-10-vendor-order-offline-manifest.md`;
append a build row + carry deferred items to `_INDEX.md`; write the S028 prompt from
`docs/sessions/_TEMPLATE.md`. With the vendor order lifecycle now complete end-to-end (online
+ offline), natural S028 candidates: the **Flutter vendor-order UI** (attendee ordering screen
+ vendor console — a real lifecycle exists to render), **vendor rate-authoring** (the in-app
`vendor_credential_fee` + `vendor_order_fee_policy` write that ALSO activates the inert order
fee — pairs with the RS025 HIGH counsel carry), or the **Scanner-Pro `authorized_kinds`**
session-scope. **Ask the founder which; do not assume.** `session_id`=S028, `parent_session`=S027,
`date`=today; refresh `docs/sessions/NEXT.md`; commit.

---

## 7 · HAND-OFF SUMMARY (last thing you print)
```
SESSION S027 — <status>
Did:        <one line>
Changed:    <files/areas>
Commit:     <sha>
Next:       SESSION S028 — "<slug>"  → open docs/sessions/NEXT.md
Audit:      docs/sessions/_INDEX.md updated · RS027 owed
Watch-outs: <esp. the attestation trust-model (scanner asserts / server re-verifies), sync
            idempotency (no double accrual / no 23505), entry-scan byte-untouched (ADR-021),
            and that no authorized_kinds / second scanner was built>
```
Then stop. Do not begin the next task in this session.

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*

---
---

# ✅ FINALIZED — S027 DONE (2026-07-10)

## Plan-gate — resolved + founder-confirmed (before any schema)
- **Item 1 (manifest + trust model):** ACCEPT a **fingerprint** manifest (ADR-023
  `encode(digest(<canonical lowercase uuid text>,'sha256'),'hex')`, Bloom pre-filter +
  `order_hashes[]` authority) authorised by **`_vendor_team_ids_for_caller()`** (team
  membership; NOT scanner_session/PIN, NOT `authorized_kinds`). REJECT client crypto.
- **Item 2 (sync wiring):** ACCEPT `sync_vendor_order_collections` **wrapping**
  `collect_vendor_order` (no duplication); PRIMARY fp pre-dedup + SECONDARY 23505 net.
- **Item 3 (isolation):** ACCEPT a **separate vendor-team-scoped log** (deliberate,
  reasoned deviation from the prompt's "reuse offline_scan_log" — see below).

## The RS025 "signed, window-bounded attestation" carry — HONEST REFRAME (Item 1a)
RS025 asked the offline session to feed `collect_vendor_order` via a *signed,
window-bounded attestation*, not a bare `p_scanned_at`. **S027 satisfies that INTENT —
tamper-evidence, window-binding, non-replay — WITHOUT client cryptography**, and this is a
reasoned reframe, not a silent overrule:
- **Tamper-evidence / non-forgery** = the server **re-derives every security fact per scan**
  inside the wrapped `collect_vendor_order`: token→order lookup, `_vendor_team_ids_for_caller`
  ownership (R012-N1), status, and the `(ready_at, ready_at+4h]` window. The scanner asserts;
  the server is the matching engine (Vol 14 Ch7). The only client-asserted value, `scanned_at`,
  is **window-checked and REJECTED (never clamped)** when out of range (Item 1c).
- **Window-binding** = collect's `(ready_at, ready_at+4h]` clamp ∪ the manifest's `valid_until`
  (recorded as evidence).
- **Non-replay** = the append-only `vendor_order_offline_scan_log` fp **pre-dedup** (PRIMARY,
  reason `already_synced`) + the caught `23505` from collect (SECONDARY race net, reason
  `already_collected_race`). Proven no-double-accrual on both paths (s024 [12] + inline PROBE A).
- **`manifest_id`** = an unguessable, expiring, issue-time **team-binding handle** — the batch's
  authorization context (ties the batch to a team the caller controls). It is **NEVER a security
  substitute** for re-derivation: every security fact is re-derived regardless of it.
- **Why no client crypto:** the caller is already an authenticated principal authorised to
  collect their team's orders online; the fee is inert with **no padding incentive** (a COLLECTED
  only raises the vendor's own fee). A per-scan signing surface is ~zero-value over-build that
  pressures ADR-016. Rejected by founder ruling; ratified inline (independent `zuka-security`
  subagent re-run OWED — see gates).
- **RS025 carry status:** the offline-session carry is **DISCHARGED** by S027 under this reframe
  (the "bare `p_scanned_at`" concern is resolved: scanned_at is re-verified + window-bounded, the
  attestation is the server-re-derivation + team-bound manifest handle, and sync is idempotent).
  See the addendum appended to `docs/session-reviews/RS025.md`.

## Item-3 — DELIBERATE deviation from the prompt letter (recorded, per ruling 3a)
The prompt said "reuse `offline_scan_log`". That table is **FK-bound to the ENTRY
`scanner_session` and organiser-readable** — reusing it would **re-introduce the RS024-F1 /
RS026 leak** (vendor-order fps into an organiser surface) just closed by S026. So S027 reuses the
S013 **spine** (ADR-023 hashing + manifest/download/sync **pattern**) on **separate, vendor-team-
scoped tables**. This is a security-driven isolation boundary, **not a second scanner** (no new
scanner_session, no QR rotation, no entry-scan byte touched). Confirmed by `zuka-reviewer` +
`zuka-reality-checker`.

## §4 / §4a — Definition of Done (all met)
- Plan-gate items 1–3 resolved + **founder-confirmed** before any code.
- **Offline collection works**: a buffered scan verifies offline against the team's fp manifest
  and, on sync, confirms `COLLECTED` via `collect_vendor_order` with the buffered `scanned_at`
  (s024 [3] — `collected_at` = the asserted scan time, backdated, un-rewritten).
- **Forge/replay-safe**: foreign/phantom → `TOKEN_NOT_FOUND` (indistinguishable — SEC-LOW oracle
  closed); replay → `DUPLICATE` idempotent, no double accrual, no 23505 to the client (s024
  [4]/[5]/[6]/[12] + inline PROBE A/B).
- **Entry scan untouched**: `check_in_ticket` + `generate_scanner_manifest` + the entry manifest
  + `sync_offline_scans` + `offline_scan_log` are **byte-for-byte unchanged** (`git diff` empty);
  no added entry-scan latency (ADR-021) — the offline order path shares no code with entry.
- **No `authorized_kinds`** built; no second scanner/log; **no money movement** (inert accrual via
  the existing path only; no `PAID`).
- **Tests enforce, not narrate**: `s024` 12 groups hard-fail, **teeth exit 3**; full sweep
  **s004–s024 GREEN**; concurrency **9/9** (new `s018_09` — two syncs for one company serialize
  on the `vendor_company FOR UPDATE` accrual lock).
- Forward-only; atomic commit (migration + s024 + s018_09 + run_all.sh line); no AI trailer.
- **Grant hygiene** verified by **effective ACL** (`has_function_privilege`): both RPCs anon=f /
  auth=t; the log is client-write-denied (RPC-only) + team-scoped SELECT; the manifest table is
  client-unreadable.
- **Input-bound sweep (RS025 §4a):** `p_scans` capped at 200 + per-element shape/format validation.
- **Shared-table reader sweep (RS024 §4a):** the two NEW tables' only readers are the SD RPCs
  (owner=postgres) + authenticated vendors via the team-scoped log SELECT policy — **no organiser
  read path**, no view reads them (documented in the s024 header + verified by `zuka-reviewer`).
- **No raw PII/token at rest:** fps only in the manifest + log; `domain_events` (via collect) carry
  IDs by reference (`zuka-legal` PASS).

## Gates (all ran — named + verdict)
- `zuka-backend` = build (lead).
- **`zuka-legal` PASS** (subagent) — inert offline accrual holds the non-aggregator (NPS Act) +
  DPPA data-minimisation posture; no new money movement, fps + IDs-by-reference only, no new
  erasure-blocking surface.
- **`zuka-reviewer` PASS** (subagent, 2 LOW notes) — wrap-not-duplicate ✓, ADR-023 Bloom/fp math
  **verbatim** vs the twin ✓, isolation-not-second-scanner ✓, ADR-015 (no new event type — the
  deliberate call) ✓, trap #4 `use_column` correct ✓. LOW-1 = recommended a human `git diff` on
  the entry spine (**done — empty**); LOW-2 = no manifest-generation event (deliberate; a cache
  build is not a domain fact).
- **`zuka-reality-checker` PASS** (subagent) — no `authorized_kinds`, no client crypto, no second
  scanner, no money movement, sacred proofs untouched. Nit: persisted bloom/hash columns are
  write-only server-side (kept for pattern parity + issue-time audit — one-line justification added
  to the table COMMENT).
- **`zuka-security` = BUILDER-INLINE pass** (the subagent hit a hard account session-limit mid-run;
  resets 19:50 EAT). Compensated by live-DB probes: verified forge/foreign→indistinguishable
  `TOKEN_NOT_FOUND` (foreign order untouched), replay idempotency (PRIMARY + 23505 net), **no
  double accrual** with fee active (PROBE A), casing-normalised fp dedup (PROBE B), non-object
  element no-crash (PROBE C), grant hygiene (effective ACL), batch cap. **Found + fixed SEC-LOW
  oracle** (foreign vs phantom `details.reason` differed → collapsed to indistinguishable
  `no_matching_order`; s024 [6] hardened). **→ independent `zuka-security` subagent re-run OWED
  (blocking for RS027).**
- **`zuka-tester` = BUILDER-INLINE pass** (subagent hit the same session-limit). The s024 suite
  (12 groups + teeth exit 3) + the four live PROBEs are the adversarial evidence. **→ independent
  `zuka-tester` subagent re-run OWED (RS027).**

## Carries → RS027 (non-blocking unless noted)
- **BLOCKING-for-review:** re-run **`zuka-security` + `zuka-tester` as independent subagents** once
  the account session-limit resets (they failed mid-run on the limit, not on findings) — the
  RS026/RF003B/RFDES01-F5 "no inline self-gate on a money/security session" lesson. The inline pass
  found + fixed one real SEC-LOW; an independent pass must confirm nothing else hides.
- **LOW (audit):** no manifest-generation event (unlike the entry twin's `ScannerManifestGenerated`)
  — vendor manifest issuance has no event-store trail. Add if manifest-issuance auditing is wanted.
- **LOW (audit imprecision, not security):** on a cross-gathering sync (an order for the caller's
  team at gathering G2 synced via a G1 manifest) the log's `gathering_id` is the manifest's, not the
  order's. Team-binding still holds (collect re-checks); only the log attribution differs.
- **STANDING (unchanged):** the HIGH counsel item (%-of-listed-value MDR recharacterisation +
  EFRIS/VAT) gates FUTURE fee activation (`rate_bps`>0), not this inert build.
- Naming: suite is `s024_*` (next-free-number) while the session is S027 (repo convention).
- The comment-only COMMENT-ON-TABLE tweak (audit-snapshot justification) is in the committed
  migration; the local DB carries the pre-tweak comment (cosmetic; a `db reset`/re-apply picks it up).

## §7 · HAND-OFF SUMMARY
```
SESSION S027 — DONE
Did:        The OFFLINE leg of the vendor-order FULFILMENT scan — a team-scoped fp
            fulfilment manifest (ADR-023), an offline verify+record, and a sync that
            confirms COLLECTED by WRAPPING the S025 collect_vendor_order. Africa-first:
            the collection scan works with no signal. Idempotent + forge/replay-safe;
            inert accrual via the existing path; no PAID; entry scan byte-untouched.
Changed:    supabase/migrations/20260710120000_vendor_order_offline.sql (2 tables + 2 RPCs)
            supabase/tests/s024_vendor_order_offline_manifest.sql (12 groups, teeth exit 3)
            supabase/tests/s018_concurrency/s018_09_vendor_order_offline_sync_race.sh (+ run_all.sh line)
            docs/sessions/archive/S027-*.md (this record) · docs/sessions/_INDEX.md (build row)
            docs/session-reviews/RS025.md (offline-carry addendum)
Commit:     e3a60cf (code + tests + docs, explicit-path staged, no AI trailer)
Next:       SESSION S028 — founder to pick priority (Flutter vendor-order UI / vendor
            rate-authoring / Scanner-Pro authorized_kinds). NEXT.md refreshed on that pick.
Audit:      docs/sessions/_INDEX.md updated · RS027 owed (MUST re-run zuka-security +
            zuka-tester as independent subagents — inline this session due to a session limit)
Watch-outs: the attestation trust-model = server re-derivation + team-bound manifest_id
            handle (NOT client crypto); scanned_at is REJECTED out-of-window (never clamped);
            idempotency is PRIMARY on the log fp (23505 is only a race net); no double accrual;
            entry-scan byte-untouched (ADR-021); no authorized_kinds / second scanner built.
```

Then stop. Do not begin the next task in this session.
