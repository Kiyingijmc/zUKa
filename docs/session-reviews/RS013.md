# ZUKA — Master Engineering Review · R013 → target S013

> **Review R013** · 2026-07-04 · target **S013** (`offline-scanner-security-hardening`)
> Reviewer: Master Engineering Reviewer (Opus 4.8). Read-only on the constitution.
> **Target state at review time: IN-PROGRESS / UNCOMMITTED.** The S013 prompt is
> `status: PLANNED`; its implementation exists in the working tree but is **not
> committed**, there is **no `_INDEX.md` row**, and the §4/§4a/§6 conclusion steps
> are unfilled. This is therefore a **pre-commit review** — the highest-leverage
> moment to audit — of the four migrations + tests below.

---

## ⚠ POST-REVIEW UPDATE (2026-07-04, after the security-gate "PIN-first" reorder) — verdict downgraded to FAIL / more-work

After the initial review, the session's `zuka-security` gate caught S013-F1 (the
check-in door-DoS) and the fix applied was to **reorder all three RPCs to
"PIN-first"**: verify the PIN *before* the throttle, and on a **correct** PIN
return immediately, so the throttle asserts **only on the wrong-PIN branch**
(`20260704100002_pin_hardening_functions.sql` — check_in `:200–217`, download
`:321–339`, sync `:409–415`). This **re-opens the vulnerability S013 exists to
close** on the two authority endpoints. New finding **S013-F0 (CRITICAL)** below
supersedes the availability framing of S013-F1. **Do not commit as-is.**

### S013-F0 · CRITICAL · lens C/B/F · CONFIRMED — PIN-first defeats brute-force protection on the manifest-authority endpoints; R006-F1 / R012-F2 remain OPEN
- **The invariant:** a PIN throttle bounds brute-force **only** by refusing to
  *evaluate* a guess once locked. If a correct PIN always bypasses the lock, every
  guess is still evaluated and the winning guess still lands — the throttle cannot
  slow the search. Brute-force protection ⟺ refusing evaluation while locked; you
  cannot reorder your way out of that.
- **Where (download):** `…100002:324–331` — `IF crypt(p_operator_pin,v_pin_hash)=v_pin_hash THEN RETURN QUERY SELECT … ticket_hashes …; RETURN; END IF;` returns the **full `ticket_hashes[]` authority set** on a correct PIN *before* `_pin_throttle_assert` (which is at `:337`, on the wrong-PIN branch only). Sync mirrors it (`:411–415`).
- **Failure scenario:** attacker calls `download_scanner_manifest(session_id, guess)` iterating the 10⁶ PIN space. Each call runs `crypt()`; wrong guesses return empty (then ZK423 after 5), but the attacker keeps sending — nothing throttles the *rate* or prevents the *winning* guess. On the correct guess they receive the entire gathering's `ticket_hashes[]` (the offline authority set). **Time-to-crack is identical to having no throttle.** The control is cosmetic.
- **The test canonizes the hole:** `s013_offline_scanner_hardening.sql:198–201` asserts *"correct PIN still downloads the manifest despite the lockout"* and fails if it doesn't. So the suite is green **because** the brute-force guard is defeated, not despite it. (The `s012` [17] header comment `:` still claims "even a correct PIN is locked out … Closes R006-F1/R012-F2" — now **stale/contradictory** with the shipped code; whatever its executable block asserts, the download code + s013[3] are decisive.)
- **Root cause — the gate over-corrected:** the DoS (S013-F1) was **only real on `check_in`** (public `gathering_id` key). `download`/`sync` are **session-keyed**, and the `session_id` is a 122-bit UUID never exposed to `anon` (real-key-only returns empty + no telemetry for unknown sessions), so an attacker **cannot trigger a lockout there without already holding the operator's session handle** — i.e. those two endpoints never had the DoS problem and are exactly the ones that needed real brute-force protection. Applying PIN-first uniformly traded away the primary objective to fix a secondary concern that didn't exist on those endpoints.
- **Fix — per-RPC split (not a uniform reorder):**
  - **`download_scanner_manifest` + `sync_offline_scans`:** revert to
    **throttle-before-auth** — `_pin_throttle_assert(session_id, 5, '10min')`
    **before** the `crypt()` comparison, so a locked session refuses *all*
    evaluation for the window (real protection over `ticket_hashes[]`). Negligible
    DoS surface (session-keyed, not anon-reachable). This restores R006-F1/R012-F2.
  - **`check_in_ticket`:** keep **PIN-first** (public `gathering_id` key → the DoS
    is real; brute-force prize is low — success only checks in one already-held
    token). The gate's instinct was right *here*; the error was generalizing it.
  - Update `s013[3]/[4]` and `s012[17]` to assert the **correct** property on the
    authority endpoints: after N wrong, a correct PIN is **also** refused (ZK423)
    for the window (proving evaluation is actually halted), and a **separate**
    check_in test proves correct-PIN entry is never gated (the anti-DoS property
    belongs to check_in only).
