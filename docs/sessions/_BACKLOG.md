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
| vendor-console | F | promoted | discovered | open-vendor-tiers-rpc | | 2026-07-10 | Flutter vendor console: browse open vendor tiers + register + live status toggle; blocked on the read RPC above (cross-track dep demo) |
| vendor-rate-authoring | S | inbox | discovered | | | 2026-07-09 | In-app write path for `vendor_credential_fee` (platform/ops role, not organiser — Ch 3H); removes the superuser-seed dependency [S024 offcut 1] |
| seed-vendor-credential-fees | ? | inbox | discovered | | | 2026-07-09 | LAUNCH-CHECKLIST (not a build session): seed real `vendor_credential_fee` rows before any organiser creates a vendor tier; write-path inert until then [S024 offcut 2] |
| legal-credential-fee-collection | S | inbox | discovered | | | 2026-07-09 | zuka-legal money-routing/NPS-Act aggregator review of the credential-fee COLLECTION path (register→Flutterwave); reviewer posture ≠ legal ruling [S024 F-③] |
| id-mint-slug-dedup-before-minting | S | promoted | review-carry |  |  | 2026-07-15 | id-mint slug-dedup: before minting an id, short-circuit a candidate slug that exactly matches an already-archived DONE session (e.g. register-s011-vendor-events = S034) to 'already delivered — no build' instead of spawning an empty session; closes the F004/F005 double-book from the scheduling side (surfaced by RS037, the S037 no-op-duplicate run) |
| loop-must-execute-pgtap-the-phase | S | done | review-carry |  |  | 2026-07-15 | DONE (hands-on, not a session — `6d1652a`): `cmd_run` now has a TEST phase — `_run_tests` clean-applies (`supabase db reset`, CI's grant oracle) + runs every `supabase/tests/*.sql` under `psql -v ON_ERROR_STOP=1`. FAIL→force CHANGES + feed log to remediation + re-test; FAIL/SKIP→gate HOLD (deadline 0), never a false PASS; docs-only→NONE. Fires only when supabase/migrations|tests changed. Verified with a 4-scenario teeth harness (broken→FAIL+HOLD · good→PASS · docs→NONE · db-down→SKIP+HOLD), all green; the harness also caught a real `set -u` bug in the fix. Closes the S037 gap (build+review+security all reasoned about the suite without running it). |
| shared-tier-is-open-predicate-extract | S | promoted | review-carry |  |  | 2026-07-15 | shared-tier-is-open-predicate: extract a single _tier_is_open() SQL predicate (is_active + capacity slack + gathering status in PUBLISHED/ACTIVE/LIVE) shared by _issue_pending_ticket and list_open_vendor_tiers, so the discovery RPC and the purchase engine cannot silently drift (RS037-A1). needs-ADR: no |
| finalize-reset-founder-directed-pointer-after | S | promoted | review-carry |  |  | 2026-07-15 | finalize-reset-founder-directed-pointer: after an orchestrated founder-directed run finalizes, _finalize does NOT reset the track pointer (NEXT.md/FLUTTER_NEXT/NEXT_DIRECTED) — it stays holding the just-run PLANNED prompt, so 'zuka status' shows the DONE session as 'next' and 'zuka run <track>' would re-run it. FIX: on finalize, rewrite a founder-directed pointer to the awaiting-direction schema with last_session=<id>/last_status=DONE (auto-chained tracks write §6 next-prompt instead). Surfaced by S037 supervised run 2026-07-15 |
| retire-mark-done-id-mint-slug | S | inbox | discovered |  |  | 2026-07-15 | Retire/mark-done id-mint-slug-dedup-before-minting: the same-slug empty-session trap it describes is now delivered by the Category-2 premise gate (cmd_session new _slug_delivered, exact-slug match) shipped in the ADR-031 amendment (main 9796d95); it still ranks as READY because triage can't know a code change satisfied a backlog premise |
| cat-1-retire-audit-attribution-retire | S | inbox | discovered |  |  | 2026-07-15 | Cat-1 retire audit attribution: _retire_cat1 attributes 'delivered by <id>' to the FIRST DONE (S/F/NDS)### token in the desc, which can misattribute (orchestrator-must-stop-headless-build-sessions retired as 'delivered by S034' though it was fixed hands-on in 525b73f). Prefer an explicit 'delivered-by:<id>' tag in the row when present, else fall back to first-token; retirement decision itself is unaffected (status=done gate) |
| ticket-tier-pricing-in-golive-flow | S | inbox | brainstorm |  |  | 2026-07-15 | ticket-tier-pricing-in-golive-flow — wire GatheringTierCreated into the organiser create/go-live path so a live gathering can actually sell a ticket (backend event exists, create never sets it); guard the 60s Go Live proof |
| purchase-idempotency-key-idempotency-key-on | S | inbox | brainstorm |  |  | 2026-07-15 | purchase-idempotency-key — idempotency key on _issue_pending_ticket so a double-tapped 3-tap purchase cannot mint two pending tickets |
| dppa-data-subject-rights-rpc-access | S | inbox | brainstorm |  |  | 2026-07-15 | dppa-data-subject-rights-rpc — access/correction/deletion RPCs for Person data under DPPA 2019, reconciling erasure with the append-only event store via tombstone/redaction, not DELETE |
| trust-state-rls-coverage-test-pgtap | S | inbox | brainstorm |  |  | 2026-07-15 | trust-state-rls-coverage-test — pgTAP proving raw trust dimensions are readable by no client role across every trust-os table, enforcing the RLS invariant as a standing test |
| postgis-proximity-discovery-rank-geo-distance | S | inbox | brainstorm |  |  | 2026-07-15 | postgis-proximity-discovery-rank — geo-distance ranking on zero-login discovery via PostGIS so nearest gatherings surface first, without a login wall |
| pg-trgm-gathering-search-typo-tolerant | S | inbox | brainstorm |  |  | 2026-07-15 | pg-trgm-gathering-search — typo-tolerant title/venue discovery search via pg_trgm, matched to the Africa-first low-friction discovery proof |
| outbox-fcm-notification-worker-pgmq-consumer | S | inbox | brainstorm |  |  | 2026-07-15 | outbox-fcm-notification-worker — pgmq consumer draining the Outbox to FCM push, closing the events→notification path per the Supabase-native capability map |
| settlement-vendor-ticket-exclusion-test-pgtap | S | inbox | brainstorm |  |  | 2026-07-15 | settlement-vendor-ticket-exclusion-test — pgTAP asserting any settlement/payout query excludes ticket_type='vendor', turning the settlement-exclude-vendor-tickets counsel HARD into an enforced guard |
| golive-ticket-tier-picker-ui-organiser | F | inbox | brainstorm |  |  | 2026-07-15 | golive-ticket-tier-picker-ui — organiser go-live tier/price picker (frontend face of ticket-tier-pricing-in-golive-flow), staying inside the 60-second Go Live budget |
| reset-path-refinement-supabase-db-reset | S | inbox | discovered |  |  | 2026-07-15 | reset-path refinement: 'supabase db reset' DOES work on this WSL box if you 'docker stop supabase_db_zuka' FIRST (graceful stop → reset recreates the container cleanly, no SIGKILL 'could not kill container' race). Proven during the 2026-07-15 re-baseline (90/90 migrations clean-applied; only snag = the reset is slow on the WSL disk, needs a generous timeout ~600s+, and its built-in seed step loads supabase/seed.sql which is absent — the dev organiser is a separate supabase/dev_seed/seed_dev_organiser.sh). REFINEMENT: make _run_tests' ZUKA_TEST_RESET=1 path 'docker stop' the db container before 'supabase db reset' + bump ZUKA_TEST_RESET_TIMEOUT, so the clean-apply oracle works reliably here instead of relying on _heal after a kill. |
| orchestrator-run-flutter-verify-for-client | S | inbox | brainstorm |  |  | 2026-07-16 | orchestrator-run-flutter-verify-for-client-domains _run_tests only executes pgTAP (supabase/tests/*.sql); a flutter_client session shows pgTAP:NONE and, non-risky+PASS, auto-proceeds WITHOUT running the real gate (flutter analyze + flutter test + mutation-teeth). Add a client-verify phase for task_domain=flutter_client, mirroring the pgTAP net. Found finalizing F007 (analyze caught an unused-import DoD miss the loop PASSed). |
| orchestrator-gate-honor-money-identity-flags | S | inbox | brainstorm |  |  | 2026-07-16 | orchestrator-gate-honor-money-identity-flags _arm_gate HOLDs only on _is_risky (task_domain in payment_rails/trust_os/smart_bucket_qr/schema_change). It IGNORES the touches_money / touches_trust_or_identity frontmatter flags — so a flutter_client session that touches money (F006) or identity (F008) AUTO-PROCEEDS at the gate without the plan-gate/security/legal review CLAUDE.md requires. Fix: risky := _is_risky(domain) OR touches_money OR touches_trust_or_identity. Found authoring F008. |
| add-non-zero-site-floor-to | S | inbox | review-carry |  |  | 2026-07-16 | Add non-zero site floor to check_event_registry.sh (`[ "$insert_count" -gt 0 ] // exit 1`) — closes the RS041-A1 vacuous-pass branch if migrations/ is empty/renamed. Mechanical, do next time the script is touched. |
| zuka-finalize-must-flip-the-delivered | S | inbox | discovered |  |  | 2026-07-16 | zuka finalize must flip the delivered backlog row promoted→done (and cite the delivering $id in its desc) so triage's Cat-1 _retire_cat1 auto-retires it. Today cmd_finalize marks the SESSION DONE in _INDEX but never touches the backlog row's status → every session leaves a stale 'promoted' row that go/auto keeps re-surfacing (found S041–S043; 5 hand-retired in b59d588). Root fix in scripts/zuka/zuka cmd_finalize. |
| mode4-counsel-clearance-live-streaming | ? | inbox | founder |  | mode4-atmosphere-audio-backend | 2026-07-16 | FOUNDER ACTION (not a build session): qualified Ugandan counsel clearance of CONCEPT_Live_Streaming_System §5 — DPPA incl. s.19 cross-border transfer, music copyright/UPRS (communication to the public), UCC licensing. The blocking co-gate ADR-032's acceptance left open; gates both spike rows |
| mode4-atmosphere-audio-backend | S | inbox | founder | mode4-counsel-clearance-live-streaming | mode4-atmosphere-audio-client | 2026-07-16 | Mode-4 atmosphere-audio spike, backend half per ADR-032 (ACCEPTED 2026-07-16): `live-audio` Storage bucket + rolling playlist.m3u8 (window ~10×6s, segments immutable / playlist ~2s edge TTL) + pg_cron cleanup paired with CDN edge purge + `streaming` flag riding the live-Gathering discovery snapshot [CONCEPT_Live_Streaming_System §4] |
| mode4-atmosphere-audio-client | F | inbox | founder | mode4-atmosphere-audio-backend |  | 2026-07-16 | Mode-4 spike, client half per ADR-032: organiser "Open the mic" toggle strictly post-Go-Live (6s mono 48kbps AAC segment recorder + upload retry queue; 60s Go Live proof must not gain a step) + listener HLS mini-bar on Live Now cards (zero-login listening, ~21 MB/hr data label, funnel overlay + listen→ticket metrics). Deps `record`+`just_audio` pinned at build, lockfile committed [CONCEPT §4] |
| adopt-shared-tier-is-open-predicate | S | inbox | review-carry |  |  | 2026-07-16 | adopt shared _tier_is_open predicate in claim_free_ticket (third hand-encoding, Rule-of-Three met per RS044; preserve its distinct count-carrying sold-out message) |
| remove-committed-tmp-s044-build-scratch | S | inbox | review-carry |  |  | 2026-07-16 | remove committed .tmp_s044/ build-scratch files from main + gitignore the pattern (RS044-F2) |
| s-f-pointer-left-stale-after | S | promoted | review-carry |  |  | 2026-07-16 | S/F pointer left stale after headless Phase-2 finalize: NEXT.md/FLUTTER_NEXT.md keep the just-finished session's filled prompt (headless builds skip §6 pointer refresh), so zuka run re-targets a DONE session and burns a build on its premise-check no-op — seen live 2026-07-16 (S045 finalize left NEXT.md stale; S044 needed a hand-restored pointer). Decide owner: _finalize() reset vs orchestrator-side §6 equivalent. |
| vendor-console-context-resolver-rf009-carries | F | promoted | review-carry |  |  | 2026-07-16 | vendor console context resolver (RF009 carries): real vendor-team/presence resolver replacing the F009 stub, MUST include N1 confirm dialog on irreversible DONE->CLOSED (no reopen path exists), N3 toggle-controller re-key hazard once resolver is a refreshable network read, N2 zuka-designer pass on the new pixel surface |
| fix-gotrue-timer-test-flakes | F | inbox | discovered |  |  | 2026-07-16 | 3 pre-existing local test failures on main (free_claim_flow ×1, account_sheet ×2): the tests' dummy SupabaseClient starts GoTrue autoRefresh (10s periodic Timer) → `!timersPending` assertion at teardown; reproduced identically on unmodified ebcec40 (F010 worktree, committed lockfile) — NOT from the motion slice; env-dependent so CI may stay green. Fix: stop/never-start autoRefresh in the test dummy (or fake the client) [motion-slice verify 2026-07-16] |
| coral-see-it-live-cta-ruling | F | inbox | review-carry |  |  | 2026-07-16 | Founder/design ruling: LiveConfirmation's coral OutlinedButton "See it live" (pre-existing, F002 2026-07-07) sits in tension with "coral is never an action" (ZukaButton spec: actions are gold). Defensible as the sanctioned coral live-moment; either ratify the exception in the living doc colour law or restyle the CTA (outline ink/gold) [zuka-designer motion review 2026-07-16] |
| reduce-motion-flag-to-provider-if-spreads | F | inbox | review-carry |  |  | 2026-07-16 | Conditional refactor: `zukaReduceMotion` is a documented global mutated in ZukaApp's builder (needed by static ZukaMotion.d + top-level page builders; tests/goldens set it directly). Promote to a Riverpod provider IF the pattern spreads beyond motion or mid-session OS reduce-motion toggle reactivity is ever needed — not before [zuka-reviewer motion review LOW-1, 2026-07-16] |
| ticket-qr-reveal-t2-settle | F | inbox | brainstorm |  |  | 2026-07-16 | Ticket QR reveal T2 motion (§8): gentle ~400ms scale-fade settle on the QRCard — "the QR arrives". MUST add a `settle` token to ZukaMotion + tokens doc §5 (never a hardcoded duration), static end state under reduce-motion, QR remains full-brightness/scannable from frame 1 [living-doc Motion-as-Information map, spec'd 2026-07-16] |
| statuspill-becomes-live-coral-pulse | F | inbox | brainstorm | outbox-fcm-notification-worker-pgmq-consumer |  | 2026-07-16 | StatusPill *becomes-live* one-shot coral pulse (T2, RESERVED in the motion map): when a visible feed item transitions scheduled→live in place, fire a single coral pulse on its pill — needs a Realtime/live-update path into the feed first (dep is the nearest event-fanout row; adjust if a dedicated feed-Realtime session lands) [living-doc Motion-as-Information map, spec'd 2026-07-16] |
| map-lens-feed-geo-venue-rpcs | S | inbox | brainstorm |  | map-lens-flutter-map-pins | 2026-07-16 | Map lens slice 1 (backend): add venue_lat/venue_lng to discovery_feed + discovery_feed_nearby (ST_X/ST_Y, DROP+recreate, re-assert grants) · venue.created_by_person_id · create_venue/deactivate_venue RPCs (auth-only, REVOKE FROM PUBLIC, Uganda bbox, creator-only deactivate blocked while live/upcoming gatherings) + pgTAP [spec 2026-07-16-mvp-map-lens-design §3.2/§5.2] |
| map-lens-flutter-map-pins | F | inbox | brainstorm | map-lens-feed-geo-venue-rpcs | map-lens-kampala-tile-seed | 2026-07-16 | Map lens slice 2 (client): ADR (flutter_map + Mapbox raster tiles + own ~50MB LRU tile cache, ToS/pricing check) then wire the LensControl Map toggle real — pins from the in-memory feed (colour law, ghosted Signals, null-geo=no pin), FeedItem bottom sheet, Kampala-default zero-permission camera + "use my location" chip, offline/low-data/tile-failure states; Mapbox down never breaks discovery [spec §3/§4] |
| map-lens-kampala-tile-seed | F | inbox | brainstorm | map-lens-flutter-map-pins |  | 2026-07-16 | Map lens slice 3a: one-time Kampala core-tile seed (z11–z14 metro bbox) on first Wi-Fi into the LRU cache — instant map open from disk + whole-city offline; gated on the ADR's Mapbox ToS verdict [spec §2 dec 4] |
| venue-create-pin-drop-golive | F | inbox | brainstorm | map-lens-flutter-map-pins |  | 2026-07-16 | Map lens slice 3b: "My venue isn't here" pin-drop venue creation inline in go-live (reuses the map widget; creates+selects without leaving the flow) + creator deactivation surface; 60s Go Live proof must not regress (reality-checker) + zuka-designer pass [spec §5.1] |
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
<!-- /ZUKA-PROMOTED-LOG -->
