---
lds_id: LDS-I-0A
title: DPPA Operations Annex — ROPA, Retention Schedule, Breach Notification Runbook
audience: internal
version: 1.0.0
counsel_status: DRAFT
requires_acceptance: false
effective_date: null
supersedes: null
cl_matters: [CL-DPPA-01, CL-DPPA-04, CL-DPPA-10]
scope_note: Internal instrument; shown to no Person. It extends docs/architecture/DPPA_RETENTION_REGISTER.md, which remains authoritative for the store-level entries it records — the register wins on mechanism, this annex wins on purpose and basis (§B.0.1). Also hosts Part D, the build findings removed from the hashable LDS-P-06 acceptance body.
---

# LDS-I-0A — DPPA Operations Annex
## Record of Processing Activities · Retention Schedule · Breach Notification Runbook

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

**Matters relied on:** `CL-DPPA-01` (registration + DPO) · `CL-DPPA-04` (erasure vs the
append-only event store) · `CL-DPPA-10` (breach-notification readiness).
Adjacent, not restated here: `CL-DPPA-02` (notice), `CL-DPPA-03` (rights channel),
`CL-DPPA-05` (consent design), `CL-DPPA-06`/`CL-DPPA-07` (cross-border + processors),
`CL-DPPA-11` (attendance + `bucket_id`), `CL-DPPA-14` (children), `CL-TAX-04` (tax
retention vs erasure).

---

## 0. Read this before using the annex

**0.1 What this is.** The operational half of ZUKA's data-protection posture: what ZUKA
processes (Part A), how long it keeps it (Part B), and what it does when something goes
wrong (Part C). It is written so a single operator can execute it under pressure.
Part D carries the build findings imported from `LDS-P-06` — engineering defects a
hashable acceptance body must not embed.

**0.2 Standing facts that shape every clause below.** These are stated plainly because
the placeholders exist for these reasons, not from drafting laziness:

