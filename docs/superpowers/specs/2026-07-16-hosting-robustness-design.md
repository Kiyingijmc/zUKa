# Hosting Robustness — Design Spec (A → B → C)

**Date:** 2026-07-16 · **Status:** APPROVED (founder, brainstorm session)
**Authority:** Design Living Doc §5 (Go Live) + §5D (Sign up) + §5E (Tiers, F006)
· ADR-027 (hard scope gate) · ADR-015 (append-only) · Vol 14 (Ticketing) ·
CLAUDE.md §5 (three proofs; 60s Go Live must never regress)
**Sibling spec:** `2026-07-16-mvp-map-lens-design.md` (venue self-service closes
§5's venue-source open question; the two specs interlock).

---

## 1. Scope

Make the Hosting (§5 Go Live) path robust, in three prioritized threads:
**A** write-path integrity · **B** account robustness · **C** completeness.

Grounded state (verified in code 2026-07-16):
- `create_gathering` has **no idempotency key** (§5's submit-ambiguity state is
  a documented mitigation, not a fix).
- `create_tier` is likewise documented in-code as **NOT idempotent** — a dropped
  response + re-tap duplicates the tier.
- **No organiser read surface exists** (no `list_my_gatherings` anywhere): a
  crashed app after create orphans the draft; §5C Ready is single-gathering
  screen state only.
- No password reset anywhere (§5A/§5D by ADR-027 mandate) — a forgotten
  password permanently locks an organiser out of hosting.
- Tier editor IS wired (F006: TierEditor between create and go-live, honest
  no-tier live state; `create_tier` emits `GatheringTierCreated`, 8-tier cap).
  The 2026-07-15 backlog rows claiming otherwise are stale → retired citing F006.
- No description field on gathering; no per-tier inclusions text; no poster.

**Explicitly deferred:** poster/media upload (own session — Storage bucket,
3G upload UX, data-cost caps, moderation posture; Media ≠ Memory, ADR-009),
organiser dashboard/analytics, edit/delete UI (corrections append, ADR-015),
structured multi-person check-in enforcement (`admits_count` — backlog row,
see §6), SMTP provider selection (deferred until volume forces it; needs ADR).

## 2. Thread A — Write-path integrity (build first)

### A1 — Idempotency keys on both organiser writes

- `create_gathering` and `create_tier` each gain `p_client_key UUID NOT NULL`.
- Client mints one key **per form-fill** (not per tap): new key when the form
  opens/resets, same key across retries of the same submission.
- Backend: `client_key` column on `gathering` and `gathering_tier`; unique index
  on `(organiser_id, client_key)` (tier: `(gathering_id, client_key)`); on
  conflict **return the existing id** — a retry converges instead of erroring
  or duplicating.
- Append-only discipline: a converged replay emits **no second domain event**
  (event emission only on the genuine first insert; the rollback-trap rule —
  emit outside failure paths — still holds).
- Signature change ⇒ DROP + recreate, forward-only; **re-assert grants after
  recreate** (`REVOKE FROM PUBLIC` discipline, verify via
  `has_function_privilege`).
- Client consequence: §5's *submit-ambiguity* state is deleted — timeout retry
  becomes safe and automatic (bounded retries, then the offline banner). §5
  Open Question 4 closed. Disable-on-submit stays (UX, no longer the only guard).

### A2 — `list_my_gatherings` + "Your gatherings" recovery surface

- New RPC `list_my_gatherings()`: auth-only, `REVOKE FROM PUBLIC` + grant
  `authenticated`; caller resolved via `auth.uid()` → person (never
  `current_user` — the SECURITY DEFINER trap); returns ONLY the caller's rows:
  id, title, status, starts_at, ends_at, venue name, tier_count. Ordered
  live → upcoming → draft → past.
- Screen: plain list reachable from the Hosting entry when the organiser has
  ≥1 gathering (else straight to Create, unchanged). Row tap → the existing
  §5C Ready screen, which already renders DRAFT/PUBLISHED/LIVE by state — the
  partial-chain recovery (publish-ok/go-live-failed) reuses it verbatim.
- **Scope fence (ADR-027 spirit): recovery surface, not a dashboard.** No edit,
  no delete, no analytics, no attendee counts. StatusPill states in words.

## 3. Thread B — Account robustness (second)

**Password reset via OTP code, not deep link.**
- §5A gains one "Forgot password?" text link → enter-email screen
  (`resetPasswordForEmail`) → enter-code + new-password screen
  (`verifyOTP(type: recovery)` then `updateUser(password)`).
- Why OTP over deep-link: no app-link plumbing, and it works when the email is
  opened on a different device than the phone running ZUKA (cybercafé reality —
  Africa-first).
- States inherit §5 rigour: offline banner, wrong/expired code (*"That code
  didn't match — codes expire after a few minutes."*), resend with cooldown,
  success → §5A with a quiet confirmation. Values survive errors.
- Email rides Supabase's built-in sender at MVP volume. Rate-limited by
  Supabase Auth defaults; no enumeration leak (same response whether or not the
  email exists).
- No schema change. zuka-security glances the auth surface before ship.

## 4. Thread C — Completeness (third)

### C1 — Description + per-tier note (scenario-driven, see §5)

- `create_gathering` gains `p_description TEXT` (nullable, trimmed, ≤ 2000
  chars) → `gathering.description`; one optional multiline field on §5B under
  Title; rendered on Detail. Optional and skippable — the 60s proof holds.
- `create_tier` gains `p_note TEXT` (nullable, trimmed, ≤ 280 chars) →
  `gathering_tier.note`; one optional line in TierEditor (*"What's included?"*);
  rendered under the tier name on Detail's tier list and in the purchase sheet —
  a buyer sees what a tier includes **before** the 3-tap purchase.
- Both ride the A1 signature migrations where practical (one DROP/recreate per
  function, not two).

### C2 — Poster: deferred (own backlog row, deps noted).
### C3 — Stale-row hygiene: retire `ticket-tier-pricing-in-golive-flow` and
`golive-ticket-tier-picker-ui` as delivered by F006 (verified in code).

## 5. Acceptance narrative — the Sipi Falls road trip

An organiser hosts "Road Trip to Sipi Falls": Ordinary UGX 100,000 (eats,
drinks, t-shirt, transport, gate fee) · VIP UGX 250,000 (all of Ordinary +
tent, 3 photos, VIP tour van) · Couple · Family.

- **Venue** = the Kampala departure point (where attendees appear and QRs are
  scanned; keeps the gathering in the Kampala feed — a Sipi pin would sit
  outside every Nearby radius). Destination lives in title + description.
  Creating that departure point needs the map spec's venue self-service.
- **Tiers** = four `create_tier` rows (well under the 8 cap); prices in UGX
  minor units; payment is ticket money via Flutterwave (clean NPS posture).
- **Bundle visibility** = `description` (the trip pitch) + per-tier `note`
  ("Tent + 3 photos + VIP tour van") — this scenario is what upgraded C1 from
  nice-to-have to required.
- **Couple/Family at MVP** = tier name carries it ("Couple — admits 2"); the
  scanner shows the tier name; gate staff admit the group. Structural
  enforcement (`admits_count` on tier, check-in counting "2 of 2 admitted") is
  the `tier-admits-count` backlog row — scanner-integrity work, not this spec.

This narrative is the C1 acceptance test: the scenario must be fully hostable
and fully *legible to a buyer* end-to-end once A+C ship (venue creation via the
map spec).

## 6. Sequencing & gates

| # | Slice | Track | Gates |
|---|---|---|---|
| 1 | A1 idempotency: both RPCs + client keys + pgTAP (same-key convergence, no duplicate event, cross-organiser/cross-gathering key isolation, grants intact after recreate) | S | schema_change (zuka-reviewer + zuka-backend); concurrency harness (supabase/tests/s018_concurrency pattern) proves the double-tap race |
| 2 | A2 `list_my_gatherings` RPC (pgTAP: anon denied, caller-only rows) | S | schema_change + zuka-security (new read surface) |
| 3 | A2 "Your gatherings" screen | F | flutter gate (analyze/test/mutation-teeth) · zuka-designer (new pixels) |
| 4 | B password reset flow | F | flutter gate · zuka-designer · zuka-security (auth surface) |
| 5 | C1 description + tier note (RPC params + form + Detail render) | S then F | schema_change · 60s-proof re-verify (zuka-reality-checker) |

Testing throughout: every new state reachable and named (§1 rigour) — retrying,
code-entry, expired-code, empty your-gatherings; goldens for the two B screens,
the list, and the tier-note render.

## 7. Open items carried

- `tier-admits-count` — structured multi-person admission + check-in
  enforcement (backlog, scanner-integrity scope).
- Poster/media upload session (backlog; Storage + moderation + data-cost).
- SMTP provider ADR — only when Supabase built-in email volume limits bite.
- Memory/doc hygiene: §5 Open Questions 1–4 → 1 (person-id) was closed by
  F003, 3 (venue) by the map spec, 4 (idempotency) by A1; the living doc
  update rides the build sessions per normal practice.
