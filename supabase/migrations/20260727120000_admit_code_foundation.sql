-- Migration: admit_code_foundation
-- Spec: 2026-07-27-scanner-pro-offline-robustness §5. Contract: ADR-023
-- Addendum A1/A2 (Crockford code, ZUKA-KDF-1 iterated-HMAC chain).
-- Offline manifest hashing contract: see ADR-023 (frozen) + Addendum A.
--
-- The human admission path: every ISSUED ticket carries an 8-char Crockford
-- admit code (speakable, SMS-able) + its slow-KDF key (what manifests ship —
-- a leaked manifest cannot be GPU-enumerated back to codes; spec V1).
-- Mint = ticket trigger at the ISSUED transition, so EVERY issuance site
-- (confirm_ticket_payment, claim_free_ticket, issue_pending_ticket, vendor
-- credential, future paths) is covered without editing any of them.
-- Forward-only.
--
-- RS090-SEC MED-3 (2026-07-28 remeasurement — the original "~100ms 2GB-
-- Android" figure below was an unverified CLIENT-hardware estimate, never
-- actually measured, presented next to a number that read as ratified. The
-- honest number: `_zuka_kdf1` at 10,000 iterations measured on THIS dev DB
-- (in-process clock_timestamp(), no client/network overhead) — cold (fresh
-- backend, 5 runs): 36–51ms, avg ~44ms; warm (same backend, 10 runs):
-- 35–81ms, avg ~50ms (WSL2 host under shared load — see the wide range).
-- Call it ~45ms/ticket server-side on THIS machine. The 2GB-Android client
-- figure remains a SEPARATE, still-unverified estimate — the security gate
-- ratifies that number when Dart-side timing exists, not this migration.
--
-- RS090-SEC LOW-3: `service_role` deliberately RETAINS EXECUTE on both
-- `_zuka_kdf1` and `_mint_admit_code` (confirmed via has_function_privilege,
-- 2026-07-28: both `t` for service_role) even though neither REVOKE below
-- names it — Supabase's own default-privilege bootstrap grants service_role
-- EXECUTE on every public-schema function, and the mint TRIGGER fires under
-- whatever role performs the ticket write, which for every current issuance
-- path (webhook, claim, vendor credential) is `service_role`. This is NOT
-- S050 (untested-privileged-RPC) drift — flagged here explicitly so a
-- future audit doesn't mistake it for an omitted REVOKE.

-- ---------------------------------------------------------------------
-- 1 · Per-gathering KDF parameters
-- ---------------------------------------------------------------------
ALTER TABLE public.gathering
    ADD COLUMN admit_salt BYTEA NOT NULL DEFAULT extensions.gen_random_bytes(16);
ALTER TABLE public.gathering
    ADD COLUMN admit_kdf_iterations INT NOT NULL DEFAULT 10000
        CHECK (admit_kdf_iterations BETWEEN 1000 AND 200000);

COMMENT ON COLUMN public.gathering.admit_salt IS
    'ZUKA-KDF-1 salt (ADR-023 Addendum A2). Per gathering: admit codes are '
    'constant across manifests, so per-manifest salting adds nothing.';
COMMENT ON COLUMN public.gathering.admit_kdf_iterations IS
    'ZUKA-KDF-1 iteration count used for this gathering''s admit keys. '
    'Default 10000 (~45ms measured server-side on the dev DB, RS090-SEC '
    'MED-3 remeasurement 2026-07-28 — see migration header; the 2GB-Android '
    'client target remains a separate unverified estimate).';

-- ---------------------------------------------------------------------
-- 2 · Ticket columns + per-gathering uniqueness
-- ---------------------------------------------------------------------
ALTER TABLE public.ticket
    ADD COLUMN admit_code TEXT
        CHECK (admit_code IS NULL OR admit_code ~ '^[0-9ABCDEFGHJKMNPQRSTVWXYZ]{8}$');
ALTER TABLE public.ticket
    ADD COLUMN admit_key TEXT
        CHECK (admit_key IS NULL OR admit_key ~ '^[0-9a-f]{64}$');

COMMENT ON COLUMN public.ticket.admit_code IS
    'Addendum A1 human admission code (8-char Crockford, stored uppercase). '
    'Minted at ISSUED; unique per gathering; dies with the event. Display '
    'form ZK-XXXX-XXXX is client formatting.';
COMMENT ON COLUMN public.ticket.admit_key IS
    'ZUKA-KDF-1(admit_code, gathering.admit_salt, gathering.admit_kdf_iterations) '
    '— the key manifests ship (Addendum A2/A3). Derivable from admit_code; '
    'stored so manifest generation is O(1) per ticket.';

CREATE UNIQUE INDEX ticket_admit_code_per_gathering_idx
    ON public.ticket (gathering_id, admit_code)
    WHERE admit_code IS NOT NULL;

-- ---------------------------------------------------------------------
-- 3 · ZUKA-KDF-1 (Addendum A2). Internal helper — no client grants.
-- ---------------------------------------------------------------------
CREATE FUNCTION public._zuka_kdf1(
    p_code       TEXT,
    p_salt       BYTEA,
    p_iterations INT
)
RETURNS TEXT
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    v_pwd BYTEA := convert_to(upper(p_code), 'UTF8');
    v_u   BYTEA;
    v_i   INT;
BEGIN
    IF p_code IS NULL OR p_salt IS NULL OR p_iterations IS NULL OR p_iterations < 1 THEN
        RAISE EXCEPTION 'zuka_kdf1: invalid input' USING ERRCODE = 'check_violation';
    END IF;
    v_u := extensions.hmac(p_salt, v_pwd, 'sha256');   -- U1 = hmac(key=pwd, data=salt)
    FOR v_i IN 2..p_iterations LOOP
        v_u := extensions.hmac(v_u, v_pwd, 'sha256');  -- Ui = hmac(key=pwd, data=U(i-1))
    END LOOP;
    RETURN encode(v_u, 'hex');
END;
$function$;

REVOKE EXECUTE ON FUNCTION public._zuka_kdf1(TEXT, BYTEA, INT) FROM PUBLIC, anon, authenticated;

COMMENT ON FUNCTION public._zuka_kdf1(TEXT, BYTEA, INT) IS
    'ADR-023 Addendum A2 iterated-HMAC-SHA256 chain (PBKDF2''s XOR accumulator '
    'is impractical in plpgsql). FROZEN contract — the Dart client reimplements '
    'this byte-for-byte. Changing it invalidates every deployed manual-entry path.';

-- ---------------------------------------------------------------------
-- 4 · Mint trigger — fires wherever a ticket becomes/is inserted ISSUED.
-- ---------------------------------------------------------------------
CREATE FUNCTION public._mint_admit_code()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
    c_alphabet CONSTANT TEXT := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    v_salt  BYTEA;
    v_iter  INT;
    v_raw   BYTEA;
    v_num   BIGINT;
    v_code  TEXT;
    v_i     INT;
    v_try   INT := 0;
BEGIN
    SELECT g.admit_salt, g.admit_kdf_iterations INTO v_salt, v_iter
      FROM public.gathering g WHERE g.id = NEW.gathering_id;
    IF NOT FOUND THEN
        RETURN NEW;   -- orphan ticket row (test fixture edge): mint nothing
    END IF;

    LOOP
        v_try := v_try + 1;
        v_raw := extensions.gen_random_bytes(5);              -- 40 bits
        v_num := (get_byte(v_raw,0)::bigint << 32) | (get_byte(v_raw,1)::bigint << 24)
               | (get_byte(v_raw,2)::bigint << 16) | (get_byte(v_raw,3)::bigint << 8)
               |  get_byte(v_raw,4)::bigint;
        v_code := '';
        FOR v_i IN REVERSE 7..0 LOOP
            v_code := v_code || substr(c_alphabet, (((v_num >> (v_i * 5)) & 31) + 1)::int, 1);
        END LOOP;
        EXIT WHEN NOT EXISTS (
            SELECT 1 FROM public.ticket t
             WHERE t.gathering_id = NEW.gathering_id AND t.admit_code = v_code
        );
        IF v_try >= 5 THEN
            -- 2^40 space vs thousands of codes: this is unreachable in practice.
            -- The unique index is the backstop for the residual race.
            RAISE EXCEPTION 'admit_code mint: could not find a free code after 5 tries'
                USING ERRCODE = 'check_violation';
        END IF;
    END LOOP;

    NEW.admit_code := v_code;
    NEW.admit_key  := public._zuka_kdf1(v_code, v_salt, v_iter);
    RETURN NEW;
END;
$function$;

REVOKE EXECUTE ON FUNCTION public._mint_admit_code() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER ticket_mint_admit_code
    BEFORE INSERT OR UPDATE ON public.ticket
    FOR EACH ROW
    WHEN (NEW.status = 'ISSUED' AND NEW.admit_code IS NULL)
    EXECUTE FUNCTION public._mint_admit_code();

COMMENT ON TRIGGER ticket_mint_admit_code ON public.ticket IS
    'Addendum A1: mint admit_code + admit_key at the ISSUED transition, at '
    'every issuance site uniformly. ~45ms measured KDF cost (RS090-SEC '
    'MED-3, see migration header) lands on the issuance path (webhook/'
    'claim), never the scan hot path.';

-- ---------------------------------------------------------------------
-- 5 · Backfill: existing ISSUED tickets get codes (one-time, forward-only).
-- ---------------------------------------------------------------------
-- RS090-SEC MED-3: chunked (was a single unbounded UPDATE across every
-- ISSUED ticket). At ~45ms/ticket (this migration's honest remeasure, see
-- header) a single-statement backfill over N ISSUED tickets holds its
-- row locks for roughly N x 45ms — e.g. ~45s for 1,000 tickets, ~7.5 min
-- for 10,000. On THIS dev DB the backfill is a true no-op (0 pre-existing
-- ISSUED tickets, confirmed 2026-07-27/28), so this chunking is
-- precautionary hardening for the first environment that DOES carry a real
-- ISSUED backlog (staging/production first-apply), not a fix for an
-- observed problem here. Each iteration is bounded to 500 rows; because
-- this migration file runs as a single script with no mid-file COMMIT
-- (Postgres forbids COMMIT inside a DO block, and migrations here are not
-- assumed to run each statement as its own auto-committing transaction),
-- chunking bounds per-statement planner/lock-list overhead but does NOT
-- release locks between batches within this one apply. If this migration
-- is ever first-applied against a large real ISSUED backlog, run the
-- equivalent backfill UPDATE separately (outside the migration, batched
-- with a pause between batches) rather than relying on this loop alone —
-- flagged on the gate agenda (task-8-report.md).
-- RS090-SEC2: hard iteration cap. The loop's only planned exit is
-- ROW_COUNT=0; a bug in that condition (or an unexpectedly-refilling
-- source, e.g. a concurrent writer racing new ISSUED rows in ahead of the
-- backfill faster than 500/iteration) would otherwise spin this migration
-- forever unattended. 10,000 iterations x 500 rows = 5,000,000 tickets,
-- far beyond any real backlog — hitting the cap means something is wrong,
-- not that the backfill needs more headroom, so it RAISEs rather than
-- silently truncating the backfill.
DO $backfill$
DECLARE
    v_rows  INT;
    v_iters INT := 0;
    c_max_iters CONSTANT INT := 10000;
BEGIN
    LOOP
        v_iters := v_iters + 1;
        IF v_iters > c_max_iters THEN
            RAISE EXCEPTION
                'admit_code backfill: exceeded % iterations (500 rows each) '
                'without draining — aborting instead of spinning forever',
                c_max_iters
                USING ERRCODE = 'check_violation';
        END IF;
        UPDATE public.ticket
           SET admit_code = NULL      -- no-op value change; fires the mint trigger
         WHERE id IN (
            SELECT id FROM public.ticket
             WHERE status = 'ISSUED' AND admit_code IS NULL
             LIMIT 500
        );
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        EXIT WHEN v_rows = 0;
    END LOOP;
END;
$backfill$;
