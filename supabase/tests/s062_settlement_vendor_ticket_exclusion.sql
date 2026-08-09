-- =====================================================================
-- S067 (settlement-vendor-ticket-exclusion-test-pgtap) — verification suite
-- =====================================================================
-- Target: local Supabase Postgres
--   postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Authored by: Session S067 (settlement-vendor-ticket-exclusion-test-pgtap).
-- Suite number: s062 is the next free file number (s061 is the current
--   high-water mark on disk; the file counter has long decoupled from the
--   S-number — resolve provenance only via README.md's mapping table, RS029-F5).
-- Convention: the repo uses NO real `pgtap` extension. Every suite is a single
--   `\set ON_ERROR_STOP on` + `BEGIN … ROLLBACK` transaction whose assertions
--   ENFORCE via `RAISE EXCEPTION '[FAIL] …'` (aborts non-zero); `[PASS]` lines
--   are informational NOTICEs. This suite follows that convention.
--
-- ---------------------------------------------------------------------
-- WHAT THIS GUARDS — ADR-026 Decision §5 (the binding money-posture invariant)
-- ---------------------------------------------------------------------
-- ADR-026 §5 names THIS guard by slug as a binding invariant AND a required
-- pre-build gate for the future organiser settlement/payout build (Vol 14 Ch 13).
-- Today that invariant lives in PROSE only (S020 finding → codified S042), because
-- no settlement/payout code touching `ticket` exists yet (ADR-026 §2 gates paid
-- settlement on counsel sign-off + organiser subaccount onboarding). This suite
-- turns the prose into a HARD-FAILING trip-wire that is meaningfully green now and
-- trips the instant future settlement code violates it.
--
-- VERBATIM — ADR-026 Decision §5, docs/architecture/ADR-026.md:147-152:
--   "5 · BINDING INVARIANT — settlement MUST exclude `ticket_type='vendor'`.
--    > ⚠️ Any settlement/payout query, function, or view MUST filter out
--    > `ticket.ticket_type = 'vendor'` rows. No organiser settlement, payout split,
--    > revenue reconciliation, or `TicketRevenueSettled` emission may ever include a
--    > vendor-credential ticket. This is not a style preference — it is a
--    > constitutional money-posture invariant, on the same footing as Decision §1."
--
-- VERBATIM — ADR-026 "REQUIRED PRE-BUILD GATE", docs/architecture/ADR-026.md:270-276:
--   "[ ] REQUIRED PRE-BUILD GATE — vendor-ticket exclusion (Decision §5). No
--    organiser settlement/payout implementation (Vol 14 Ch 13) may land until it
--    excludes `ticket_type='vendor'` rows from every settlement path AND
--    ships the `settlement-vendor-ticket-exclusion-test-pgtap` guard proving it.
--    Vendor credential fees are ZUKA's B2B revenue, not organiser ticket revenue
--    (S020 zuka-legal finding); settling them to an organiser is aggregator
--    routing. This is a hard gate, not a checklist courtesy."
--
-- WHY vendor tickets ride the same rail: vendor credential fees are carried as
--   `ticket_type='vendor'` rows on the SAME `public.ticket` table as organiser
--   ticket sales (S019, admitted into `ticket_ticket_type_check`). A vendor fee is
--   ZUKA's own B2B revenue, settled to ZUKA directly — NOT organiser ticket
--   revenue. A settlement query that swept up `ticket_type='vendor'` rows would
--   route ZUKA's own income to a third-party organiser: exactly the payment-
--   aggregator posture CLAUDE.md forbids and the NPS Act 2020 regulates.
--
-- Provenance chain (cite these, do not delete):
--   · Origin  — S020 zuka-legal HARD finding, "NON-AGGREGATOR POSTURE" bullet:
--               docs/sessions/archive/S020-2026-07-05-vendor-organiser-setup.md:407
--               (ADR-026 cites it as :406).
--   · Codified — ADR-026 Decision §5 + pre-build gate (this file's subject).
--   · Session  — S042 (settlement-exclude-vendor-tickets):
--               docs/sessions/archive/S042-2026-07-16-settlement-exclude-vendor-tickets.md
--   · Review   — docs/session-reviews/RS042.md
--   · Twin     — the COLLECTION-side mirror (charge-step, not payout) is a SEPARATE
--               backlog item, `collection-vendor-fee-exclusion-test-collection`
--               (ADR-026-COLLECTION-ADDENDUM-S065 / RS065-F1). OUT of scope here;
--               this suite guards the PAYOUT side only.
--
-- ---------------------------------------------------------------------
-- HOW THIS SUITE WORKS (Parts A / B / C + self-contained teeth)
-- ---------------------------------------------------------------------
-- A temp view `_s067_settlement_ticket_objects` is the single detector, so Parts
-- A/B and the teeth all exercise the SAME logic (no drift between them). It
-- enumerates every public function AND procedure (pg_proc, prokind IN ('f','p') —
-- RS067-F2) and every view/matview whose definition references the `ticket` table
-- (matched `\m(public\.)?ticket\M`, so a search_path-relying `FROM ticket` is caught
-- symmetrically with the view branch — RS067-F3), and computes three flags:
--   · is_settlement_shaped — name matches the payout vocabulary
--     `settl|payout|reconcil|disburse|remit|split|revenue` (RS067-F1 broadened the
--     original `settl|payout|reconcil` with organiser-payout synonyms), OR the body
--     aggregates the ticket money column (an aggregate over a WORD-BOUNDED
--     `price_ugx` — ticket's only money column; the `\mprice_ugx\M` boundary is
--     deliberate so `unit_price_ugx` in place_vendor_order's menu-line SUM is NOT
--     a false positive, confirmed at build time).
--   · references_ticket_money — a SOFT signal: the body reads bare `price_ugx` at
--     all (not only under an aggregate). NOT a hard offender; it drives Part B's
--     residual-coverage disclosure so a row-wise/oddly-named future payout that
--     escapes both hard signals is still surfaced for hand-verification (RS067-F1).
--   · has_vendor_exclusion — body contains `ticket_type <> 'vendor'` /
--     `!= 'vendor'` / `ticket_type NOT IN (… 'vendor' …)`.
--
-- COVERAGE BOUNDARY — this guard is NECESSARY-BUT-NOT-SUFFICIENT (RS067-F1/F2). It
-- is a static heuristic over IN-DB SQL functions/procedures/views only. It does NOT
-- claim to catch every settlement shape: (a) a payout that is BOTH row-wise (no
-- price_ugx aggregate) AND named outside the vocabulary above escapes the hard
-- signals — Part B's [INFO] pool exists to surface that residual risk; (b) a
-- settlement path implemented as a Deno/TypeScript EDGE FUNCTION querying `ticket`
-- via the client is entirely outside any in-DB guard and needs its own (Deno) test —
-- consistent with the planned collection-side split (RS065-F1). Therefore the Vol 14
-- Ch 13 settlement build MUST hand-verify the `ticket_type <> 'vendor'` exclusion on
-- every payout path regardless of a green suite — do not treat this as a complete gate.
--
--   [1] Part A — TRIP-WIRE: assert NO settlement-shaped object touching `ticket`
--       lacks the vendor exclusion. This is the guard that trips on future code.
--   [2] Part B — PREMISE (armed, not vacuous): assert (a) >0 objects reference
--       `ticket` (the introspection sees REAL definitions, not nothing) and
--       (b) the settlement-shaped set is EXACTLY the acknowledged set declared
--       in that block. RELAXED from "exactly 0" in S093 Task 4 fix round 1 —
--       a purchase-path object (the exposure-cap gross backstop) now aggregates
--       ticket.price_ugx, and the shaped classifier cannot tell that from a
--       payout. Still documents ADR-026 §2 rather than assuming it: anything
--       shaped-and-unacknowledged trips, a rotted acknowledgement trips, and
--       nothing settlement-NAMED may be acknowledged at all.
--   [3] Part C — REGRESSION PIN: assert `settle_commission_debt` (ZUKA's only real
--       "settlement"-named function) does NOT reference `public.ticket`. Locks in
--       the confirmed fact so a future edit adding a ticket join is forced through
--       Part A's exclusion guard.
--   [4] TEETH (self-contained, rolled back): create a fake settlement-shaped
--       function joining `ticket` WITHOUT an exclusion (and a clean twin WITH one),
--       re-run the detector, and assert the bad one is flagged an offender while
--       the good one is cleared. Proves the guard actually bites. (An external
--       before/after teeth run is also recorded in the S067 session file.)
--   [5] TEETH FOR THE RELAXATION (S093 Task 4 fix round 1): re-run [1]'s and
--       [2]'s asserts VERBATIM against two live unacknowledged fakes — one a
--       genuine ADR-026 §5 violation, one fully compliant — and prove both
--       asserts still act. A relaxation that made [2] blind would pass [4] and
--       fail here.
--
-- CLEANUP: one ROLLBACK transaction; the temp view + teeth functions vanish with it.
-- =====================================================================

\set ON_ERROR_STOP on

BEGIN;

SET search_path = public, extensions;

-- ---------------------------------------------------------------------
-- The single detector (temp view — re-evaluated on every query, so the teeth
-- functions created later in [4] appear in it automatically). Rolled back at end.
-- ---------------------------------------------------------------------
CREATE TEMP VIEW _s067_settlement_ticket_objects AS
WITH objs AS (
    -- public functions AND procedures whose definition references the ticket table.
    -- RS067-F2: prokind IN ('f','p') — a settlement batch shipped as a PROCEDURE
    --   (invoked via CALL — a plausible periodic-payout shape) is now enumerated too;
    --   pg_get_functiondef exposes a procedure body just as it does a function's.
    --   (Aggregate/window kinds 'a'/'w' are deliberately excluded — pg_get_functiondef
    --   errors on them, and neither is a settlement shape.)
    -- RS067-F3: match `\m(public\.)?ticket\M`, not the schema-qualified form only.
    --   pg_get_functiondef returns a SQL function body VERBATIM (unlike pg_get_viewdef,
    --   which Postgres always schema-qualifies), so a settlement fn written `FROM ticket`
    --   on a relying search_path would have escaped the qualified-only match while the
    --   view branch (below) caught the equivalent unqualified reference. There is no bare
    --   `ticket` COLUMN, so accepting the unqualified table form risks no spurious match.
    SELECT 'function'::text AS objtype,
           p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' AS objname,
           p.proname AS rawname,
           pg_get_functiondef(p.oid) AS objdef
      FROM pg_proc p
      JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public'
       AND p.prokind IN ('f','p')
       AND pg_get_functiondef(p.oid) ~* '\m(public\.)?ticket\M'
    UNION ALL
    -- public views referencing the ticket table
    SELECT 'view', v.viewname, v.viewname,
           pg_get_viewdef(format('%I.%I', v.schemaname, v.viewname)::regclass, true)
      FROM pg_views v
     WHERE v.schemaname = 'public'
       AND v.definition ~* '\mticket\M'
    UNION ALL
    -- public materialized views referencing the ticket table
    SELECT 'matview', m.matviewname, m.matviewname,
           pg_get_viewdef(format('%I.%I', m.schemaname, m.matviewname)::regclass, true)
      FROM pg_matviews m
     WHERE m.schemaname = 'public'
       AND m.definition ~* '\mticket\M'
)
SELECT objtype,
       objname,
       objdef,
       -- RS067-F1: broaden the NAME signal beyond settl|payout|reconcil to the
       --   organiser-payout synonyms disburse|remit|split|revenue, so an oddly-named
       --   settlement fn (e.g. disburse_gathering_revenue, split_ticket_proceeds) is
       --   caught by name even when it computes leg amounts ROW-WISE with no aggregate
       --   over price_ugx. (`settled` is already covered by `settl`.) Verified at build
       --   time: the only existing name match is settle_commission_debt, which does NOT
       --   reference public.ticket (Part C), so it never enters this pool — the broaden
       --   adds zero settlement-shaped objects today and keeps Part B's premise green.
       ( rawname ~* '(settl|payout|reconcil|disburse|remit|split|revenue)'
         OR objdef ~* '(sum|count|total|avg)\s*\(\s*(distinct\s+)?[a-z0-9_."() ]*\mprice_ugx\M'
       ) AS is_settlement_shaped,
       -- RS067-F1 SOFT "needs-review" signal: any object that reads the ticket money
       --   column at all — bare `price_ugx`, not only under an aggregate. This is NOT a
       --   hard offender (making it one would flag ~18 legitimate purchase/issue/claim
       --   paths and falsely trip Part B's "0 settlement-shaped today" premise). Its job
       --   is to let Part B SURFACE the residual-coverage pool where a row-wise AND
       --   oddly-named future payout could still hide from the two hard signals above.
       ( objdef ~* '\mprice_ugx\M' ) AS references_ticket_money,
       ( objdef ~* 'ticket_type\s*(<>|!=)\s*''vendor'''
         OR objdef ~* 'ticket_type\s+not\s+in\s*\([^)]*''vendor''' ) AS has_vendor_exclusion
  FROM objs;

-- =========================================================================
-- [1] PART A — TRIP-WIRE. Every settlement/payout-shaped object touching
--     public.ticket MUST carry a vendor exclusion. Offenders abort the suite,
--     named. Today there are zero candidates (see [2]) so this passes trivially —
--     it is the guard that trips the instant real settlement code lands unguarded.
-- =========================================================================
DO $$
DECLARE r RECORD; v_offenders TEXT := ''; v_candidates INT := 0;
BEGIN
    FOR r IN
        SELECT objtype, objname
          FROM _s067_settlement_ticket_objects
         WHERE is_settlement_shaped
         ORDER BY objname
    LOOP
        v_candidates := v_candidates + 1;
    END LOOP;

    FOR r IN
        SELECT objtype, objname
          FROM _s067_settlement_ticket_objects
         WHERE is_settlement_shaped
           AND NOT has_vendor_exclusion
         ORDER BY objname
    LOOP
        v_offenders := v_offenders || format('%s %s; ', r.objtype, r.objname);
    END LOOP;

    IF v_offenders <> '' THEN
        RAISE EXCEPTION '[FAIL][1] settlement/payout object(s) touch public.ticket WITHOUT a vendor exclusion (ADR-026 Decision §5 — ticket_type <> ''vendor''): % — vendor credential fees are ZUKA B2B revenue; settling them to an organiser is aggregator routing. Add the exclusion to every settlement path.', v_offenders;
    END IF;

    RAISE NOTICE '[PASS][1] trip-wire armed: every settlement/payout-shaped object touching public.ticket carries a vendor exclusion (% candidate(s) checked)', v_candidates;
END $$;

-- =========================================================================
-- [2] PART B — PREMISE (armed, not vacuous). The trip-wire in [1] is only
--     meaningful if it is parsing REAL definitions. Assert (a) the ticket-
--     referencing pool is non-empty, and (b) the set of settlement-shaped
--     objects is EXACTLY the acknowledged set below — no more, no less.
--
--     RELAXED, S093 Task 4 fix round 1. This assert used to demand
--     `v_shaped = 0`, and it named its own remedy for the day that stopped
--     being true. That day arrived — but NOT because settlement landed.
--     ADR-026 §2's real premise still holds: there is still no organiser
--     settlement/payout implementation (Vol 14 Ch 13 is still gated on
--     counsel sign-off + subaccount onboarding). What changed is that a
--     PURCHASE-path object started aggregating `ticket.price_ugx`:
--     `initiate_ticket_purchase` gained the S093 exposure-cap gross backstop
--     (20260809120000), and the `SUM(price_ugx)` arm of the shaped classifier
--     is a heuristic that cannot tell a purchase-time cap check from a payout.
--
--     So the premise is now expressed as an ACKNOWLEDGEMENT SET rather than a
--     zero. The properties the old assert had are all kept:
--       · a genuinely NEW settlement-shaped object still trips [2] and still
--         forces a human to look at it — being shaped is enough; being
--         compliant does not buy silence;
--       · an acknowledged entry that vanishes or stops being shaped ALSO
--         trips, so the list cannot rot into a lie;
--       · the list is an acknowledgement, NOT an exemption. [1] enforces the
--         vendor exclusion over EVERY shaped object with no reference to this
--         list whatsoever — an allowlisted offender is still an offender and
--         still aborts the suite at [1], before this block ever runs.
--       · nothing on the list may be settlement-NAMED. The list exists to
--         record "a non-settlement path happens to aggregate price_ugx"; it
--         must never become the place a real `settle_`/`payout_` function is
--         waved through.
--     [5] proves all of that against live fakes rather than asserting it.
-- =========================================================================
DO $$
DECLARE
    v_pool INT; v_needs_review INT;
    v_shaped TEXT[]; v_unack TEXT := ''; v_stale TEXT := ''; v_named TEXT := '';
    o TEXT;
    -- ── ACKNOWLEDGED settlement-shaped objects ────────────────────────────
    -- Adding a row here is a deliberate human act. Read the block header
    -- first: it is an acknowledgement that the object is shaped, never a
    -- licence to skip the vendor exclusion.
    --   initiate_ticket_purchase — S093 exposure-cap purchase backstop. Sums
    --     ticket.price_ugx to compare a gathering's GROSS against its
    --     settlement cap before a purchase commits. It is a refusal gate on
    --     the collection side; it moves no money and pays nobody. It carries
    --     `ticket_type <> 'vendor'` because vendor credential fees are ZUKA's
    --     B2B revenue and must not consume an organiser's cap.
    v_ack TEXT[] := ARRAY[
        'initiate_ticket_purchase(p_gathering_id uuid, p_tier_id uuid, p_idempotency_key uuid)'
    ];
BEGIN
    SELECT count(*) INTO v_pool FROM _s067_settlement_ticket_objects;

    IF v_pool = 0 THEN
        RAISE EXCEPTION '[FAIL][2] NO public object references public.ticket — the trip-wire is parsing NOTHING (vacuous). The ticket table or all its callers vanished; re-derive this guard.';
    END IF;

    SELECT COALESCE(array_agg(objname ORDER BY objname), ARRAY[]::TEXT[]) INTO v_shaped
      FROM _s067_settlement_ticket_objects WHERE is_settlement_shaped;

    -- (b-i) nothing shaped that a human has not acknowledged
    FOREACH o IN ARRAY v_shaped LOOP
        IF NOT (o = ANY (v_ack)) THEN v_unack := v_unack || o || '; '; END IF;
    END LOOP;
    IF v_unack <> '' THEN
        RAISE EXCEPTION '[FAIL][2] UNACKNOWLEDGED settlement/payout-shaped object(s) touch public.ticket: % — either a Vol 14 Ch 13 settlement build has landed (ADR-026 §2''s premise is then genuinely stale), or a non-settlement path started aggregating ticket.price_ugx. Both need a human. [1] already enforces the vendor exclusion on them (that is correct and MUST stay); once you have READ the object and confirmed what it is, add its exact objname to v_ack above WITH a one-line justification.', v_unack;
    END IF;

    -- (b-ii) the acknowledgement set cannot rot: every entry must still exist
    -- and still be shaped, or the list is describing a codebase that is gone.
    FOREACH o IN ARRAY v_ack LOOP
        IF NOT (o = ANY (v_shaped)) THEN v_stale := v_stale || o || '; '; END IF;
    END LOOP;
    IF v_stale <> '' THEN
        RAISE EXCEPTION '[FAIL][2] STALE acknowledgement(s) in v_ack: % — the object was renamed, re-signatured, deleted, or no longer aggregates ticket.price_ugx. A list that no longer describes the code cannot document a premise. Re-derive it against the current detector output.', v_stale;
    END IF;

    -- (b-iii) an acknowledged object may never be settlement-NAMED. This is
    -- the abuse the relaxation must not open: waving a real payout function
    -- through by adding it to a list.
    FOR o IN
        SELECT objname FROM _s067_settlement_ticket_objects
         WHERE is_settlement_shaped
           AND split_part(objname, '(', 1) ~* '(settl|payout|reconcil|disburse|remit|split|revenue)'
    LOOP
        v_named := v_named || o || '; ';
    END LOOP;
    IF v_named <> '' THEN
        RAISE EXCEPTION '[FAIL][2] settlement-NAMED object(s) are shaped and sitting in the acknowledgement set: % — v_ack exists to record that a NON-settlement path happens to aggregate price_ugx, never to acknowledge settlement itself. A settlement/payout build must be reviewed against ADR-026 §5 by a human and gated by the ADR-026 pre-build gate, not listed here.', v_named;
    END IF;

    -- RS067-F1 residual-coverage disclosure (non-fatal). The two hard signals in [1]
    -- (settlement NAME or an AGGREGATE over price_ugx) cannot classify a future payout
    -- that is BOTH row-wise AND oddly-named. Surface the pool where such code would hide
    -- so a green suite is never mistaken for a complete gate. This is a loud prompt, not
    -- an assertion — the objects below are today's legitimate purchase/issue/discovery
    -- paths, not settlement.
    SELECT count(*) INTO v_needs_review
      FROM _s067_settlement_ticket_objects
     WHERE references_ticket_money AND NOT is_settlement_shaped AND NOT has_vendor_exclusion;

    RAISE NOTICE '[INFO][2] residual-coverage pool: % object(s) read ticket.price_ugx but are NOT settlement-shaped and carry NO vendor exclusion — today all are purchase/issue/discovery paths, NOT settlement. This guard is NECESSARY-BUT-NOT-SUFFICIENT: a future organiser payout that is BOTH row-wise (no price_ugx aggregate) AND oddly-named (outside settl|payout|reconcil|disburse|remit|split|revenue) would hide in exactly this pool undetected. The Vol 14 Ch 13 settlement build MUST hand-verify the ticket_type <> ''vendor'' exclusion on every payout path regardless of a green suite (RS067-F1).', v_needs_review;

    RAISE NOTICE '[PASS][2] premise armed & non-vacuous: % object(s) reference public.ticket; the settlement/payout-shaped set is EXACTLY the % acknowledged non-settlement entr(y/ies) in v_ack, none of them settlement-named — no organiser settlement/payout implementation exists yet (ADR-026 §2 gate holds)', v_pool, cardinality(v_ack);
END $$;

-- =========================================================================
-- [3] PART C — REGRESSION PIN. settle_commission_debt is ZUKA's only real
--     "settlement"-named function (S015/S018 commission-debt ledger). It settles
--     a VENDOR's commission debt to ZUKA — it is NOT organiser ticket settlement,
--     and it does NOT touch the ticket table. Pin that: if a future edit adds a
--     ticket join, this fails and forces the change through Part A's exclusion
--     guard. Asserted over EVERY overload (there are two).
-- =========================================================================
DO $$
DECLARE r RECORD; v_bad TEXT := ''; v_n INT := 0;
BEGIN
    FOR r IN
        SELECT p.oid, pg_get_function_identity_arguments(p.oid) AS args
          FROM pg_proc p
          JOIN pg_namespace n ON n.oid = p.pronamespace
         WHERE n.nspname = 'public'
           AND p.proname = 'settle_commission_debt'
    LOOP
        v_n := v_n + 1;
        IF pg_get_functiondef(r.oid) ~* '\mpublic\.ticket\M' THEN
            v_bad := v_bad || format('settle_commission_debt(%s); ', r.args);
        END IF;
    END LOOP;

    IF v_n = 0 THEN
        RAISE EXCEPTION '[FAIL][3] settle_commission_debt not found — Part C''s premise (a real settlement fn to pin) is gone. If it was renamed, re-point this pin; do not silently drop it.';
    END IF;

    IF v_bad <> '' THEN
        RAISE EXCEPTION '[FAIL][3] settle_commission_debt now references public.ticket: % — a ticket join was added to a settlement function. It MUST satisfy the Part A vendor exclusion (ADR-026 §5). Add ticket_type <> ''vendor'' and re-derive.', v_bad;
    END IF;

    RAISE NOTICE '[PASS][3] regression pin: settle_commission_debt (% overload(s)) does NOT reference public.ticket — the only real settlement fn never touches the ticket rail', v_n;
END $$;

-- =========================================================================
-- [4] TEETH (self-contained, rolled back). Create a fake settlement-shaped
--     function that joins public.ticket WITHOUT a vendor exclusion, plus a clean
--     twin WITH one, then re-run the SAME detector and assert the bad one is
--     flagged an offender and the good one is cleared. If the detector cannot
--     see either, the whole guard is asleep.
-- =========================================================================
CREATE FUNCTION public._s067_teeth_settle_bad() RETURNS bigint LANGUAGE sql AS $teeth$
    SELECT COALESCE(sum(price_ugx), 0) FROM public.ticket
$teeth$;

CREATE FUNCTION public._s067_teeth_settle_good() RETURNS bigint LANGUAGE sql AS $teeth$
    SELECT COALESCE(sum(price_ugx), 0) FROM public.ticket WHERE ticket_type <> 'vendor'
$teeth$;

DO $$
DECLARE
    v_bad_shaped     BOOLEAN;
    v_bad_excluded   BOOLEAN;
    v_bad_offender   BOOLEAN;
    v_good_shaped    BOOLEAN;
    v_good_excluded  BOOLEAN;
    v_good_offender  BOOLEAN;
BEGIN
    SELECT is_settlement_shaped, has_vendor_exclusion,
           (is_settlement_shaped AND NOT has_vendor_exclusion)
      INTO v_bad_shaped, v_bad_excluded, v_bad_offender
      FROM _s067_settlement_ticket_objects
     WHERE objname = '_s067_teeth_settle_bad()';

    SELECT is_settlement_shaped, has_vendor_exclusion,
           (is_settlement_shaped AND NOT has_vendor_exclusion)
      INTO v_good_shaped, v_good_excluded, v_good_offender
      FROM _s067_settlement_ticket_objects
     WHERE objname = '_s067_teeth_settle_good()';

    IF v_bad_shaped IS NULL OR v_good_shaped IS NULL THEN
        RAISE EXCEPTION '[FAIL][4] the detector did NOT even SEE the teeth functions (bad_seen=%, good_seen=%) — the ticket-reference enumeration is broken; the guard is asleep.',
            (v_bad_shaped IS NOT NULL), (v_good_shaped IS NOT NULL);
    END IF;

    IF NOT (v_bad_shaped AND NOT v_bad_excluded AND v_bad_offender) THEN
        RAISE EXCEPTION '[FAIL][4] fake UNGUARDED settlement fn was NOT caught (shaped=%, has_exclusion=%, flagged_offender=%) — the trip-wire would let unguarded settlement code ship.',
            v_bad_shaped, v_bad_excluded, v_bad_offender;
    END IF;

    IF NOT (v_good_shaped AND v_good_excluded AND NOT v_good_offender) THEN
        RAISE EXCEPTION '[FAIL][4] the CORRECTLY-guarded twin was mis-classified (shaped=%, has_exclusion=%, flagged_offender=%) — the guard would false-positive on compliant settlement code.',
            v_good_shaped, v_good_excluded, v_good_offender;
    END IF;

    RAISE NOTICE '[PASS][4] teeth: unguarded settlement fn FLAGGED as offender; guarded twin CLEARED — the trip-wire bites correctly';
END $$;

DROP FUNCTION public._s067_teeth_settle_bad();
DROP FUNCTION public._s067_teeth_settle_good();

-- =========================================================================
-- [5] TEETH FOR THE RELAXATION (S093 Task 4 fix round 1). [4] proves the
--     DETECTOR still classifies correctly. This proves the two ASSERTS still
--     act on that classification now that [2] compares against a list instead
--     of against zero — the exact failure mode a relaxation introduces is an
--     assert that has quietly stopped asserting.
--
--     Two live fakes, neither of them acknowledged in v_ack:
--       bad  — settlement-shaped, reads public.ticket, NO vendor exclusion,
--              and named like a payout. A genuine ADR-026 §5 violation.
--       ok   — settlement-shaped and fully COMPLIANT (carries the exclusion).
--              Included because the whole point of [2] is that arriving
--              settlement code must be noticed even when it is well behaved:
--              compliance does not buy silence.
--
--     Both asserts are re-run VERBATIM against the live detector, then both
--     fakes are dropped. Everything here is inside the suite's single
--     rolled-back transaction.
-- =========================================================================
CREATE FUNCTION public._s067_teeth_payout_unguarded() RETURNS bigint LANGUAGE sql AS $teeth$
    SELECT COALESCE(sum(price_ugx), 0) FROM public.ticket
$teeth$;

CREATE FUNCTION public._s067_teeth_capsum_compliant() RETURNS bigint LANGUAGE sql AS $teeth$
    SELECT COALESCE(sum(price_ugx), 0) FROM public.ticket WHERE ticket_type <> 'vendor'
$teeth$;

DO $$
DECLARE
    v_offenders TEXT := '';
    v_unack     TEXT := '';
    v_shaped    TEXT[];
    o           TEXT;
    -- the SAME acknowledgement set [2] uses; kept in sync by [5c] below.
    v_ack TEXT[] := ARRAY[
        'initiate_ticket_purchase(p_gathering_id uuid, p_tier_id uuid, p_idempotency_key uuid)'
    ];
BEGIN
    -- [5a] PART A still bites: re-run [1]'s offender query verbatim. The
    -- unguarded fake must be named; the compliant one must NOT be.
    SELECT COALESCE(string_agg(objname, '; ' ORDER BY objname), '') INTO v_offenders
      FROM _s067_settlement_ticket_objects
     WHERE is_settlement_shaped AND NOT has_vendor_exclusion;

    IF v_offenders NOT LIKE '%_s067_teeth_payout_unguarded()%' THEN
        RAISE EXCEPTION '[FAIL][5a] Part A did NOT flag an unguarded settlement fn reading public.ticket (offenders: "%") — the exclusion guard has gone blind; the relaxation in [2] must not be what made it so.', v_offenders;
    END IF;
    IF v_offenders LIKE '%_s067_teeth_capsum_compliant()%' THEN
        RAISE EXCEPTION '[FAIL][5a] Part A flagged the COMPLIANT twin as an offender (offenders: "%") — it would false-positive on correct settlement code.', v_offenders;
    END IF;
    -- and the acknowledged real object is still NOT an offender: the list is
    -- an acknowledgement, and it must not have become an exemption either way.
    IF v_offenders LIKE '%initiate_ticket_purchase%' THEN
        RAISE EXCEPTION '[FAIL][5a] the acknowledged object is an offender: % — v_ack must never let an unguarded object past [1].', v_offenders;
    END IF;
    RAISE NOTICE '[PASS][5a] Part A still bites under the relaxation: the unguarded fake is flagged, the compliant twin is cleared, and the acknowledged real object is clean';

    -- [5b] PART B still bites: re-run [2]'s (b-i) check verbatim. BOTH fakes
    -- are unacknowledged, so both must be reported — including the compliant
    -- one, which is the property that makes [2] a premise guard and not a
    -- second copy of [1].
    SELECT COALESCE(array_agg(objname ORDER BY objname), ARRAY[]::TEXT[]) INTO v_shaped
      FROM _s067_settlement_ticket_objects WHERE is_settlement_shaped;
    FOREACH o IN ARRAY v_shaped LOOP
        IF NOT (o = ANY (v_ack)) THEN v_unack := v_unack || o || '; '; END IF;
    END LOOP;

    IF v_unack NOT LIKE '%_s067_teeth_payout_unguarded()%'
    OR v_unack NOT LIKE '%_s067_teeth_capsum_compliant()%' THEN
        RAISE EXCEPTION '[FAIL][5b] the relaxed [2] premise did NOT report both unacknowledged shaped fakes (unacknowledged: "%") — the acknowledgement set has made the premise assert blind, which is worse than the red it replaced.', v_unack;
    END IF;
    IF v_unack LIKE '%initiate_ticket_purchase%' THEN
        RAISE EXCEPTION '[FAIL][5b] the acknowledged object was reported as unacknowledged: % — v_ack and the live objname have drifted apart.', v_unack;
    END IF;
    RAISE NOTICE '[PASS][5b] the relaxed [2] premise still trips on BOTH unacknowledged shaped objects — including the fully COMPLIANT one, so arriving settlement code cannot land silently just by being correct';

    -- [5c] the settlement-NAME arm is still fatal even for a shaped object
    -- someone might try to acknowledge: the unguarded fake is named
    -- `_s067_teeth_payout_unguarded`, which matches `payout`.
    IF NOT EXISTS (
        SELECT 1 FROM _s067_settlement_ticket_objects
         WHERE is_settlement_shaped
           AND split_part(objname, '(', 1) ~* '(settl|payout|reconcil|disburse|remit|split|revenue)'
           AND objname LIKE '_s067_teeth_payout_unguarded%'
    ) THEN
        RAISE EXCEPTION '[FAIL][5c] a payout-NAMED shaped object was not caught by the name arm — [2] (b-iii) could not stop a real settlement build being added to v_ack.';
    END IF;
    RAISE NOTICE '[PASS][5c] a settlement-NAMED shaped object is still detected as such — v_ack cannot be used to wave a real payout build through';
END $$;

DROP FUNCTION public._s067_teeth_payout_unguarded();
DROP FUNCTION public._s067_teeth_capsum_compliant();

DO $$
BEGIN
    RAISE NOTICE '[S067] all assertions passed — ADR-026 Decision §5 vendor-ticket settlement exclusion is now a hard-failing trip-wire, armed against real definitions and proven to bite ([4]). It trips the instant Vol 14 Ch 13 settlement code touches public.ticket without a ticket_type <> ''vendor'' exclusion.';
END $$;

-- =====================================================================
-- TEARDOWN — ROLLBACK disposes the temp view + teeth functions; no data persists.
-- =====================================================================
ROLLBACK;

\echo '--- S067 suite complete (transaction rolled back; no test data persisted) ---'