| Fact | Consequence |
|---|---|
| ZUKA is **not incorporated**. There is no legal person to be the controller. | Every controller identification reads `[[ENTITY]]` at `[[ENTITY_ADDRESS]]`. Until incorporation the founder is, by default, the natural person processing — a `CL-STRAT-02` question, not resolved here. |
| **No Data Protection Officer** is appointed. | `[[DPO_CONTACT]]`. Whether one is required, and at what trigger, is `CL-DPPA-01` Q3. |
| **No registration with the Personal Data Protection Office (PDPO)** has been made. | Registration category and lead time are `CL-DPPA-01` Q1–Q4. Part C assumes ZUKA can reach the regulator; the actual channel is `[[REGULATOR_CHANNEL]]`, expected to resolve to the PDPO. §C.12 states the readiness position in one table. |
| **No incident owner** is named. | `[[INCIDENT_OWNER]]` throughout Part C. Today the founder is the only human who could hold the role. |
| **Pre-launch.** No real (non-founder) personal data has been processed — founder to confirm. | This annex is being written *before* the store fills, which is the only cheap time to write it. Part A rows describe **capability**, not accumulated data. |
| **All data is hosted outside Uganda** (Supabase primary in London / `eu-west-2`; Cloudflare edge; Sentry; FCM; Mapbox; Flutterwave; Africa's Talking in Kenya). | Every row in Part A is a cross-border transfer. Repo documents cite DPPA s.19; the correct provision and its conditions are **`CL-DPPA-06` Q1** and are not asserted here. |
| **No Data Processing Agreement is signed with any processor.** | Every "Recipient" cell in Part A carries an unpapered transfer. This is the single largest gap the annex surfaces. |

**0.3 Terminology.** *Gathering* (never "Event" as a data-model term — "event" below
means a domain event or a security incident), *Person* (never "User"). Trust state is a
state, never a number.

**0.4 Every legal-position clause carries an inline `[CL-xxx]` handle.** A cell with no
handle is a statement of engineering fact, verifiable in the repository.

---

# PART A — RECORD OF PROCESSING ACTIVITIES (ROPA)

Split across two tables sharing the same row IDs, because eight columns do not survive a
single markdown table. **Table A-1** = what and why. **Table A-2** = where it goes and
how long it stays.

**Controller.** `[[ENTITY]]` for every row below (see §0.2 — until incorporation there
is no legal person to hold the role `[CL-STRAT-02]`). The organiser's role in respect of
attendance data (P-07) — processor acting on instruction, joint controller, or
independent controller — is `[[ORGANISER_DATA_ROLE]]`, decided once per the drafting
standard §2 and unresolved `[CL-DPPA-01]`.

**Status legend:** `LIVE` = reachable by a real person today · `BUILT-DARK` = code exists
behind a flag or unmerged branch · `PLANNED` = designed, not built.

## Table A-1 — Activity, purpose, lawful basis, data subjects

| ID | Processing activity | Status | Purpose | Candidate lawful basis (for counsel) | Data subjects |
|---|---|---|---|---|---|
| **P-01** | **Person account creation and authentication** — `public.person`, Supabase Auth (`auth.users`), `register_person` RPC | LIVE | Create and authenticate a Person so tickets, Gatherings and ownership attach to a stable identity | **Contract necessity** — performance of, and steps prior to, the service contract `[CL-DPPA-05]`. Consent is *captured* today as a mandatory boolean (`consent_data_processing`); ZUKA's drafting position is that a mandatory box is not freely-given consent and the real basis is contract `[CL-DPPA-05]` `[CL-DPPA-02]` (see Part D, finding B1) | Persons (attendees, organisers, vendor owners, scanner operators — all one Person record with different roles) |
| **P-02** | **Zero-login discovery** — anonymous feed and map browsing (`anon` role, PostgREST + Cloudflare edge) | LIVE | Let anyone browse published Gatherings without an account (MVP proof 2) | No Person record is created. Any personal data is limited to network-layer data (IP, user agent) held by the CDN/host. Whether that alone engages the DPPA is a counsel question `[CL-DPPA-06]` | Anonymous visitors |
| **P-03** | **Optional device-location display** — `location_service.dart`, tap-gated | LIVE | Centre the discovery map on the Person's position | Read only on an explicit tap and **never stored or transmitted to ZUKA's backend**. Whether tap-gated transient location needs separate consent is `CL-DPPA-11` Q4 `[CL-DPPA-11]` | Persons and anonymous visitors |
| **P-04** | **Gathering creation and publication** — `public.gathering`, `public.venue`, `public.gathering_tier`, `gathering_resource`, poster/media in Supabase Storage | LIVE | Let an organiser publish a Gathering and issue entry to it | **Contract necessity** with the organiser `[CL-DPPA-05]`. Published content is **public by design** once `is_discoverable = true`; organiser identity links via `gathering.organiser_id` `[CL-IP-05]` | Organisers (and any person named in free-text `title`/`description`, which ZUKA does not control — see `CL-IP-05`) |
| **P-05** | **Ticket issuance, ownership, gifting** — `public.ticket` (`owner_id`, `original_purchaser_id`, `ticket_ref`, `qr_token`, `status`, `price_ugx`, `idempotency_key`) | LIVE (free/RSVP only) | Issue, hold, gift and prove entitlement to entry | **Contract necessity** — the ticket is the entitlement `[CL-DPPA-05]`. Whose contract the ticket actually is remains open `[CL-CONSUMER-05]` | Ticket holders; gift donors and recipients |
| **P-06** | **Payment initiation and confirmation** — `initiate-flutterwave-payment` and `flutterwave-webhook` Edge Functions; `ticket.status` transitions; `commission_debt_ledger.payment_ref` | **BUILT-DARK** — `FeatureFlags.paidTicketingEnabled = const false` | Take mobile-money payment for a paid ticket and confirm it against the ticket record | **Contract necessity** for the purchase `[CL-DPPA-05]`; ZUKA's money posture (not an aggregator) is `[CL-NPS-01]` and is **not** settled. No paid charge has been taken | Ticket buyers |
| **P-07** | **Door check-in / scanning** — `check_in_ticket` RPC, `public.scanner_session` (operator + bcrypt `pin_hash`), `scanner_pin_attempt`, `public.person_bucket` (`bucket_id`) | LIVE | Admit a valid ticket holder at the gate and prevent double entry | **Contract necessity** (admission is the ticket's whole point) `[CL-DPPA-05]`. The resulting **attendance record** — who was physically where, when — is a distinct and more sensitive purpose whose basis and retention are `CL-DPPA-11` Q1 `[CL-DPPA-11]`. The organiser's role in this data is `[[ORGANISER_DATA_ROLE]]` `[CL-DPPA-01]` | Ticket holders; scanner operators |
| **P-08** | **Offline door operation** — `scanner_manifest` (Bloom filter + SHA-256 `ticket_hashes[]`, `capacity_snapshot`), `offline_scan_log` (raw `qr_token`, `scanned_at`, `local_result`) | LIVE (server side); client Phase 3+ in progress | Admit at a gate with no network, then reconcile on reconnect | **Contract necessity** `[CL-DPPA-05]`. The manifest carries **hashes, not identifiers**; `offline_scan_log` carries the **raw `qr_token`**, a per-ticket identifier and therefore personal data by linkage `[CL-DPPA-11]` | Ticket holders |
| **P-09** | **Transactional SMS** — `public.notification_dispatch` ledger + `send-sms` Edge Function; phone resolved just-in-time from `person.phone_e164` or the PSP verify response and **discarded**, never persisted | **BUILT-DARK** — merged, secrets not seeded, cron not running | Tell a ticket holder about a refund, a confirmation, or a payment expiry | **Contract necessity** for transactional content `[CL-DPPA-05]`. Cross-border transfer to Africa's Talking (Kenya) has **no documented ground and no DPA** `[CL-DPPA-07]`. Transactional SMS deliberately carries no opt-out `[CL-COMMS-03]` | Ticket holders; expired-hold payers |
| **P-10** | **Push notification addressing** — `public.person_device_token` (`fcm_token`, `platform`, `last_seen_at`) | BUILT-DARK — templates not wired | Address a push notification to a Person's device | An FCM registration token is a **device identifier** and personal data. The basis for push is `[[PUSH_BASIS]]` — unset, never guessed; whether consent is required is `CL-COMMS-06` `[CL-COMMS-06]` | Persons who install the app and grant notification permission |
| **P-11** | **Marketing communications** — `person.consent_marketing`, default `false`, **read by no send path today** (Part D, finding B3) | Captured, never used | Send optional promotional messages | **Consent** — the only genuinely optional processing in the estate; must be freely given, specific, withdrawable `[CL-DPPA-05]`. Whether a flag captured now is valid when first relied on later is `CL-DPPA-05` Q3 `[CL-DPPA-05]` | Persons who opt in |
| **P-12** | **Error and performance monitoring** — Sentry | LIVE (as configured) | Detect and diagnose faults | **Legitimate interest** in service integrity, subject to counsel confirming that basis exists and applies `[CL-DPPA-06]`. Engineering posture is **zero PII in logs, breadcrumbs or Sentry events** (enforced by review, not by a schema constraint) | Any Person whose session produces an error |
| **P-13** | **Edge delivery and abuse protection** — Cloudflare | LIVE | Serve the app and absorb abusive traffic | **Legitimate interest** in availability and security `[CL-DPPA-06]`. Involves IP addresses at the edge | All visitors |
| **P-14** | **Map tiles and geocoding** — Mapbox | LIVE | Render the discovery map | Tile/geocode requests disclose approximate viewport to a third country `[CL-DPPA-06]`. The connector register marks Mapbox "pending approval" | All visitors using the map |
| **P-15** | **Vendor records** — `vendor_company` (`name`, `momo_number`, `owner_person_id`), `vendor_team`, `vendor_team_member`, `vendor_presence`, `menu_template`, `vendor_menu_item`, `vendor_event_menu` | LIVE | Let a vendor company operate at a Gathering | **Contract necessity** with the vendor `[CL-DPPA-05]`. `momo_number` is a mobile-money identifier — personal data where the vendor is a natural person `[CL-DPPA-08]` | Vendor owners; vendor team members |
| **P-16** | **Vendor terms acceptance (consent evidence)** — `vendor_terms_acceptance` (INSERT-only by grant, FK `ON DELETE RESTRICT`) **and** the `VendorTermsAccepted` domain event | LIVE | Prove who agreed to which terms version, when | Retention purpose is **proof of acceptance**; the statutory basis for *permanent* retention is expressly unresolved — `CL-DPPA-04` Q4 `[CL-DPPA-04]` | Vendor team members who accept |
| **P-17** | **Vendor orders and commission ledger** — `vendor_order`, `vendor_order_fee_policy`, `commission_debt_ledger` (`payment_ref`), `vendor_fulfilment_manifest`, `vendor_order_offline_scan_log` | BUILT / partly dark | Record in-Gathering orders and any commission owed | **Contract necessity** with the vendor `[CL-DPPA-05]`; ZUKA's role in the money leg is `[CL-NPS-05]` | Vendor owners; order buyers |
| **P-18** | **Vendor payment fingerprint (VS-1)** — mobile-money numbers and registered names, including of **third parties who are not ZUKA Persons** | **BUILT-DARK, unmerged, counsel-gated** | Detect a debtor re-appearing under a new mobile-money account | **No basis asserted.** Whether a vendor's attestation can be a basis for processing a third party's data is `CL-DPPA-08` Q1; the set is additive-only with **no removal path** `[CL-DPPA-08]`. The VS series is deliberately blocked pending that ruling | Vendor owners; **non-Person third parties** |
| **P-19** | **Trust profiling** — `public.trust_profile` (six dimensions, `subject_id`, `pyramid_level`) | Table exists; profiling logic DRL-gated, effectively dormant | Derive a trust state for a Person | Profiling is never disclosed to the subject; raw dimensions are readable by **no client role** (RLS invariant). Whether undisclosed profiling nonetheless engages rights of access or objection is `CL-DPPA-11` Q5 `[CL-DPPA-11]` | All Persons with a profile row |
| **P-20** | **Domain event store** — `public.domain_events` (`aggregate_id`, `payload`, `metadata`, `recorded_by`), append-only by trigger (ADR-015) | LIVE | Immutable record of what happened, for correctness, audit and reconstruction | Retention is **permanent by architectural design**; how that coexists with the erasure right is the central question of `CL-DPPA-04` `[CL-DPPA-04]` | Every Person referenced by any aggregate |
| **P-21** | **Data-subject rights handling** — `privacy@zukaapp.com` (domain owned since 2026-07-25; **mailbox routing not confirmed live**), rights stub screen | Stub only | Receive and answer access / correction / deletion requests | **Legal obligation** to operate the rights `[CL-DPPA-03]`. No access, correction or deletion RPC is built. The screen previously named an address on a domain owned by an **unrelated third party** — remediation duty, if any, is `CL-DPPA-03` `[CL-DPPA-03]` | Any Person who asks |
| **P-22** | **Security incident and legal-process records** — Part C §C.9 and `LDS-I-08` §10 | PLANNED (this annex creates them) | Evidence that ZUKA detected, assessed and responded | **Legal obligation** to keep an incident record, including for non-notifiable breaches — scope is `CL-DPPA-10` Q4 `[CL-DPPA-10]` | Affected Persons; requesters |
| **P-23** | **Identity verification (Smile Identity)** | **NOT INTEGRATED** | Verify national ID / biometrics on a fraud trigger | Nothing is processed today. Listed so the ROPA has a home for it. The candidate basis is `[[KYC_BASIS]]` — unset, never guessed. **Special-category callout:** this activity would involve biometric data (a facial image / selfie match against an identity document) — the highest-sensitivity category in ZUKA's estate; its status, the basis, and a **mandatory PIA before any activation** are `CL-DPPA-09` `[CL-DPPA-09]`; the PIA is `LDS-I-04`. Do not activate before the PIA completes | (none yet) |
| **P-24** | **Moderation and safety handling** — reports received under `LDS-P-10` (notice-and-takedown), assessment records, takedown and escalation decisions | PLANNED — `LDS-P-10` is drafted; no report intake, moderation store or takedown mechanism is built `[CL-IP-05]` | Assess reported content, act on it, evidence the decision, and escalate child-safety and imminent-harm cases | Candidate bases for counsel — asserted by neither generation of this annex: **legal obligation** where a duty to act exists, and/or **legitimate interest** in platform safety. The takedown regime itself, including any intermediary-liability overlay, is `CL-IP-05` `[CL-IP-05]`; the child-safety escalation posture is per `LDS-I-08` `[CL-DPPA-14]` | Reporters; Persons whose content is reported; third parties appearing in reported content |
| **P-25** | **Instrument-acceptance evidence** — `SubjectAcceptedDocument` events per `LDS_ACCEPTANCE_MODEL.md`, carrying `lds_id`, `version`, canonical `hash`, `surface`, server timestamp | PLANNED — the acceptance model is drafted; the write path is not built | Prove which Person accepted which instrument version, when | Retention purpose is **proof of acceptance** (parallel to P-16); whether *permanent* retention of acceptance evidence has a statutory basis is expressly unresolved — `CL-DPPA-04` Q4 `[CL-DPPA-04]` | Persons who accept an instrument |

**A.1 — Two ROPA-level gaps worth naming, not burying.**

1. **No schema constraint prevents raw PII entering `domain_events.payload`.** "Keep PII
   by reference, never by value" is a drafting convention enforced by review, not by a
   `CHECK`. Because the store is append-only, a single bad payload is **permanently
   unerasable**. Recommended engineering follow-up: a payload guard, or at minimum a test
   that fails on known PII-shaped keys. Flagged for counsel as an aggravating factor in
   `CL-DPPA-04` `[CL-DPPA-04]`.
2. **Every processor row above is unpapered.** ZUKA's own connector register marks several
   of these "pending approval" while they are already in the running client
   `[CL-DPPA-06]`. The ROPA is accurate; it is accurately describing an unpapered estate.

**A.2 — Children's data.** ZUKA's drafting posture is that accounts are for persons 18
and over, but **no age gate or age field exists in code today** (Part D, finding B2), so
ZUKA cannot currently verify that no child's data is processed — the posture is an
intention, not an enforced fact. Whether the 18+ affirmation may ride the single required
sign-up line, or a separate gate or assurance step is required, is decided once at
`[[AGE_ASSURANCE_POSITION]]` (drafting standard §2 and §6) and inherited here, in
`LDS-P-01` §4, `LDS-P-02` §12, `LDS-P-06` and `LDS-P-0S` `[CL-DPPA-14]`.

## Table A-2 — Data categories, recipients, transfers, retention

| ID | Data categories actually held | Recipients / processors | International transfer + basis | Retention (see Part B) |
|---|---|---|---|---|
| **P-01** | `display_name` and `email` — the two identity fields collected at sign-up; `phone_e164` (unique, nullable — **not collected at sign-up**, held only where later given); `auth_user_id`, `locale`, `city`, `country_code`, `avatar_url`, `identity_level`, `verification_level`, two consent booleans, `attributes` JSONB, timestamps. Supabase Auth separately holds credentials/OTP state | **Supabase** (host + Auth) | **Yes — UK/EU (London, `eu-west-2`).** Ground unsettled; **no DPA signed** `[CL-DPPA-06]` | `[[RETENTION_PERSON_INACTIVE]]` |
| **P-02** | No Person record. Network-layer data only (IP, user agent, request path) | **Cloudflare**, **Supabase** | Yes — outside Uganda; no DPA `[CL-DPPA-06]` | `[[RETENTION_EDGE_LOGS]]` (processor-controlled) |
| **P-03** | Device coordinates, in memory only | None — not transmitted to ZUKA | None | Not retained |
| **P-04** | Organiser `person(id)`; Gathering `title`, `description`, `starts_at`, `venue_id`, `max_capacity`, `status`, `is_discoverable`; uploaded poster/template media | **Supabase** (DB + Storage), **Cloudflare** (delivery); public readers once discoverable | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_GATHERING]]` |
| **P-05** | `owner_id`, `original_purchaser_id` (`person(id)` UUIDs), `ticket_ref`, `qr_token` (UUID, rotated on state change), `ticket_type`, `status`, `price_ugx`, `provenance_origin`, `issued_at`, `redeemed_at` | **Supabase** | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_TICKET]]` |
| **P-06** | Sent to the PSP: `customer.email` (auth email, or the synthetic `<person-uuid>@zukaapp.com` fallback), `customer.phonenumber`, `customer.name`, amount, `tx_ref`. Held by ZUKA: transaction reference only | **Flutterwave**; MTN / Airtel downstream | Yes — PSP outside Uganda; **no DPA** `[CL-DPPA-06]`. Note the synthetic email **encodes the `person(id)` UUID** and is disclosed to the PSP — a stable correlator by construction `[CL-DPPA-04]` | `[[RETENTION_PAYMENT_RECORD]]`; tax overlay `[CL-TAX-04]` |
| **P-07** | Attendance fact: `ticket.status = CHECKED_IN` + `redeemed_at` + `gathering_id`; `person_bucket.bucket_id` (122-bit opaque, **lifelong, never rotates**) + `nonce`; `scanner_session.operator_person_id` + bcrypt `pin_hash`; `scanner_pin_attempt` counters | **Supabase**; the scanner device (an organiser-operated phone) | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_ATTENDANCE]]`; `bucket_id` is lifelong by design `[CL-DPPA-11]` |
| **P-08** | `scanner_manifest`: Bloom filter bytes, SHA-256 `ticket_hashes[]`, capacity counts — **no names, no raw IDs**. `offline_scan_log`: raw `qr_token`, `scanned_at`, `local_result`, `server_result`, `conflict_details` | **Supabase**; scanner devices hold a manifest copy locally | Yes; no DPA. Manifest copies also sit **on operator handsets outside ZUKA's control** — an exposure route Part C §C.4 treats as a breach class `[CL-DPPA-11]` | `[[RETENTION_SCAN_LOG]]` |
| **P-09** | Ledger holds `owner_id`, `gathering_id`, `event_type`, counts, `total_amount_ugx`, `at_message_id`, scrubbed numeric `last_status_code`. **No phone column, no message body, no free-text error column.** Phone is resolved at send time and discarded | **Africa's Talking** (Kenya); **Flutterwave** (when the number is resolved from the PSP verify response) | **Yes — Kenya.** Ground unsettled, **no DPA**, notice does not name the processor `[CL-DPPA-07]` | `[[RETENTION_SMS_DISPATCH]]` |
| **P-10** | `fcm_token`, `platform`, `created_at`, `last_seen_at`, `person_id` | **Google FCM** | Yes; no DPA; FCM marked "pending approval" `[CL-DPPA-06]` | `[[RETENTION_DEVICE_TOKEN]]` |
| **P-11** | `consent_marketing` boolean + (future) acceptance event | Would be Africa's Talking / FCM on first use | Yes on first use `[CL-DPPA-07]` | For as long as consent stands, plus a proof-of-consent tail `[CL-DPPA-04]` |
| **P-12** | Stack traces, error type, release, device/OS class, non-PII correlator IDs | **Sentry** | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_SENTRY]]` (processor default until set) |
| **P-13** | IP addresses, request metadata, WAF decisions | **Cloudflare** | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_EDGE_LOGS]]` |
| **P-14** | Map viewport / tile requests, approximate location, IP | **Mapbox** | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_MAPBOX]]` |
| **P-15** | `vendor_company.name`, `logo_url`, `momo_number`, `owner_person_id`; team membership rows; menu content; presence records | **Supabase** | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_VENDOR_RECORD]]` |
| **P-16** | `accepted_by_person_id` UUID + `(template_id, terms_version)`; the same UUID twice in the domain event (`payload.accepted_by`, `recorded_by`). **No raw PII in either store** | **Supabase** | Yes; no DPA `[CL-DPPA-06]` | **Permanent by design** — basis unresolved `[CL-DPPA-04]` |
| **P-17** | Order lines, amounts (UGX minor units), buyer/vendor `person(id)`, `payment_ref` from the PSP | **Supabase**; **Flutterwave** for the reference | Yes; no DPA `[CL-DPPA-06]` | `[[RETENTION_VENDOR_LEDGER]]`; tax overlay `[CL-TAX-04]` |
| **P-18** | Mobile-money MSISDNs + registered names of vendors **and of third parties** | **Supabase** (dark branch, not deployed) | Would be; no DPA. **Do not deploy before the `CL-DPPA-08` ruling** `[CL-DPPA-08]` | `[[RETENTION_VENDOR_FINGERPRINT]]`; no removal path exists `[CL-DPPA-08]` |
| **P-19** | `subject_id`, `pyramid_level`, six NUMERIC dimensions | **Supabase**; no client role may read raw dimensions | Yes; no DPA `[CL-DPPA-06]` | Life of the Person record; `CASCADE` on person delete |
| **P-20** | `aggregate_type`, `aggregate_id`, `event_type`, `payload` JSONB, `metadata` JSONB, `recorded_by` UUID, timestamps | **Supabase** | Yes; no DPA `[CL-DPPA-06]` | **Permanent — no UPDATE, DELETE or TRUNCATE is possible (ADR-015)**. See §B.2 `[CL-DPPA-04]` |
| **P-21** | Whatever the requester puts in the email, plus whatever identity evidence ZUKA asks for | **`[[MAILBOX_PROVIDER]]`** — routing not confirmed live | Yes, once routing is live; no DPA `[CL-DPPA-06]` | `[[RETENTION_RIGHTS_REQUEST]]` |
| **P-22** | Incident and legal-request registers per §C.9 / `LDS-I-08` §10 | `[[ENTITY]]` internal; counsel; regulator when notified | `[[INCIDENT_REGISTER_LOCATION]]` | `[[RETENTION_INCIDENT_RECORD]]` |
| **P-23** | (none processed) | Would be **Smile Identity** | Would be `[CL-DPPA-09]` | `[[RETENTION_KYC_RESULT]]` |
| **P-24** | (none processed today) Would hold: reported-content copy or reference, reporter `person(id)` (or contact where the reporter has no account), subject `person(id)`, category, assessment and decision record, escalation record | **Supabase** (when built); competent authorities where escalation is required per `LDS-I-08` | Would be; no DPA `[CL-DPPA-06]` | `[[RETENTION_MODERATION_RECORD]]`; child-safety subset `[[RETENTION_CHILD_SAFETY]]` `[CL-DPPA-14]` |
| **P-25** | (none processed today) Would hold: `person(id)` reference, `lds_id`, instrument `version`, canonical `hash`, `surface`, server timestamp — **no raw PII by design** (PII-by-reference, §B.2) | **Supabase** | Would be; no DPA `[CL-DPPA-06]` | **Permanent by design** — basis unresolved, `CL-DPPA-04` Q4 `[CL-DPPA-04]` |

---

# PART B — RETENTION SCHEDULE

**B.0 Reading rule.** Every period is `[[RETENTION_*]]` unless a period is
*architecturally* fixed (permanent, or life-of-record). ZUKA does not guess retention
periods: an invented number would be relied on by engineering and would be wrong in a way
nobody re-checks. Counsel sets each value; the fail-closed build rule in the drafting
standard §6 blocks `CLEARED` status while any survive. Five rows carry a **founder's
proposed value** (§B.1.1) — a proposal with provenance, recorded in the clearance memo §5
as counsel's to overrule, never a settled period.

**B.0.1 Relationship to the retention register.**
`docs/architecture/DPPA_RETENTION_REGISTER.md` records store-level entries with
`file:line` precision and remains authoritative for those. This schedule is the
processing-level view a regulator or advocate would ask for. Where they overlap, **the
register wins on mechanism; this schedule wins on purpose and basis. Neither may
contradict the other — a divergence is a defect.** Today the register carries one fully
reconciled entry (vendor terms acceptance — mirrored here at row 16 and at ROPA row
P-16) and names, without reconciling, the future entries this schedule already covers
(ticketing, orders, notifications, trust seeding, the vendor-fee payer).

## B.1 Schedule

| # | Data category | Store(s) | Retention trigger (clock starts) | Period | Deletion / minimisation mechanism today |
|---|---|---|---|---|---|
| 1 | Person identity + contact | `public.person`, `auth.users` | Last authenticated activity, or an erasure request | `[[RETENTION_PERSON_INACTIVE]]` — founder's proposed value: **90 days after account closure** (clearance memo §5, offered to counsel for overruling) | **None built.** No erasure RPC exists; the backlog row `dppa-data-subject-rights-rpc-access` is unstarted `[CL-DPPA-03]` |
| 2 | Consent state (`consent_data_processing`, `consent_marketing`) | `public.person` + acceptance events | Withdrawal, or account closure | Flag dies with the row; **proof-of-consent event is permanent** | Withdrawal is recorded as a new appended event, never a mutation `[CL-DPPA-04]` |
| 3 | Ticket records (free / RSVP) | `public.ticket` | Gathering `ends_at` | `[[RETENTION_TICKET]]` — founder's proposed value: **12 months after the Gathering** (clearance memo §5, offered to counsel for overruling) | `owner_id` FK is `ON DELETE SET NULL` — a person delete orphans the ticket rather than destroying it |
| 4 | Paid ticket + payment reference | `public.ticket`, `commission_debt_ledger.payment_ref` | Transaction date | `[[RETENTION_PAYMENT_RECORD]]`, subject to the **tax floor** `[[RETENTION_TAX_RECORD]]` — which almost certainly exceeds the privacy period and must win where it does `[CL-TAX-04]` | None built; no paid charge has been taken |
| 5 | Attendance records (`CHECKED_IN` + `redeemed_at`) | `public.ticket` | Check-in timestamp | `[[RETENTION_ATTENDANCE]]` — **shortest-justifiable is the right instinct**: attendance plus a stable key is the most re-identifiable dataset ZUKA holds `[CL-DPPA-11]`. Founder's proposed value: **12 months after the Gathering**, the same clock as row 3 (clearance memo §5, offered to counsel for overruling) | None built |
| 6 | Lifelong correlation key | `person_bucket.bucket_id` | Account creation | **Never rotates, by design** — whether that is acceptable, or rotation is required, is `CL-DPPA-11` Q2 `[CL-DPPA-11]` | `ON DELETE CASCADE` from `person` |
| 7 | Offline scan logs | `offline_scan_log` (raw `qr_token`) | `synced_at` | `[[RETENTION_SCAN_LOG]]` — reconciliation artefacts; a short window is defensible | None built. `CASCADE` from `scanner_session` |
| 8 | Scanner manifests on device | Operator handsets | Manifest `valid_until` | `[[RETENTION_MANIFEST_DEVICE]]` — must be **shorter than server-side**; a stale manifest on a lost phone is a breach class (§C.4) | Client-side expiry only; no remote wipe exists |
| 9 | Scanner session credentials | `scanner_session.pin_hash`, `scanner_pin_attempt` | Session `expires_at` / deactivation | `[[RETENTION_SCANNER_SESSION]]` | bcrypt hash, never returned to any client role |
| 10 | SMS dispatch ledger | `notification_dispatch` | Terminal state (`SENT`/`NO_PHONE`/`DEAD`) | `[[RETENTION_SMS_DISPATCH]]` | Phone is never persisted; ledger holds correlators only |
| 11 | Push device tokens | `person_device_token` | `last_seen_at` | `[[RETENTION_DEVICE_TOKEN]]` — a stale token is dead weight and should age out | Per-person LRU cap evicts; `CASCADE` on person delete |
| 12 | Error/monitoring data | Sentry | Event capture | `[[RETENTION_SENTRY]]` — processor default applies until ZUKA sets one; **setting it is a config action available today**. Founder's proposed value: **90 days** (clearance memo §5, offered to counsel for overruling) | Processor-side retention settings |
| 13 | Edge/CDN logs | Cloudflare | Request | `[[RETENTION_EDGE_LOGS]]` | Processor-controlled |
| 14 | Gathering content incl. uploaded posters | `gathering`, Supabase Storage | Gathering `ends_at` or takedown | `[[RETENTION_GATHERING]]` — founder's proposed posture for Person-posted content: **kept until deleted by the Person or until account closure** (clearance memo §5, offered to counsel for overruling — note this is a trigger, not a period) | Takedown mechanism **not built** `[CL-IP-05]` |
| 15 | Vendor company + team records | `vendor_company`, `vendor_team*` | Last activity / relationship end | `[[RETENTION_VENDOR_RECORD]]` | `owner_person_id` is `ON DELETE RESTRICT` — deliberately blocks cascade |
| 16 | Vendor terms acceptance | `vendor_terms_acceptance` | Acceptance | **Permanent by design.** Table is INSERT-only by explicit `REVOKE UPDATE, DELETE`; event is ADR-015 append-only. Statutory basis for permanence unresolved `[CL-DPPA-04]` | Not deletable — by construction. Register entry 1 (§B.0.1) is authoritative on mechanism |
| 17 | Vendor orders + commission ledger | `vendor_order`, `commission_debt_ledger` | Order/settlement date | `[[RETENTION_VENDOR_LEDGER]]`, tax floor applies `[CL-TAX-04]` | None built |
| 18 | Vendor payment fingerprint | VS-1 tables (dark) | Declaration | `[[RETENTION_VENDOR_FINGERPRINT]]` | **Additive-only, no removal path** — a known defect held behind the `CL-DPPA-08` gate `[CL-DPPA-08]` |
| 19 | Trust profile | `trust_profile` | Profile creation | Life of the Person record | `ON DELETE CASCADE` from `person` |
| 20 | Domain events | `domain_events` | Emission | **Permanent — architecturally undeletable (ADR-015)** | None possible. See §B.2 `[CL-DPPA-04]` |
| 21 | Rights-request correspondence | Mailbox | Request closed | `[[RETENTION_RIGHTS_REQUEST]]` — long enough to evidence the response, no longer `[CL-DPPA-03]` | Manual |
| 22 | Incident register | `[[INCIDENT_REGISTER_LOCATION]]` | Incident close | `[[RETENTION_INCIDENT_RECORD]]` `[CL-DPPA-10]` | Manual |
| 23 | Legal-process register | Per `LDS-I-08` §10 | Request close | `[[RETENTION_LEGAL_REQUEST_LOG]]` `[CL-IP-05]` | Manual |
| 24 | **Database backups / PITR** | Supabase-managed | Snapshot time | `[[RETENTION_BACKUP_WINDOW]]` — **not configured or verified by ZUKA** | **None.** A backup taken before an erasure still contains the erased data until it ages out. A real hole, named here rather than assumed away `[CL-DPPA-04]` |
| 25 | Moderation and safety records (P-24) | Moderation stores — PLANNED, not built | Report closed / decision made | `[[RETENTION_MODERATION_RECORD]]` — founder's proposed value: **3 years** (clearance memo §5, offered to counsel for overruling) | None — the store does not exist yet `[CL-IP-05]` |
| 26 | Child-safety records (subset of row 25) | Same stores; escalations per `LDS-I-08` | Report closed | `[[RETENTION_CHILD_SAFETY]]` — deliberately carried **without** a founder proposal; likely longer than row 25, and interacts with any preservation duty `[CL-DPPA-14]` `[CL-DPPA-10]` | None — as row 25 |

**B.1.1 Founder's proposed periods — provenance and rationale.** Five values above (rows
1, 3, 5, 12, 25 — with row 14 carrying a proposed *trigger*) originate from the founder's
2026-07-31 drafting decisions, recorded in the clearance memo §5 as **proposals offered
to counsel for overruling**. They are annotations on unset `[[RETENTION_*]]` tokens, not
resolved values: the fail-closed build rule still treats every one as open. The two
rationales worth preserving verbatim from that decision record:

- **Why 90 days for account details (row 1).** Long enough to restore an account closed
  in error or by compromise, short enough that a closed account is genuinely gone. A
  shorter window makes accidental deletion unrecoverable; a longer one is retention
  without a purpose.
- **Why moderation records run longer (row 25).** A repeat-infringer policy that cannot
  see past incidents cannot identify a repeat infringer. The period must outlast the
  pattern it exists to detect.

## B.2 The append-only tension — stated honestly, not resolved

This is the deepest conflict between ZUKA's constitution and the DPPA, and this annex
does not pretend to settle it `[CL-DPPA-04]`.

**The architecture.** ADR-015 makes `public.domain_events` append-only and enforces it
with three triggers (`BEFORE UPDATE`, `BEFORE DELETE`, `BEFORE TRUNCATE`) that raise an
exception unconditionally. Corrections are made by appending a compensating event. This
is not a policy that can be waived at runtime — it is a database-level invariant.

**The intended reconciliation ("PII-by-reference").** Per
`docs/concepts/CONCEPT_EventStore_PII_Erasure.md` (Option 1 — a concept in design space,
not settled law): immutable stores carry only a `person(id)` UUID and non-identifying
facts. Erasable identifying data lives in the mutable `public.person` row. An erasure
request is therefore honoured as a **`person`-row action** — redact or crypto-shred the
identifying columns — after which every retained UUID becomes an *orphaned pseudonym*:
it still proves that something happened and to which aggregate, but no longer resolves
to a living person's identity. The retention register (§B.0.1) records the same posture
at store level.

**Five reasons this is not yet a compliance answer, all for counsel:**

1. **Is an orphaned pseudonym still personal data in ZUKA's hands?** ZUKA controls the
   (now-redacted) mapping table and could in principle reconstruct identity from PSP
   references — and the synthetic checkout email `<person-uuid>@zukaapp.com` disclosed to
   Flutterwave hard-codes the UUID into the payment record. `CL-DPPA-04` Q2 `[CL-DPPA-04]`.
2. **Redaction or cryptographic erasure?** No crypto-shred keyring exists. If key
   destruction is required, the fix is architectural and expensive. `CL-DPPA-04` Q3
   `[CL-DPPA-04]`.
3. **Deletion of a `person` row is often impossible today.** `gathering.organiser_id`,
   `scanner_session.operator_person_id`, `vendor_company.owner_person_id` and
   `vendor_terms_acceptance.accepted_by_person_id` are all `ON DELETE RESTRICT`. Anyone
   who has ever created a Gathering, run a door, or owned a vendor company **cannot have
   their row deleted at all** — only redacted in place. The RESTRICTs are deliberate (they
   protect consent and contract evidence), but their combined effect is that "delete my
   account" cannot mean row deletion for the most engaged Persons `[CL-DPPA-04]`.
4. **Nothing is built.** There is no erasure RPC, no `PersonDataErased` compensating
   event, no redaction routine, and no erasure runbook. The posture above is a *design*,
   not a capability. Shipping the rights screen ahead of the mechanism is the
   `CL-DPPA-03` defect `[CL-DPPA-03]`.
5. **Backups outlive erasure** (row 24). Even a perfect redaction leaves the pre-erasure
   state in snapshots for `[[RETENTION_BACKUP_WINDOW]]` `[CL-DPPA-04]`.

**What ZUKA proposes to do while waiting for the ruling** — engineering, not law:

- Do not deploy VS-1 (P-18) or any store with no removal path `[CL-DPPA-08]`.
- Add a payload guard so raw PII cannot reach `domain_events` (§A.1.1).
- Build the redaction routine and the `PersonDataErased` compensating event so the posture
  is *executable* the day counsel rules, in whichever shape is ruled — the ADR for this is
  named but unwritten (`CONCEPT_EventStore_PII_Erasure.md` §3, §5).
- Set an explicit Sentry retention (row 12) and record the backup window (row 24), both of
  which are configuration actions available today.

**Verify with qualified Ugandan legal counsel before proceeding.**

---

# PART C — BREACH NOTIFICATION RUNBOOK

**C.0 The runbook's own preconditions are unmet.** There is no `[[ENTITY]]`, no
`[[DPO_CONTACT]]`, no PDPO registration, and no `[[INCIDENT_OWNER]]`. No DPA obliges any
processor to tell ZUKA anything within any window `[CL-DPPA-10]`. §C.12 states the
registration and DPO position in one table. This runbook is written so that when those
gaps close the response capability already exists — and so that in the meantime the
founder is not improvising. Every step is executable by one person.

**Notification deadline is `[[BREACH_DEADLINE]]`.** Internal documents have been assuming
72 hours. That assumption is **not adopted here**: the applicable standard, what starts
the clock, and what "immediately" means if that is the standard, are `CL-DPPA-10` Q1
`[CL-DPPA-10]`. Until counsel fixes the value, operate to the **shortest plausible
reading** — treat the clock as running from the moment of *reasonable belief*, and aim to
notify without delay.

## C.1 Definitions used in this runbook

- **Incident** — any suspected loss of confidentiality, integrity or availability of
  personal data or of the systems holding it.
- **Breach** — an incident where, after triage, there is **reasonable belief** that
  personal data has been accessed, disclosed, altered, lost or destroyed without
  authorisation. Reasonable belief starts the clock `[CL-DPPA-10]`.
- **Clock start (T0)** — the moment `[[INCIDENT_OWNER]]` forms reasonable belief. Record
  T0 in writing at the moment it is formed; a reconstructed T0 is a second problem.

## C.2 Detection — how an incident reaches ZUKA

| Source | Signal | Who sees it today |
|---|---|---|
| Sentry | Error spike, auth anomaly, unexpected `42501`/RLS denials at volume | Founder |
| Supabase | Auth alerts, unusual query volume, storage egress spike, service advisory | Founder |
| Processor notice | Email from Supabase / Flutterwave / Africa's Talking / Cloudflare / Sentry / FCM / Mapbox | Founder — **no contractual window obliges any of them to send one** `[CL-DPPA-10]` |
| External report | Message to `privacy@zukaapp.com` or any public channel — **routing not confirmed live**; fix before launch `[CL-DPPA-03]` | Founder |
| Secret exposure | A key committed to git, leaked in a screenshot, or found in a public paste | Founder |
| Physical / device | A scanner handset holding an offline manifest is lost or stolen (P-08); an unlocked device left at a gate | Organiser → founder, by a route that **does not exist yet** — create one before the first live door |
| Self-discovery | Founder notices a defect (e.g. an RPC returning more than intended) | Founder |

**Standing instruction:** any of the above is logged in the incident register (§C.9) even
if it turns out to be nothing. A register with only real breaches in it proves nothing
about vigilance.

## C.3 First 60 minutes — contain, then think

Do these in order. Do not wait for certainty; containment is reversible, disclosure is not.

1. **Write down the time and what you saw.** One line, timestamped. This becomes T0 or the
   pre-T0 record.
2. **Stop the bleeding.**
   - Suspected credential exposure → rotate the affected secret in Supabase Vault /
     provider console immediately; rotate the Supabase service-role key and JWT secret if
     either could be implicated.
   - Suspected data-exfiltration path in an RPC or Edge Function → revoke the function's
     `EXECUTE` grant from client roles, or take the function offline. A `REVOKE` is faster
     and safer than a fix.
   - Suspected client-side exposure → flip the relevant feature flag off and ship.
   - Suspected door/manifest compromise → deactivate the `scanner_session`
     (`is_active = false`), which invalidates the PIN path.
3. **Preserve evidence. Do not delete anything.** Do not "clean up" logs, do not drop the
   suspect rows. `domain_events` cannot be altered anyway (ADR-015) — that property is an
   evidentiary asset here, not only a constraint.
4. **Snapshot what you can:** log excerpts, query results, Sentry issue links, provider
   status pages, the exact commit SHA deployed.
5. **Do not notify anyone outside ZUKA yet** — not the regulator, not Persons, not
   publicly. Notification content is decided at §C.6/§C.7, after triage and counsel.

## C.4 Triage — the six questions (target: within 4 hours of detection)

*(The 2026-07-31 draft of this annex proposed a 24-hour assessment window instead. The
tighter 4-hour target is kept as the internal standard; the discrepancy is put to
counsel with the rest of `CL-DPPA-10` rather than silently averaged.)*

Answer in writing, in the incident register. "Unknown" is a permitted answer and must be
recorded as such rather than guessed.

1. **What data?** Map to Part A row IDs (P-01 … P-25). Identify categories precisely:
   identifiers, contact details, attendance records, `bucket_id`, payment references,
   trust dimensions, credentials.
2. **Whose?** Which data subjects, and roughly how many. If unknown, state the upper bound.
3. **How?** Route of exposure — RLS/grant defect, leaked credential, processor incident,
   lost device, misdirected message, insider action.
4. **When, and is it still open?** Window of exposure; whether containment closed it.
5. **Who has it?** Attacker unknown, a specific third party, an unrelated Person, a
   processor's staff, the public internet.
6. **What is the realistic harm?** Identity exposure, physical safety (attendance data
   revealing a person's movements is the case ZUKA worries about most), financial loss,
   account takeover, discrimination or reputational harm.

## C.5 Severity classification

| Severity | Definition | ZUKA-specific examples | Action |
|---|---|---|---|
| **SEV-1** | Identifying personal data of real Persons exposed outside ZUKA, or credentials enabling that; or any exposure creating a physical-safety risk | `public.person` rows readable by an unauthorised party; Supabase service-role key leaked; **attendance history linked to identity** exposed; raw `trust_profile` dimensions exposed (an RLS invariant breach); `scanner_session.pin_hash` set exposed | Treat as notifiable. Engage counsel **immediately**. Prepare regulator notice (§C.6) **and** data-subject notice (§C.7) in parallel |
| **SEV-2** | Pseudonymous or narrow-scope personal data exposed, or a defect that could have exposed data but for which exploitation is unconfirmed | Raw `qr_token` values from `offline_scan_log` exposed; a lost scanner handset holding a valid manifest of SHA-256 hashes; `person_device_token` FCM tokens exposed; a grant/RLS defect found by ZUKA with no evidence of access | Engage counsel **within 12 hours**. Counsel decides notifiability; default posture is to notify if in doubt |
| **SEV-3** | No personal data at risk; availability-only, or fully internal | Outage with no data exposure; a defect in a dark, undeployed branch; a vulnerability report with no working path | Log in the register, remediate, no notification. Register entry is still mandatory `[CL-DPPA-10]` |

Escalation is one-way: if new facts arrive, severity may rise but never quietly falls —
record the reclassification and why.

## C.6 Decision and regulator notification

**Who decides.** `[[INCIDENT_OWNER]]` classifies and decides. **No one else may decide, and
the decision may not be delegated to an automated system** (ADR-014: systems flag, people
act). Today no incident owner is appointed, so the founder holds the role by default —
which is exactly the gap `CL-DPPA-10` exists to close `[CL-DPPA-10]`.

**Counsel is consulted before any external notification.** ZUKA is not competent to decide
notifiability. If counsel is unreachable within the window, notify the regulator rather
than miss the deadline, and say in the notice that the assessment is preliminary.

**Notify** `[[REGULATOR_CHANNEL]]` **within `[[BREACH_DEADLINE]]` of T0.** The regulator
is expected to be the **Personal Data Protection Office (PDPO)**, Uganda's data-protection
authority; `[[REGULATOR_CHANNEL]]` stays a placeholder because the correct intake channel
(portal, address, form) is unverified and counsel confirms it `[CL-DPPA-10]`. Required
contents are `CL-DPPA-10` Q2; the template below is ZUKA's best reconstruction and must be
checked against counsel's answer before first use `[CL-DPPA-10]`.

```
BREACH NOTIFICATION — [[ENTITY]]
To:            [[REGULATOR_CHANNEL]]  (Personal Data Protection Office)
From:          [[INCIDENT_OWNER]], [[ENTITY]], [[ENTITY_ADDRESS]]
Contact:       [[DPO_CONTACT]]
Reference:     ZUKA-INC-<YYYY>-<NNN>
Notification:  initial | supplementary | final

