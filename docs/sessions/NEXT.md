---
# ── MACHINE-READABLE PROVENANCE (do not delete; the audit index reads this) ──
pointer_for:    "S-track (backend)"
last_session:   "S037"                 # open-vendor-tiers-rpc — DONE, merged 4a95879 (RS037 PASS + zuka-security SHIP)
last_status:    "DONE"
date:           "2026-07-15"
next_mode:      "founder-directed"      # pick the next S task (or promote from _BACKLOG.md)
review_owed:    "none"                  # RS037 filed (PASS). Review debt fully caught up across S/F/NDS.
# ─────────────────────────────────────────────────────────────────────────────
---

# ZUKA — Backend Track Pointer (S-track)
### awaiting direction · after S037

> **S033 (`refund-queued-buyer-sms-notification`) is DONE** — archived at
> `docs/sessions/archive/S033-2026-07-14-refund-queued-buyer-sms-notification.md`,
> build row + `RS033` review row in `_INDEX.md`, landed `main` ff-only `1a04049`.
> ZUKA's first async-notification pipeline (`PaidTicketRefundQueued` → coalesced buyer
> SMS); five-gate reviewed (0 Crit/0 High), remediated, independently re-verified.
>
> Pick the next S-task (or promote from `_BACKLOG.md`) and fill `_TEMPLATE.md`.

## S033 go-live carries (before the first LIVE SMS send — not code)
- `deno test supabase/functions/send-sms/` green (render/pipeline/jwtRole `index.test.ts` authored).
- Counsel: transactional-vs-marketing classification + upstream checkout collection notice.
- Verify FLW `data.customer.phone_number` field vs a real sandbox tx (fails safe → NO_PHONE).
- Seed Vault secrets (`edge_send_sms_url`, `edge_service_role_key`) + AT `AT_*` Edge secrets + the approved `ZUKA` Sender ID.
- Disable Sentry request/env-context capture at deploy.
- Operational (standing from S030–S032): named refund-queue owner + queue-depth alert threshold.

## Open S-track backlog candidates (see docs/sessions/_BACKLOG.md)
- **S034 candidates** (S033 offcuts): DLR callback (`SENT→DELIVERED`) · confirmation-on-execution SMS · `RefundNotificationSent` provenance event · localization.
- Plus the standing `_BACKLOG.md` inbox (scanner-authorized-kinds, open-vendor-tiers-rpc, settle-commission-payment-ref, registry-completeness-sweep, …).

---

*One session, one task. Honest gates. A self-organising, auditable chain.*
*Subordinate to SOUL.md and ZukaBibleV4. The city just came alive.*
