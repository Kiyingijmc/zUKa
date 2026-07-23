-- Migration: person_device_key
-- Session: S081 (smart-bucket-device-key-registration-sb) — smart_bucket_qr / schema_change.
-- Capability: SB-1 Phase B. The registry of a Person's device Ed25519 PUBLIC keys — the server side
--   of the Smart Bucket device binding (ADR-036, Option C). A device generates a non-exportable
--   Ed25519 keypair in its Keystore/Secure Enclave; only the PUBLIC key is ever registered here.
--   check_in_bucket (a LATER session) verifies a presented signature against the registered public
--   key via pgsodium.crypto_sign_verify_detached (S080), so a DB leak yields nothing forgeable.
-- Authority: ADR-036 conditions 1 (public-keys-only) + 3 (registration RPC hygiene) ·
--   person_device_token.sql / fn_device_token_rpcs.sql (the mirrored idiom).
-- DRL target: 0.
--
-- ── DPPA POSTURE ─────────────────────────────────────────────────────────────────
--   A device public key is a device identifier tied to a Person → personal data. Stored ONLY here,
--   never copied into domain_events or any pgmq payload. Erasure is HARD-DELETE: revoke_device_key
--   deletes the row, the per-person cap evicts oldest rows, and ON DELETE CASCADE from person removes
--   every key when a Person is erased. No soft-delete / tombstone.
--
-- ── SECURITY MODEL (guard gate — zuka-security review this diff) ──────────────────
--   * CONDITION 1 — PUBLIC KEYS ONLY. There is NO secret/private-key column. The server holds only
--     device_public_key (32-byte Ed25519). The s081 suite asserts no secret column exists.
--   * IDENTITY BINDING (trap 2): register/revoke derive the owner from auth.uid() via the person
--     lookup — NEVER current_user, NEVER a caller argument. A caller can only touch its OWN rows.
--   * A device key does NOT re-point across accounts. Unlike an FCM token (handed-over phone),
--     an enclave key belongs to the first Person to register it; a DIFFERENT Person registering the
--     same public key is REJECTED (the auth-binding already blocks the real attack — one cannot
--     register a key under another's person_id — this closes the theoretical griefing case too).
--   * ABUSE CONTROL — per-person cap (5), oldest-by-last_seen hard-evicted.
--   * Auto-grant (trap 1): 4-role REVOKE then GRANT to authenticated only; effective ACL
--     (anon=f, authenticated=t) proven live in the s081 suite via has_*_privilege.
--
-- Forward-only. No rollback migration.

CREATE TABLE public.person_device_key (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),

    -- Owner. ON DELETE CASCADE: a device key is worthless without its Person, and a DPPA
    -- person-erasure must take the identifier with it.
    person_id         UUID NOT NULL REFERENCES public.person(id) ON DELETE CASCADE,

    -- The device's Ed25519 PUBLIC key (32 bytes). PUBLIC only — no private/secret material here
    -- ever (ADR-036 condition 1). UNIQUE: one key = one device = one owner; re-registering the same
    -- key by the SAME person re-points/refreshes, never duplicates (a different person is rejected).
    device_public_key BYTEA NOT NULL,

    platform          TEXT NOT NULL CHECK (platform IN ('android','ios')),

    -- Anti-replay counter high-water for (person, device) — the monotonic-counter replay window
    -- (ADR-036 condition 2). WRITTEN BY check_in_bucket (a later session); reject any presented
    -- counter <= last_counter. Provisioned here so the device-key row is the counter's home.
    last_counter      BIGINT NOT NULL DEFAULT 0,

    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Touched on every re-registration; the per-person cap evicts by this (LRU).
    last_seen_at      TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT person_device_key_pubkey_uniq   UNIQUE (device_public_key),
    -- Ed25519 public keys are exactly 32 bytes — reject anything else at the table, not just the RPC.
    CONSTRAINT person_device_key_len_chk        CHECK (octet_length(device_public_key) = 32)
);

-- Fan-out lookup: check_in_bucket resolves a person's live device keys to verify a signature.
CREATE INDEX person_device_key_person_idx ON public.person_device_key (person_id);

-- ── RLS: owner-only SELECT; writes only through the definer RPCs ──────────────────
ALTER TABLE public.person_device_key ENABLE ROW LEVEL SECURITY;

CREATE POLICY person_device_key_select_own
    ON public.person_device_key
    FOR SELECT
    TO authenticated
    USING (person_id IN (SELECT id FROM public.person WHERE auth_user_id = auth.uid()));