1. When we became aware (T0), and how.
2. Nature of the breach (route of exposure; whether still open).
3. Categories of personal data involved — by ROPA row (P-xx) and category.
4. Categories and approximate number of data subjects affected.
5. Likely consequences for those data subjects.
6. Measures taken to contain (with timestamps) and to mitigate harm.
7. Whether data subjects have been or will be notified, by what channel, and when.
8. Processor involvement, if any, and what that processor has told us.
9. What we do not yet know, and when we expect to know it.

Signed: [[INCIDENT_OWNER]]  ·  Date/time:
```

**Incomplete information is not a reason to miss the deadline.** File an initial notice
with what is known, mark it initial, and supplement.

## C.7 Notification to affected Persons

**When.** Where the breach is likely to result in harm to the Person. The threshold, and
whether it differs from the regulator threshold, is `CL-DPPA-10` Q1 `[CL-DPPA-10]`. ZUKA's
standing posture: **if in doubt, tell them** — and where physical safety could be
implicated (attendance and movement data, P-07), tell them regardless of whether the legal
threshold is met.

**How.** In-app notice on next open **plus** the channel most likely to reach them: SMS via
P-09 where a number is available (transactional, no opt-out needed), email where held.
Never a channel that is itself compromised.

**Content — plain language, no minimising, no jargon:**

```
Subject: Important — a security incident affecting your ZUKA account