- **needs-ADR?** No — within existing ADRs; it is a correctness fix to the throttle placement.

**Revised verdict (at reorder): FAIL (more work).** The DoS fix on `check_in` is
correct and should stay; but as shipped, S013 does not close its own primary
objective. One targeted change (throttle-before-auth on the two session-keyed
endpoints + test updates) resolves it.

### ✅ S013-F0 RESOLVED (2026-07-04, re-verified against code + tests) — per-RPC split applied
The founder applied exactly the prescribed per-RPC split; R013 re-audited the
final code and tests directly (not on assertion):
- **`download` `:340`→`:344`** and **`sync` `:428`→`:430`**: `_pin_throttle_assert`
  now runs **before** the `crypt()` compare → a locked session refuses **every**
  guess, including the winning one. Real brute-force bound over `ticket_hashes[]`;
  negligible DoS surface (session-keyed, anon-unreachable via real-key-only).
- **`check_in` `:218`→`:227`**: crypt-first retained → correct PIN never gated
  (S013-F1 door-DoS stays fixed; public `gathering_id` key, low brute-force prize).
- **Tests assert the substantive property:** `s013[3]` + `s012[17]:628` fail unless
  the **correct** PIN is *also* refused (ZK423) after N wrong on the authority
  endpoints ("correct PIN EVALUATED during lockout — brute-force guard defeated");
  `s013[1]` proves the door still admits correct PINs during a wrong-burst.
