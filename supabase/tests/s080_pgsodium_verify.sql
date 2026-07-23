-- =====================================================================
-- S080 — pgsodium Ed25519 verify-primitive teeth (ADR-036 condition 6)
-- =====================================================================
-- Migration under test: 20260723120000_pgsodium_verify_foundation.sql
-- Target: postgresql://postgres:postgres@127.0.0.1:54322/postgres
--
-- Proves the ONE primitive the Smart Bucket verify path (check_in_bucket, later)
-- depends on. If a Supabase upgrade removes or breaks it, THIS suite fails at
-- CI/clean-apply — not silently at the door.
--
-- Invariants (PASS = NOTICE; FAIL RAISEs → non-zero exit):
--   [1] extension pgsodium is installed.
--   [2] pgsodium.crypto_sign_verify_detached(bytea,bytea,bytea)->bool exists.
--   [3] RFC 8032 §7.1 TEST 2 known-good Ed25519 vector verifies TRUE
--       (schema-qualified call — condition 7).
--   [4] A tampered signature (first byte flipped) verifies FALSE.
--   [5] A wrong-but-valid-length public key verifies FALSE (not an error).
--
-- RFC 8032 §7.1 Test 2 vector (1-byte message 0x72):
--   public key : 3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c
--   message    : 72
--   signature  : 92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da
--                085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00
--
-- One transaction, ROLLED BACK.
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

-- [1] extension present
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname='pgsodium') THEN
        RAISE EXCEPTION '[1][FAIL] extension pgsodium is not installed';
    END IF;
    RAISE NOTICE '[PASS][1] pgsodium extension installed';
END $$;

-- [2] the verify primitive exists (schema-qualified)
DO $$
BEGIN
    IF to_regprocedure('pgsodium.crypto_sign_verify_detached(bytea,bytea,bytea)') IS NULL THEN
        RAISE EXCEPTION '[2][FAIL] pgsodium.crypto_sign_verify_detached(bytea,bytea,bytea) not found';
    END IF;
    RAISE NOTICE '[PASS][2] pgsodium.crypto_sign_verify_detached present';
END $$;

-- [3] RFC 8032 Test 2 good vector → TRUE
DO $$
DECLARE
    v_pk  BYTEA := decode('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','hex');
    v_msg BYTEA := decode('72','hex');
    v_sig BYTEA := decode('92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00','hex');
    v_ok  BOOLEAN;
BEGIN
    v_ok := pgsodium.crypto_sign_verify_detached(v_sig, v_msg, v_pk);
    IF v_ok IS NOT TRUE THEN
        RAISE EXCEPTION '[3][FAIL] RFC 8032 good vector did not verify (got %)', v_ok;
    END IF;
    RAISE NOTICE '[PASS][3] RFC 8032 Ed25519 good vector verifies TRUE';
END $$;

-- [4] tampered signature → FALSE
DO $$
DECLARE
    v_pk  BYTEA := decode('3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c','hex');
    v_msg BYTEA := decode('72','hex');
    -- first byte 92 -> 93
    v_sig BYTEA := decode('93a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00','hex');
    v_ok  BOOLEAN;
BEGIN
    v_ok := pgsodium.crypto_sign_verify_detached(v_sig, v_msg, v_pk);
    IF v_ok IS NOT FALSE THEN
        RAISE EXCEPTION '[4][FAIL] tampered signature did not reject (got %)', v_ok;
    END IF;
    RAISE NOTICE '[PASS][4] tampered signature verifies FALSE';
END $$;

-- [5] wrong (but valid-length) public key → FALSE, not an error
DO $$
DECLARE
    v_pk  BYTEA := decode('0000000000000000000000000000000000000000000000000000000000000001','hex');
    v_msg BYTEA := decode('72','hex');
    v_sig BYTEA := decode('92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00','hex');
    v_ok  BOOLEAN;
BEGIN
    v_ok := pgsodium.crypto_sign_verify_detached(v_sig, v_msg, v_pk);
    IF v_ok IS NOT FALSE THEN
        RAISE EXCEPTION '[5][FAIL] wrong public key did not reject (got %)', v_ok;
    END IF;
    RAISE NOTICE '[PASS][5] wrong public key verifies FALSE';
END $$;

ROLLBACK;
\echo 'S080 pgsodium verify suite: all assertions passed (rolled back).'
