# ZUKA — Session Backlog (idea inbox)

> The durable inbox for session ideas. Managed by the `zuka` orchestrator
> (`scripts/zuka/zuka backlog …`), but hand-editable — it is just a table.
>
> **The rule that stops ID collisions (ADR-031 / the F004 trap):** an idea lives
> here under a **permanent `slug`** and carries **NO sequential number**. A real
> `S###`/`F###`/`NDS###` id is minted **only at promotion** (`zuka session new` /
> `zuka backlog promote`), from the true high-water mark across `_INDEX.md` +
> `archive/` + live worktree drafts — never reused. Two ideas can never fight over
> a number because ideas don't hold numbers.
>
> This inbox holds **open** candidates only. Full context for each lives in the
> `_INDEX.md` backlog section and the cited review (`RS###`/`RF###`). Once an idea
> is promoted, its row `status` becomes `promoted` and the minted id is recorded.

## Columns
`slug` · `track` (S/F/NDS/?) · `status` (inbox/queued/promoted) · `source`
(brainstorm/review-carry/founder/discovered) · `needs` (slug|id, blank=none) ·
`unblocks` (slug|id, blank=none) · `added` (date) · `desc` (one line + `[ref]`).

<!-- ZUKA-BACKLOG-TABLE (zuka parses rows between the markers; keep the header + separator) -->
| slug | track | status | source | needs | unblocks | added | desc |
|------|-------|--------|--------|-------|----------|-------|------|
| scanner-authorized-kinds | S | inbox | discovered | | offline-manifest-kind-scope | 2026-07-09 | Scanner-Pro `scanner_session.authorized_kinds text[]` default-deny predicate in check_in + manifest; founder decision pending (NULL=all vs strict) [CONCEPT_Scanner_Pro §11] |
| open-vendor-tiers-rpc | S | done | review-carry | | vendor-console | 2026-07-10 | DONE — S037 (`4a95879`, RS037 PASS + zuka-security SHIP): `list_open_vendor_tiers(p_gathering_id)` SECURITY DEFINER membership-guarded read (closes RS026 F2/N1). anon EXECUTE=f verified live under the leaky psql-f path; s029 5/5 green. **Gate caught a test defect** (`max(uuid)`) the build+review+security all missed by not running the suite — fixed at gate (`743fbf5`). **Unblocks `vendor-console` (F).** [RS026/N1] |
| vendor-console | F | inbox | discovered | open-vendor-tiers-rpc | | 2026-07-10 | Flutter vendor console: browse open vendor tiers + register + live status toggle; blocked on the read RPC above (cross-track dep demo) |
| vendor-rate-authoring | S | inbox | discovered | | | 2026-07-09 | In-app write path for `vendor_credential_fee` (platform/ops role, not organiser — Ch 3H); removes the superuser-seed dependency [S024 offcut 1] |
| seed-vendor-credential-fees | ? | inbox | discovered | | | 2026-07-09 | LAUNCH-CHECKLIST (not a build session): seed real `vendor_credential_fee` rows before any organiser creates a vendor tier; write-path inert until then [S024 offcut 2] |
| legal-credential-fee-collection | S | inbox | discovered | | | 2026-07-09 | zuka-legal money-routing/NPS-Act aggregator review of the credential-fee COLLECTION path (register→Flutterwave); reviewer posture ≠ legal ruling [S024 F-③] |
| settlement-exclude-vendor-tickets | S | inbox | review-carry | | | 2026-07-06 | HARD (to counsel): any future settlement/payout MUST exclude `ticket_type='vendor'` or ZUKA routes vendor money like an aggregator [S020 zuka-legal] |
| settle-commission-payment-ref | S | done | review-carry | | | 2026-07-05 | DONE — delivered by S030 (`7d8bc14`, migration `20260713100002` as R018-F1): `settle_commission_debt(p_vendor_company_id, p_payment_ref, p_amount_ugx)` adds the `payment_ref` ledger column + the amount-covers-balance assert (`p_amount_ugx < v_outstanding_ugx → RAISE`, refusing under-payment) + non-empty-ref/positive-amount/duplicate-ref guards; effective ACL asserted in `s027`. Premise stale, retired 2026-07-15. [S018 SEC-MED] |
| anon-revoke-vendor-tables | S | inbox | review-carry | | | 2026-07-05 | Defense-in-depth: explicit `REVOKE SELECT … FROM anon` on the 4 vendor tables so RLS isn't the sole backstop (+ its own test) [S020 LOW] |
| revoke-retrofit-vendor-company-ledger | S | done | review-carry | | | 2026-07-05 | DONE — delivered by S030 (`20260713100005_revoke_retrofit_pre_discipline_tables.sql`, RS020-F5 "the queued item proper"): INSERT/UPDATE/DELETE already revoked (catalogue-verified), TRUNCATE/TRIGGER/REFERENCES revoked on `vendor_company` + `commission_debt_ledger` (+vendor_team/member, gathering/tier); SELECT left as deliberate RLS-gated residual; effective ACL asserted in `s027`. Premise stale, retired 2026-07-15. [S019 SEC-MED] |
| register-s011-vendor-events | S | done | review-carry | | | 2026-07-05 | DONE — delivered by S034 (`252c858`, RS034 PASS): `VendorCompanyCreated`/`VendorTeamCreated` added to Vol 14 Ch15 (`14_Ticketing_Commerce.md:235-236`). S037 promote re-issued the slug and correctly shipped a no-op (empty diff, premise-check held); RS037 PASS confirmed the duplicate. S037 rejected — not ledgered. [S018] |
| vendor-presence-event-convention | S | done | review-carry | | | 2026-07-05 | DONE — delivered by S035 (`_INDEX:77`, `056754c`/`6b3edc6`): the `aggregate_id` convention split (`VendorPresenceActivated`=presence row vs `VendorPresenceBlocked`=ticket id) is documented at `14_Ticketing_Commerce.md:245-250`. Row was left `promoted`, never `done`; retired 2026-07-15. [S019 LOW] |
| dppa-vendor-terms-retention | S | inbox | review-carry | | | 2026-07-06 | DPPA retention-register note: `vendor_terms_acceptance` + `VendorTermsAccepted` retain `person_id` permanently (append-only ↔ erasure tension) [S020 zuka-legal] |
| tx-ref-payments-index | S | inbox | review-carry | | | 2026-07-01 | Small forward-only `tx_ref` payments index; mechanical, no money-logic/legal exposure [R007-F2] |
| orchestrator-must-stop-headless-build-sessions | S | done | discovered |  |  | 2026-07-14 | DONE (fixed directly in `scripts/zuka/zuka` `525b73f`, not a session): `_orchestrator_preamble` on build+remediation prompts + review constraint stop §5/§6 self-finalize + lifecycle-file writes; `_finalize` idempotent `_INDEX` append + archives the clean run prompt. Surfaced by the S034 real full-template run. |
| registry-completeness-sweep-mechanically-diff-every | S | inbox | discovered |  |  | 2026-07-14 | Registry-completeness sweep: mechanically diff every migration's emitted event_type against every Bible volume's event registry in one pass; e.g. PersonRegistered (F003) and ScannerManifestGenerated (S012) are emitted but unregistered. Found by RS034. |
| revoke-execute-on-function-public-seed | S | done | review-carry |  |  | 2026-07-15 | DONE (S036 `57259b4`, RS036 PASS): REVOKE EXECUTE ON FUNCTION public.seed_trust_profile(UUID) FROM PUBLIC (forward-only) + s005 [S036] effective-ACL test (anon=f), teeth-proven. HIGH: RNDS001 found it anon-reachable — REVOKE at 20260630160005:163 targets roles not PUBLIC, so the Postgres-default PUBLIC grant leaks it (only SD fn on the DB with this). anon w/ a valid person UUID can seed a trust profile + inject a forged TrustProfileSeeded event. register_person owner-call unaffected. trust_os domain -> zuka-security+zuka-reviewer. |
| id-mint-slug-dedup-before-minting | S | inbox | review-carry |  |  | 2026-07-15 | id-mint slug-dedup: before minting an id, short-circuit a candidate slug that exactly matches an already-archived DONE session (e.g. register-s011-vendor-events = S034) to 'already delivered — no build' instead of spawning an empty session; closes the F004/F005 double-book from the scheduling side (surfaced by RS037, the S037 no-op-duplicate run) |
| loop-must-execute-pgtap-the-phase | S | done | review-carry |  |  | 2026-07-15 | DONE (hands-on, not a session — `6d1652a`): `cmd_run` now has a TEST phase — `_run_tests` clean-applies (`supabase db reset`, CI's grant oracle) + runs every `supabase/tests/*.sql` under `psql -v ON_ERROR_STOP=1`. FAIL→force CHANGES + feed log to remediation + re-test; FAIL/SKIP→gate HOLD (deadline 0), never a false PASS; docs-only→NONE. Fires only when supabase/migrations|tests changed. Verified with a 4-scenario teeth harness (broken→FAIL+HOLD · good→PASS · docs→NONE · db-down→SKIP+HOLD), all green; the harness also caught a real `set -u` bug in the fix. Closes the S037 gap (build+review+security all reasoned about the suite without running it). |
| shared-tier-is-open-predicate-extract | S | inbox | review-carry |  |  | 2026-07-15 | shared-tier-is-open-predicate: extract a single _tier_is_open() SQL predicate (is_active + capacity slack + gathering status in PUBLISHED/ACTIVE/LIVE) shared by _issue_pending_ticket and list_open_vendor_tiers, so the discovery RPC and the purchase engine cannot silently drift (RS037-A1). needs-ADR: no |
| vendor-tier-discovery-price-filter-optionally | S | inbox | review-carry |  |  | 2026-07-15 | vendor-tier-discovery-price-filter: optionally add AND price_ugx > 0 to list_open_vendor_tiers so the discovery set equals the registerable set (the engine rejects price<=0; discovery currently would list a hypothetical free tier). Low priority, correctness-not-security (RS037 + zuka-security advisory) |
| finalize-reset-founder-directed-pointer-after | S | inbox | review-carry |  |  | 2026-07-15 | finalize-reset-founder-directed-pointer: after an orchestrated founder-directed run finalizes, _finalize does NOT reset the track pointer (NEXT.md/FLUTTER_NEXT/NEXT_DIRECTED) — it stays holding the just-run PLANNED prompt, so 'zuka status' shows the DONE session as 'next' and 'zuka run <track>' would re-run it. FIX: on finalize, rewrite a founder-directed pointer to the awaiting-direction schema with last_session=<id>/last_status=DONE (auto-chained tracks write §6 next-prompt instead). Surfaced by S037 supervised run 2026-07-15 |
<!-- /ZUKA-BACKLOG-TABLE -->

## Promoted (audit trail — moved out of the inbox)
> When `zuka` promotes a slug it appends a line here recording the minted id, so
> the slug→id mapping is durable even after the inbox row flips to `promoted`.

<!-- ZUKA-PROMOTED-LOG -->
<!-- (none yet) -->
- register-s011-vendor-events → minted S034 (2026-07-14)
- vendor-presence-event-convention → minted S035 (2026-07-14)
- open-vendor-tiers-rpc → minted S037 (2026-07-15)
<!-- /ZUKA-PROMOTED-LOG -->