- **Result:** R006-F1 / R012-F2 (the chain's #1 open item) is now **genuinely
  closed** — the throttle is load-bearing, not cosmetic.

**Final R013 verdict: PASS WITH CONCERNS** (concerns are the LOW/ADVISORY
carry-forwards below — none blocking). All three subagent gates ran with recorded
verdicts (closes S013-F2's gate-evidence gap). Standing non-blocking carry-forward
for S014: `scanner_pin_attempt` prune (F4), deny-by-empty `check_in` client
contract in the design doc (F5), and the **pre-existing s004/s005 red suites**
(S011 `ends_at`/`create_gathering` drift — unrelated to S013, but HEAD's
non-regression has an asterisk until fixed).

---

## Provenance / artifacts audited
- Prompt: `docs/sessions/archive/S013-2026-07-04-offline-scanner-security-hardening.md`
- Uncommitted implementation (working tree):
  - `supabase/migrations/20260704100000_pin_throttle_primitive.sql` (table + shared throttle helpers)
  - `supabase/migrations/20260704100001_offline_scan_log_fp.sql` (drop raw token, add fp)
  - `supabase/migrations/20260704100002_pin_hardening_functions.sql` (throttle on 3 RPCs + clamp + fp + bcrypt cost)
  - `supabase/tests/s013_offline_scanner_hardening.sql` (11 hard-fail assertions)
  - modified `supabase/tests/s006_scanner_checkin.sql` (F3 back-port), `supabase/tests/s012_offline_scanner_foundation.sql` (abuse-test [17] flip)
- Prior review consumed: `docs/session-reviews/S012_review.md` (F1–F4, W-S012-1/-2/-3). **Not** ADR-026 (out of S013 scope; R007 cruft).

---

## Executive verdict

> **FINAL (post-fix, committed `aa4dd5f`): PASS WITH CONCERNS.** This section and
> the two S013-F1 findings below capture the review *as it unfolded* (initial
> source-review → the CRITICAL S013-F0 caught after the security-gate's PIN-first
> reorder → the per-RPC-split remediation). The narrative is preserved as the audit
> trail; the binding outcome is the **✅ S013-F0 RESOLVED** block in the POST-REVIEW
> UPDATE above. R006-F1 / R012-F2 is genuinely closed.

**Constitutional conformance: PASS.** **Engineering: PASS WITH CONCERNS.**

S013 is a strong, disciplined hardening. It closes the chain's #1 open security
item (R006-F1 → R012-F2, the un-metered PIN over the full `ticket_hashes[]`
authority) and pays down F1 (scanned_at clamp), F3 (s006 hard-fail), and F4
(fp-at-rest) — exactly the scope the prompt set, no creep. ADR-023 (frozen fp),
ADR-014 (throttle auto-clears, never revokes), and ADR-015 (append-only) are all
honoured; the known INSERT-then-RAISE trap (#3) was not just avoided but is the
*load-bearing rationale* for the deny-by-empty contract. Tests are genuinely
hard-fail.

**The single most important thing to do next:** before committing, **run the
`zuka-security` gate** (routing: `smart_bucket_qr → guard → zuka-security` — it is
mandatory for this domain and there is no evidence it ran) and **decide the
`check_in_ticket` throttle blast-radius** (S013-F1 below). The throttle is keyed
on the *public* `gathering_id` and asserts before PIN verification, so any holder
of one live ISSUED token can lock the entire gathering's **online** check-in into
rolling 10-minute ZK423 windows. It is MEDIUM (offline manifest scanning is the
designed fallback and it auto-clears), but it is a self-inflicted door-DoS the
build's own threat note did not consider, and its own test [1] canonizes it.

---

## Findings register (most-severe first)

### S013-F1 · MEDIUM · lens C/I/B · CONFIRMED — `check_in_ticket` throttle keyed on public `gathering_id` + assert-before-verify = whole-gathering online-door DoS
- **Where:** `20260704100002_pin_hardening_functions.sql:184` (`PERFORM public._pin_throttle_assert(v_gathering_id, 10, interval '10 minutes')`) runs **before** the PIN lookup at `:186–192`; wrong PIN records a failure keyed on `v_gathering_id` at `:198`. Canonized by `s013_offline_scanner_hardening.sql:99–117` (test [1]: "10 wrong denied, the 11th — even the CORRECT PIN — raises ZK423").
- **Why it's real:** the throttle key for check-in is `gathering_id`, which is **public** (it is in the discovery feed). Reaching the throttle only requires a live ISSUED `qr_token` — which any attendee holds for their own, un-checked-in ticket (a wrong PIN never consumes it, so it is reusable indefinitely). A throttle "with teeth" *must* block evaluation during lockout (else a lucky correct guess during the window still wins), so blocking the legitimate operator's correct PIN is inherent — but the **blast radius** is the defect: one key covers **all gates and all operators** of the gathering, not one device.
- **Failure scenario:** attacker buys 1 ticket for gathering G, then calls `check_in_ticket(own_token, '000000')` 10×/10 min → every subsequent `check_in_ticket` for G (including the door operator's correct PIN) raises ZK423 for the window; repeat ≈1 req/min for a sustained online-door outage. Contrast `download_scanner_manifest`/`sync_offline_scans`, which key on the **session_id** (a 122-bit UUID never exposed to `anon`) — correctly session-scoped blast radius, not exploitable by `anon`.
- **Mitigants already in place:** (a) offline manifest scanning does **not** call `check_in_ticket` per scan, so an operator who pre-downloaded the manifest keeps admitting offline — the designed Africa-first resilience caps severity at MEDIUM; (b) auto-clears in ≤ window; (c) the operator PIN is app-stored and sent per call (not human-typed per scan), so *accidental* self-lockout is unlikely — this is an adversarial finding, not a usability one.
- **Fix options (founder decision — none is a redesign):**
  1. **Raise check-in N** substantially (e.g. 60–120 / 10 min) and document the brute-force math: a 6-digit PIN is only reached behind a live 122-bit token, so a high N still bounds guessing while widening the DoS cost. Cheapest.
  2. **Phase-3 alignment (recommended, deferred):** when Offline Phase 3 adds `gate_id`/operator binding (explicitly out of S013 scope, §2), re-key the check-in throttle on `(gathering_id, gate_id)` or the resolved operator session so the blast radius drops to one device. The per-gate key becomes available exactly when that phase lands — record it as the throttle's Phase-3 follow-up.
  3. Accept as-is with the risk documented, relying on offline fallback. Acceptable for MVP if (1) is applied.
- **needs-ADR?** No. Tuning/scoping within existing ADRs.

### S013-F2 · MEDIUM · lens H/E · CONFIRMED — session not concluded: gates unevidenced, uncommitted, `_INDEX`/checklists unfilled
- **Where:** working tree has the implementation but `git log` shows **no S013 commit**; `_INDEX.md` has **no S013 row**; the prompt is still `status: PLANNED`; §4/§4a checklists and the §6 archive finalization are not done.
- **Why it matters:** S013's own §4a **"Gates ran"** box requires naming `zuka-security` (leads — smart_bucket_qr guard), `zuka-backend`, and `zuka-tester` with verdicts (the R009 lesson: no silent gate skip). There is no artifact evidence any subagent gate ran. This is precisely the surface where the `zuka-security` guard exists — and S013-F1 is the kind of anon-abuse/DoS posture finding that gate is meant to catch (it did not, because there is no evidence it ran). Do not let S013 reach `DONE` until the gates run and the archive/index are finalized per §6.
- **Fix:** run `zuka-security` (mandatory) + `zuka-tester` before commit; record each verdict in the archived §4a; then commit forward-only, add the `_INDEX.md` row, flip the prompt to `DONE`. **Do not** let the commit sweep in the stray `docs/architecture/ADR-026.md` (R007's settlement ADR, unrelated) or the `*.tmp.*` test scratch files.
- **needs-ADR?** No (process).

### S013-F3 · LOW · lens F · CONFIRMED — single-transaction harness cannot prove the *cross-transaction* commit-accumulation the design depends on
- **Where:** `s013_offline_scanner_hardening.sql:49/488` wraps the whole suite in one `BEGIN … ROLLBACK`. The throttle's entire rationale (migration `…100000` header, "rollback-trap constraint") is that each PostgREST call is a **separate committed transaction**, so a wrong-PIN failure row must *commit* to accumulate. In the test, all `_pin_throttle_note_failure` inserts are uncommitted-but-same-session-visible, so the windowed COUNT accumulates regardless of commit durability — the test would pass even if production commits were broken.
- **Why it's only LOW:** a regression that reverted the wrong-PIN path to `RAISE` *would* still fail the suite (the raise aborts the DO block). So it is not vacuous; it just does not directly exercise the cross-txn durability property. This is an inherent limitation of the pgTAP single-tx pattern, chain-wide.
- **Fix (optional):** add a comment on test [1]/[3]/[4] stating the assumption, or (stronger) a dblink/second-connection probe proving accumulation survives COMMIT. Not required for MVP.

### S013-F4 · LOW/ADVISORY · lens C/D · CONFIRMED — `scanner_pin_attempt` has no prune schedule
- **Where:** `20260704100000_pin_throttle_primitive.sql:55–63`. The header notes the table "CAN be pruned by a future pg_cron sweep," but none is scheduled. Every recorded wrong attempt is a permanent row.
- **Impact:** storage-growth only — the windowed COUNT is indexed on `(throttle_key, attempted_at)` and reads only recent rows, so query cost does **not** grow. Under sustained brute-force/DoS the table grows unbounded until a manual/scheduled prune.
- **Fix:** add a `pg_cron` prune (mirror the S009 `expire_pending_tickets` pattern) deleting rows older than the max window — a natural S014 chore. **needs-ADR?** No.

### S013-F5 · ADVISORY · lens G/B — `check_in_ticket` deny-by-empty is a new client contract; document it beyond code comments
- **Where:** `20260704100002_…:194–200` — S013 changes wrong-PIN from `RAISE insufficient_privilege` (S012 `20260703100000_qr_token_rotation.sql:274`) to an **empty result**. s006 [5]/[6] were updated consistently.
- **Why note it:** an empty return is a *silent* denial. The future Flutter scanner must treat "empty result to a check-in call" as **denied/locked**, not "no-op." Today this lives only in migration comments. Capture it in the design living-doc / Scanner Pro concept so the client build cannot miss it. (`sync_offline_scans` documents its return contract inline at `:330–337`; check-in deserves the same visibility.)

### S013-F6 · ADVISORY · lens B — offline DUPLICATE vs ALREADY_IN disambiguation is gathering-wide, not session-scoped
- **Where:** `20260704100002_…:529–536` — the DUPLICATE branch matches `offline_scan_log` on `qr_token_fp = v_fp AND server_result='CONFIRMED'` **without** scoping to the current `p_session_id`. A token first admitted **offline by another scanner** therefore reads as DUPLICATE (not ALREADY_IN) to a second syncing session, contradicting the inline comment ("our own prior offline confirm ⇒ DUPLICATE").
- **Impact:** labeling only — both outcomes are non-admitting and safe; it affects organiser reconciliation reporting, not admission or security. Note for a future reconciliation-view pass; not a defect to fix now.

---

## Constitutional & known-trap checklist (verified)
- **ADR-023 (frozen fp):** PRESERVED. `encode(digest(<uuid>::text,'sha256'),'hex')` at all three sites; UUID→text is canonical lowercase; test [9] proves generate == check_in == sync agreement. ✔
- **ADR-014 (revocation is human):** HONOURED. Lockout is pure `COUNT(window) >= N`; no `is_active`/state mutation; auto-clears (test [2]). Explicitly a throttle, not a revoke. ✔
- **ADR-015 (append-only):** telemetry goes to a **separate prunable** `scanner_pin_attempt` table, deliberately *not* the Event Store; lockout signals never mutate events. ✔
- **Trap #1 (auto-EXECUTE grant):** helpers `REVOKE`d from PUBLIC/anon/authenticated (`…100000:141–142`); `scanner_pin_attempt` FORCE RLS + REVOKE + no policy = default-deny. ✔
- **Trap #2 (current_user in DEFINER):** `create_scanner_session` uses `auth.uid()`. ✔
- **Trap #3 (INSERT-then-RAISE):** the *reason* the wrong-PIN path returns empty instead of raising — internalized correctly. ✔
- **Trap #4 (RETURNS TABLE ambiguity):** locals are `v_`-prefixed; OUT columns assigned positionally. ✔
- **Trap #5 (forward-only):** all `CREATE OR REPLACE` / `ALTER … IF EXISTS`; migration timestamps advance past S012. ✔
- **Trap #6 (NOTICE-only tests):** s013 suite hard-fails; s006 core assertions ([2c]/[3]/[5]/[6]) converted NOTICE→EXCEPTION; s012 [17] flipped to hard-fail. ✔ (Residual: s006 still 54 NOTICE / 6 EXCEPTION for *out-of-scope* assertions — chain-wide R005-F1 debt, not this session's.)
- **Money posture / DPPA:** N/A (touches_money=false); no new PII at rest — F4 fp replaces the raw token. ✔

---

## Prompt-hardening (lens G)
The S013 prompt is **strong as written** — tight single-surface scope, explicit
out-of-scope list, ADR-023/014 called out, testable DoD with the §4a standing
guards. Two small tightenings for the *next* prompt of this shape:
1. **Threat-symmetry line.** The prompt reasoned about throttle *looseness for
   availability* but not the *adversarial lockout* of a shared key. Add to §3:
   *"When choosing a throttle key, state its blast radius — who else is denied
   when this key locks — and prefer the narrowest key the call can resolve."*
   This would have surfaced S013-F1 at design time.
2. **Gate-evidence as a hard commit-blocker.** §4a already lists "Gates ran," but
   S013 stopped at implementation with no gate evidence. Reinforce §5/§6: *"Do not
   commit a `smart_bucket_qr`/`trust` session until the `zuka-security` gate has
   run and its verdict is recorded in §4a."*

## Tooling / agent / skill / framework optimization (lens H)
- **Right primitive, built once (positive):** S013 generalized the S010
  advisory-lock + windowed-COUNT pattern into a single shared throttle applied to
  all three RPCs — exactly R012's top optimization. Good reuse, not copy-paste.
- **Gap:** no evidence the routing-table gates ran (S013-F2). For
  `smart_bucket_qr` the lead gate is `zuka-security` (guard) with `zuka-backend`
  (build) and `zuka-tester` (verification). Running `zuka-security` pre-commit is
  the top adoptable action — it targets exactly S013-F1's anon-DoS class.
- **Framework fit:** a hardening task on a locked surface is SOLVE/PACT-shaped
  (constrained problem + adversarial debug); the plan-gate discipline the prompt
  required was appropriate for `touches_trust_or_identity`.

## Innovation register (lens J)
- **Harden-now:** S013-F1 fix option 1 (raise check-in N + document math);
  S013-F2 (run gates, finalize archive/index) — both before commit.
- **Innovate-when-ready (DRL-neutral, Phase-3-gated):** re-key the check-in
  throttle on `(gathering_id, gate_id)`/operator once **Offline Phase 3** adds gate
  binding — narrows the door-DoS blast radius to one device. Belongs in the
  **Scanner Pro** concept (its owning doc), not a new concept.
- **Follow-up chore (S014 candidate):** `pg_cron` prune for `scanner_pin_attempt`
  (S013-F4), alongside the still-open **payments/discovery consolidation**
  (`tx_ref` index R007-F2, anon discovery-feed caps R004-F4/R008-F1).

## Durable docs authored
- Extended `docs/concepts/CONCEPT_Scanner_Pro_Capability_Model.md` with a
  **"PIN-attempt throttle — key blast-radius & Phase-3 per-gate key"** subsection
  (provenance R013/S013). Reused the owning concept per concepts-README rules
  rather than spawning a redundant doc. No new concept created.

## Coverage statement (lenses A–J)
A ✔ (constitutional PASS) · B ✔ (F1/F3/F6) · C ✔ (F1/F4/F5) · D ✔ (Supabase-native, forward-only; F4 prune) · E ✔ (no creep; F2 conclusion incomplete) · F ✔ (F3; hard-fail confirmed) · G ✔ (prompt strong; 2 tightenings) · H ✔ (F2 gate gap) · I ✔ (F1 door availability; offline fallback intact) · J ✔ (register above).

## Review-debt reconciliation
Debt was **CLEAR through S012** (R001–R012 all DONE). S013 is the current
in-progress session and the correct next target; it appeared in the naive DONE
grep only as a false positive (the S012 index row's text mentions "→ S013"). No
gap skipped. **Remaining debt after S013: none** — but S013 itself is not yet
`DONE`; R013 is a pre-commit review and should be re-confirmed (or S013 re-audited
on its committed form) once S013 concludes per §6.

## Candidate build session
- **S014 (options, founder picks):** (a) apply S013-F1 fix + `scanner_pin_attempt`
  prune (small hardening close-out); (b) **Vendor Session B**; (c)
  **payments/discovery consolidation** (`tx_ref` index + anon-feed caps). No build
  started here.
