-- Migration: client_contract_policy
-- Spec: docs/superpowers/specs/2026-08-07-n1-client-compatibility-design.md §3.4
-- ORR §2.1. The server-side floor for the minimum client contract version.
--
-- Single-row by CHECK: the floor is global, not per-platform, at this slice.
-- Raising the floor is a DATA change, not a schema change — so it does not
-- fight the forward-only rule and can be done without a deploy in an
-- emergency. That reversibility is the mitigation for "floor raised
-- carelessly => mass lockout" (spec §6).

CREATE TABLE IF NOT EXISTS public.client_contract_policy (
    id            SMALLINT     PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    min_contract  INTEGER      NOT NULL CHECK (min_contract >= 0),
    notice        TEXT         NOT NULL,
    updated_at    TIMESTAMPTZ  NOT NULL DEFAULT now()
);

INSERT INTO public.client_contract_policy (id, min_contract, notice)
VALUES (1, 1, 'Update ZUKA to continue — this version is out of date.')
ON CONFLICT (id) DO NOTHING;

ALTER TABLE public.client_contract_policy ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.client_contract_policy FORCE ROW LEVEL SECURITY;

-- The floor is not a secret: a client must be able to learn it to explain
-- itself to the user. Read-open to client roles, write closed.
DROP POLICY IF EXISTS client_contract_policy_select_all ON public.client_contract_policy;
CREATE POLICY client_contract_policy_select_all
    ON public.client_contract_policy FOR SELECT
    TO anon, authenticated
    USING (true);

-- RLS is not privilege removal — strip table privileges explicitly, then
-- grant back only the column-scoped SELECT the client needs. `updated_at` is
-- operational metadata and is deliberately NOT granted.
REVOKE ALL ON TABLE public.client_contract_policy
    FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT (id, min_contract, notice) ON TABLE public.client_contract_policy
    TO anon, authenticated;
