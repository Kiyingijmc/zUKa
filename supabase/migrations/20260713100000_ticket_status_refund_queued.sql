-- Migration: ticket_status_refund_queued
-- Session: S030 (settlement-webhook-expired-recovery) — plan-gate ruling ①.
-- Parent: 20260630130003_ticket.sql (the ticket_status_check being superset)
--
-- Capability: adds the REFUND_QUEUED status value — the "never silently drop a
--             paid ticket" state. A verified-successful late webhook whose
--             ticket was TTL-swept EXPIRED and whose tier is now full (or whose
--             tier row is gone) lands here: the buyer's money was collected by
--             Flutterwave on a ZUKA-direct sale, the ticket is undeliverable,
--             and a HUMAN must execute the refund (ADR-014: systems flag,
--             people act; the ZUKA Wallet is frozen — no auto-refund path
--             exists or is built). The money never moves through ZUKA; the
--             queue is a tracked payable pending execution at the PSP, not
--             stored value (zuka-legal S030 plan-gate F1/F2: the state and all
--             surrounding vocabulary say "refund" — never credit/balance/
--             wallet).
--
-- Lifecycle: REFUND_QUEUED is written only by confirm_ticket_payment's
--             EXPIRED-recovery branch (20260713100001) and leaves only via
--             mark_ticket_refund_executed → REFUNDED (20260713100003). No
--             capacity is held by a REFUND_QUEUED ticket — the expiry sweep
--             already released the slot; neither queueing nor the later
--             REFUNDED transition touches gathering_tier.tickets_sold.
--
-- Mechanism: named-CHECK drop + re-add with the superset list (house pattern:
--             S023 vendor_presence_status_chk, 20260708110000). Constraint
--             name confirmed against the live catalogue: ticket_status_check.
--             Existing values byte-identical; REFUND_QUEUED inserted before
--             REFUNDED (its terminal successor).
--
-- Authority: S030 plan-gate rulings (founder, 2026-07-13) · Vol 14 Ch3
--             (lifecycle) · ADR-014 (revocation/refund is human) · NPS Act
--             2020 posture (ADR-026, non-aggregator).
-- Forward-only. No rollback migration.

ALTER TABLE public.ticket
  DROP CONSTRAINT ticket_status_check,
  ADD CONSTRAINT ticket_status_check
    CHECK (status IN (
        'AVAILABLE', 'PAYMENT_PENDING', 'ISSUED', 'CHECKED_IN', 'FAILED',
        'GIFT_INITIATED', 'GIFT_PENDING', 'ACCEPTED', 'REJECTED', 'EXPIRED',
        'TRANSFERRING', 'REFUND_QUEUED', 'REFUNDED', 'REVOKED'
    ));
