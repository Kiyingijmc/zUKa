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
| vendor-rate-authoring | S | promoted | discovered | | | 2026-07-09 | In-app write path for `vendor_credential_fee` (platform/ops role, not organiser — Ch 3H); removes the superuser-seed dependency [S024 offcut 1] |
| seed-vendor-credential-fees | ? | inbox | discovered | | | 2026-07-09 | LAUNCH-CHECKLIST (not a build session): seed real `vendor_credential_fee` rows before any organiser creates a vendor tier; write-path inert until then [S024 offcut 2] |
| legal-credential-fee-collection | S | inbox | discovered | | | 2026-07-09 | zuka-legal money-routing/NPS-Act aggregator review of the credential-fee COLLECTION path (register→Flutterwave); reviewer posture ≠ legal ruling [S024 F-③] |
| loop-must-execute-pgtap-the-phase | S | done | review-carry |  |  | 2026-07-15 | DONE (hands-on, not a session — `6d1652a`): `cmd_run` now has a TEST phase — `_run_tests` clean-applies (`supabase db reset`, CI's grant oracle) + runs every `supabase/tests/*.sql` under `psql -v ON_ERROR_STOP=1`. FAIL→force CHANGES + feed log to remediation + re-test; FAIL/SKIP→gate HOLD (deadline 0), never a false PASS; docs-only→NONE. Fires only when supabase/migrations|tests changed. Verified with a 4-scenario teeth harness (broken→FAIL+HOLD · good→PASS · docs→NONE · db-down→SKIP+HOLD), all green; the harness also caught a real `set -u` bug in the fix. Closes the S037 gap (build+review+security all reasoned about the suite without running it). |
| retire-mark-done-id-mint-slug | S | inbox | discovered |  |  | 2026-07-15 | Retire/mark-done id-mint-slug-dedup-before-minting: the same-slug empty-session trap it describes is now delivered by the Category-2 premise gate (cmd_session new _slug_delivered, exact-slug match) shipped in the ADR-031 amendment (main 9796d95); it still ranks as READY because triage can't know a code change satisfied a backlog premise |
| cat-1-retire-audit-attribution-retire | S | inbox | discovered |  |  | 2026-07-15 | Cat-1 retire audit attribution: _retire_cat1 attributes 'delivered by <id>' to the FIRST DONE (S/F/NDS)### token in the desc, which can misattribute (orchestrator-must-stop-headless-build-sessions retired as 'delivered by S034' though it was fixed hands-on in 525b73f). Prefer an explicit 'delivered-by:<id>' tag in the row when present, else fall back to first-token; retirement decision itself is unaffected (status=done gate) |
| purchase-idempotency-key-idempotency-key-on | S | inbox | brainstorm |  |  | 2026-07-15 | purchase-idempotency-key — idempotency key on _issue_pending_ticket so a double-tapped 3-tap purchase cannot mint two pending tickets |
| dppa-data-subject-rights-rpc-access | S | inbox | brainstorm |  |  | 2026-07-15 | dppa-data-subject-rights-rpc — access/correction/deletion RPCs for Person data under DPPA 2019, reconciling erasure with the append-only event store via tombstone/redaction, not DELETE |
| trust-state-rls-coverage-test-pgtap | S | inbox | brainstorm |  |  | 2026-07-15 | trust-state-rls-coverage-test — pgTAP proving raw trust dimensions are readable by no client role across every trust-os table, enforcing the RLS invariant as a standing test |
| postgis-proximity-discovery-rank-geo-distance | S | inbox | brainstorm |  |  | 2026-07-15 | postgis-proximity-discovery-rank — geo-distance ranking on zero-login discovery via PostGIS so nearest gatherings surface first, without a login wall |
| pg-trgm-gathering-search-typo-tolerant | S | inbox | brainstorm |  |  | 2026-07-15 | pg-trgm-gathering-search — typo-tolerant title/venue discovery search via pg_trgm, matched to the Africa-first low-friction discovery proof |
| settlement-vendor-ticket-exclusion-test-pgtap | S | inbox | brainstorm |  |  | 2026-07-15 | settlement-vendor-ticket-exclusion-test — pgTAP asserting any settlement/payout query excludes ticket_type='vendor', turning the settlement-exclude-vendor-tickets counsel HARD into an enforced guard |
| reset-path-refinement-supabase-db-reset | S | inbox | discovered |  |  | 2026-07-15 | reset-path refinement: 'supabase db reset' DOES work on this WSL box if you 'docker stop supabase_db_zuka' FIRST (graceful stop → reset recreates the container cleanly, no SIGKILL 'could not kill container' race). Proven during the 2026-07-15 re-baseline (90/90 migrations clean-applied; only snag = the reset is slow on the WSL disk, needs a generous timeout ~600s+, and its built-in seed step loads supabase/seed.sql which is absent — the dev organiser is a separate supabase/dev_seed/seed_dev_organiser.sh). REFINEMENT: make _run_tests' ZUKA_TEST_RESET=1 path 'docker stop' the db container before 'supabase db reset' + bump ZUKA_TEST_RESET_TIMEOUT, so the clean-apply oracle works reliably here instead of relying on _heal after a kill. |
| orchestrator-run-flutter-verify-for-client | S | inbox | brainstorm |  |  | 2026-07-16 | orchestrator-run-flutter-verify-for-client-domains _run_tests only executes pgTAP (supabase/tests/*.sql); a flutter_client session shows pgTAP:NONE and, non-risky+PASS, auto-proceeds WITHOUT running the real gate (flutter analyze + flutter test + mutation-teeth). Add a client-verify phase for task_domain=flutter_client, mirroring the pgTAP net. Found finalizing F007 (analyze caught an unused-import DoD miss the loop PASSed). |
| orchestrator-gate-honor-money-identity-flags | S | inbox | brainstorm |  |  | 2026-07-16 | orchestrator-gate-honor-money-identity-flags _arm_gate HOLDs only on _is_risky (task_domain in payment_rails/trust_os/smart_bucket_qr/schema_change). It IGNORES the touches_money / touches_trust_or_identity frontmatter flags — so a flutter_client session that touches money (F006) or identity (F008) AUTO-PROCEEDS at the gate without the plan-gate/security/legal review CLAUDE.md requires. Fix: risky := _is_risky(domain) OR touches_money OR touches_trust_or_identity. Found authoring F008. |
| add-non-zero-site-floor-to | S | promoted | review-carry |  |  | 2026-07-16 | Add non-zero site floor to check_event_registry.sh (`[ "$insert_count" -gt 0 ] // exit 1`) — closes the RS041-A1 vacuous-pass branch if migrations/ is empty/renamed. Mechanical, do next time the script is touched. |
| zuka-finalize-must-flip-the-delivered | S | inbox | discovered |  |  | 2026-07-16 | zuka finalize must flip the delivered backlog row promoted→done (and cite the delivering $id in its desc) so triage's Cat-1 _retire_cat1 auto-retires it. Today cmd_finalize marks the SESSION DONE in _INDEX but never touches the backlog row's status → every session leaves a stale 'promoted' row that go/auto keeps re-surfacing (found S041–S043; 5 hand-retired in b59d588). Root fix in scripts/zuka/zuka cmd_finalize. |
| mode4-counsel-clearance-live-streaming | ? | inbox | founder |  | mode4-atmosphere-audio-backend | 2026-07-16 | FOUNDER ACTION (not a build session): qualified Ugandan counsel clearance of CONCEPT_Live_Streaming_System §5 — DPPA incl. s.19 cross-border transfer, music copyright/UPRS (communication to the public), UCC licensing. The blocking co-gate ADR-032's acceptance left open; gates both spike rows |
| mode4-atmosphere-audio-backend | S | inbox | founder | mode4-counsel-clearance-live-streaming | mode4-atmosphere-audio-client | 2026-07-16 | Mode-4 atmosphere-audio spike, backend half per ADR-032 (ACCEPTED 2026-07-16): `live-audio` Storage bucket + rolling playlist.m3u8 (window ~10×6s, segments immutable / playlist ~2s edge TTL) + pg_cron cleanup paired with CDN edge purge + `streaming` flag riding the live-Gathering discovery snapshot [CONCEPT_Live_Streaming_System §4] |
| mode4-atmosphere-audio-client | F | inbox | founder | mode4-atmosphere-audio-backend |  | 2026-07-16 | Mode-4 spike, client half per ADR-032: organiser "Open the mic" toggle strictly post-Go-Live (6s mono 48kbps AAC segment recorder + upload retry queue; 60s Go Live proof must not gain a step) + listener HLS mini-bar on Live Now cards (zero-login listening, ~21 MB/hr data label, funnel overlay + listen→ticket metrics). Deps `record`+`just_audio` pinned at build, lockfile committed [CONCEPT §4] |
| adopt-shared-tier-is-open-predicate | S | promoted | review-carry |  |  | 2026-07-16 | adopt shared _tier_is_open predicate in claim_free_ticket (third hand-encoding, Rule-of-Three met per RS044; preserve its distinct count-carrying sold-out message) |
| remove-committed-tmp-s044-build-scratch | S | promoted | review-carry |  |  | 2026-07-16 | remove committed .tmp_s044/ build-scratch files from main + gitignore the pattern (RS044-F2) |
| s-f-pointer-left-stale-after | S | promoted | review-carry |  |  | 2026-07-16 | S/F pointer left stale after headless Phase-2 finalize: NEXT.md/FLUTTER_NEXT.md keep the just-finished session's filled prompt (headless builds skip §6 pointer refresh), so zuka run re-targets a DONE session and burns a build on its premise-check no-op — seen live 2026-07-16 (S045 finalize left NEXT.md stale; S044 needed a hand-restored pointer). Decide owner: _finalize() reset vs orchestrator-side §6 equivalent. |
| vendor-console-context-resolver-rf009-carries | F | promoted | review-carry |  |  | 2026-07-16 | vendor console context resolver (RF009 carries): real vendor-team/presence resolver replacing the F009 stub, MUST include N1 confirm dialog on irreversible DONE->CLOSED (no reopen path exists), N3 toggle-controller re-key hazard once resolver is a refreshable network read, N2 zuka-designer pass on the new pixel surface |
| my-ticket-receipt-rpc | S | inbox | discovered |  | receipt-screens-client-build | 2026-07-18 | `my_ticket_receipt(p_ticket_id)` returning the paid facts (amount_ugx, tx_ref, paid_at, method; free claims return the claim record, no payment fields) — no RPC returns them post-purchase; BLOCKS the A-04/05/06 receipt build [LIVING_DOC §12.8] |
| my-tickets-tier-price-columns | S | inbox | discovered |  |  | 2026-07-18 | Add tier name + price columns to `my_tickets()` so the ticket (§8) and receipt (§12) can show what was bought — both designed WITHOUT them per no-invented-data; RETURNS TABLE change = drop+recreate + re-grant (auto-EXECUTE trap) [LIVING_DOC §8.7/§12.8] |
| gathering-description-write-path | S | inbox | discovered |  |  | 2026-07-18 | `gathering.description` column exists but has NO write path — enrich RPC (ADR-015 correction-append posture) or p_description on create (unused by the 60s form); backend decides shape; unblocks A-08 enrichment behind go-live [LIVING_DOC §5 A-08/09 pass] |
| poster-media-pipeline | S | inbox | discovered |  |  | 2026-07-18 | Poster = Media (bytes, ADR-009 — never Memory) and has NO backend home: Storage bucket + media reference + attach-to-gathering RPC + serve path within the PROPOSED ≤80KB hero budget; unblocks A-08 upload + A-09 template output [LIVING_DOC §5 A-08/09 pass] |
| video-moment-media-pipeline | S | inbox | discovered | poster-media-pipeline |  | 2026-07-18 | Video moment pipeline for A-17 (poster frame in feed payload + video via Storage/CDN, cellular-honest); capture/upload flow undesigned — needs its own catalogue row when this is real [LIVING_DOC §13.3] |
| scanner-session-deactivate-rpc | S | inbox | discovered |  |  | 2026-07-18 | NAMED M0 SECURITY DEPENDENCY (security gate, MED): deactivate/PIN-rotate RPC for scanner sessions — `is_active`+`expires_at` exist but nothing toggles them; a leaked code+PIN cannot be revoked mid-event; until it lands §10.3 carries the un-revocable-key honesty line [LIVING_DOC §10.11] |
| checkin-drop-person-id-anon-return | S | inbox | discovered |  |  | 2026-07-18 | Drop `person_id` from `check_in_ticket`'s anon-facing return (security gate, Identity-Graph MED) — client-side discard rule (§10.10) holds the line meanwhile; a gate phone must never accumulate a scan→Person map [LIVING_DOC §10.11] |
| checkin-online-used-token-detection | S | inbox | discovered |  |  | 2026-07-18 | Online `redeemed_token_fp` lookup in check_in_ticket (mirroring sync's branch) so a used token gets the amber ALREADY-IN verdict online instead of collapsing into NOT-IN-LIST (RFDES03-F1) [LIVING_DOC §10.11] |
| adr-030-client-dependency-pile | ? | inbox | discovered |  |  | 2026-07-18 | FOUNDER/ADR (not a build session): one ADR-030 covering the client dependency pile the designed-ahead builds need — url_launcher (§7), pure-Dart QR painter (§8) + camera/QR-decode (§10), on-device image compression (A-08), PDF/receipt/share-image render (A-05/06/14/18/19); pubspec is constitutionally bounded [LIVING_DOC §7.7/§8.7/§10.11/§12.8] |
| shelf-account-routing | F | inbox | discovered |  |  | 2026-07-18 | Register `/shelf/saved` + `/shelf/following` (ShelfScreen built, unrouted), wire the ⋯ Account row to the built AccountSheet, add the DPPA-rights stub screen (counsel wording); A-11/12 REVIEWED = visual truth [LIVING_DOC §4.13] |
| inbox-route-notification-list | F | inbox | discovered |  |  | 2026-07-18 | Assemble `/inbox` (reserved route, §9) from the REVIEWED A-13 row grammar — went-live push landing + ticket system rows, quiet gold unread dot, rows deep-link per their push [LIVING_DOC §13.1] |
| fcm-templates-wiring | S | inbox | discovered |  |  | 2026-07-18 | Wire the A-15 push templates (P1 went-live · P2 secured · P3 still-pending · P4 doors) into the FCM pipeline with consent-basis enforcement (follow-push vs transactional; one per follow-target per go-live) [LIVING_DOC §14.1, §4.6] |
| sms-templates-at-wiring | S | inbox | discovered |  |  | 2026-07-18 | Africa's Talking SMS delivery for A-15 S1 (ticket confirm w/ code — the no-smartphone admission path) + S2 (expired-mid-payment) + STOP/HELP handling; S3 marketing digest additionally needs counsel wording + marketing-consent gate [LIVING_DOC §14.1] |
| fix-gotrue-timer-test-flakes | F | inbox | discovered |  |  | 2026-07-16 | 3 pre-existing local test failures on main (free_claim_flow ×1, account_sheet ×2): the tests' dummy SupabaseClient starts GoTrue autoRefresh (10s periodic Timer) → `!timersPending` assertion at teardown; reproduced identically on unmodified ebcec40 (F010 worktree, committed lockfile) — NOT from the motion slice; env-dependent so CI may stay green. Fix: stop/never-start autoRefresh in the test dummy (or fake the client) [motion-slice verify 2026-07-16] |
| ticket-qr-reveal-t2-settle | F | inbox | brainstorm |  |  | 2026-07-16 | Ticket QR reveal T2 motion (§8): gentle ~400ms scale-fade settle on the QRCard — "the QR arrives". MUST add a `settle` token to ZukaMotion + tokens doc §5 (never a hardcoded duration), static end state under reduce-motion, QR remains full-brightness/scannable from frame 1 [living-doc Motion-as-Information map, spec'd 2026-07-16] |
| statuspill-becomes-live-coral-pulse | F | inbox | brainstorm | outbox-fcm-notification-worker-pgmq-consumer |  | 2026-07-16 | StatusPill *becomes-live* one-shot coral pulse (T2, RESERVED in the motion map): when a visible feed item transitions scheduled→live in place, fire a single coral pulse on its pill — needs a Realtime/live-update path into the feed first (dep is the nearest event-fanout row; adjust if a dedicated feed-Realtime session lands) [living-doc Motion-as-Information map, spec'd 2026-07-16] |
| orchestrator-kill-stray-reset-on-timeout | S | inbox | discovered |  |  | 2026-07-17 | _run_tests' ZUKA_TEST_RESET timeout marks SKIP but never kills the underlying `supabase db reset` process — the orphan lives on and later SIGKILLs (137) the db container mid-whatever-runs-next (seen live S048 re-test 2026-07-17: stray pid 542374 killed the DB under a hand migration apply). Fix in scripts/zuka/zuka `_run_tests`: run the reset in a process group and `kill -- -$pid` (or timeout --kill-after) on deadline, then `_heal`; related: reset-path-refinement-supabase-db-reset (docker-stop-first + generous timeout) — consider closing both together |
| map-lens-feed-geo-venue-rpcs | S | promoted | brainstorm |  | map-lens-flutter-map-pins | 2026-07-16 | Map lens slice 1 (backend): add venue_lat/venue_lng to discovery_feed + discovery_feed_nearby (ST_X/ST_Y, DROP+recreate, re-assert grants) · venue.created_by_person_id · create_venue/deactivate_venue RPCs (auth-only, REVOKE FROM PUBLIC, Uganda bbox, creator-only deactivate blocked while live/upcoming gatherings) + pgTAP [spec 2026-07-16-mvp-map-lens-design §3.2/§5.2] |
| map-lens-flutter-map-pins | F | promoted | brainstorm | map-lens-feed-geo-venue-rpcs | map-lens-kampala-tile-seed | 2026-07-16 | Map lens slice 2 (client): ADR (flutter_map + Mapbox raster tiles + own ~50MB LRU tile cache, ToS/pricing check) then wire the LensControl Map toggle real — pins from the in-memory feed (colour law, ghosted Signals, null-geo=no pin), FeedItem bottom sheet, Kampala-default zero-permission camera + "use my location" chip, offline/low-data/tile-failure states; Mapbox down never breaks discovery [spec §3/§4] |
| map-lens-kampala-tile-seed | F | inbox | brainstorm | map-lens-flutter-map-pins |  | 2026-07-16 | Map lens slice 3a: one-time Kampala core-tile seed (z11–z14 metro bbox) on first Wi-Fi into the LRU cache — instant map open from disk + whole-city offline; gated on the ADR's Mapbox ToS verdict [spec §2 dec 4] |
| venue-create-pin-drop-golive | F | inbox | brainstorm | map-lens-flutter-map-pins |  | 2026-07-16 | Map lens slice 3b: "My venue isn't here" pin-drop venue creation inline in go-live (reuses the map widget; creates+selects without leaving the flow) + creator deactivation surface; 60s Go Live proof must not regress (reality-checker) + zuka-designer pass [spec §5.1] |
| hosting-your-gatherings-screen | F | promoted | brainstorm | hosting-your-gatherings-rpc |  | 2026-07-16 | Hosting robustness A2 (client): "Your gatherings" recovery list off the Hosting entry (≥1 gathering, else straight to Create) → row tap lands existing §5C Ready (partial-chain recovery reused verbatim); scope fence: recovery surface NOT dashboard — no edit/delete/analytics [spec §2] |
| hosting-password-reset-otp | F | inbox | brainstorm |  |  | 2026-07-16 | Hosting robustness B: "Forgot password?" on §5A → OTP-code reset (resetPasswordForEmail → verifyOTP recovery → updateUser; code not deep-link = cross-device cybercafé reality); offline/expired-code/resend-cooldown states, no enumeration leak; zuka-security auth-surface glance [spec §3] |
| hosting-description-tier-note | S | inbox | brainstorm | hosting-idempotency-client-key |  | 2026-07-16 | Hosting robustness C1: p_description (≤2000) on create_gathering + p_note "what's included" (≤280) on create_tier, ride A1's DROP/recreate; optional §5B field + TierEditor line, rendered on Detail + purchase sheet; acceptance = Sipi Falls scenario legible to buyer end-to-end; 60s proof re-verify [spec §4/§5] |
| tier-admits-count | S | inbox | brainstorm |  |  | 2026-07-16 | Structured multi-person admission: admits_count on gathering_tier + check_in counting ("2 of 2 admitted") so Couple/Family tiers stop leaning on tier-name convention + gate-staff judgment; scanner-integrity scope [hosting spec §5/§7] |
| gathering-poster-media-upload | F | inbox | brainstorm | poster-media-pipeline |  | 2026-07-16 | Gathering poster upload (own session, deliberately split from hosting C1): Storage bucket + 3G upload UX + data-cost caps + moderation posture; Media ≠ Memory (ADR-009) [hosting spec §1/§7] |
| teach-triage-rank-to-down-rank | S | inbox | discovered |  |  | 2026-07-17 | teach triage/rank to down-rank or premise-flag conditional backlog rows (desc contains an explicit trigger like 'IF ... not before'): the ranker promoted reduce-motion-flag-to-provider-if-spreads to F011 on 2026-07-17 though its own desc said not-yet — surface as CONDITIONAL in zuka triage and exclude from zuka go/auto top-rank unless the trigger is marked met |
| fix-account-sheet-breakage-2-test | F | inbox | F013 inline-verify sweep 2026-07-18 |  |  | 2026-07-18 | fix account-sheet breakage: 2 test failures on main since F008 (065eb21) — sheet renders 3 TextFields where account_sheet_test.dart:210 expects exactly 2, and 'Have an account? Sign in' sits off-screen (sheet overflows the 600px test viewport). Failing: 'opens with the attendee skin' + 'sign-in swap resolves an existing Person and pops true'. CI unchecked since 2026-07-13 — did not catch it |
| sweep-test-dummies-for-gotrue-auto | F | inbox | F013 inline-verify sweep 2026-07-18 |  |  | 2026-07-18 | sweep test dummies for GoTrue auto-refresh timer leaks: free_claim_flow_test's dummy SupabaseClient leaked the periodic 10s refresh timer into widget tests (!timersPending) — FIXED on main a9bf983 via authOptions autoRefreshToken:false. Other test files construct the same bare dummy (rpc_and_state_test, map_lens_test _RecordingRepo, account_sheet_test…) — latent leak if ever used inside testWidgets; apply the same option everywhere or extract a shared test helper |
| fix-zuka-recover-toctou-recover-pass | S | inbox | S056 confirm race observed 2026-07-18 |  |  | 2026-07-18 | fix zuka recover TOCTOU: _recover_pass reads phase (finalizing) then checks the stale ORIGINAL run pid and stamps phase=blocked — if the founder's confirm-driven finalize completes in that window, the write lands AFTER phase=done, mislabelling a finished session blocked (hit S056 2026-07-18: final_sha 3a3b4d4 verified on main yet phase said blocked; state hand-healed). Fix: re-read phase inside _state_set guard, or have confirm/finalize refresh state pid to the finalizing process |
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
<!-- /ZUKA-PROMOTED-LOG -->