What happened:      <one sentence, plain, no euphemism>
When:               <date the exposure occurred; date we found out>
What was involved:  <the actual categories — say "your phone number", not "certain identifiers">
What was NOT involved: <state this only if verified>
What we have done:  <containment, in plain terms>
What you should do: <specific, achievable steps — e.g. re-secure your account, watch for
                     messages claiming to be from ZUKA>
Who to contact:     [[DPO_CONTACT]]
We have notified [[REGULATOR_CHANNEL]] on <date>.
We are sorry. <no excuses, no blame-shifting to a processor>
```

Translation: the summary of any Person-facing breach notice is issued in **English and
Luganda** for the Kampala launch cohort, consistent with the drafting standard §3.

## C.8 Processor breaches

A breach at Supabase, Flutterwave, Africa's Talking, Cloudflare, Sentry, FCM, Mapbox or
Smile Identity may trigger **ZUKA's own** obligations, since ZUKA is the controller of the
data they hold for it — `CL-DPPA-10` Q3 `[CL-DPPA-10]`.

Today **no DPA obliges any of them to notify ZUKA at all, let alone within a window.**
Until DPAs exist (`LDS-D-00`), ZUKA's only detection route is the processor's public status
page or a general customer email. On learning of a processor incident:

1. Run §C.4 triage as if it were ZUKA's own — because for notification purposes it is.
2. Ask the processor, in writing, the six triage questions. Record the answers and the date
   asked, so any delay is attributable.
3. Do not repeat a processor's characterisation ("no customer data affected") as ZUKA's own
   finding. Attribute it.
4. Add the incident to the DPA negotiation record: a real incident with no contractual
   notification window is the strongest possible argument for the clause ZUKA needs.

## C.9 Record-keeping — the incident register

**Every incident is logged, including SEV-3 and including breaches assessed as
non-notifiable.** What must be kept even for non-notifiable breaches is `CL-DPPA-10` Q4
`[CL-DPPA-10]`. Register location: `[[INCIDENT_REGISTER_LOCATION]]`. Retention:
`[[RETENTION_INCIDENT_RECORD]]`.

One row per incident, with these fields:

```
ref                  ZUKA-INC-<YYYY>-<NNN>
detected_at          when a human first saw the signal
t0_reasonable_belief when reasonable belief formed (the clock start) + who formed it
source               detection route (§C.2)
ropa_rows            affected Part A row IDs
data_categories      precise categories
subjects_affected    count or upper bound; "unknown" if unknown
severity             SEV-1 | SEV-2 | SEV-3 (+ any reclassification and reason)
containment          actions + timestamps
counsel_engaged      who, when, what was asked
notifiable           yes | no + the reasoning, and who decided
regulator_notified   yes/no, when, reference
subjects_notified    yes/no, when, channel, how many reached
processor_involved   which, what they said, when
root_cause           technical cause
remediation          what changed; commit SHA / ADR / migration
closed_at            when closed, by whom
review_done          link to the §C.10 review
```

## C.10 Post-incident review

Within **10 business days** of closing any SEV-1 or SEV-2 (and any SEV-3 that revealed a
systemic weakness) — *(the 2026-07-31 draft proposed 14 calendar days; the 10-business-day
standard is kept and the discrepancy is noted to counsel alongside `CL-DPPA-10`)*:

1. **Timeline** — detection to containment to notification, with the gaps named.
2. **Root cause** — technical and procedural. "Human error" is not a root cause; the
   absence of the control that would have caught it is.
3. **Did the runbook work?** Which step was slow, ambiguous, or impossible to execute
   alone. Amend this annex in the same review — a runbook that is not corrected after use
   will not be trusted next time.
4. **Structural fix.** If the cause is architectural, raise an **ADR**; if it changes a
   data flow, update Part A; if it changes a period, update Part B.
5. **Disclosure follow-up** — is a supplementary regulator notice owed? Did every notified
   Person actually receive it?

## C.11 Readiness actions ZUKA can take before launch (no counsel needed)

1. Confirm `privacy@zukaapp.com` routing is live and monitored — the detection route in
   §C.2 depends on it `[CL-DPPA-03]`.
2. Create the incident register file and record its location here.
3. Write down the rotation procedure for every secret (Supabase service-role key, JWT
   secret, Flutterwave keys, Africa's Talking key) — §C.3 step 2 assumes it exists.
4. Set an explicit Sentry retention and record the Supabase backup/PITR window (Part B rows
   12 and 24).
5. Create a route for an organiser to report a lost scanner handset (§C.2).
6. Run one tabletop drill against a SEV-1 scenario — "the service-role key is in a public
   repo" — and time each step. Repeat at `[[DRILL_CADENCE]]`.
7. Appoint `[[INCIDENT_OWNER]]` the day `[[ENTITY]]` exists.

## C.12 Registration and Data Protection Officer — the readiness position

One table, so the honest state of DPPA readiness is visible in one place:

| Item | Status |
|---|---|
| PDPO registration | **Not done.** Blocked on incorporation — LDS-C-01 `[CL-DPPA-01]` |
| Data Protection Officer designated | **No.** Whether one is required is open `[CL-DPPA-01]` |
| Processor DPAs signed | **None**, against 8 active or pending processors `[CL-DPPA-06]` |
| Data-subject request channel | Mailbox routing at `privacy@zukaapp.com` (P-21, via `[[MAILBOX_PROVIDER]]`) **not confirmed live** `[CL-DPPA-03]` |
| Access / correction / deletion RPC | **Not built** — backlog item open `[CL-DPPA-03]` |

**These five are the honest state of DPPA readiness.** Nothing in Parts A–C changes the
fact that the operable machinery behind them is largely absent. This annex describes a
system that must be built, not one that exists. (Incident intake, when a report arrives,
follows §C.2 — the rights mailbox is a detection route, not the incident-handling inbox;
`[[DPO_CONTACT]]` is the data-protection contact, not an incident role.)

**Verify with qualified Ugandan legal counsel before proceeding.**

---

# PART D — BUILD FINDINGS IMPORTED FROM LDS-P-06 (B1–B4)

The 2026-07-31 `LDS-P-06` draft carried these four findings in its own §5. A hashed
acceptance body must not embed ZUKA's defect register (merge plan flag H5), so the P-06
merge removes them from the hashable body and points here — this annex is their
permanent home. They are **engineering findings against the current code**, not counsel
questions; each names the change required before the P-06 copy can ship truthfully.

| # | Finding | Required change |
|---|---|---|
| **B1** | `consent_data_processing` is captured as a **required** boolean and blocks account creation | Retire it as a consent. Core processing is contract-necessity; the flag becomes acceptance of the agreement, or is removed entirely in favour of the acceptance event `[CL-DPPA-05]` |
| **B2** | No age field, no attestation, nowhere in sign-up | Add the 18+ affirmation to the required line and the refusal path (P-06 §3.4); the gate-or-single-line question is `[[AGE_ASSURANCE_POSITION]]` `[CL-DPPA-14]` |
| **B3** | `consent_marketing` is captured but **read by no send path** | Either wire the send path to check it before any marketing send, or do not present the box until a send path exists `[CL-DPPA-05]` |
| **B4** | Legacy accounts carry no stashed consent and are treated as "not set up" | Confirm they are never defaulted true, and decide the re-acceptance route for them before the pilot — whether a later-captured flag is valid when first relied on is `CL-DPPA-05` Q3 `[CL-DPPA-05]` |

**B3 is the sharpest of these.** A consent box that no code consults is worse than no
box: it collects a preference the product then ignores, and evidences a permission ZUKA
cannot show it honoured.

These findings cross-reference ROPA rows P-01 (B1, B4), P-11 (B3) and §A.2 (B2). When a
finding is closed in code, strike it here with the closing commit SHA — do not delete the
row; the record that the defect existed and was fixed is part of the readiness evidence.

**Verify with qualified Ugandan legal counsel before proceeding.**

---

## Version block

```yaml
lds_id: LDS-I-0A
title: DPPA Operations Annex — ROPA, Retention Schedule, Breach Notification Runbook
version: 1.0.0
counsel_status: DRAFT
date: 2026-08-01
audience: internal
requires_acceptance: false
effective_date: null
changelog:
  - "2026-07-27 | initial draft (2026-07-28 generation, bodies/)"
  - "2026-08-01 | generation merge per MERGE_PLAN_2026-07-31 (base 07-28, grafts from 07-31)"
