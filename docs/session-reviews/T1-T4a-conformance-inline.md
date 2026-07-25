# Conformance audit — Resource Templates T1–T4a (inline)

**Date:** 2026-07-25 · **Type:** INLINE self-audit (grep/psql-verified). The independent
multi-agent pass (`/code-review ultra`) is founder-triggered and still OWED — this is a
best-effort substitute run because the account session cap blocked the zuka-reviewer /
zuka-designer agents mid-launch. A self-audit by the author is weaker than an independent
review; treat accordingly.

## Verdict: CLEAN (no Critical/Important found in the audited invariants)

| Invariant | Result | Evidence |
|---|---|---|
| **Coral law** (no liveCoral in a poster/ticket) | PASS | only use is the `_LivePill` "LIVE" badge (the mandated use); template renders carry only the anti-coral assert |
| **No functional QR** (deeplink painter only) | PASS | no `credential` painter in `lib/features/templates/`; `TicketRenderer` QR = non-scannable placeholder / `DeepLinkQr` = https magnet |
| **ADR-037 credential split** | PASS | SQL CHECK `is_credential_bearing ⇒ authorship='zuka'` (20260724100000); s082 §3 proves a user_upload on ticket_preview raises check_violation |
| **Model-B locked-slot rule** | PASS | `resolveSlot` — locked/non-editable slots take gathering data only; `locked` wins over a contradictory `editable:true`; tested |
| **Append-only (ADR-015)** | PASS | no binding path UPDATEs `resource_template`; versioning via one-active index |
| **RPC / grant hygiene** | PASS | re-confirmed on main: `set_gathering_resource` anon=f · `gathering_detail` anon=t · `set_tier_class` authenticated=f (auto-grant trap closed; s082 §5 / s083 §5 commit the proofs) |
| **RPC-contract discipline (ADR-028)** | PASS | no raw `supabase.rpc` outside `template_repository`; providers use `_rpc.call` |
| **Locked tokens / off-brand colour** | PASS | renderers use only ink0–5 / emberGold / kampalaForest (+ black shadows, ink5 alpha tint); depth = one shadow, no blur/bitmap |
| **Money** | PASS | canonical `groupThousands` (0⇒Free); per-table for table class; Space Mono tabular; never animates |
| **DRL / three-axis** | PASS | purely structural (render/bind/stamp); no prediction or trust scoring |

## Still OWED (founder/device-gated — I cannot do these)
- **`/code-review ultra`** on merged T1–T4a — the independent multi-agent review; founder-triggered/billed.
- **zuka-designer live-device pass** — the four ticket looks + the poster hero + the T4a sheet need a real 2GB-Android render (WSL2-gated; code-level design conformance was not completed because the agent was cap-blocked).
- **`zukaapp.com` universal-link ops** (domain registered 2026-07-25) — `assetlinks.json` (needs the release signing SHA-256, secret) + AASA + the Android https intent-filter + a web store-redirect; makes the T3 magnet fully live for non-app scanners.
- **T4b** — designed + legal/security-cleared-with-fixes; build gated on an ADR + counsel (B1–B3) + two founder decisions (C3 trust signal, H3 edge-vs-bytecap).