-- anon: no policy → default-deny. INSERT/UPDATE/DELETE: no policy → default-deny (definer RPCs only).

-- Strip every default/auto grant (trap 1), then the single narrow grant the owner-only SELECT needs.
REVOKE ALL ON TABLE public.person_device_key FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.person_device_key TO authenticated;

-- ── register_device_key — idempotent (same-person) upsert + per-person cap ────────
-- p_device_public_key is 64 lowercase hex chars (32-byte Ed25519 public key).
CREATE OR REPLACE FUNCTION public.register_device_key(
    p_device_public_key TEXT,
    p_platform          TEXT
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    c_max_keys_per_person CONSTANT INTEGER := 5;
    v_uid    UUID;
    v_person UUID;
    v_hex    TEXT;
    v_pk     BYTEA;
    v_id     UUID;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to register a device key'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person FROM public.person WHERE auth_user_id = v_uid;
    IF v_person IS NULL THEN
        RAISE EXCEPTION 'No Person for the authenticated account — register first'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    -- Zero-trust validation (the RPC is directly callable).
    v_hex := lower(btrim(coalesce(p_device_public_key, '')));
    IF v_hex !~ '^[0-9a-f]{64}$' THEN
        RAISE EXCEPTION 'device_public_key must be 64 hex chars (32-byte Ed25519 public key)'
            USING ERRCODE = 'check_violation';
    END IF;
    IF p_platform IS NULL OR p_platform NOT IN ('android','ios') THEN
        RAISE EXCEPTION 'platform must be android or ios' USING ERRCODE = 'check_violation';
    END IF;
    v_pk := decode(v_hex, 'hex');

    -- Idempotent for the SAME person; a DIFFERENT person registering this key is rejected. The
    -- ON CONFLICT ... WHERE only updates when the existing row is the caller's own; otherwise no row
    -- is returned and we RAISE (atomic — no TOCTOU).
    INSERT INTO public.person_device_key (person_id, device_public_key, platform, last_seen_at)
    VALUES (v_person, v_pk, p_platform, clock_timestamp())
    ON CONFLICT (device_public_key) DO UPDATE
        SET platform     = excluded.platform,
            last_seen_at = clock_timestamp()
        WHERE public.person_device_key.person_id = v_person
    RETURNING id INTO v_id;

    IF v_id IS NULL THEN
        RAISE EXCEPTION 'device key already registered to another account'
            USING ERRCODE = 'unique_violation';
    END IF;

    -- Per-person cap: keep the N most-recently-seen; hard-delete the rest.
    DELETE FROM public.person_device_key
     WHERE person_id = v_person
       AND id NOT IN (
             SELECT id FROM public.person_device_key
              WHERE person_id = v_person
              ORDER BY last_seen_at DESC, id
              LIMIT c_max_keys_per_person
           );

    RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.register_device_key(TEXT, TEXT) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_device_key(TEXT, TEXT) TO authenticated;

-- ── revoke_device_key — hard-delete the caller's OWN key (DPPA erasure) ───────────
-- Scoped to the caller's Person so one account can never delete another's key. Returns true iff a
-- row was removed (idempotent: a second call returns false).
CREATE OR REPLACE FUNCTION public.revoke_device_key(p_id UUID)
RETURNS BOOLEAN
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_uid     UUID;
    v_person  UUID;
    v_deleted INTEGER;
BEGIN
    v_uid := auth.uid();
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Authentication required to revoke a device key'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT id INTO v_person FROM public.person WHERE auth_user_id = v_uid;
    IF v_person IS NULL THEN
        RAISE EXCEPTION 'No Person for the authenticated account'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    DELETE FROM public.person_device_key
     WHERE id = p_id AND person_id = v_person;
    GET DIAGNOSTICS v_deleted = ROW_COUNT;

    RETURN v_deleted > 0;
END;
$$;

REVOKE ALL ON FUNCTION public.revoke_device_key(UUID) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.revoke_device_key(UUID) TO authenticated;

COMMENT ON TABLE public.person_device_key IS
    'SB-1 Phase B (ADR-036). Registry of a Person''s device Ed25519 PUBLIC keys (32-byte, no secret '
    'material — condition 1). Owner-only RLS; written only by register_device_key/revoke_device_key '
    '(auth.uid()-bound). check_in_bucket verifies presented signatures against these via pgsodium.';
