-- Migration: event_store
-- Session: S002 (supabase-extensions-eventstore)
-- ADR-015: The Event Store is append-only. Corrections append; history is never
--          rewritten. This invariant is constitutional (SOUL.md red line 3).
--
-- The domain_events table is the foundation every ZUKA domain writes to.
-- All meaningful state changes emit a DomainEvent here before (or alongside)
-- mutating operational tables. No domain reads another domain's tables directly;
-- cross-domain knowledge flows through these events (Vol 20 Ch 2).
--
-- RLS: deliberately omitted here. RLS on domain_events requires the identity
-- layer (auth.users roles, persona roles) which is the S003+ work. A comment
-- below marks where RLS will be added. Append-only enforcement is structural
-- (trigger), independent of RLS.
--
-- Forward-only. No rollback migration — corrections append per ADR-015.

CREATE TABLE IF NOT EXISTS public.domain_events (
    id              UUID        NOT NULL DEFAULT gen_random_uuid(),
    aggregate_type  TEXT        NOT NULL,
    aggregate_id    UUID        NOT NULL,
    event_type      TEXT        NOT NULL,
    event_version   INT         NOT NULL DEFAULT 1,
    payload         JSONB       NOT NULL DEFAULT '{}',
    metadata        JSONB       NOT NULL DEFAULT '{}',
    occurred_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    recorded_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- recorded_by will be FK'd to auth.users once identity layer lands (S003+).
    recorded_by     UUID,

    CONSTRAINT domain_events_pkey PRIMARY KEY (id)
);

-- Append-only enforcement (ADR-015 constitutional invariant).
-- UPDATE, DELETE, and TRUNCATE all raise an exception. Row-level triggers cover
-- UPDATE/DELETE; a statement-level trigger covers TRUNCATE (row triggers do not
-- fire on TRUNCATE). Table-owner or superuser can still disable triggers via
-- ALTER TABLE or DROP — that residual is accepted for MVP and is governed by
-- forward-only migration discipline.
CREATE OR REPLACE FUNCTION public.domain_events_append_only()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION
        'domain_events is append-only (ADR-015). Updates, deletes, and truncates are forbidden. '
        'To correct an event, append a compensating event with the same aggregate_id.';
END;
$$;

CREATE TRIGGER domain_events_no_update
    BEFORE UPDATE ON public.domain_events
    FOR EACH ROW EXECUTE FUNCTION public.domain_events_append_only();

CREATE TRIGGER domain_events_no_delete
    BEFORE DELETE ON public.domain_events
    FOR EACH ROW EXECUTE FUNCTION public.domain_events_append_only();

CREATE TRIGGER domain_events_no_truncate
    BEFORE TRUNCATE ON public.domain_events
    FOR EACH STATEMENT EXECUTE FUNCTION public.domain_events_append_only();

-- Index: aggregate timeline lookup (most common query pattern — "all events for
-- aggregate X of type Y, ordered by occurred_at").
CREATE INDEX IF NOT EXISTS domain_events_aggregate_idx
    ON public.domain_events (aggregate_type, aggregate_id);

-- Index: time-range scans (audit tails, replay windows, cron-driven sweeps).
CREATE INDEX IF NOT EXISTS domain_events_occurred_at_idx
    ON public.domain_events (occurred_at);

-- RLS placeholder: enable RLS and add policies in the S003+ identity migration.
-- ALTER TABLE public.domain_events ENABLE ROW LEVEL SECURITY;
