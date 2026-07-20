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

**Conditional (trigger-not-met) rows.** A row whose `desc` says "not before its
trigger fires" — phrasing like `IF … not before`, `not yet`, or `only once/when/if`
— is treated as **conditional**: `zuka triage` lists it under a separate `CONDITIONAL`
section and `zuka go` / `_ranked_ready` will **not** promote it (it is kept out of the
ready pool). When the author has confirmed the trigger fired, append the literal marker
`[TRIGGER MET]` to that row's `desc`; the row then ranks as ready normally. (Guards the
2026-07-17 miss where `zuka go` promoted `reduce-motion-flag-to-provider` despite its own
"not before" caveat — S066.)

<!-- ZUKA-BACKLOG-TABLE (zuka parses rows between the markers; keep the header + separator) -->
| slug | track | status | source | needs | unblocks | added | desc |
|------|-------|--------|--------|-------|----------|-------|------|
| seed-vendor-credential-fees | ? | inbox | discovered | | | 2026-07-09 | LAUNCH-CHECKLIST (not a build session): seed real `vendor_credential_fee` rows before any organiser creates a vendor tier; write-path inert until then [S024 offcut 2] |
| loop-must-execute-pgtap-the-phase | S | done | review-carry |  |  | 2026-07-15 | DONE (hands-on, not a session — `6d1652a`): `cmd_run` now has a TEST phase — `_run_tests` clean-applies (`supabase db reset`, CI's grant oracle) + runs every `supabase/tests/*.sql` under `psql -v ON_ERROR_STOP=1`. FAIL→force CHANGES + feed log to remediation + re-test; FAIL/SKIP→gate HOLD (deadline 0), never a false PASS; docs-only→NONE. Fires only when supabase/migrations|tests changed. Verified with a 4-scenario teeth harness (broken→FAIL+HOLD · good→PASS · docs→NONE · db-down→SKIP+HOLD), all green; the harness also caught a real `set -u` bug in the fix. Closes the S037 gap (build+review+security all reasoned about the suite without running it). |
| paid-ticket-purchase-client-brainstorm | F | promoted | founder | purchase-idempotency-key-idempotency-key-on |  | 2026-07-20 | BRAINSTORM (not yet a build session): the paid-ticket client flow — wire `initiate_ticket_purchase` RPC → `initiate-flutterwave-payment` (returns hosted checkout link) → external browser (url_launcher externalApplication, NOT webview per ADR-030 §7.2) → async return while `flutterwave-webhook`/`confirm_ticket_payment` is the truth. Backend fully built (S007); client wires only the FREE claim path today. Must resolve first: (1) counsel-gate go/no-go — ADR-026 paid ticketing is compliance-OPEN + must fail-closed w/o organiser Flutterwave subaccount, so this may be build-behind-flag not build-to-ship; (2) PAYMENT_PENDING async-wait UX (MoMo ~90min, app killed/offline; poll my_tickets vs Realtime); (3) return-trip handoff on zuka.app/checkout/return; (4) stay inside the sacred 3-tap proof. Kickoff prompt: `docs/sessions/2026-07-20-paid-ticket-purchase-client-brainstorm-KICKOFF.md`. Pairs w/ [[project_dynamic_tickets_scanner_client_spec]] scanner brainstorm |
| paid-pending-capacity-expiry-sweep | S | inbox | discovered |  |  | 2026-07-21 | PAID FLAG-ON GATE (surfaced by the paid-client brainstorm 2026-07-21, not the client build): `initiate_ticket_purchase` does `tickets_sold + 1` on EVERY attempt with no reclaim — its own header flags the `pg_cron` expiry sweep as "not built this session". So every abandoned/declined paid checkout permanently burns a capacity slot (a false sold-out over empty seats), worsening the moment paid ships. Build the pg_cron sweep that expires stale PAYMENT_PENDING tickets (→ EXPIRED, append-only per ADR-015) and releases the reserved slot; forward-only. DISTINCT from purchase-idempotency-key (S074 = double-tap dedup); this is the single-abandonment reclaim. Money-domain: careful gate + zuka-security. Confirm_ticket_payment already has expired-recovery (20260713100001) — pair with it. |
| organiser-subaccount-split-fail-closed | S | inbox | founder |  |  | 2026-07-21 | Build ADR-026 Alt-A organiser-direct subaccount split in initiate-flutterwave-payment + fail-closed-on-missing-subaccount guard + subaccount schema/onboarding. Currently UNBUILT — index.ts sends no split, no subaccount table exists; today's paid charge routes to ZUKA (aggregator posture, SOUL #4). Hard paid-flag-ON gate. Money-domain: careful + zuka-security + zuka-legal. |
| dppa-data-subject-rights-rpc-access | S | inbox | brainstorm |  |  | 2026-07-15 | dppa-data-subject-rights-rpc — access/correction/deletion RPCs for Person data under DPPA 2019, reconciling erasure with the append-only event store via tombstone/redaction, not DELETE |
| trust-state-rls-coverage-test-pgtap | S | inbox | brainstorm |  |  | 2026-07-15 | trust-state-rls-coverage-test — pgTAP proving raw trust dimensions are readable by no client role across every trust-os table, enforcing the RLS invariant as a standing test |
| postgis-proximity-discovery-rank-geo-distance | S | inbox | brainstorm |  |  | 2026-07-15 | postgis-proximity-discovery-rank — geo-distance ranking on zero-login discovery via PostGIS so nearest gatherings surface first, without a login wall |
| pg-trgm-gathering-search-typo-tolerant | S | inbox | brainstorm |  |  | 2026-07-15 | pg-trgm-gathering-search — typo-tolerant title/venue discovery search via pg_trgm, matched to the Africa-first low-friction discovery proof |
| orchestrator-run-flutter-verify-for-client | S | inbox | brainstorm |  |  | 2026-07-16 | orchestrator-run-flutter-verify-for-client-domains _run_tests only executes pgTAP (supabase/tests/*.sql); a flutter_client session shows pgTAP:NONE and, non-risky+PASS, auto-proceeds WITHOUT running the real gate (flutter analyze + flutter test + mutation-teeth). Add a client-verify phase for task_domain=flutter_client, mirroring the pgTAP net. Found finalizing F007 (analyze caught an unused-import DoD miss the loop PASSed). |
| orchestrator-gate-honor-money-identity-flags | S | inbox | brainstorm |  |  | 2026-07-16 | orchestrator-gate-honor-money-identity-flags _arm_gate HOLDs only on _is_risky (task_domain in payment_rails/trust_os/smart_bucket_qr/schema_change). It IGNORES the touches_money / touches_trust_or_identity frontmatter flags — so a flutter_client session that touches money (F006) or identity (F008) AUTO-PROCEEDS at the gate without the plan-gate/security/legal review CLAUDE.md requires. Fix: risky := _is_risky(domain) OR touches_money OR touches_trust_or_identity. Found authoring F008. |
| mode4-counsel-clearance-live-streaming | ? | inbox | founder |  | mode4-atmosphere-audio-backend | 2026-07-16 | FOUNDER ACTION (not a build session): qualified Ugandan counsel clearance of CONCEPT_Live_Streaming_System §5 — DPPA incl. s.19 cross-border transfer, music copyright/UPRS (communication to the public), UCC licensing. The blocking co-gate ADR-032's acceptance left open; gates both spike rows |
| mode4-atmosphere-audio-backend | S | inbox | founder | mode4-counsel-clearance-live-streaming | mode4-atmosphere-audio-client | 2026-07-16 | Mode-4 atmosphere-audio spike, backend half per ADR-032 (ACCEPTED 2026-07-16): `live-audio` Storage bucket + rolling playlist.m3u8 (window ~10×6s, segments immutable / playlist ~2s edge TTL) + pg_cron cleanup paired with CDN edge purge + `streaming` flag riding the live-Gathering discovery snapshot [CONCEPT_Live_Streaming_System §4] |
| mode4-atmosphere-audio-client | F | inbox | founder | mode4-atmosphere-audio-backend |  | 2026-07-16 | Mode-4 spike, client half per ADR-032: organiser "Open the mic" toggle strictly post-Go-Live (6s mono 48kbps AAC segment recorder + upload retry queue; 60s Go Live proof must not gain a step) + listener HLS mini-bar on Live Now cards (zero-login listening, ~21 MB/hr data label, funnel overlay + listen→ticket metrics). Deps `record`+`just_audio` pinned at build, lockfile committed [CONCEPT §4] |
| my-ticket-receipt-rpc | S | inbox | discovered |  | receipt-screens-client-build | 2026-07-18 | `my_ticket_receipt(p_ticket_id)` returning the paid facts (amount_ugx, tx_ref, paid_at, method; free claims return the claim record, no payment fields) — no RPC returns them post-purchase; BLOCKS the A-04/05/06 receipt build [LIVING_DOC §12.8] |
| my-tickets-tier-price-columns | S | inbox | discovered |  |  | 2026-07-18 | Add tier name + price columns to `my_tickets()` so the ticket (§8) and receipt (§12) can show what was bought — both designed WITHOUT them per no-invented-data; RETURNS TABLE change = drop+recreate + re-grant (auto-EXECUTE trap) [LIVING_DOC §8.7/§12.8] |
| gathering-description-write-path | S | inbox | discovered |  |  | 2026-07-18 | `gathering.description` column exists but has NO write path — enrich RPC (ADR-015 correction-append posture) or p_description on create (unused by the 60s form); backend decides shape; unblocks A-08 enrichment behind go-live [LIVING_DOC §5 A-08/09 pass] |
| video-moment-capture-flow-designed | ? | inbox | review-carry |  | video-moment-media-pipeline | 2026-07-21 | DESIGN ACTION (not a build session): design the A-17 video-moment **capture/upload client flow** and land it as its own catalogue row per LIVING_DOC:2828 — the prerequisite the S070 reality-check DEFER named but never minted, which left `video-moment-media-pipeline` pointing at a slug that existed nowhere on the board (dangling `needs`, caught by the `zuka triage` BLOCKED section 2026-07-21). Must answer the questions the DEFER flagged as unknown before any backend shape is committed: real data budget on 2GB/3G Android, whether on-device compression is even feasible (Supabase Storage has no transcoding), and the capture→upload→retry states. A-17 is graded "design-ahead / garnish, never the meal" — the card degrades to the working text version, so this stays a design round-trip, NOT a build promote. Unblocks `video-moment-media-pipeline` only when DONE. |
| video-moment-media-pipeline | S | inbox | discovered | video-moment-capture-flow-designed |  | 2026-07-18 | Video moment pipeline for A-17 (poster frame in feed payload + video via Storage/CDN, cellular-honest); capture/upload flow undesigned — needs its own catalogue row when this is real [LIVING_DOC §13.3]. **DEFERRED 2026-07-20 (S070 unwound before build — reality-check DEFER):** backend seam is already reserved for FREE by S057 (out-of-scope names the video follow-on + bucket/pointer/Rule-of-Three convention), so there is nothing to reserve-build; building the live surface now = an RPC no client can call + a feed field no client can render (BOTH capture-upload AND render UI are deferred) + a live public-read DPPA/attack surface with zero offsetting value. NEEDS changed poster-media-pipeline→video-moment-capture-flow-designed: revive only when the capture/upload client flow is DESIGNED (its own row, per LIVING_DOC:2828) so the backend is shaped to a proven client contract (real budget; whether on-device compression on 2GB/3G Android is even feasible — Storage has no transcoding). A-17 is graded "design-ahead / garnish, never the meal"; the card degrades to the working text version. |
| checkin-drop-person-id-anon-return | S | inbox | discovered |  |  | 2026-07-18 | Drop `person_id` from `check_in_ticket`'s anon-facing return (security gate, Identity-Graph MED) — client-side discard rule (§10.10) holds the line meanwhile; a gate phone must never accumulate a scan→Person map [LIVING_DOC §10.11] |
| checkin-online-used-token-detection | S | inbox | discovered |  |  | 2026-07-18 | Online `redeemed_token_fp` lookup in check_in_ticket (mirroring sync's branch) so a used token gets the amber ALREADY-IN verdict online instead of collapsing into NOT-IN-LIST (RFDES03-F1) [LIVING_DOC §10.11] |
| adr-030-client-dependency-pile | ? | drafted | discovered |  |  | 2026-07-18 | FOUNDER/ADR (not a build session): one ADR covering the client dependency pile the designed-ahead builds need — url_launcher (§7), pure-Dart QR painter (§8) + camera/QR-decode (§10), on-device image compression (A-08), PDF/receipt/share-image render (A-05/06/14/18/19); pubspec is constitutionally bounded [LIVING_DOC §7.7/§8.7/§10.11/§12.8] — **DRAFTED 2026-07-20 as `ADR-034-client-dependency-pile.md` (supersedes the never-disposed ADR-030). AWAITING FOUNDER DISPOSITION — this row closes when ADR-034 is ACCEPTED/REJECTED, not by a build session.** Tiered so the speculative tail is NOT approved ahead of need (ADR-027 §2a): T1 adopt now (image_picker, flutter_image_compress, url_launcher — unblocks F024); T2 approved-in-principle (QR render — founder picks between pretty_qr_code / qr_flutter / in-repo painter; mobile_scanner UNBUNDLED MLKit); T3 refused for now (PDF/share-image — nothing blocked, and share_plus imposes a Java17/Kotlin2.2/AGP8.12 toolchain floor). Key finding: ADR-030's `qr_flutter` pick has aged out (~3 years since publish) |
| shelf-account-routing | F | promoted | discovered |  |  | 2026-07-18 | Register `/shelf/saved` + `/shelf/following` (ShelfScreen built, unrouted), wire the ⋯ Account row to the built AccountSheet, add the DPPA-rights stub screen (counsel wording); A-11/12 REVIEWED = visual truth [LIVING_DOC §4.13] |
| inbox-route-notification-list | F | promoted | discovered |  |  | 2026-07-18 | Assemble `/inbox` (reserved route, §9) from the REVIEWED A-13 row grammar — went-live push landing + ticket system rows, quiet gold unread dot, rows deep-link per their push [LIVING_DOC §13.1] |
| fcm-templates-wiring | S | inbox | discovered |  |  | 2026-07-18 | Wire the A-15 push templates (P1 went-live · P2 secured · P3 still-pending · P4 doors) into the FCM pipeline with consent-basis enforcement (follow-push vs transactional; one per follow-target per go-live) [LIVING_DOC §14.1, §4.6] |
| shared-preferences-draft-adr | ? | inbox | founder |  | golive-draft-persistence | 2026-07-18 | FOUNDER/ADR (not a build session): ruling on `shared_preferences` as a new client dep for the single-slot Go-Live draft blob — standalone mini-ADR or folded into the ADR-030 client-dependency pile [spec 2026-07-18-create-flow-interruption-recovery] |
| golive-draft-persistence | F | inbox | founder | shared-preferences-draft-adr |  | 2026-07-18 | Part A of interruption recovery: GoLiveController ⇄ `golive_draft_v1` JSON blob (§5B fields + unsubmitted §5E tier rows, debounced ~500ms, fire-and-forget), silent restore on Host open, Start-fresh + one-beat Undo, cleared on create success; staleness via existing validation, no expiry; living-doc §5.8 RESTORED state amendment rides this [spec 2026-07-18-create-flow-interruption-recovery] |
| statuspill-becomes-live-coral-pulse | F | inbox | brainstorm | feed-realtime-live-update-path |  | 2026-07-16 | StatusPill *becomes-live* one-shot coral pulse (T2, RESERVED in the motion map): when a visible feed item transitions scheduled→live in place, fire a single coral pulse on its pill. **FOUNDER RULING 2026-07-20 — NOT a standalone session: the `pulse` motion token ships WITH the StatusPill animation, not ahead of it.** A `const Duration` is not a real ADR-027 zero-cost seam — unlike a column/enum it costs nothing to add later, so reserving it early buys nothing and spends a full session. F023 was minted for this and un-minted on that ruling; do not re-promote as a token-only session. `needs` corrected: the old dep (`outbox-fcm-notification-worker-pgmq-consumer`) was satisfied in NAME ONLY — S049 shipped an FCM/pgmq notification worker, NOT a client feed-Realtime path, so this stayed wrongly "ready". The real prerequisite is a client feed live-update path, which does not exist yet. [living-doc Motion-as-Information map, spec'd 2026-07-16] |
| hosting-password-reset-otp | F | inbox | brainstorm |  |  | 2026-07-16 | Hosting robustness B: "Forgot password?" on §5A → OTP-code reset (resetPasswordForEmail → verifyOTP recovery → updateUser; code not deep-link = cross-device cybercafé reality); offline/expired-code/resend-cooldown states, no enumeration leak; zuka-security auth-surface glance [spec §3] |
| hosting-description-tier-note | S | inbox | brainstorm | hosting-idempotency-client-key |  | 2026-07-16 | Hosting robustness C1: p_description (≤2000) on create_gathering + p_note "what's included" (≤280) on create_tier, ride A1's DROP/recreate; optional §5B field + TierEditor line, rendered on Detail + purchase sheet; acceptance = Sipi Falls scenario legible to buyer end-to-end; 60s proof re-verify [spec §4/§5] |
| tier-admits-count | S | promoted | brainstorm |  | tier-editor-seats-and-tables-fields, scanner-party-admission-render-gate-scanner | 2026-07-16 | Structured multi-person admission — NOW SPECCED (2026-07-20 hosting brainstorm): add `gathering_tier.seats_per_unit` (renamed from admits_count per founder vocab — "Capacity"=seats/table=NEW col; "Units"=number-of-tables=EXISTING capacity col, NOT renamed) → thread create_tier/amend_tier + carry onto `ticket`; then check_in party admission ("5 of 8", offline-idempotent, guard/zuka-security). Couple/Family/Table tiers stop leaning on tier-name convention + gate-staff judgment. Split B1(schema)+D0(check-in) in the spec — one session may do both or route. [spec: docs/superpowers/specs/2026-07-20-dynamic-tickets-and-scanner-pro-client-design.md §2-3; supersedes the terse hosting-spec §5/§7 note] |
| fix-zuka-recover-toctou-recover-pass | S | inbox | S056 confirm race observed 2026-07-18 |  |  | 2026-07-18 | fix zuka recover TOCTOU: _recover_pass reads phase (finalizing) then checks the stale ORIGINAL run pid and stamps phase=blocked — if the founder's confirm-driven finalize completes in that window, the write lands AFTER phase=done, mislabelling a finished session blocked (hit S056 2026-07-18: final_sha 3a3b4d4 verified on main yet phase said blocked; state hand-healed). Fix: re-read phase inside _state_set guard, or have confirm/finalize refresh state pid to the finalizing process |
| amend-tier-reject-amend-when-gathering | S | inbox | RS059 |  |  | 2026-07-19 | amend_tier: reject amend when gathering.status is terminal (CANCELLED/ENDED), mirroring fn_confirm_ticket_payment_gathering_terminal_guard — RS059/zuka-security LOW; prevents semantic-drift edits on a dead aggregate (no money harm, receipts immutable) |
| amend-tier-clear-capacity-sentinel-null | S | inbox | RS059 |  |  | 2026-07-19 | amend_tier clear-capacity sentinel: NULL means both 'unchanged' and 'unlimited' so finite->unlimited is unreachable; add p_clear_capacity bool (or sentinel) — RS059 documented gap, flagged by review + zuka-security |
| amend-tier-positive-path-test-gap | S | inbox | RS059 |  |  | 2026-07-19 | amend_tier positive-path test gap: suite proves ACL via has_function_privilege + negative anon, but no end-to-end run as a real authenticated role passing through GRANT — RS059 zuka-security ADVISORY (test completeness, not a code defect) |
| point-of-sale-price-integrity-zuka | S | inbox | brainstorm |  |  | 2026-07-19 | Point-of-sale price integrity (zuka-legal F017 carry, MODERATE): in the PURCHASE/checkout flow the price a buyer is SHOWN must equal the price charged, or they are re-shown and re-consent before paying — an organiser can now amend a listed price mid-checkout via amend_tier (F017/S059). Misleading-pricing exposure (Competition Act 2024) sits here, not in the amend surface |
| listmytiers-migration-coupling-zuka-security-f017 | S | inbox | brainstorm |  |  | 2026-07-19 | listMyTiers migration coupling (zuka-security F017 carry): F017's OrganiserRepository.listMyTiers reads gathering_tier DIRECTLY, which only works via the pre-existing broad full-column GRANT SELECT. When that grant is narrowed behind a SECURITY DEFINER own-tiers RPC, this client read MUST migrate to the RPC or the tier-amend surface breaks — sequence the two together |
| s060-f4-advisory-gatheringcreated-payload-shape | S | inbox | RS060 |  |  | 2026-07-19 | S060 F4 (ADVISORY): GatheringCreated payload shape changed (gathering_type scalar → gathering_types array) while event_version stayed 1 — two payload shapes now exist at version 1 across append-only history. No consumer reads it today (grep-confirmed). The NEXT event-schema change to Gathering should bump event_version and version-branch the payload reader. From RS060. |
| ci-runs-no-deno-tests-github | S | inbox | discovered |  |  | 2026-07-20 | CI runs no Deno tests: .github/workflows/supabase-checks.yml runs flutter analyze/test, ADR-027 checks, supabase/tests/*.sql and the s018 concurrency harness — but NOTHING executes Edge-Function Deno tests. supabase/functions/flutterwave-webhook/verify.test.ts has therefore never run in CI, and S068's collection-side vendor-exclusion trip-wire would land equally dormant (the zuka loop only runs *.sql too, so it shows pgTAP:NONE). Fix: add a deno test step to supabase-checks.yml (deno is installed at ~/.deno/bin/deno, not on PATH) so Edge-Function guards actually bite. Found pre-approving S068 2026-07-20. |
| scanner-manifest-lifetime-bound-a-scanner | S | inbox | discovered |  |  | 2026-07-20 | scanner-manifest-lifetime-bound: a scanner device that ALREADY downloaded the offline Bloom manifest keeps admitting locally after the organiser calls deactivate_scanner_session — revocation is instant for online scanners, eventual (at reconnect) for a cached offline device (S070 RS070/zuka-security MED). Ledger is NOT corruptible (sync_offline_scans rejects those scans on reconnect, is_active-gated) so this is availability/leak-window, not integrity. Fix: bound cached-manifest admission with a short valid_until/heartbeat in generate/download_scanner_manifest so a revoked session's manifest self-expires offline. Tracked honestly in LIVING_DOC §10.10. |
| rf070-scanner-deactivate-client-wiring-deactivate | F | inbox | discovered |  |  | 2026-07-20 | RF070 scanner-deactivate client wiring: deactivate_scanner_session RPC shipped+tested (S070, 2915e1f) but the '[Close this gate]' button in the hand-off screen is not yet wired to call it — the M0 revocation capability is closed at the schema layer but not operator-reachable in-app until this lands. LIVING_DOC §10.10 marks it owed. flutter_client. |
| tier-editor-seats-and-tables-fields | F | inbox | brainstorm | tier-admits-count |  | 2026-07-20 | tier-editor-seats-and-tables-fields TierEditor gains a 'Seats per table' stepper (seats_per_unit, default 1) + relabels the existing capacity input 'Number of tables' (units) + a pick-or-type tier-name combobox from an expanded my_tier_name_suggestions (VIP / Early Bird VIP / Gold Table / Group of 5 / +Custom; Table-of-N presets pre-fill seats-per-table). 60s Go-Live must not gain a step [dynamic-tickets+scanner-pro spec §2 B2] |
| scanner-party-admission-render-gate-scanner | F | inbox | brainstorm | tier-admits-count |  | 2026-07-20 | scanner-party-admission-render gate scanner shows 'Gold Table — 8 seats' with [Admit all] or a trickle counter (5 of 8) once seats_per_unit rides the ticket+manifest; extends the single-admission verdict UI already in LIVING_DOC §10 to tables/groups — the client half of the check_in party-admission seam [spec §3 D0] |
| sms-marketing-digest-s3-and-stop | S | inbox | discovered | sms-s3-counsel-clearance-marketing-basis |  | 2026-07-20 | SMS marketing digest S3 and STOP/HELP inbound handling — split OUT of S071, which deliberately scoped to the transactional pair only (S1 ticket-confirm-with-code + S2 expired-mid-payment) through the notification_dispatch template_key seam. Covers A-15 S3 'tonight by SMS' reply-TONIGHT pull-first digest on the MARKETING consent basis (person.consent_marketing has existed since 20260630130000 but NO send path reads it) plus the Africa's Talking inbound STOP/HELP webhook a marketing SMS legally requires (transactional S1/S2 carry no opt-out by design, matching the refund SMS). Promote only when qualified Ugandan counsel has cleared the S3 wording and the DPPA marketing-consent basis — a FOUNDER action, same class as mode4-counsel-clearance; append the trigger-met marker once cleared. [LIVING_DOC §14.1] |
| sms-s3-counsel-clearance-marketing-basis | ? | inbox | founder |  | sms-marketing-digest-s3-and-stop | 2026-07-20 | FOUNDER ACTION (not a build session): qualified Ugandan counsel clearance of the A-15 S3 marketing-SMS basis — (a) the 'tonight by SMS' digest wording itself, (b) the DPPA 2019 lawful basis for marketing SMS and whether person.consent_marketing as captured at register_person is a valid, freely-given, separately-obtained consent (it is currently a single boolean defaulting false, never read by any send path), (c) the STOP/HELP opt-out obligations Africa's Talking and UCC impose on a bulk-marketing sender, and (d) processor disclosure of Africa's Talking in the privacy notice. Gates the sms-marketing-digest-s3-and-stop build row; same class as mode4-counsel-clearance-live-streaming. Split out of S071 which shipped transactional S1/S2 only. [LIVING_DOC 14.1] |
| sms-at-cross-border-dpa-clearance | ? | inbox | founder |  |  | 2026-07-20 | FOUNDER/COUNSEL ACTION (not a build session): qualified Ugandan counsel clearance of the Africa's Talking data-processor posture for TRANSACTIONAL SMS, now that S071 (delivered 2026-07-20) broadened the population from refund-buyers to every ticket holder (S1 confirm) + every expired-hold payer (S2). Three DPPA 2019 obligations surfaced by RS071 legal gate: (a) cross-border transfer of Ugandan phone numbers to AT-Kenya under s.19 needs a lawful transfer ground; (b) a written Data Processing Agreement with AT must exist; (c) the published privacy notice must disclose AT as SMS processor and cover ticket-confirm/payment-expiry purposes, not only refunds. Predates S071 (S033 refund path already sends to AT) but S071 makes it live-capable at scale. This gates DEPLOYING the SMS send path to real holders, not the merged code. [RS071 counsel touchpoints 1-2] |
| vendor-template-entity-adr | ? | inbox | founder |  | vendor-template-schema-backend | 2026-07-21 | ADR ACTION (not a build session): **DRAFT written = ADR-035** (`docs/architecture/ADR-035-vendor-template-category-typed.md`) — founder must ACCEPT before the schema build unblocks. Schema check found the durable template ALREADY EXISTS as S022 `menu_template` (company-owned, versioned, many-per-company), so ADR-035 EXTENDS it (category-type it + plan-cap + category-lock + issue-time category-match guard), does NOT create a parallel entity. Two OPEN points need founder/backend: **O1** live-edit-vs-snapshot (spec invariant 10 conflicts with S022's `vendor_event_menu` freeze — ADR recommends explicit "push to live event" instead of silent live mutation) · **O2** is the "booth" the template or the `vendor_team`. First drill of sub-project A. [ADR-035 · spec docs/superpowers/specs/2026-07-21-vendor-onboarding-multi-template-account-design.md] |
| vendor-template-schema-backend | S | inbox | discovered | vendor-template-entity-adr | vendor-template-manager-flutter | 2026-07-21 | Backend half of sub-project A1 (needs ADR-035 ACCEPTED first). Per ADR-035 this EXTENDS S022 `menu_template` (does NOT build a new entity): add category-typing (`vendor_category_id` on the template) + `plan`→max-active-templates cap enforced SERVER-side (default free tier, reject-on-cap) + category-locked-after-first-paid-use + vendor-status auto-grant on first vendor-credential issue + the issue-time category-match guard in the register/issue path (reject template.vendor_category_id != tier.vendor_category_id) + the O1 "push updates to live event" refresh action. Rides S022's import/snapshot machinery (`vendor_event_menu`). Grounded: `menu_template`/`vendor_menu_item` (20260708100000), vendor_company/team (20260702120001), gathering_tier.vendor_category_id (20260706100000), vendor_credential_fee. pgTAP: cap reject · category-match reject · vendor-status grant · ADR-026 §5 settlement-exclusion still holds. zuka-backend leads + zuka-security. [ADR-035 · spec 2026-07-21-vendor-onboarding-multi-template-account-design] |
| vendor-template-ui-design | ? | inbox | discovered | vendor-template-entity-adr |  | 2026-07-21 | DESIGN pass (zuka-designer → docs/design/ZUKA_DESIGN_LIVING_DOC.md; needs the entity ADR so the model is settled): high-fidelity + responsive design-ahead for the /vendor mode — booths list (template cards, +New-booth plan-cap state, edit/duplicate/delete), the 3-band template editor with per-category schema body rendering, and the empty/first-time/at-cap states. Feeds the Flutter build; parallel to the backend row. 2GB/3G Android + offline-first per SOUL. [spec 2026-07-21-vendor-onboarding-multi-template-account-design] |
| vendor-template-manager-flutter | F | inbox | discovered | vendor-template-schema-backend |  | 2026-07-21 | Flutter half of sub-project A1 (needs the backend schema; consumes the design pass). Build the `/vendor` mode: chrome-less top-level route (like /host), entered from Account, gated on vendor-status. Booths list (template cards · +New booth plan-cap-gated · edit/duplicate/delete) + 3-band template editor (core / per-category curated schema body for the first 2–3 categories / settings; autosave; offline-capable). Wires the backend template CRUD RPCs. NO payment path (that is A2, blocked on paid-ticket-purchase-client-brainstorm). flutter_client verify chain + zuka-reviewer (ADR-028) + zuka-designer. [spec 2026-07-21-vendor-onboarding-multi-template-account-design] |
<!-- /ZUKA-BACKLOG-TABLE -->

## Promoted (audit trail — moved out of the inbox)
> When `zuka` promotes a slug it appends a line here recording the minted id, so
> the slug→id mapping is durable even after the inbox row flips to `promoted`.

<!-- ZUKA-PROMOTED-LOG -->
<!-- (none yet) -->
- register-s011-vendor-events → minted S034 (2026-07-14)
- vendor-presence-event-convention → minted S035 (2026-07-14)
- open-vendor-tiers-rpc → minted S037 (2026-07-15)
- retired open-vendor-tiers-rpc (delivered by S037, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- retired settle-commission-payment-ref (delivered by S030, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- retired revoke-retrofit-vendor-company-ledger (delivered by S030, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- retired register-s011-vendor-events (delivered by S034, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- retired vendor-presence-event-convention (delivered by S035, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- retired orchestrator-must-stop-headless-build-sessions (delivered by S034, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- retired revoke-execute-on-function-public-seed (delivered by S036, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- tx-ref-payments-index → minted S038 (2026-07-15)
- retired orchestrator-run-tests-skips-pgtap-on (delivered by S038, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- anon-revoke-vendor-tables → minted S039 (2026-07-15)
- retired zuka-run-supabase-db-reset-is (delivered by S038, confirmed DONE in _INDEX) — zuka triage 2026-07-15
- vendor-tier-discovery-price-filter-optionally → minted S040 (2026-07-15)
- registry-completeness-sweep-mechanically-diff-every → minted S041 (2026-07-16)
- settlement-exclude-vendor-tickets → minted S042 (2026-07-16)
- retired settlement-exclude-vendor-tickets (delivered by S042, confirmed DONE in _INDEX) — zuka triage 2026-07-16
- retired tx-ref-payments-index (delivered by S038, confirmed DONE in _INDEX) — zuka triage 2026-07-16
- retired anon-revoke-vendor-tables (delivered by S039, confirmed DONE in _INDEX) — zuka triage 2026-07-16
- retired registry-completeness-sweep-mechanically-diff-every (delivered by S041, confirmed DONE in _INDEX) — zuka triage 2026-07-16
- retired vendor-tier-discovery-price-filter-optionally (delivered by S040, confirmed DONE in _INDEX) — zuka triage 2026-07-16
- dppa-vendor-terms-retention → minted S043 (2026-07-16)
- retired dppa-vendor-terms-retention (delivered by S043, confirmed DONE in _INDEX) — zuka triage 2026-07-16
- shared-tier-is-open-predicate-extract → minted S044 (2026-07-16)
- vendor-console → minted F009 (2026-07-16)
- id-mint-slug-dedup-before-minting → minted S045 (2026-07-16)
- finalize-reset-founder-directed-pointer-after → minted S046 (2026-07-16)
- vendor-console-context-resolver-rf009-carries → minted F010 (2026-07-16)
- s-f-pointer-left-stale-after → minted S047 (2026-07-16)
- retired ticket-tier-pricing-in-golive-flow (delivered by F006, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- retired golive-ticket-tier-picker-ui-organiser (delivered by F006, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- hosting-idempotency-client-key → minted S048 (2026-07-17)
- flipped vendor-console promoted→done (delivered-by:F009, DONE in _INDEX) — hand-triage 2026-07-17
- flipped id-mint-slug-dedup-before-minting promoted→done (delivered-by:S045, DONE in _INDEX) — hand-triage 2026-07-17
- flipped shared-tier-is-open-predicate-extract promoted→done (delivered-by:S044, DONE in _INDEX) — hand-triage 2026-07-17
- flipped finalize-reset-founder-directed-pointer-after promoted→done (delivered-by:S046, DONE in _INDEX) — hand-triage 2026-07-17
- retired vendor-console (delivered by F009, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- retired id-mint-slug-dedup-before-minting (delivered by S034, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- retired shared-tier-is-open-predicate-extract (delivered by S037, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- retired finalize-reset-founder-directed-pointer-after (delivered by S037, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- outbox-fcm-notification-worker-pgmq-consumer → minted S049 (2026-07-17)
- reduce-motion-flag-to-provider-if-spreads → F011 minted-then-unminted same-day (2026-07-17): hand-demote — conditional trigger verified not met, placeholder draft deleted, pointer restored, id freed
- coral-see-it-live-cta-ruling → minted F011 (2026-07-17)
- revoke-default-privilege-role-grants → minted S050 (2026-07-17)
- vendor-console-close-for-today-coral → minted F012 (2026-07-17)
- retired coral-see-it-live-cta-ruling (delivered by F011, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- retired reduce-motion-flag-to-provider-if-spreads (delivered by F011, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- retired hosting-idempotency-client-key (delivered by S048, confirmed DONE in _INDEX) — zuka triage 2026-07-17
- retired outbox-fcm-notification-worker-pgmq-consumer (delivered by S049, confirmed DONE in _INDEX) — hand-retire 2026-07-17: _retire_cat1 skips promoted rows (the zuka-finalize-must-flip-the-delivered gap)
- map-lens-feed-geo-venue-rpcs → minted S051 (2026-07-17)
- hosting-your-gatherings-rpc → minted S052 (2026-07-17)
- map-lens-flutter-map-pins → minted F013 (2026-07-17)
- hosting-your-gatherings-screen → minted F014 (2026-07-17)
- remove-committed-tmp-s044-build-scratch → minted S053 (2026-07-18)
- adopt-shared-tier-is-open-predicate → minted S054 (2026-07-18)
- add-non-zero-site-floor-to → minted S055 (2026-07-18)
- vendor-rate-authoring → minted S056 (2026-07-18)
- retired hosting-your-gatherings-rpc (delivered by S052, confirmed DONE in _INDEX) — zuka triage 2026-07-18
- retired revoke-default-privilege-role-grants (delivered by S050, confirmed DONE in _INDEX) — zuka triage 2026-07-18
- retired vendor-console-close-for-today-coral (delivered by F012, confirmed DONE in _INDEX) — zuka triage 2026-07-18
- poster-media-pipeline → minted S057 (2026-07-18)
- draft-resume-wiring-5c → minted F015 (2026-07-18)
- retired draft-resume-wiring-5c (delivered by F014, confirmed DONE in _INDEX; F015 build+review+remediation all concluded no-op — premise stale, path already wired/tested/documented) — manual 2026-07-18
- tier-name-suggestions-rpc → minted S058 (2026-07-18)
- tier-name-combobox-presets → minted F016 (2026-07-18)
- tier-amend-after-golive-backend → minted S059 (2026-07-18)
- tier-amend-after-golive-client → minted F017 (2026-07-19)
- gathering-experiences-backend → minted S060 (2026-07-19)
- gathering-experiences-client → minted F018 (2026-07-19)
- scanner-authorized-kinds → minted S061 (2026-07-19)
- retired poster-media-pipeline (delivered by S057, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired retire-mark-done-id-mint-slug (premise already satisfied: target row id-mint-slug-dedup-before-minting was retired by zuka triage 2026-07-17 (see promoted-log); nothing left to do) — hand-triage 2026-07-19
- retired fix-gotrue-timer-test-flakes (delivered hands-on by a9bf983 + d00f8da (CI-green peel 2026-07-18): both dummy SupabaseClients now set autoRefreshToken:false; suite green) — hand-triage 2026-07-19
- retired sweep-test-dummies-for-gotrue-auto (delivered hands-on by a9bf983 + d00f8da (CI-green peel 2026-07-18): the sweep found exactly the two dummies, both fixed) — hand-triage 2026-07-19
- retired fix-account-sheet-breakage-2-test (delivered hands-on by d00f8da (CI-green peel 2026-07-18): timer leak + off-screen tap fixed, account-sheet suite green) — hand-triage 2026-07-19
- retired vendor-rate-authoring (delivered by S056, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired add-non-zero-site-floor-to (delivered by S055, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired adopt-shared-tier-is-open-predicate (delivered by S054, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired remove-committed-tmp-s044-build-scratch (delivered by S053, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired s-f-pointer-left-stale-after (delivered by S047, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired vendor-console-context-resolver-rf009-carries (delivered by F010, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired gathering-experiences-backend (delivered by S060, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired tier-name-suggestions-rpc (delivered by S058, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired tier-name-combobox-presets (delivered by F016, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired tier-amend-after-golive-backend (delivered by S059, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired tier-amend-after-golive-client (delivered by F017, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired map-lens-feed-geo-venue-rpcs (delivered by S051, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired map-lens-flutter-map-pins (delivered by F013, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired hosting-your-gatherings-screen (delivered by F014, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- zuka-finalize-must-flip-the-delivered → minted S062 (2026-07-19)
- cat-1-retire-audit-attribution-retire → minted S063 (2026-07-19)
- reset-path-refinement-supabase-db-reset → minted S064 (2026-07-19)
- legal-credential-fee-collection → minted S065 (2026-07-19)
- inbox-route-notification-list → minted F019 (2026-07-19)
- shelf-account-routing → minted F020 (2026-07-19)
- retired scanner-authorized-kinds (delivered by S061, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired gathering-experiences-client (delivered by F018, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- retired deploy-block-rs060-f2-high-s060 (delivered by F018, confirmed DONE in _INDEX) — zuka triage 2026-07-19
- teach-triage-rank-to-down-rank → minted S066 (2026-07-19)
- venue-create-pin-drop-golive → minted F021 (2026-07-20)
- settlement-vendor-ticket-exclusion-test-pgtap → minted S067 (2026-07-20)
- flipped settlement-vendor-ticket-exclusion-test-pgtap promoted→done (delivered-by:S067) — zuka finalize 2026-07-20
- collection-vendor-fee-exclusion-test-collection → minted S068 (2026-07-20)
- flipped venue-create-pin-drop-golive promoted→done (delivered-by:F021) — zuka finalize 2026-07-20
- ticket-qr-reveal-t2-settle → minted F022 (2026-07-20)
- flipped collection-vendor-fee-exclusion-test-collection promoted→done (delivered-by:S068) — zuka finalize 2026-07-20
- flipped ticket-qr-reveal-t2-settle promoted→done (delivered-by:F022) — zuka finalize 2026-07-20
- orchestrator-kill-stray-reset-on-timeout → S069 REJECTED 2026-07-20 (built on a false premise — GNU timeout already group-kills; real gap is `--kill-after`). Nothing landed on main; id RELEASED for reuse; rejected implementation preserved on branch `rejected/S069-kill-stray-reset` (`684a641`); row reopened to inbox with the corrected fix
- statuspill-becomes-live-coral-pulse → minted F023 (2026-07-20), UN-MINTED same day (founder ruling: token ships with the widget, not as a standalone session). Draft prompt deleted; row returned to inbox. **F023 is a deliberate numbering GAP — not reused** (id reuse is the F004 double-booking trap; the F-track already carries documented gaps at F003/F019). Next F session takes F024.
- gathering-poster-media-upload → minted F024 (2026-07-20)
- map-lens-kampala-tile-seed → minted F025 (2026-07-20)
- orchestrator-kill-stray-reset-on-timeout → minted S069 (2026-07-20)
- flipped orchestrator-kill-stray-reset-on-timeout promoted→done (delivered-by:S069) — zuka finalize 2026-07-20
- video-moment-media-pipeline → S070 DEFERRED 2026-07-20 (reality-check DEFER, unwound before build; id released for reuse; row back to inbox with needs:video-moment-capture-flow-designed)
- scanner-session-deactivate-rpc → minted S070 (2026-07-20)
- retired legal-credential-fee-collection (delivered by S065, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired cat-1-retire-audit-attribution-retire (delivered by S063, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired settlement-vendor-ticket-exclusion-test-pgtap (delivered by S067, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired reset-path-refinement-supabase-db-reset (delivered by S064, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired zuka-finalize-must-flip-the-delivered (delivered by S062, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired ticket-qr-reveal-t2-settle (delivered by F022, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired orchestrator-kill-stray-reset-on-timeout (delivered by S064, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired map-lens-kampala-tile-seed (delivered by F025, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired venue-create-pin-drop-golive (delivered by F021, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired orchestrator-run-tests-false-fails-on (delivered by S067, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- retired collection-vendor-fee-exclusion-test-collection (delivered by S068, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- flipped scanner-session-deactivate-rpc promoted→done (delivered-by:S070) — zuka finalize 2026-07-20
- sms-templates-at-wiring → minted S071 (2026-07-20)
- retired scanner-session-deactivate-rpc (delivered by S070, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- flipped gathering-poster-media-upload promoted→done (delivered-by:F024) — zuka finalize 2026-07-20
- tier-admits-count → minted S072 (2026-07-20)
- statuspill-becomes-live-coral-pulse → minted F026 then UN-MINTED same day (2026-07-20): its own row carries the 2026-07-20 founder ruling "NOT a standalone session; do not re-promote", and its `needs` (feed-realtime-live-update-path) does not exist. Draft prompt deleted; row returned to inbox; FLUTTER_NEXT restored to the awaiting-promote stub. **F026 is a deliberate numbering GAP — not reused** (same rule as the F023 gap on this very row, and F003/F019); next F session takes F027. CORRECTION (same day): this is NOT a second instance of the untreated F011 gap — `teach-triage-rank-to-down-rank` already SHIPPED as S066 (2026-07-19, RS066 PASS) and its guard is live. It is the first instance of that guard being too NARROW: `_infer_conditional` never matched this row's prohibition phrasing. The remedy is the wording-independent dangling-`needs` gate (`_dep_satisfied` + `t_36_dangling_dep.sh`), which blocks this row on its unmet dep regardless of prose; a second wording-dependent layer was considered and ruled unnecessary. (Commit 9f39977's message carries the superseded "already tracked" wording — this row is the corrected record.)
- retired gathering-poster-media-upload (delivered by F024, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- flipped teach-triage-rank-to-down-rank promoted→done (delivered-by:S066, DONE in _INDEX) — hand-triage 2026-07-20
- filed then DROPPED widen-conditional-detector-prohibition-phrasing same day (founder ruling 2026-07-20): the wording-independent dangling-`needs` gate (`_dep_satisfied`) covers the F026 case, so a second wording-dependent layer earns nothing. Do not re-file — if a conditional row is ever mis-promoted with a SATISFIED `needs`, that is new evidence and a new row — hand-triage 2026-07-20
- retired teach-triage-rank-to-down-rank (delivered by S066, confirmed DONE in _INDEX) — zuka triage 2026-07-20
- flipped sms-templates-at-wiring promoted→done (delivered-by:S071) — zuka finalize 2026-07-20
- tier-admits-count → minted S073 (2026-07-21)
- retired sms-templates-at-wiring (delivered by S071, confirmed DONE in _INDEX) — zuka triage 2026-07-21
- purchase-idempotency-key-idempotency-key-on → minted S074 (2026-07-21)
- flipped purchase-idempotency-key-idempotency-key-on promoted→done (delivered-by:S074) — zuka finalize 2026-07-21
- retired purchase-idempotency-key-idempotency-key-on (delivered by S074, confirmed DONE in _INDEX) — zuka triage 2026-07-21
- paid-ticket-purchase-client-brainstorm → minted F029 (2026-07-21)
<!-- /ZUKA-PROMOTED-LOG -->
