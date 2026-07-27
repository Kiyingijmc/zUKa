-- Migration: ticket_qr_token_fp
-- Spec: 2026-07-27-scanner-pro-offline-robustness §4 (sync-by-hash).
-- Offline manifest hashing contract: see ADR-023 (frozen) + Addendum A.
--
-- Sync-by-hash substrate: the ADR-023 fp of the LIVE qr_token, stored, so
-- sync_offline_scans v2 (20260727140000) can resolve a client-submitted hash
-- without the client ever persisting a raw token. Generated column (not a
-- trigger): the expression IS the ADR-023 §3 fp definition, no drift possible.
-- NULL token -> NULL fp (CHECKED_IN tickets are covered by redeemed_token_fp,
-- 20260703100000). Forward-only.

ALTER TABLE public.ticket
    ADD COLUMN qr_token_fp TEXT GENERATED ALWAYS AS (
        CASE WHEN qr_token IS NULL THEN NULL
             ELSE encode(extensions.digest(qr_token::text, 'sha256'), 'hex')
        END
    ) STORED;

COMMENT ON COLUMN public.ticket.qr_token_fp IS
    'ADR-023 §3 fp of the LIVE qr_token (Addendum A sync-by-hash). NULL when '
    'the token is NULL; redeemed tickets are matched via redeemed_token_fp.';

CREATE INDEX ticket_qr_token_fp_idx
    ON public.ticket (qr_token_fp)
    WHERE qr_token_fp IS NOT NULL;
