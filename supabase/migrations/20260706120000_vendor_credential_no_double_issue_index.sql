-- =====================================================================
-- S021 (concurrency-test-harness) — close S020 Finding B
--   DB backstop for the register_vendor_credential() no-double-issue guard.
-- =====================================================================
-- S020 shipped register_vendor_credential() with a friendly pre-check that
-- rejects a second non-terminal vendor credential for the same
-- (vendor_team_id, gathering_id). zuka-security F2 / zuka-backend C2 flagged it
-- as TOCTOU: the pre-check is a bare count(*) with no lock/backstop, so two
-- concurrent registers for one (team, gathering) can BOTH pass it and BOTH
-- issue a credential. The clean fix (this partial UNIQUE index) was DEFERRED at
-- S020 only because it would have rejected S019's committed s016 fixture, which
-- issued two credentials for one (team, gathering) to reach the block path.
-- S021 reconciles s016 (the blocked vendor is now a SECOND TEAM of the same
-- locked company — the faithful model of a company-level lock) and lands the
-- index here, under the two-session concurrency harness that PROVES it holds.
--
-- The index enforces "at most one active (non-terminal) vendor credential per
-- (team, gathering)" at the storage layer: a second concurrent INSERT for the
-- same key blocks on the first's uncommitted index tuple and then aborts with
-- unique_violation when the first commits — exactly one credential survives,
-- the loser rolls back. register_vendor_credential()'s pre-check stays as the
-- friendly, early, human-readable message; this index is the race-proof
-- backstop behind it (same belt-and-suspenders posture as elsewhere).
--
-- Predicate scope:
--   * ticket_type = 'vendor'                  — attendee tickets are unaffected.
--   * status IN (PAYMENT_PENDING/ISSUED/CHECKED_IN) — only NON-TERMINAL
--     credentials are unique; a terminal credential (EXPIRED / FAILED / REFUNDED
--     / REVOKED / REJECTED — the terminal states in ticket_status_check) falls
--     outside the predicate and frees the slot so a team can re-register
--     (matches the register_vendor_credential pre-check's status set exactly).
--   * NULL vendor_team_id (e.g. the malformed-credential coverage case) is
--     naturally exempt — NULLs are distinct in a UNIQUE index and the predicate
--     still admits the row.
--
-- Forward-only. No rollback migration (ADR: correct forward).
-- =====================================================================

CREATE UNIQUE INDEX IF NOT EXISTS ticket_vendor_credential_one_active_per_team_gathering_uidx
    ON public.ticket (vendor_team_id, gathering_id)
    WHERE ticket_type = 'vendor'
      AND status IN ('PAYMENT_PENDING', 'ISSUED', 'CHECKED_IN');

COMMENT ON INDEX public.ticket_vendor_credential_one_active_per_team_gathering_uidx IS
    'S021 / S020 Finding B: race-proof backstop for register_vendor_credential() — at most one non-terminal vendor credential per (vendor_team_id, gathering_id). The RPC keeps a friendly pre-check for the message; this index makes the invariant hold under concurrency (loser aborts unique_violation).';