matters_relied_on:
  - CL-DPPA-01   # regulator registration + DPO — why [[ENTITY]]/[[DPO_CONTACT]] are open; §C.12
  - CL-DPPA-04   # erasure vs the append-only event store — Part B §B.2; P-25 permanence Q4
  - CL-DPPA-10   # breach-notification readiness — Part C in its entirety
matters_referenced:
  - CL-DPPA-02, CL-DPPA-03, CL-DPPA-05, CL-DPPA-06, CL-DPPA-07, CL-DPPA-08
  - CL-DPPA-09, CL-DPPA-11, CL-DPPA-14, CL-COMMS-03, CL-COMMS-06, CL-CONSUMER-05
  - CL-IP-05, CL-NPS-01, CL-NPS-05, CL-STRAT-02, CL-TAX-04
open_placeholders:
  entity:      [[ENTITY]], [[ENTITY_ADDRESS]], [[DPO_CONTACT]], [[INCIDENT_OWNER]]
  regulator:   [[REGULATOR_CHANNEL]], [[BREACH_DEADLINE]]
  operational: [[INCIDENT_REGISTER_LOCATION]], [[MAILBOX_PROVIDER]], [[DRILL_CADENCE]]
  decide-once: [[AGE_ASSURANCE_POSITION]], [[ORGANISER_DATA_ROLE]]
  lawful-basis: [[PUSH_BASIS]], [[KYC_BASIS]]
  retention:   [[RETENTION_PERSON_INACTIVE]], [[RETENTION_TICKET]], [[RETENTION_ATTENDANCE]],
               [[RETENTION_PAYMENT_RECORD]], [[RETENTION_TAX_RECORD]], [[RETENTION_SCAN_LOG]],
               [[RETENTION_MANIFEST_DEVICE]], [[RETENTION_SCANNER_SESSION]],
               [[RETENTION_SMS_DISPATCH]], [[RETENTION_DEVICE_TOKEN]], [[RETENTION_SENTRY]],
               [[RETENTION_EDGE_LOGS]], [[RETENTION_MAPBOX]], [[RETENTION_GATHERING]],
               [[RETENTION_VENDOR_RECORD]], [[RETENTION_VENDOR_LEDGER]],
               [[RETENTION_VENDOR_FINGERPRINT]], [[RETENTION_RIGHTS_REQUEST]],
               [[RETENTION_INCIDENT_RECORD]], [[RETENTION_LEGAL_REQUEST_LOG]],
               [[RETENTION_KYC_RESULT]], [[RETENTION_BACKUP_WINDOW]],
               [[RETENTION_MODERATION_RECORD]], [[RETENTION_CHILD_SAFETY]]
governing_law_forum: [[GOVERNING_LAW_FORUM]]
supersedes: null
related_instruments: LDS-C-01, LDS-D-00, LDS-I-04, LDS-I-08, LDS-I-10, LDS-I-13,
                     LDS-P-02, LDS-P-06, LDS-P-10
```

*Subordinate to SOUL.md and ZukaBibleV4. Legal outputs are inputs for qualified Ugandan
counsel, never final advice (CLAUDE.md §8).*
