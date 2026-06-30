-- Migration: ticket
-- Session: S003 (canonical-schema-v1)
--
-- Authority: Vol 04 Ch5 (Ticket entity, Tier 1 Operational)
--            Vol 14 Ch1 (Ticket Provenance Doctrine — closed system)
--            Vol 14 Ch2 (Ticket classes: standard|group|table|vip|streaming|comp|staff)
--            Vol 14 Ch3 (Ticket lifecycle state machine)
--            Vol 14 Ch4 (QR token: rotated on every significant state change)
-- SOUL.md / NPS Act 2020: price_ugx is BIGINT integer minor UGX units — no DECIMAL, no FLOAT
--
-- Discovered work deferred to S004+:
--   memory_id    FK → memory table (set after check-in; Vol 04 Ch5; Memory table not yet defined)
--   tier_id      FK → gathering_tier table (per-tier pricing; Vol 14 Ch2; not yet defined)
--
-- Forward-only. No rollback migration.

CREATE TABLE IF NOT EXISTS public.ticket (
    -- Primary key (Vol 04 Ch3)
    id                      UUID        NOT NULL DEFAULT gen_random_uuid(),

    -- Human-readable reference (Vol 04 Ch5: ticket_ref TKT-XXXXXXXX)
    ticket_ref              TEXT        NOT NULL UNIQUE
                            DEFAULT 'TKT-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)),

    -- Gathering association (required; ON DELETE RESTRICT — cannot delete a gathering with tickets)
    gathering_id            UUID        NOT NULL REFERENCES public.gathering(id) ON DELETE RESTRICT,

    -- Owner: nullable — a ticket can be issued before an owner claims it (gift flow)
    owner_id                UUID        REFERENCES public.person(id) ON DELETE SET NULL,

    -- Original purchaser: may differ from owner after gifting (Vol 04 Ch5)
    original_purchaser_id   UUID        REFERENCES public.person(id) ON DELETE SET NULL,

    -- Ticket class (Vol 14 Ch2)
    ticket_type             TEXT        NOT NULL
                            CHECK (ticket_type IN (
                                'standard','group','table','vip','streaming','comp','staff'
                            )),

    -- Lifecycle state machine (Vol 14 Ch3)
    -- AVAILABLE       ticket exists, not yet purchased
    -- PAYMENT_PENDING payment initiated, awaiting MoMo confirmation
    -- ISSUED          payment verified, ticket owned (Vol 14 Ch10 Rule 2)
    -- CHECKED_IN      admitted via Smart Bucket QR or manual scan
    -- FAILED          payment failed; ticket returns to AVAILABLE pool
    -- GIFT_INITIATED  donor has triggered gift flow
    -- GIFT_PENDING    gift in escrow, awaiting recipient acceptance
    -- ACCEPTED        recipient accepted gift → transitions to ISSUED with new owner
    -- REJECTED        recipient declined → returns to donor as ISSUED
    -- EXPIRED         72-hour gift window elapsed → returns to donor as ISSUED
    -- TRANSFERRING    direct transfer in progress
    -- REFUNDED        terminal: payment refunded on verified cancellation (Rule 3)
    -- REVOKED         terminal: human-authorised revocation only (ADR-014)
    status                  TEXT        NOT NULL DEFAULT 'AVAILABLE'
                            CHECK (status IN (
                                'AVAILABLE','PAYMENT_PENDING','ISSUED','CHECKED_IN',
                                'FAILED','GIFT_INITIATED','GIFT_PENDING','ACCEPTED',
                                'REJECTED','EXPIRED','TRANSFERRING','REFUNDED','REVOKED'
                            )),

    -- Provenance (Vol 14 Ch1 closed-system doctrine — every ticket has a valid origin)
    provenance_origin       TEXT
                            CHECK (provenance_origin IN (
                                'purchase','gift_transfer','promotion','points_redemption',
                                'comp_issue','group_split','refund_reissue','migration'
                            )),

    -- Price: BIGINT integer minor UGX units (SOUL.md + NPS Act 2020)
    -- DEFAULT 0 = free entry / comp ticket
    price_ugx               BIGINT      NOT NULL DEFAULT 0,

    -- QR token: rotated on every significant state change (Vol 14 Ch4)
    -- UNIQUE enforced here; application rotates this on state transitions
    qr_token                UUID        NOT NULL DEFAULT gen_random_uuid() UNIQUE,

    -- Gift flag (Vol 04 Ch5)
    is_gift                 BOOLEAN     NOT NULL DEFAULT false,

    -- Ticket temporal fields
    issued_at               TIMESTAMPTZ NOT NULL DEFAULT now(),
    redeemed_at             TIMESTAMPTZ,        -- set atomically when status → CHECKED_IN
    expires_at              TIMESTAMPTZ,        -- gift expiry or time-limited ticket

    -- CanonicalEntity metadata (Vol 04 Ch4)
    attributes              JSONB       NOT NULL DEFAULT '{}',
    version                 INT         NOT NULL DEFAULT 1,

    created_at              TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at              TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT ticket_pkey PRIMARY KEY (id)
);

-- updated_at auto-update
CREATE TRIGGER ticket_set_updated_at
    BEFORE UPDATE ON public.ticket
    FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Scanner hot-path: bucket → gathering ticket lookup (Vol 14 Ch7 Matching Engine step 5)
CREATE INDEX IF NOT EXISTS ticket_gathering_owner_idx
    ON public.ticket (gathering_id, owner_id)
    WHERE status = 'ISSUED';

-- Owner wallet: "my tickets" view
CREATE INDEX IF NOT EXISTS ticket_owner_idx
    ON public.ticket (owner_id)
    WHERE owner_id IS NOT NULL;

-- QR token lookup: scanner step 4 (already unique but explicit index for clarity)
CREATE UNIQUE INDEX IF NOT EXISTS ticket_qr_token_idx
    ON public.ticket (qr_token);

-- Gift escrow: find pending gifts for a recipient lookup
CREATE INDEX IF NOT EXISTS ticket_status_idx
    ON public.ticket (status)
    WHERE status IN ('GIFT_PENDING','PAYMENT_PENDING');
