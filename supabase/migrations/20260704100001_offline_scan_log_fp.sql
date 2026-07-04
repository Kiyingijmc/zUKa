-- =====================================================================
-- S013 · Fix 4 (W-S012-2 / R012-F4) — store the fingerprint, not the raw token,
--        in offline_scan_log; disambiguate DUPLICATE vs ALREADY_IN on the fp.
-- =====================================================================
-- Authority: ADR-023 §3 (frozen fp contract) · Vol 14 Ch 8 · §4a (no raw token/
--            PII at rest). Offline manifest hashing contract: see ADR-023 (frozen).
--
-- WHAT & WHY
--   S012's offline_scan_log persisted the raw qr_token as text (COALESCE(v_token,
--   '')), and split DUPLICATE vs ALREADY_IN by string-matching it. Two problems
--   (R012-F4): (a) a raw token sits at rest — a PII-minimisation nit; (b) a
--   re-scan of the same ticket in DIFFERENT UUID casing fp-matches the redeemed
--   ticket but STRING-misses the log, so it mis-reports ALREADY_IN instead of
--   DUPLICATE.
--
--   Fix: drop the raw qr_token column and store qr_token_fp = the ADR-023 fp
--   (encode(digest(<canonical lowercase uuid text>,'sha256'),'hex')). The fp is
--   casing-normalised, so a casing-variant re-scan resolves to DUPLICATE, and no
--   raw token is persisted. DROP (not nullable-keep) removes the affordance to
--   ever write a raw token here again (founder call, S013 plan-gate).
--
--   Forward-only: offline_scan_log is a new S012 table with NO production data,
--   so DROP COLUMN / ADD COLUMN is a clean forward alter (never a rollback).
-- =====================================================================

-- Remove the raw token at rest (no prod data — clean drop).
ALTER TABLE public.offline_scan_log
    DROP COLUMN IF EXISTS qr_token;

-- Store the ADR-023 fingerprint instead. NULL is legal (malformed-token rows
-- carry no fp).
ALTER TABLE public.offline_scan_log
    ADD COLUMN IF NOT EXISTS qr_token_fp TEXT;

COMMENT ON COLUMN public.offline_scan_log.qr_token_fp IS
    'ADR-023 fp (sha256-hex of the canonical lowercase UUID text) of the token '
    'this row scanned — never the raw token (§4a PII-minimisation). Casing-'
    'normalised, so a re-scan in different UUID casing resolves to DUPLICATE. '
    'NULL for malformed-token rows.';

-- Index the DUPLICATE lookup (fp of prior CONFIRMED offline scans).
CREATE INDEX IF NOT EXISTS offline_scan_log_fp_idx
    ON public.offline_scan_log (qr_token_fp);
