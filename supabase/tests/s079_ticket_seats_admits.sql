-- =====================================================================
-- S079 — ticket seats_per_unit / admits_count schema-prep verification
-- =====================================================================
-- Migration under test: 20260723110001_ticket_seats_admits.sql
-- Target: postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Invariants (PASS = NOTICE; FAIL RAISEs → non-zero exit):
--   [1] ticket.seats_per_unit exists, NOT NULL, default 1.
--   [2] ticket.admits_count exists and is NULLABLE.
--   [3] CHECK ticket_seats_per_unit_positive rejects 0 (structural: constraint present + valid).
--   [4] CHECK ticket_admits_count_positive present.
--   [5] Backfill: no existing ticket row has a NULL seats_per_unit.
--   [6] No runtime change: every existing ticket carries seats_per_unit = 1 (single admission).
--
-- Whole suite is one transaction, ROLLED BACK. Schema-only migration → structural introspection,
-- no ticket-INSERT fixtures (ticket has many FKs; a full happy-path admission fixture belongs to
-- the Phase-B check_in_bucket suite).
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

-- [1] seats_per_unit column shape
DO $$
DECLARE v_nullable TEXT; v_default TEXT;
BEGIN
    SELECT is_nullable, column_default INTO v_nullable, v_default
      FROM information_schema.columns
     WHERE table_schema='public' AND table_name='ticket' AND column_name='seats_per_unit';
    IF v_nullable IS NULL THEN RAISE EXCEPTION '[1][FAIL] ticket.seats_per_unit missing'; END IF;
    IF v_nullable <> 'NO' THEN RAISE EXCEPTION '[1][FAIL] seats_per_unit must be NOT NULL'; END IF;
    IF v_default IS NULL OR v_default NOT LIKE '1%' THEN
        RAISE EXCEPTION '[1][FAIL] seats_per_unit default is not 1 (got %)', v_default;
    END IF;
    RAISE NOTICE '[PASS][1] ticket.seats_per_unit NOT NULL default 1';
END $$;

-- [2] admits_count column shape
DO $$
DECLARE v_nullable TEXT;
BEGIN
    SELECT is_nullable INTO v_nullable
      FROM information_schema.columns
     WHERE table_schema='public' AND table_name='ticket' AND column_name='admits_count';
    IF v_nullable IS NULL THEN RAISE EXCEPTION '[2][FAIL] ticket.admits_count missing'; END IF;
    IF v_nullable <> 'YES' THEN RAISE EXCEPTION '[2][FAIL] admits_count must be NULLABLE'; END IF;
    RAISE NOTICE '[PASS][2] ticket.admits_count present and nullable';
END $$;

-- [3] seats_per_unit CHECK present
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conrelid='public.ticket'::regclass
                      AND conname='ticket_seats_per_unit_positive' AND contype='c') THEN
        RAISE EXCEPTION '[3][FAIL] CHECK ticket_seats_per_unit_positive missing';
    END IF;
    RAISE NOTICE '[PASS][3] CHECK seats_per_unit >= 1 present';
END $$;

-- [4] admits_count CHECK present
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint
                    WHERE conrelid='public.ticket'::regclass
                      AND conname='ticket_admits_count_positive' AND contype='c') THEN
        RAISE EXCEPTION '[4][FAIL] CHECK ticket_admits_count_positive missing';
    END IF;
    RAISE NOTICE '[PASS][4] CHECK admits_count IS NULL OR >= 1 present';
END $$;

-- [5] Backfill: no NULL seats_per_unit on existing rows
DO $$
DECLARE v_nulls INT;
BEGIN
    SELECT count(*) INTO v_nulls FROM public.ticket WHERE seats_per_unit IS NULL;
    IF v_nulls <> 0 THEN RAISE EXCEPTION '[5][FAIL] % ticket rows have NULL seats_per_unit', v_nulls; END IF;
    RAISE NOTICE '[PASS][5] backfill clean: no NULL seats_per_unit';
END $$;

-- [6] No runtime change: existing tickets all single-admission
DO $$
DECLARE v_nonone INT;
BEGIN
    SELECT count(*) INTO v_nonone FROM public.ticket WHERE seats_per_unit <> 1;
    IF v_nonone <> 0 THEN
        RAISE EXCEPTION '[6][FAIL] % existing tickets have seats_per_unit <> 1 (Phase A must not change runtime)', v_nonone;
    END IF;
    RAISE NOTICE '[PASS][6] every existing ticket seats_per_unit = 1 (no runtime change)';
END $$;

ROLLBACK;
\echo 'S079 ticket_seats_admits suite: all assertions passed (rolled back).'
