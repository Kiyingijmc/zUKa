# ZUKA — Counsel Clearance Dossier

**Version:** v1.3  ·  **Date:** 2026-07-26  ·  **Jurisdiction:** Uganda (primary)
**Prepared by:** ZUKA (Kiyingi James, founder), with automated drafting assistance.

> **v1.3 changelog.** Incorporation tranche: CL-STRAT-02 gains Q6–Q10 (objects clause,
> holding-out, narrowing cost, statutory officers, entity form); new matter **CL-IP-06**
> (ZUKA trade mark — search before name reservation); CL-NPS-06 refreshed for refund
> posture X; briefing-order tranches added; non-discharge rule added. Matter count
> **56 → 57**. Facts verified against extracted official texts (Companies Act 2012,
> Companies Regulations 2023, SMC Form 1, URSB model SMC articles, URSB TM First
> Schedule, BoU NPS FAQ, OBRS FAQ) — see the briefing pack's annex for pinpoints.

> **v1.2 changelog.** Adds **Part H — matters surfaced while designing the Legal
> Document System (LDS)**: `CL-LDS-01` (AML/CFT accountable-person status),
> `CL-LDS-02` (attendee image rights at gatherings), `CL-LDS-03` (chargeback /
> payment-dispute allocation). These three are cross-referenced by the LDS register
> (`docs/legal/lds/LDS_REGISTER.md`); defining them here closes the register's only
> dangling references. No existing matter was altered.

**ZUKA in one paragraph.** ZUKA is participation infrastructure that begins as an
entertainment discovery and event-ticketing product for Kampala, Uganda, and is
intended to grow into community, trust and opportunity coordination across Africa.
The live product is a mobile app (Flutter) on a single Supabase/PostgreSQL backend,
with payments routed through Flutterwave (MTN and Airtel mobile money), SMS through
Africa's Talking, and identity verification through Smile Identity. It is built and
operated by a single founder and is, at the date of this document, pre-launch.

---

> ## STATUS OF THIS DOCUMENT — READ BEFORE RELYING ON ANYTHING BELOW
>
> This is **ZUKA's own preparatory record**, compiled internally with automated
> assistance to organise the questions ZUKA needs a qualified Ugandan advocate to
> answer. **It is not legal advice and it contains no legal conclusions.** Every
> "ZUKA's current position" below is a *position taken by a non-lawyer founder*,
> not a determination of law. Where a statute or instrument is named, it is named
> to help counsel locate the issue, not to assert that it applies or how. **Counsel's
> written ruling governs and supersedes any position stated here.** Nothing in this
> document should be read as, or relied upon as, legal advice by anyone.

---

## How to use this document

- Matters are grouped into **Parts A–H** by subject. Each matter has a stable
  identifier (for example `CL-DPPA-03`) so that questions, replies and follow-up
  actions can all cite the same handle over the life of the engagement.
- Each matter is presented as: **Question(s) for counsel → ZUKA's current position
  → Why it matters → Evidence**, and ends with an empty **COUNSEL RULING** block for
  the advocate to complete (ruling, required action, deadline/trigger, advocate, date).
- **Priority** on each matter is ZUKA's own triage, not a legal grading:
  *BLOCKS-LAUNCH* (should be resolved before any real user data is processed or any
  paid transaction is taken), *BLOCKS-SCALE* (before growth beyond the initial pilot),
  or *ADVISORY* (forward-looking or dormant).
- Completed rulings are also logged in **Appendix B — Counsel Response Log**, which
  accumulates as the engagement proceeds. This markdown file is the living record;
  the PDF is a point-in-time rendering of it.

## Glossary (product terms used below)

| Term | Meaning in ZUKA |
|---|---|
| Gathering | An event (the app may label it "Event"; the data model calls it a Gathering). |
| Person | An individual user record (ZUKA does not use the word "User" internally). |
| Organiser | The Person who creates and runs a Gathering and sells its tickets. |
| Vendor | An in-event seller (food, drinks, merchandise, services) discoverable during a live Gathering. |
| Vendor credential | A scannable pass/ticket proving a vendor is present at a specific Gathering; also the fee a vendor pays ZUKA. |
| Vendor fingerprint | A set of a vendor company's mobile-money numbers (and their registered names) kept to detect a debtor opening a new account. |
| Smart Bucket | ZUKA's per-person scannable credential used at entry gates. |
| STK push | A mobile-money prompt sent to a payer's handset to approve a charge by PIN. |
| DRL | ZUKA's internal "data readiness level" gate; immature data ships no intelligence. |

---

## Read these first


**Two facts counsel must confirm first, because most priorities depend on them:**
1. **Deployment status.** ZUKA appears to be **pre-hosted-deploy** — `/home/kiyingijmc/zuka/docs/architecture/ZUKA_AUTH_HARDENING_CHECKLIST.md` lists "blocking before hosted deploy" items all unticked, and paid ticketing sits behind a `const false` flag (`/home/kiyingijmc/zuka/lib/core/config/feature_flags.dart`). Several matters below are flagged "already non-compliant *if* live" — the founder must confirm whether any real (non-founder) user data has been processed.
2. **Corporate entity.** No incorporation document exists anywhere in the repo (see CL-STRAT-02). Every contract, registration and licence question below depends on knowing *who the legal person is*.

**Briefing order — ask these first.** Brief and obtain rulings in this order; Tranche 1 is
one conversation, and its rulings change what Tranche 2 must be asked:

- **Tranche 1 (entity, objects, money posture, marks):** CL-STRAT-02 (incl. Q6–Q10) ·
  CL-NPS-01 · CL-STRAT-01 · CL-IP-06 · CL-NPS-06 (its 2026-07-26 refund-posture update).
  Delivered as the CL-STRAT-02 briefing pack
  (`docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md`).
- **Tranche 2 (unlocked by Tranche 1):** CL-DPPA-01 · CL-DPPA-02 · CL-NPS-09 · CL-TAX-01 ·
  CL-TAX-02 · CL-CONSUMER-05 · CL-STRAT-06 — then the remainder of this dossier.

**Matters where ZUKA's built behaviour may ALREADY be non-compliant (not merely unclear) — counsel should read these first **once the entity is known**:**
CL-DPPA-01 · CL-DPPA-02 · CL-DPPA-03 · CL-DPPA-06 · CL-DPPA-07 · CL-DPPA-10 · CL-CONSUMER-01 · CL-CONSUMER-02 · CL-TAX-01

---

---

## Executive matter table

All 57 matters (Parts A–H). BLOCKS-LAUNCH items are the founder's triage of what should be
resolved before any real personal data is processed or any paid transaction is taken;
counsel may re-prioritise. Detail for each is in the matter blocks that follow.

Completing incorporation discharges **CL-STRAT-02 only**: it downgrades no other matter's
priority, unblocks no Part A item, and does not change the paid-ticketing gate —
`paidTicketingEnabled` flips only on a written CL-NPS-01 + CL-NPS-09 ruling plus a built
organiser subaccount split (ADR-026) — and those are necessary, not sufficient: other
matters also block paid-flag ON (CL-NPS-02, CL-CONSUMER-01, CL-CONSUMER-03) and first
paid sale (CL-NPS-06, CL-CONSUMER-02).


| ID | Title | Part | Priority | Blocks |
|---|---|---|---|---|
| CL-DPPA-01 | Regulator registration + Data Protection Officer | A | BLOCKS-LAUNCH | any hosted deploy |
| CL-DPPA-02 | No privacy notice and no terms of service exist | A | BLOCKS-LAUNCH | any hosted deploy |
| CL-DPPA-03 | Data-subject rights not operable (stub + placeholder mailbox) | A | BLOCKS-LAUNCH | `dppa-data-subject-rights-rpc-access` |
| CL-DPPA-04 | Erasure vs the append-only event store (ADR-015) | A | BLOCKS-LAUNCH | erasure ADR + runbook |
| CL-DPPA-05 | Consent design at sign-up: bundled, mandatory, unread marketing flag | A | BLOCKS-LAUNCH | sign-up copy freeze |
| CL-DPPA-06 | Cross-border transfer + the whole processor stack | A | BLOCKS-LAUNCH | any hosted deploy |
| CL-DPPA-07 | Africa's Talking transactional SMS — transfer, DPA, notice | A | BLOCKS-LAUNCH | `sms-at-cross-border-dpa-clearance` |
| CL-DPPA-08 | Third-party MoMo names in the vendor fingerprint (no erasure path) | A | BLOCKS-SCALE | VS-1…VS-4 |
| CL-DPPA-09 | Smile Identity KYC-on-trigger + biometric PIA | A | BLOCKS-SCALE | VS-3 |
| CL-DPPA-10 | Breach-notification readiness (no runbook, no owner) | A | BLOCKS-LAUNCH | any hosted deploy |
| CL-DPPA-11 | Attendance, location and the lifelong `bucket_id` correlation key | A | BLOCKS-SCALE | SB-1 Phase B |
| CL-DPPA-12 | Ambient-audio bystander data + no opt-out route | A | ADVISORY | ADR-032 build |
| CL-DPPA-13 | B2B intelligence: anonymisation standard + export clauses | A | ADVISORY | Vol 23 Ch 8 products |
| CL-DPPA-14 | Children's data — no age gate anywhere | A | BLOCKS-LAUNCH | any hosted deploy |
| CL-NPS-01 | Does the organiser-direct subaccount split avoid PSP licensing? | B | BLOCKS-LAUNCH | ADR-026 · paid ticketing |
| CL-NPS-02 | Built state today: paid charge collects to ZUKA with no split | B | BLOCKS-LAUNCH | paid-flag ON |
| CL-NPS-03 | Vendor credential fee as ZUKA's own B2B revenue | B | BLOCKS-SCALE | `seed-vendor-credential-fees` |
| CL-NPS-04 | Commission-settlement STK push (VS-2) | B | BLOCKS-SCALE | VS-2 |
| CL-NPS-05 | Vendor orders pay-at-booth + %-of-listed-value fee (MDR risk) | B | BLOCKS-SCALE | marketplace Phase 2 |
| CL-NPS-06 | REFUND_QUEUED payable, manual refunds, undefined "refund SLA" | B | BLOCKS-LAUNCH | first paid sale |
| CL-NPS-07 | ZUKA Event Wallet — closed-loop prepaid classification (frozen) | B | ADVISORY | wallet thaw |
| CL-NPS-08 | Secondary ticket marketplace — seller-direct + facilitation fee | B | ADVISORY | ADR-029 |
| CL-NPS-09 | Organiser subaccount KYC and who is merchant of record | B | BLOCKS-LAUNCH | `organiser-subaccount-split-fail-closed` |
| CL-COMMS-01 | Alphanumeric Sender ID + bulk-sender obligations | C | BLOCKS-LAUNCH | first live SMS |
| CL-COMMS-02 | Marketing SMS lawful basis + STOP/HELP | C | BLOCKS-SCALE | `sms-s3-counsel-clearance-marketing-basis` |
| CL-COMMS-03 | Transactional SMS deliberately carries no opt-out | C | BLOCKS-LAUNCH | first live SMS |
| CL-COMMS-04 | UCC authorisation for a public live audio stream | C | ADVISORY | ADR-032 build |
| CL-COMMS-05 | Interception / Computer Misuse exposure on ambient capture | C | ADVISORY | ADR-032 build |
| CL-COMMS-06 | Push notification (FCM) consent basis | C | BLOCKS-SCALE | `fcm-templates-wiring` |
| CL-IP-01 | Music copyright / neighbouring rights / UPRS on atmosphere audio | D | ADVISORY | ADR-032 build (hard co-gate) |
| CL-IP-02 | Mode 3 screened-content licensing | D | ADVISORY | streaming Mode 3 |
| CL-IP-03 | Mode 2 audio fingerprinting (ACRCloud/AudD) | D | ADVISORY | streaming Mode 2 |
| CL-IP-04 | User-uploaded posters + templates: rights, takedown, licensing | D | BLOCKS-SCALE | ADR-037 T4 · A-08 |
| CL-IP-05 | Intermediary liability, moderation and child-safety reporting | D | BLOCKS-LAUNCH | public listings |
| CL-IP-06 | Trade mark: ZUKA word mark and logo | D | ADVISORY (start now — longest external lead time) | brand protection; company-name choice |
| CL-CONSUMER-01 | Price shown ≠ price charged (mid-checkout `amend_tier`) | E | BLOCKS-LAUNCH | paid-flag ON |
| CL-CONSUMER-02 | No refund/cancellation policy; no organiser-cancellation path | E | BLOCKS-LAUNCH | first paid sale |
| CL-CONSUMER-03 | Fee disclosure before commit | E | BLOCKS-LAUNCH | paid-flag ON |
| CL-CONSUMER-04 | Vendor commission lock — enforceability + proportionality | E | BLOCKS-SCALE | fee activation |
| CL-CONSUMER-05 | Whose contract is a ticket? ZUKA-as-non-party position | E | BLOCKS-LAUNCH | any paid sale |
| CL-CONSUMER-06 | Automated Sybil flagging of vendors | E | BLOCKS-SCALE | VS-3 |
| CL-CONSUMER-07 | Denial of entry from scanner failure / stale offline manifest | E | BLOCKS-SCALE | scanner client |
| CL-CONSUMER-08 | Vendor per-event terms click-wrap — enforceability | E | BLOCKS-SCALE | vendor onboarding |
| CL-TAX-01 | EFRIS e-invoicing / receipts on ZUKA's own revenue | F | BLOCKS-LAUNCH | first real fee |
| CL-TAX-02 | VAT / income tax on commissions and fees | F | BLOCKS-LAUNCH | fee model sign-off |
| CL-TAX-03 | Marketplace-facilitator VAT on facilitated sales | F | BLOCKS-SCALE | marketplace Phase 2 |
| CL-TAX-04 | Tax record retention vs DPPA erasure | F | BLOCKS-SCALE | erasure runbook |
| CL-TAX-05 | Withholding tax / reporting on organiser & vendor payouts | F | BLOCKS-SCALE | organiser settlement |
| CL-STRAT-01 | Does ZUKA ever pursue a PSP/aggregator licence? | G | ADVISORY | strategy (founder's named matter) |
| CL-STRAT-02 | Corporate form, contracting entity, founder liability | G | BLOCKS-LAUNCH | every contract below |
| CL-STRAT-03 | Wallet thaw path with Bank of Uganda | G | ADVISORY | wallet |
| CL-STRAT-04 | Regional expansion + diaspora GDPR exposure | G | ADVISORY | Kenya entry |
| CL-STRAT-05 | Physical-gathering liability and insurance posture | G | ADVISORY | scale |
| CL-STRAT-06 | Legal Addendum 001 — the deliverable itself | G | BLOCKS-LAUNCH | Vol 23 Ch 5 |
| CL-LDS-01 | AML/CFT accountable-person status + suspicious-activity handling | H | BLOCKS-SCALE | any ZUKA-collected money / VS-1…4 |
| CL-LDS-02 | Attendee image rights at gatherings (photo/film, not voice) | H | BLOCKS-SCALE | media capture / marketing use |
| CL-LDS-03 | Chargeback / payment-dispute loss allocation | H | BLOCKS-LAUNCH | first paid sale |

---


---

# PART A — DATA PROTECTION (DPPA 2019)

### CL-DPPA-01 — Regulator registration and Data Protection Officer
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Must ZUKA register with the Personal Data Protection Office as a data collector / controller / processor before processing any personal data, and under which instrument (the Act or the 2021 Regulations)?
  2. Which registration category or categories apply given ZUKA is simultaneously controller (Person accounts) and, arguably, processor for organisers (attendee lists)?
  3. Is ZUKA required to appoint a Data Protection Officer, and at what trigger — first user, marketing launch, or a volume/sensitivity threshold?
  4. What is the realistic lead time and cost of registration, so it can be sequenced ahead of deploy?
- **ZUKA's current position:** No registration has been made and no DPO appointed. The Bible names DPO appointment "before marketing launch" as a target, not a completed act.
- **Why it matters:** Processing without required registration is an independent breach regardless of how well the data is handled. This is a gating administrative step with unknown lead time, so it must be started before, not with, launch.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` (Ch 5) · `/home/kiyingijmc/zuka/CLAUDE.md` §8 · `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Live_Streaming_System.md:257-259` (PDPO registration flagged, unresolved)

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-02 — No privacy notice and no terms of service exist anywhere in the product
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. What are the minimum contents of a DPPA-compliant privacy notice for ZUKA's processing (identity of controller, purposes, lawful bases, recipients/processors, cross-border transfers, retention, rights, complaint route)?
  2. Must the notice be presented *before* the first collection point — including on the zero-login discovery surface, where a Person is not yet registered?
  3. Does ZUKA need separate notices for attendees, organisers and vendors, given three different lawful-basis stacks?
  4. Please draft or approve: privacy notice, terms of service, organiser terms, vendor terms.
- **ZUKA's current position:** A grep of the entire Flutter client returns **no privacy policy, no terms of service, no "I agree" surface** other than two consent checkboxes at sign-up. The only data-facing screen is an explicitly interim rights stub. ZUKA has assumed these documents are counsel-drafted, not engineering-drafted, and has therefore not written placeholders.
- **Why it matters:** DPPA transparency obligations are not satisfied by a consent checkbox. If the app is deployed to any real user in this state, ZUKA is processing without notice. Separately, with no terms of service there is no contract governing organiser conduct, ticket validity, or ZUKA's liability position (see CL-CONSUMER-05).
- **Evidence:** `/home/kiyingijmc/zuka/lib/features/account/data_rights_screen.dart` · `/home/kiyingijmc/zuka/lib/features/organiser/sign_up_screen.dart` · `/home/kiyingijmc/zuka/lib/core/widgets/consent_checkbox.dart`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-03 — Data-subject rights are stated but not operable
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Is a manual, email-only channel for access / correction / deletion sufficient under the DPPA, or is a self-serve mechanism required at some scale?
  2. What response deadline applies to each right? The screen currently promises "within a reasonable time" — what should it say?
  3. What identity-verification standard may ZUKA require before acting on a request, without itself becoming excessive collection?
  4. Which records may lawfully be **withheld** from erasure ("except records we must keep by law") — please enumerate for ticketing, payments and tax.
  5. Please approve the final wording of the rights screen and the request-handling process.
- **ZUKA's current position:** A rights stub screen exists (built F020) stating the three rights and pointing at `privacy@zukaapp.com` — an address on a domain ZUKA **owns** (registered 2026-07-25), but whose **mailbox routing is not yet confirmed live**. Until 2026-07-25 the screen named `privacy@zuka.ug`, a domain ZUKA has never owned and which is registered to a **third party**: any data-subject request sent there between F020's ship and that date would have been delivered to an unrelated party, not to ZUKA. No access, correction or deletion RPC is built; the backlog row `dppa-data-subject-rights-rpc-access` is still in the inbox. ZUKA deliberately labelled the copy "interim, counsel-pending" rather than shipping confident-sounding wording.
- **Why it matters:** A stated right with no working channel behind it is worse than silence: it evidences awareness of the obligation and failure to meet it. The mailbox is the acute item — and counsel should be asked whether the earlier third-party-domain address creates any notification or remediation duty of its own.
- **Evidence:** `/home/kiyingijmc/zuka/lib/features/account/data_rights_screen.dart:24-26,74-79` · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:40` · `/home/kiyingijmc/zuka/docs/session-reviews/RF020.md:41,70-71`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-04 — Erasure against an append-only event store
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Does ZUKA's "PII-by-reference" posture satisfy the DPPA erasure right — i.e. redacting identifying columns in the mutable `person` table so retained UUIDs in immutable stores become orphaned pseudonyms, while the immutable rows survive?
  2. Is an **orphaned pseudonym still personal data** in ZUKA's hands, given ZUKA controls the (now-redacted) mapping table and could in principle reconstruct from payment references?
  3. Is redaction sufficient, or is cryptographic erasure (key destruction) required?
  4. Do the retained consent-proof records (`vendor_terms_acceptance`, `VendorTermsAccepted`) have a lawful basis for **permanent** retention, and what is the correct basis — legal obligation, legitimate interest, or something else?
- **ZUKA's current position:** ADR-015 makes the event store append-only with no UPDATE/DELETE; erasure is reconciled by keeping only `person(id)` references (never raw PII) in immutable stores and erasing in `person`. The register explicitly states this is "coherent and defensible on its face" — **not** a compliance conclusion. Foreign keys use `ON DELETE RESTRICT` deliberately, to prevent cascade destruction of consent evidence.
- **Why it matters:** This is the single deepest conflict between ZUKA's constitution and the DPPA. If counsel rules the posture inadequate, the fix is architectural (crypto-shred keyring, compensating `PersonDataErased` events) and expensive — better known before the store fills with real people.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/DPPA_RETENTION_REGISTER.md` (entire) · `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_EventStore_PII_Erasure.md` · ADR-015

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-05 — Consent design at sign-up: bundled, mandatory, and one flag never read
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. ZUKA **refuses account creation** without `consent_data_processing = true`. Is consent that is a precondition of the service "freely given" under the DPPA — or should the processing rest on **contract necessity** instead, with consent reserved for genuinely optional processing?
  2. Is a single data-processing boolean adequate, or must consent be granular per purpose (account, ticketing, notifications, analytics, trust profiling)?
  3. Is `consent_marketing` — captured as a separate, default-off boolean but **never read by any send path** — a valid marketing consent when it is eventually relied on?
  4. Must consent be re-obtained if the privacy notice materially changes, and how should the version be recorded?
- **ZUKA's current position:** Sign-up captures two booleans; data-processing consent is required, marketing is optional and defaults false. Consent is passed to `register_person` as a typed argument (the server never trusts client metadata); legacy accounts with no stashed consent are treated as "not set up", never default-true. This design was chosen to be conservative, but the lawful-basis question was never ruled on.
- **Why it matters:** If consent is the wrong basis, the whole processing stack rests on a defective foundation and every downstream feature inherits the defect. Conversely if contract necessity is correct, the mandatory checkbox is misleading and should change.
- **Evidence:** `/home/kiyingijmc/zuka/lib/features/organiser/sign_up_screen.dart:16` · `/home/kiyingijmc/zuka/lib/features/account/account_sheet.dart:102` · `/home/kiyingijmc/zuka/lib/features/organiser/organiser_repository.dart:39,68-69` · `/home/kiyingijmc/zuka/lib/features/organiser/auth_repository.dart:30-31,168`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-06 — Cross-border transfer and the full processor stack
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. ZUKA's entire data estate sits on infrastructure **outside Uganda** — Supabase (Postgres, Auth, Storage), Cloudflare edge, Sentry, Firebase Cloud Messaging, Flutterwave, Mapbox, Africa's Talking. What lawful transfer ground does each require? (Repo documents have been citing "DPPA s.19" for cross-border transfer — please confirm the correct provision and its conditions.)
  2. Does ZUKA need a written Data Processing Agreement with **each** of these, and what minimum clauses must each contain?
  3. Are there any data-localisation obligations for a Ugandan controller that would require the primary database to sit in-country?
  4. Must every processor be named in the privacy notice, or is a category description sufficient?
  5. Does the diaspora-user case (a Ugandan-facing app used from the EU/UK) pull GDPR obligations onto ZUKA, and if so which?
- **ZUKA's current position:** No DPA has been signed with any processor. The Bible's connector register marks Mapbox, FCM, Sentry, Cloudflare and Smile Identity as "pending approval" and Smile Identity as needing a privacy impact assessment first — i.e. ZUKA's own architecture treats these as unapproved, yet several are already in the running client.
- **Why it matters:** This is a live, structural transfer of Ugandan personal data with no documented basis and no processor contracts. It applies from the first real user, not at scale.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/20_Infrastructure_Connectors.md:75-92,111-122` · `/home/kiyingijmc/zuka/docs/session-reviews/RS071.md:34-35` · `/home/kiyingijmc/zuka/CLAUDE.md` §3 (locked stack)

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-07 — Africa's Talking transactional SMS: transfer ground, DPA, notice
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Transmitting Ugandan phone numbers to Africa's Talking (Kenya) for SMS delivery — what is the lawful cross-border transfer ground, and does it need PDPO authorisation?
  2. Is a written DPA with Africa's Talking mandatory before the first live send?
  3. Must the privacy notice name Africa's Talking as SMS processor and cover the specific purposes now live — refund notice, ticket confirmation, payment-expiry — rather than refunds alone?
  4. ZUKA never persists the phone number (it is resolved from the PSP at send time and discarded). Does that minimisation change the analysis?
- **ZUKA's current position:** Session S071 broadened the SMS population from refund-buyers to **every ticket holder and every expired-hold payer**. The `zuka-legal` gate rated the transactional basis sound and data minimisation clean (no name/PII in the body, phone never persisted, zero PII in logs or Sentry) but flagged the transfer ground, the DPA and the notice as **counsel items**, and recorded them as go-live blockers — the code merged, the send path is not deployed.
- **Why it matters:** The code is live-capable. The moment the Vault secrets are seeded and the cron runs, the transfer starts.
- **Evidence:** `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:81` (`sms-at-cross-border-dpa-clearance`) · `/home/kiyingijmc/zuka/docs/session-reviews/RS071.md:13,34-35,48` · `/home/kiyingijmc/zuka/docs/session-reviews/RS033.md:37-40,72-78`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-08 — Third-party MoMo registered names in the vendor fingerprint (no removal path)
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. May ZUKA collect the mobile-money number **and registered name of a person who is not a ZUKA user** (a vendor's relative or associate whose line they use), on the vendor's attestation alone? Is a third party's attestation a valid basis?
  2. If not, what is required — direct notice to that person, their own consent, or is the collection simply impermissible?
  3. May the stated purpose include **fraud/dodge detection** alongside settlement, or is that purpose creep requiring separate treatment?
  4. Is the "3+ uses promotes an undeclared number into the fingerprint set" mechanic lawful, given the number was supplied for payment, not for identity matching?
  5. What retention window applies after a debt clears or a company goes dormant, and must there be a correction/removal path?
- **ZUKA's current position:** VS-1 has been **built dark** (migrations `20260724100000..3`, suite `s080` green, `session/VS-1`, not merged, not deployed) with consent-gated owner-bound RPCs, owner-only RLS and a normalised msisdn fingerprint. `zuka-security` passed it with a **MED carry: the number-set is additive-only with no removal path** — a declared third-party number cannot today be erased or corrected. The whole VS series is deliberately gated on this counsel clearance.
- **Why it matters:** This is ZUKA's first collection of personal data belonging to people who never touched the product, held in a store designed to be additive. Getting the consent surface, purpose statement and retention wrong here is expensive to unwind.
- **Evidence:** `/home/kiyingijmc/zuka/docs/superpowers/specs/2026-07-23-vendor-commission-settlement-antidodge-design.md` §4, §8 item 3 · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:114-115` · `/home/kiyingijmc/zuka/docs/superpowers/plans/2026-07-23-vendor-payment-profile-fingerprint-vs1.md`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-09 — Smile Identity KYC-on-trigger and the biometric PIA
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. What is the lawful basis for national-ID/biometric verification that is **triggered by a fraud signal** rather than universally applied — and is a triggered, selective KYC harder or easier to justify than a universal one?
  2. Does national-ID and facial-biometric data attract heightened DPPA duties (special category), and if so what additional safeguards?
  3. Is a formal privacy impact assessment mandatory before onboarding Smile Identity, and what must it cover?
  4. May the *result* of a verification (pass/fail) be retained after the underlying biometric is deleted, and for how long?
- **ZUKA's current position:** Smile Identity is in the locked stack but **not integrated**. The Bible marks it "pending PIA + Addendum 001". The settlement spec holds KYC in reserve as Layer 3, fired only on a cross-company number match or a debt threshold, explicitly rejecting universal KYC as disproportionate for a micro-vendor.
- **Why it matters:** Biometric processing is the highest-sensitivity thing ZUKA contemplates. The proportionality reasoning is sound as product design but has never been legally tested.
- **Evidence:** `/home/kiyingijmc/zuka/docs/superpowers/specs/2026-07-23-vendor-commission-settlement-antidodge-design.md` §5 Layer 3, §8 item 2 · `/home/kiyingijmc/zuka/docs/architecture/bible-v4/20_Infrastructure_Connectors.md:82,118`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-10 — Breach-notification readiness
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. What are ZUKA's exact breach-notification obligations — to the regulator, to data subjects, within what deadline, and what triggers the clock? (Internal documents assume "72 hours"; please confirm the actual standard.)
  2. What must a notification contain, and who may sign it?
  3. Does a breach at a **processor** (Supabase, Flutterwave, Africa's Talking) trigger ZUKA's own obligations, and must the DPAs oblige processors to notify ZUKA within a set window?
  4. What incident record must ZUKA keep even for breaches that are not notifiable?
- **ZUKA's current position:** **No breach-notice runbook exists.** It is named as missing in the 2026-07-05 constitutional review, alongside key-rotation runbooks. There is no named incident owner and no notification template. The security posture (RLS, deny-all ledger, no PII in logs or Sentry) is strong, but the *response* capability is absent.
- **Why it matters:** Breach obligations bind from the first user and are time-boxed. A missing runbook converts a survivable incident into a second, regulatory, incident.
- **Evidence:** `/home/kiyingijmc/zuka/docs/compendium/BRAINSTORM_2026-07-05_Findings.md:120` · `/home/kiyingijmc/zuka/docs/compendium/ZUKA_Constitutional_Compendium.md:126,447` · `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 5

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-11 — Attendance, location and the lifelong correlation key
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. Attendance records (who was physically at which gathering, when) build a movement profile over time. What lawful basis and retention apply, and does the aggregation itself require anything beyond the per-ticket basis?
  2. The Smart Bucket design introduces a **stable, lifelong pseudonymous `bucket_id`** per Person, hashed into scanner-device manifests. Is a persistent per-person correlation key acceptable, given salted hashing and no names on device — or does it require rotation?
  3. `check_in_ticket` currently returns `person_id` to an **anonymous** gate scanner, letting a gate phone accumulate a scan→Person map. Is that a compliance defect or an acceptable operational necessity?
  4. Precise device location is read only on an explicit "Use my location" tap and never stored. Is tap-gated, transient location processing exempt from separate consent?
  5. Trust profiling: raw trust dimensions are readable by no client role. Does profiling that is never disclosed to the subject nonetheless engage rights of access or objection?
- **ZUKA's current position:** Attendance is a first-class product surface. `bucket_id` is a 122-bit opaque UUID with no relationship to any person identifier; manifests carry salted hashes only, never raw IDs or names. The `person_id`-to-scanner leak is a known open security item (`checkin-drop-person-id-anon-return`), mitigated meanwhile by a client-side discard rule.
- **Why it matters:** Attendance plus a stable key is the most re-identifiable dataset ZUKA holds, at a city scale where the population is small enough for singling-out.
- **Evidence:** `/home/kiyingijmc/zuka/docs/superpowers/specs/2026-07-23-smart-bucket-credential-design.md` §7.1 (lifelong correlation key), §3.2 · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:55` · `/home/kiyingijmc/zuka/lib/features/discovery/map/location_service.dart:4-11`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-12 — Ambient-audio bystander data and the missing opt-out
- **Part:** A Data protection (DPPA)
- **Priority:** ADVISORY (dormant feature; hard blocker for that feature)
- **Question(s) for counsel:**
  1. Audio segments containing bystander voice are personal data. What lawful basis can ZUKA hold as controller for broadcasting them publicly?
  2. ZUKA's position is that the **organiser attestation is contractual risk-shifting, not consent** — consent must come from the bystander. Is that correct, and if so is any workable consent mechanism available in a crowd?
  3. A bystander has **no opt-out, objection or deletion route** over a live public stream. What does the DPPA require here, and is the feature viable at all without one?
  4. Does minutes-scale retention plus CDN edge purge mitigate anything, given the dominant risk is *disclosure to the public* and any listener can re-record?
  5. Do heightened duties attach to incidental capture of special-category speech (religion, politics, health) or of minors, who are commonly present?
- **ZUKA's current position:** ADR-032 is ACCEPTED for architecture only; the legal co-gate is explicitly open and blocking. `zuka-legal`'s pre-review is folded into concept §5 and is honest that the internal "not Media" classification (ADR-009) carries **no legal weight**, and that the "acoustic reality" argument (a phone captures crowd noise, not conversation) is partly self-defeating because it strengthens the copyright problem (CL-IP-01).
- **Why it matters:** Nothing is built. This is the cheapest possible moment for a "no" — or for counsel to specify the conditions under which it could be yes.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Live_Streaming_System.md` §5.1–5.3 · `/home/kiyingijmc/zuka/docs/architecture/ADR-032-atmosphere-audio-segment-push-hls.md:15-18,104-116` · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:46`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-13 — B2B intelligence products: anonymisation standard and export clauses
- **Part:** A Data protection (DPPA)
- **Priority:** ADVISORY (dormant)
- **Question(s) for counsel:**
  1. Does ZUKA's stated standard — aggregate only, k-anonymity k≥50, differential-privacy noise, full audit logging, "no individual data ever leaves the platform" — take the output **outside** the DPPA's definition of personal data, or does it remain regulated?
  2. At Kampala scale, is k≥50 sufficient to prevent singling-out for niche gatherings?
  3. Must the privacy notice disclose B2B intelligence as a purpose **at collection time**, even though the products are years away?
  4. What clauses must a B2B data contract carry — purpose limitation, no re-identification, onward-transfer ban, cross-border safeguards — and does selling to a government buyer change the analysis?
- **ZUKA's current position:** Four B2B products are specified in Vol 23 Ch 8 as a Stage-6 revenue engine, entirely unbuilt and DRL-gated (immature data ships no intelligence). The anonymisation standard is written into the constitution rather than left to product decision.
- **Why it matters:** The purpose must be disclosed at collection or the data cannot lawfully be used later. That is a *today* drafting decision on a *tomorrow* product.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 8 · `/home/kiyingijmc/zuka/CLAUDE.md` §5 (three-axis readiness)

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-DPPA-14 — Children's data: no age gate exists
- **Part:** A Data protection (DPPA)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. What is the age of consent for data processing in Uganda, and does the DPPA require parental consent below it?
  2. ZUKA has **no age gate, no date-of-birth field and no age attestation** anywhere in sign-up or ticket claim. Is an age gate legally required, and if so at which surface?
  3. Nightlife gatherings are commonly 18+. Does ZUKA carry any obligation to verify age for age-restricted gatherings, or does that rest entirely with the organiser at the door?
  4. Do heightened duties attach where a minor's data is incidentally captured (attendance, ambient audio, posters)?
- **ZUKA's current position:** No age gate. Zero-login discovery is a sacred product proof, so any gate would sit at account creation or ticket claim, not at browse. The Bible treats child safety as non-negotiable in *moderation* terms (human review of all child-safety flags) but does not address age verification for data processing.
- **Why it matters:** If parental consent is required below a threshold, every account created without an age check is defective, and the defect is not retro-fixable.
- **Evidence:** `/home/kiyingijmc/zuka/lib/features/organiser/sign_up_screen.dart` (no age field) · `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 2 · `/home/kiyingijmc/zuka/SOUL.md:47-48` (red line 8)

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

# PART B — PAYMENTS (NPS ACT 2020)

### CL-NPS-01 — Does the organiser-direct subaccount split keep ZUKA outside PSP/aggregator licensing?
- **Part:** B Payments (NPS Act)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Under the National Payment Systems Act 2020 (and its Regulations), does a Flutterwave **subaccount split** — where the organiser's leg settles to the organiser's own settlement account and ZUKA receives only its platform fee, never holding the organiser leg — keep ZUKA outside the licensable payment service provider / aggregator definition?
  2. Does the answer depend on **custody**, or does *facilitation* plus a per-transaction fee trigger obligations regardless of custody?
  3. Does ZUKA's role in *initiating* the charge, setting the amount and being the merchant-facing party in the checkout change the characterisation?
  4. If the split is not sufficient, what is the minimum structure that is — organiser as merchant of record with ZUKA purely as software, a licensed-PSP partnership, or a licence?
  5. Please give a written opinion capable of being recorded in ADR-026, which is drafted specifically to receive it.
- **ZUKA's current position:** ADR-026 is **ACCEPTED on product direction (Alt A) with the compliance gate explicitly left OPEN**. ZUKA's constitution (SOUL red line 4) forbids sitting in the buyer→seller flow. Alt B (collect-then-pay-out) is rejected by default and would need written counsel sign-off. Free/RSVP ticketing ships unblocked; paid ticketing is gated on organiser subaccount onboarding, which is unbuilt.
- **Why it matters:** This is the single question the whole revenue model rests on. Ticketing commission is Stage-1 revenue in Vol 23 Ch 7; without an answer, paid ticketing cannot launch. Operating as an unlicensed aggregator is an offence with penalties and capital requirements ZUKA cannot carry.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/ADR-026.md` (Disposition, Decision §1–§3, Compliance check) · `/home/kiyingijmc/zuka/SOUL.md:37-40` · `/home/kiyingijmc/zuka/docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch 13
- **Brief jointly with:** CL-STRAT-02 Q6–Q10 and CL-STRAT-01 — the entity's stated objects
  and the PSP-licensing question are the same conversation (Tranche 1, see "Briefing order").

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-02 — Built state today: a paid ticket charge collects into ZUKA's account with no split
- **Part:** B Payments (NPS Act)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. As built, `initiate-flutterwave-payment` POSTs the charge with **no `subaccounts` key**, so all ticket revenue — economically the organiser's — would settle into ZUKA's single Flutterwave merchant account. Confirm this would be aggregator/money-transmission activity if the paid flag were switched on.
  2. If ZUKA ran a **small supervised pilot** in this shape (Alt B) — hard cap on funds held, short duration, few organisers — is that defensible on any basis, and what would you require in writing?
  3. Is there residual exposure from the *code existing* in a deployed app behind a compile-time-false flag, or does exposure begin only at first real charge?
- **ZUKA's current position:** No real ticket money has flowed. The paid client path is built but ships behind `const false`; the organiser subaccount table, onboarding and split logic **do not exist** (`organiser-subaccount-split-fail-closed` is still an open backlog row). ZUKA treats this as a hard paid-flag-ON gate and has documented the exposure candidly rather than shipping quietly.
- **Why it matters:** The distance between "compliant" and "non-compliant" here is one boolean. Counsel should know the switch exists and who may flip it.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/ADR-026.md` ("The exposure") · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:38` · `/home/kiyingijmc/zuka/lib/core/config/feature_flags.dart` · `/home/kiyingijmc/zuka/supabase/functions/initiate-flutterwave-payment/index.ts`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-03 — Vendor credential fee: ZUKA's own B2B revenue, collected to ZUKA's own account
- **Part:** B Payments (NPS Act)
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. When a vendor pays ZUKA a listing/credential fee that is collected into ZUKA's own merchant account with no split, is that ordinary own-revenue merchant commerce rather than intermediation under the NPS Act?
  2. Does it matter that the fee rides the **same `ticket` table and the same collection endpoint** as organiser ticket sales (distinguished only by `ticket_type='vendor'`)? Is sharing a rail ever itself a problem?
  3. Confirm the mirror invariants: vendor rows must be **excluded from every payout/settlement path**, and a vendor charge must be POSTed with **no subaccount** — is attaching an organiser subaccount to a vendor fee correctly characterised as aggregator routing at capture?
- **ZUKA's current position:** A full reviewer-posture analysis exists (ADR-026 Collection Addendum, S065): the beneficial-ownership test is met — the vendor is the payer, ZUKA is the payee, there is no third-party leg — so the no-split state is "correct, not deficient". Both invariants are guarded in code: a pgTAP guard on the payout side (`s062`) and a Deno source-scan trip-wire on the collection side. **The collection-side guard runs in no CI job today** (no runner executes Deno tests), so it must be run by hand when the split is built.
- **Why it matters:** No fee rows are seeded yet, so no vendor money has moved. The forward risk is real: when the organiser split is coded, a naive join would sweep vendor rows into an organiser's subaccount, because a vendor credential does hang off a gathering.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/ADR-026-COLLECTION-ADDENDUM-S065.md` §A–§E · `/home/kiyingijmc/zuka/supabase/functions/initiate-flutterwave-payment/vendor_exclusion.test.ts` · `/home/kiyingijmc/zuka/supabase/tests/s062_settlement_vendor_ticket_exclusion.sql` · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:74` (CI gap)

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-04 — Commission settlement by STK push (VS-2)
- **Part:** B Payments (NPS Act)
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. Confirm that ZUKA pushing an STK prompt to a vendor's own MoMo line to collect **ZUKA's own accrued receivable** into ZUKA's merchant account is not aggregator activity.
  2. In the "bundled" channel — one charge covering both a new credential fee and an outstanding commission balance — does combining two of ZUKA's own receivables in a single charge change anything?
  3. Is there any characterisation risk in ZUKA **initiating** a debit on a customer's wallet, as opposed to invoicing and being paid?
  4. When a vendor's payment is collected into ZUKA's account but **cannot be applied to the debt** (they overpaid, paid a different amount than quoted, the balance grew between quote and payment, or they paid twice), ZUKA records it in a durable "HELD" state and holds the money pending human reconciliation rather than auto-refunding. Does **holding a payer's funds that ZUKA has received but not applied** create a custody, deposit-taking, or refund obligation under the NPS Act (or consumer law), and is there a maximum period ZUKA may hold before it must refund or apply?
  5. For a **double-payment** (a vendor pays the same balance twice), what is ZUKA's obligation for the second, unapplied payment — refund, credit against future fees, or hold — and must that treatment be disclosed to the vendor before they pay?
- **ZUKA's current position:** **VS-2 Channel A ("Settle now") is now BUILT — dark and unmerged on branch `session/VS-2`, and it passed an independent `zuka-security` review (PASS, after remediation).** Both channels route to an already-armed, tamper-proof terminal (`settle_commission_debt`) that asserts the confirmed PSP amount covers the outstanding balance and records the PSP reference; no subaccounts are attached; ZUKA never touches buyer→vendor money. A payment that is PSP-verified successful but does not cleanly apply is recorded as a durable **HELD** intent (carrying the PSP transaction id and a reason: wrong amount, wrong currency, grown balance, or already-settled/double-pay) and is deliberately **not** auto-refunded — it is held for human reconciliation, consistent with the append-only correction posture (ADR-014 "a human decides", ADR-015). The "bundled" channel (Q2) is deferred to a later slice. Nothing is deployed; the whole feature remains gated on this clearance.
- **Why it matters:** This is the collection mechanic for ZUKA's marketplace revenue. If the STK-push shape is problematic, the alternative is invoice-and-wait, which changes the economics materially. **Separately, the HELD state means ZUKA can be holding a vendor's money it has received but not yet applied — the point at which a pure "collecting my own receivable" activity edges toward holding another party's funds, which is precisely the line the NPS Act polices. Counsel should rule on the hold-versus-refund duty and any time limit before real money moves.**
- **Evidence:** `/home/kiyingijmc/zuka/docs/superpowers/specs/2026-07-23-vendor-commission-settlement-antidodge-design.md` §3.1–3.3, §6, §7 · built on branch `session/VS-2`: `supabase/migrations/20260724120000_vendor_fee_settlement_intent.sql`, `20260724120001_fn_complete_vendor_fee_settlement.sql`, `20260724120002_vendor_fee_settlement_held_state.sql` (the HELD state) + suite `supabase/tests/s083_vendor_fee_settlement.sql` · plan `/home/kiyingijmc/zuka/docs/superpowers/plans/2026-07-24-vendor-commission-settle-fronthalf-vs2.md` · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:114,116`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-05 — Vendor orders: pay-at-booth, and the %-of-listed-value fee
- **Part:** B Payments (NPS Act)
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. The attendee orders in-app and **pays the vendor directly at the booth** (cash or vendor's own MoMo); ZUKA records the order but processes no payment. Confirm this keeps ZUKA out of the buyer→vendor flow entirely.
  2. ZUKA then charges the vendor a **percentage of the listed order value** as a success-based software fee. Does charging a percentage of a transaction ZUKA did not process risk **recharacterisation as a merchant discount rate** — i.e. payment-facilitation pricing — even with no custody?
  3. Would a flat or tiered non-percentage fee materially reduce that risk?
  4. Does *recording* order data plus taking a per-transaction cut make ZUKA a "facilitator of electronic receipt and payment" in the statutory sense, even where the payment is offline?
- **ZUKA's current position:** The backend is deliberately **payment-blind** — there is no PAID state on a vendor order and SOUL red line 4 says "do not add it". The fee accrues into an append-only `commission_debt_ledger` at a **zero rate** (dormant), so no money has been charged. The concept doc states plainly that if ZUKA collected and remitted, even via a Flutterwave split, it would be an aggregator requiring a licence.
- **Why it matters:** The MDR-recharacterisation risk was raised as a HIGH counsel carry gating any activation of the rate. It also determines the fee's *shape*, which counsel should rule on before rates are authored.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` Ch 9 (lines 791-880) · `/home/kiyingijmc/zuka/docs/session-reviews/RS025.md:137-139` · `/home/kiyingijmc/zuka/docs/sessions/archive/S025-2026-07-09-vendor-order-fulfilment.md:392`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-06 — The REFUND_QUEUED payable and the undefined "refund SLA"
- **Part:** B Payments (NPS Act)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. When a buyer's MoMo payment succeeds but the ticket cannot be delivered (late webhook, tier now full), ZUKA records a `REFUND_QUEUED` state and a **human executes the refund manually on Flutterwave**. Is a tracked payable pending manual PSP execution "stored value" or otherwise regulated under the NPS Act?
  2. Migration comments refer to "the legal refund SLA" — **no such SLA is defined anywhere**. What deadline does Ugandan law actually impose for refunding a failed or undeliverable purchase?
  3. Must ZUKA hold the funds in any particular way pending refund, or is the PSP the holder?
  4. Is a manual, human-executed refund process acceptable, or must an automated path exist at some volume?
- **ZUKA's current position:** Refunds are deliberately human (ADR-014: systems flag, people act). Money never moves through ZUKA. The queue has a disciplined dequeue RPC (`mark_ticket_refund_executed`, service-role-only, records the PSP refund reference as evidence, emits `TicketRefundExecuted`). Reviews flag a **standing operational gap: no named refund-queue owner and no queue-depth alert.**
- **Why it matters:** This is the one place ZUKA acknowledges a buyer's money was taken for something undeliverable. An undefined deadline plus an unnamed owner is a real consumer and regulatory exposure the moment paid ticketing runs.
- **Evidence:** `/home/kiyingijmc/zuka/supabase/migrations/20260713100000_ticket_status_refund_queued.sql:5-23` · `/home/kiyingijmc/zuka/supabase/migrations/20260713100003_fn_mark_ticket_refund_executed.sql:7-38` · `/home/kiyingijmc/zuka/docs/session-reviews/RS033.md:78`

- **Update (2026-07-26) — refund posture X supersedes the description above.** The refund
  engine design (spec `2026-07-26-zuka-refund-engine-design.md`) locked posture decision
  **X: "ZUKA fronts, then recovers"** — ZUKA advances the buyer's refund from its own funds
  and recovers from the organiser, carrying a receivable in the interim. Any statement in
  this matter that refund money "never moves through ZUKA" is stale as of that date. New
  question for counsel: is fronting-then-recovering defensible as short-term credit ZUKA
  extends to the organiser (not custody/aggregation under the NPS Act 2020), and does it
  change the answer to any question above? Brief together with CL-STRAT-02 Q6. **Note:**
  posture X is itself the *default* pending Flutterwave's written answer on whether a
  per-subaccount rail-level settlement hold exists (`docs/ops/FLUTTERWAVE_QUESTION_PACK.md`
  question **C4**) — if FW confirms a hold, the product may run on the non-custodial
  mechanism (b) instead, changing what this question is even asking about.

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-07 — The ZUKA Event Wallet (frozen): closed-loop prepaid classification
- **Part:** B Payments (NPS Act)
- **Priority:** ADVISORY (dormant — implementation frozen)
- **Question(s) for counsel:**
  1. Is a **closed-loop prepaid ledger** — topped up by MoMo/card, spendable only on ZUKA tickets, never cashable out — a lighter regulatory class than e-money under the NPS Act, or does it require issuer authorisation from Bank of Uganda regardless?
  2. Is the assumed UGX 500,000 maximum balance a real regulatory threshold or an internal assumption? Please confirm or replace it.
  3. Does "non-refundable except on account deletion (full refund)" create a redemption obligation that pushes it toward e-money?
  4. Does holding customer float — even closed-loop — trigger safeguarding, trust-account or capital requirements?
  5. Pulse Points (an earned, non-purchasable loyalty currency, spendable on entry and discounts) — is a loyalty scheme that is never purchasable with cash outside payments regulation entirely?
- **ZUKA's current position:** Implementation is **frozen by constitutional hard constraint** pending NPS Act clearance. The Bible states the closed-loop classification and the UGX 500,000 cap as facts; **these are unverified internal assumptions**, which is precisely why the wallet is frozen.
- **Why it matters:** The wallet is the fastest-checkout path in the product vision (1-tap ticket) and a major Stage-2 lever. Knowing the conditions for thaw is strategically valuable even if the answer is "not now".
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch 12, Ch 14 · `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 6 · `/home/kiyingijmc/zuka/CLAUDE.md` Hard Constraints

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-08 — Secondary ticket marketplace: seller-direct plus a facilitation fee
- **Part:** B Payments (NPS Act)
- **Priority:** ADVISORY (dormant, no build authorised)
- **Question(s) for counsel:**
  1. Does **seller-direct settlement** (peer seller paid directly, ZUKA's fee charged on a separate seller→ZUKA leg) clear the NPS Act, or does *market facilitation* plus a per-transaction fee trigger obligations regardless of custody?
  2. Is **merchant of record achievable for a peer seller** who holds only a personal MoMo line, not a merchant account? If Flutterwave's marketplace primitives make the platform MoR, does carrying peer sellers as ZUKA sub-merchants pull sub-merchant KYC/AML onto ZUKA?
  3. On a cancelled event, a secondary buyer paid the seller while the organiser holds the original face value — the buyer has **no clean refund path**. What does the law require of ZUKA here, and is a "ZUKA is not party to disputes" disclaimer sustainable against the party controlling the platform?
  4. Would a **free-transfer-only** marketplace (no money, no fee) avoid all of this?
- **ZUKA's current position:** Fully dormant — the free-transfer engine is specified but unbuilt, and the paid path is gated behind a candidate ADR-029 plus five hard preconditions recorded by the internal legal-awareness pass. `zuka-legal`'s recorded conclusion is that **seller-direct is necessary but not sufficient**.
- **Why it matters:** Resale is the highest-demand unbuilt feature in Kampala ticketing and the one most likely to be built under commercial pressure. The preconditions should be settled before that pressure arrives.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Secondary_Ticket_Marketplace.md` §5, §11, §12 (risk table rows 1–4)

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-NPS-09 — Organiser subaccount onboarding: KYC and merchant of record
- **Part:** B Payments (NPS Act)
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Who is **merchant of record** for a paid ticket sale under the split model — the organiser, ZUKA, or Flutterwave? Whose name should appear on the buyer's statement and receipt?
  2. What KYC does a Ugandan organiser (often an individual, not a company) have to pass to hold a Flutterwave subaccount, and does collecting/forwarding that KYC make ZUKA a KYC-obligated party?
  3. Organiser settlement details (MoMo/bank account, ID) are personal and financial data. What lawful basis, retention and security standard apply, and may they be erased on request while a payout obligation is outstanding?
  4. Must ZUKA verify that an organiser is entitled to sell tickets for a given venue/event, or is that the organiser's warranty alone?
- **ZUKA's current position:** Nothing is built — no organiser payout account, no subaccount record, no split-fee configuration exists in any migration. ADR-026 names this absence, not the code, as the true blocker. Vol 14 Ch 13 specifies the onboarding; the compliance checklist explicitly requires verifying Flutterwave subaccount mechanics against Flutterwave's own documentation rather than assuming them — the merchant-of-record question (Q1) and the subaccount KYC question (Q2) are being asked of Flutterwave support directly as `docs/ops/FLUTTERWAVE_QUESTION_PACK.md` questions **C5** and **C2** respectively; their written answers are inputs to this matter, not a substitute for counsel's ruling.
- **Why it matters:** This build cannot start until CL-NPS-01 is answered, and it is the gate on all paid ticketing.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/ADR-026.md` ("What ZUKA needs regardless of choice", Consequences, Compliance check) · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:38`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

# PART C — COMMUNICATIONS

### CL-COMMS-01 — Alphanumeric Sender ID and bulk-sender obligations
- **Part:** C Communications
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. What registration or approval does the Uganda Communications Commission require for an alphanumeric SMS Sender ID (`ZUKA`), what is the lead time, and who applies — ZUKA or Africa's Talking?
  2. Does sending transactional SMS to Ugandan numbers via an aggregator impose any licensing or registration duty on ZUKA itself under the Uganda Communications Act 2013?
  3. Are there content, timing (do-not-disturb hours) or identification rules for bulk senders that ZUKA's templates must satisfy?
  4. Does ZUKA need a contractual position with Africa's Talking on regulatory responsibility for message content?
- **ZUKA's current position:** The SMS pipeline is **built and merged but not deployed** (Vault secrets unseeded; the cron is a no-op). Sender-ID registration is tracked as a go-live blocker with acknowledged lead time, gating go-live independently of the code.
- **Why it matters:** SMS is a first-class Africa-first fallback channel, not a nice-to-have. Lead time means this must start early.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_NotificationPipeline.md:92,190` · `/home/kiyingijmc/zuka/docs/session-reviews/RS033.md:76`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-COMMS-02 — Marketing SMS: lawful basis, wording, and STOP/HELP
- **Part:** C Communications
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. What is the DPPA lawful basis for marketing SMS, and is `person.consent_marketing` — a single boolean captured at registration, default off, never yet read by any send path — a **valid, freely given, separately obtained** marketing consent?
  2. Please approve or amend the "tonight by SMS" digest wording itself.
  3. What STOP/HELP opt-out obligations do the UCC rules and Africa's Talking impose on a bulk marketing sender, and must the opt-out be honoured within a set time?
  4. Must the privacy notice disclose Africa's Talking as processor for marketing as well as transactional messages?
  5. Does an inbound reply ("reply TONIGHT") constitute consent for subsequent sends?
- **ZUKA's current position:** No marketing SMS has ever been sent; no send path reads the marketing flag. The build row is explicitly held behind this counsel clearance, and the inbound STOP/HELP webhook — which ZUKA's own analysis says a marketing SMS legally requires — is unbuilt.
- **Why it matters:** Marketing SMS is a cheap growth lever with a direct regulatory tripwire. ZUKA has deliberately not pulled it.
- **Evidence:** `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:79-80` (`sms-marketing-digest-s3-and-stop`, `sms-s3-counsel-clearance-marketing-basis`)

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-COMMS-03 — Transactional SMS deliberately carries no opt-out
- **Part:** C Communications
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Where is the line between transactional and marketing SMS in Ugandan practice, and do ZUKA's three live templates (refund notice, ticket confirmation with code, payment-expiry) fall clearly on the transactional side?
  2. ZUKA deliberately provides **no STOP opt-out** on transactional messages, reasoning that a buyer must not be able to opt out of being told about their own money. Is that defensible, or must an opt-out be offered on every commercial SMS regardless of purpose?
  3. Must the collection point (checkout) carry an upstream notice that a phone number will be used for SMS, and what wording?
- **ZUKA's current position:** Transactional-only by design; the classification and the upstream checkout collection notice were recorded as **counsel gates blocking the first live send**, not the merge. Message bodies carry no name or PII — only the refund fact, amount, ticket reference and gathering name.
- **Why it matters:** Misclassification turns every ticket confirmation into unlawful marketing to every buyer.
- **Evidence:** `/home/kiyingijmc/zuka/docs/session-reviews/RS033.md:74` · `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_NotificationPipeline.md:92` · `/home/kiyingijmc/zuka/docs/sessions/archive/S071-2026-07-20-sms-templates-at-wiring.md`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-COMMS-04 — Does a public live audio stream need UCC authorisation?
- **Part:** C Communications
- **Priority:** ADVISORY (dormant; hard co-gate for ADR-032)
- **Question(s) for counsel:**
  1. Does a public live audio stream reachable by anyone constitute a regulated communications, broadcasting or content service requiring authorisation under the Uganda Communications Act 2013?
  2. Does it matter that the stream is ambient venue atmosphere rather than curated programming, is minutes-scale, and is not recorded?
  3. Would restricting the audience (ticket-holders or checked-in attendees only) change the classification?
- **ZUKA's current position:** Flagged as an open question in the concept and named in ADR-032 as part of the blocking legal co-gate. Nothing built.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Live_Streaming_System.md:254-256` · `/home/kiyingijmc/zuka/docs/architecture/ADR-032-atmosphere-audio-segment-push-hls.md:15-18`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-COMMS-05 — Interception and Computer Misuse exposure on ambient capture
- **Part:** C Communications
- **Priority:** ADVISORY (dormant)
- **Question(s) for counsel:**
  1. Does capturing and transmitting third-party speech in a public/semi-public venue engage the Regulation of Interception of Communications Act 2010 or the Computer Misuse Act 2011?
  2. Please confirm the **current operative text** of the Computer Misuse Act following the January 2024 Constitutional Court ruling on the 2022 amendment.
  3. Does criminal exposure attach to ZUKA, to the organiser who toggles the microphone, or to both?
- **ZUKA's current position:** Raised as a question in the concept's counsel checklist, unresolved, with an explicit note that counsel must confirm the current text post-ruling. ZUKA has not asserted a position.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Live_Streaming_System.md:260-264`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-COMMS-06 — Push notifications: consent basis and device tokens
- **Part:** C Communications
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. Do push notifications require a distinct lawful basis from SMS, and does the OS-level permission prompt suffice as consent?
  2. ZUKA's design splits pushes into **transactional** (your ticket, your payment) and **follow-push** (a gathering you follow went live). Does the follow-push class count as marketing requiring marketing consent?
  3. Is a device token (`person_device_token`) personal data requiring its own retention and erasure treatment?
- **ZUKA's current position:** The FCM pipeline and device-token store are built; the template wiring row (`fcm-templates-wiring`) explicitly requires "consent-basis enforcement (follow-push vs transactional)" and is unbuilt. Device tokens are stored per-device, owner-only RLS, and documented as DPPA-erasable.
- **Evidence:** `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:60` · `/home/kiyingijmc/zuka/supabase/migrations/20260717110000_person_device_token.sql`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

# PART D — CONTENT & IP

### CL-IP-01 — Music copyright, neighbouring rights and UPRS licensing for atmosphere audio
- **Part:** D Content & IP
- **Priority:** ADVISORY (dormant feature; **hard blocking co-gate** for ADR-032)
- **Question(s) for counsel:**
  1. Streaming a venue's ambient sound — dominantly a DJ set or live band — to an unlimited public audience: is that a **communication to the public** of copyrighted works and of performers'/producers' neighbouring rights under the Copyright and Neighbouring Rights Act 2006?
  2. Who is the communicating party — ZUKA, the organiser, or the venue? Can the organiser's attestation cure it if the venue typically does not hold the communication-to-public right?
  3. What licensing posture is required — a UPRS blanket licence held by ZUKA, per-venue licences, or something else? What does one cost and how long does it take?
  4. Does the same analysis apply to a **short**, non-recorded, minutes-retention stream?
  5. Are there any collecting societies besides UPRS whose repertoire would need covering?
- **ZUKA's current position:** ZUKA's own internal review calls this one of the **two largest exposures** and states plainly that the organiser attestation cannot cure it. ADR-032 is accepted for architecture only, with counsel clearance of concept §5 named as a blocking co-gate. Nothing is built.
- **Why it matters:** This may be the item that kills the streaming feature outright. It should be asked before any engineering spend.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Live_Streaming_System.md:207-215` · `/home/kiyingijmc/zuka/docs/architecture/ADR-032-atmosphere-audio-segment-push-hls.md:15-18,104-116` · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:46`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-IP-02 — Mode 3 screened-content licensing
- **Part:** D Content & IP
- **Priority:** ADVISORY (dormant)
- **Question(s) for counsel:** 1. If ZUKA synchronises playback of a film or match across attendee devices at a gathering, what public-performance/communication licences are required and from whom? 2. Does device-synchronised playback of content the attendee already owns differ from a public screening? 3. Is ZUKA liable as facilitator for an organiser's unlicensed screening?
- **ZUKA's current position:** Named as an open licensing question in the concept; explicitly "does not decide". No build.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Live_Streaming_System.md:95-102,278`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-IP-03 — Mode 2 audio fingerprinting
- **Part:** D Content & IP
- **Priority:** ADVISORY (dormant)
- **Question(s) for counsel:** 1. Does capturing a ~10-second ambient sample on an attendee's device and sending it to a third-party fingerprinting service (ACRCloud/AudD) raise DPPA issues distinct from CL-DPPA-12, given the sample may contain voices? 2. Any copyright issue in transmitting a sample of a protected work for identification? 3. What cross-border transfer basis for the vendor?
- **ZUKA's current position:** Phased last, vendor undecided, would require its own ADR. No build.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Live_Streaming_System.md:104-110,276-277`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-IP-04 — User-uploaded posters and platform templates: rights, takedown, licensing
- **Part:** D Content & IP
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. When an organiser uploads a poster or marketing image, what warranty must the terms extract (that they hold the rights), and what licence must ZUKA take to display, cache on a CDN and generate share images?
  2. What **notice-and-takedown** process does Ugandan law require or permit for infringing user content, and what is ZUKA's liability window once notified?
  3. ZUKA's `resource_template` system supplies ZUKA-designed poster and ticket templates to organisers. What licence should organisers receive, and may they use ZUKA-designed artwork off-platform?
  4. A `ticket_preview` template is class-bound so that a cheap tier cannot wear VIP-looking artwork. Does that mitigation matter legally, and is there any residual misrepresentation risk?
  5. What rights does ZUKA need in the ZUKA name and marks, and should they be registered?
- **ZUKA's current position:** ADR-037 explicitly defers "upload storage + moderation + DPPA hook" for user-uploaded marketing images to a later phase with a `zuka-legal` detail pass. No upload path is built. A full brand asset system exists (23 files) but is not yet wired into the app, and no trade-mark registration is recorded anywhere.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/ADR-037-resource-template-system.md` O2 (line 150-152), decision 9 (lines 122-133) · `/home/kiyingijmc/zuka/assets/brand/`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-IP-05 — Intermediary liability, moderation, and child-safety reporting
- **Part:** D Content & IP
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. What is ZUKA's liability position for organiser-published content (gathering titles, descriptions, posters) and for attendee-generated content — is there a safe-harbour equivalent, and what conditions attach?
  2. ZUKA's Moderation Constitution specifies image-hash matching against **NCMEC PhotoDNA** and human review of every child-safety flag. Is NCMEC the correct or sufficient reporting channel from Uganda, or is there a mandatory domestic reporting obligation and body?
  3. What legal-process regime applies when ZUKA receives a court order, police request or regulator demand for user data, and what is the correct verification and response procedure?
  4. ZUKA's dispute framework is "preserve and freeze, never arbitrate", with a legal-hold flag suspending freeze periods on valid legal process. Is that posture sustainable, and what counts as valid legal process?
  5. Are there licensing or registration duties for an online platform publishing third-party content in Uganda?
- **ZUKA's current position:** A three-layer moderation model (automated, community reporting, human review) is constitutionalised in Vol 23 Ch 2 but **not built** — there is no reporting flow, no moderation queue and no takedown mechanism in the client today. Child safety is a SOUL red line.
- **Why it matters:** Public listings created by third parties go live at launch. Without a takedown route and a legal-process procedure, the first bad listing or first police request is handled ad hoc.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 2, Ch 3 · `/home/kiyingijmc/zuka/SOUL.md:47-48`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-IP-06 — Trade mark: the ZUKA word mark and logo
- **Part:** D Content & IP
- **Priority:** ADVISORY — but **start now**: the external pipeline is the longest in this
  dossier (sources conflict: 70–90 days unopposed vs 9–18 months; opposition window alone
  is 60 days from Gazette advertisement), and public use of the brand is already accruing
  (23-file brand asset system in `assets/brand/`; `zukaapp.com` registered 2026-07-25).
- **Question(s) for counsel:**
  1. Run (or direct) a URSB availability/conflict search for the ZUKA word mark and logo
     before the company-name reservation is filed — a conflicting registered mark can
     reportedly ground a petition against the company name itself (practitioner guidance —
     counsel to confirm). Search is UGX 25,000 via URSB IP Online (`iponline.ursb.go.ug`).
  2. Are Nice classes 41 (entertainment/events) and 42 (software/SaaS) the right classes
     for an events-discovery + ticketing platform, and is multi-class filing available or
     is it one application per class?
  3. Confirm that URSB company-name reservation/registration confers **no** trade-mark
     rights (Trademarks Act 2010 ss.34–35 — no infringement action for unregistered marks;
     passing-off preserved), and what interim exposure unregistered use carries.
  4. Should the applications be filed now in the founder's name pre-incorporation, and what
     assignment mechanics move them into the company later (ties CL-STRAT-02 Q4)?
  5. Confirm fees and pipeline: national-applicant fees per the URSB First Schedule
     (search 25,000 · application 50,000/class · advertisement 100,000 · certificate
     100,000 ≈ UGX 275,000/class before agent fees) and the realistic filing-to-certificate
     duration.
- **ZUKA's current position:** No trade-mark search or filing exists anywhere in the repo;
  the mark is in public use (brand assets, domain). The company-name step of incorporation
  is the *wrong* instrument for brand protection and must not be mistaken for it.
- **Why it matters:** If ZUKA is already taken in classes 41/42, the founder should learn
  that before the app ships and while the company name is still changeable.
- **Evidence:** `assets/brand/` (23 files) · `zukaapp.com` registration (2026-07-25) ·
  URSB IP fee schedule (`ursb.go.ug/intellectual-property-fees/`) · Trademarks Act 2010.

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

# PART E — CONSUMER & COMPETITION

### CL-CONSUMER-01 — The price shown may not be the price charged
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-LAUNCH — **possible existing defect in built behaviour**
- **Question(s) for counsel:**
  1. An organiser can amend a listed tier price via `amend_tier` **while a buyer is mid-checkout**. The buyer may therefore be charged a price different from the one displayed when they committed. Is that misleading pricing under the Competition Act 2024 (please confirm the Act is in force and applies), or under any other consumer-protection instrument?
  2. What is the required remedy — must the buyer be re-shown the price and re-consent before the charge, or is a price lock for the duration of a checkout session required?
  3. Does the same duty apply to a **free** claim that becomes paid mid-flow?
  4. Uganda has no single consolidated consumer protection statute. Which instrument governs online ticket sales — Competition Act 2024, Electronic Transactions Act 2011, sale-of-goods/contract law, or a combination?
- **ZUKA's current position:** The `amend_tier` RPC ships and is reachable from the organiser tier editor. ZUKA's internal legal pass rated this MODERATE and filed a backlog row (`point-of-sale-price-integrity-zuka`) placing the fix in the **purchase/checkout flow**, not in the amend surface — i.e. the organiser's right to reprice is accepted; the buyer's right to be charged what they were shown is the thing to protect. **The fix is not built.**
- **Why it matters:** This is one of the few places where built behaviour, not a plan, may already be non-compliant. It becomes live the moment paid ticketing is enabled.
- **Evidence:** `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:71` · `/home/kiyingijmc/zuka/supabase/migrations/20260718150000_fn_amend_tier.sql` · `/home/kiyingijmc/zuka/docs/session-reviews/RF017.md`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-CONSUMER-02 — No refund or cancellation policy, and no organiser-cancellation path
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-LAUNCH — **gap in built behaviour**
- **Question(s) for counsel:**
  1. What refund rights does a Ugandan ticket buyer have when (a) the gathering is cancelled, (b) it is materially changed — date, venue, line-up, (c) they simply change their mind, (d) they are refused entry at the door?
  2. Is there a cooling-off / distance-selling right for an online ticket purchase, and does an "event ticket" exemption exist?
  3. Who owes the refund — the organiser (whose money it is) or ZUKA (who ran the checkout)? Does the answer change under the subaccount-split model where ZUKA never held the funds?
  4. May ZUKA lawfully leave the refund policy to each organiser, or must the platform impose a floor?
  5. Please draft the refund and cancellation terms.
- **ZUKA's current position:** **No refund policy exists in any document or screen.** The only refund path built is the narrow "paid but undeliverable" recovery (CL-NPS-06); there is **no organiser-initiated cancellation refund flow at all**, despite gatherings having CANCELLED and ENDED terminal states. The Bible's Commerce Integrity Rule 3 says "refunds only on verified cancellation or organiser authorisation" — a rule with no mechanism behind it.
- **Why it matters:** Event cancellation is routine. On the first cancelled paid gathering ZUKA has no policy, no flow and no answer for buyers.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch 10 Rule 3 · `/home/kiyingijmc/zuka/supabase/migrations/20260713100003_fn_mark_ticket_refund_executed.sql` · absence of any refund policy across `/home/kiyingijmc/zuka/lib/` and `/home/kiyingijmc/zuka/docs/`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-CONSUMER-03 — Fee disclosure before commit
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Must all fees — platform/convenience fee, payment-processing charge — be disclosed **before** the buyer commits, and in what form (itemised, inclusive total, or both)?
  2. Does displaying an inclusive price with no breakdown satisfy the obligation, or is itemisation required?
  3. For vendors: must ZUKA's commission be disclosed to the **attendee** as well as to the vendor?
  4. Does the Electronic Transactions Act 2011 impose distance-selling information duties (identity of supplier, total cost, cancellation rights) on this checkout?
- **ZUKA's current position:** ZUKA's own Anti-Drain Principles already require "convenience fees disclosed upfront before commit — never at confirmation". No fee is currently charged, so nothing is displayed; the receipt surface is designed but unbuilt (`my-ticket-receipt-rpc` and `my-tickets-tier-price-columns` are open backlog rows, so a Person cannot today see what they paid post-purchase).
- **Why it matters:** The constitutional principle exists; the implementation does not. Counsel should specify the legal minimum before the fee model is coded.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 9 item 3 · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:49-50`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-CONSUMER-04 — The vendor commission lock: enforceability and proportionality
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. A vendor pays ZUKA in advance for a listing credential at Event B. If the vendor carries **any** unsettled platform fee from Event A, ZUKA blocks their listing from activating at Event B. Is withholding a **separately paid-for** service to enforce an unrelated debt lawful — and is it a lien, a set-off, or an unfair contract term?
  2. Does the answer change if the terms disclose it clearly in advance and unlocking is instant on settlement?
  3. The lock is **company-level**: one unpaid fee locks every team of that company at every event, with no threshold and no grace period. Is that proportionate?
  4. ZUKA deliberately does **not** touch the individual's attendee ticket — only the vendor privilege. Does that separation help?
  5. Is there any competition-law concern in a platform conditioning market access on debt to the platform?
- **ZUKA's current position:** The lock is built and armed (`VendorPresenceBlocked` at the gate). The concept doc reasons it is fair because instant unlock on settlement is guaranteed and the debt is genuinely owed, and it deliberately restricts only the vendor domain because "a vendor is also a Person". This is a product-fairness argument, never legally tested.
- **Why it matters:** The lock is the enforcement mechanism for all marketplace revenue. If it is unenforceable, the commission model has no teeth.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` Ch 3G (lines 380-434), Ch 9 "Collection" · `/home/kiyingijmc/zuka/docs/session-reviews/RS025.md:137-139`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-CONSUMER-05 — Whose contract is a ticket? The "ZUKA is not a party" position
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. When an attendee buys a ticket through ZUKA, who is the counterparty — the organiser, with ZUKA as agent/platform, or ZUKA as principal? Please state it clearly enough to put in the terms.
  2. If the organiser fails to hold the gathering, is ZUKA liable to the buyer? Does a "we are not party to disputes" disclaimer hold, given ZUKA controls the platform, the checkout and the credential?
  3. What must ZUKA disclose about the organiser's identity to the buyer before purchase (name, contact, legal status)?
  4. ZUKA's governance principle is "infrastructure, not arbiter — preserve and freeze, never judge". Is a platform that refuses to adjudicate disputes exposed to greater liability, not less?
  5. Does ZUKA need organiser warranties and indemnities, and can they be enforced against an individual organiser?
- **ZUKA's current position:** No terms of service exist (CL-DPPA-02), so the position is undocumented. Internally, the non-party posture is recorded as "a position to be tested, not settled — disclaimers are read down against the party in control". ZUKA is the one that issues the credential and runs the gate.
- **Why it matters:** This determines ZUKA's liability on every failed gathering and is the backbone of the terms of service counsel will draft.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Secondary_Ticket_Marketplace.md:402` · `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 1, Ch 3

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-CONSUMER-06 — Automated Sybil flagging of vendors
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. When ZUKA matches a new vendor company's phone numbers against those of a debt-carrying company and flags it as the same operator, what are the affected person's rights — notice, explanation, challenge, human review?
  2. Does the DPPA restrict **automated decision-making** with significant effects, and does a match that triggers KYC escalation or a listing block qualify?
  3. A **declared** (unverified) number is user-supplied. A vendor could declare a rival's number to get the rival flagged. What duty does ZUKA have to prevent that, and is there defamation exposure in a false match?
  4. Registered MoMo names are used only as a **soft corroborator**, never a hard block, because fuzzy spelling causes false positives. Is that distinction legally meaningful?
- **ZUKA's current position:** VS-3 is unbuilt and gated on counsel clearance. The design is deliberately layered-soft — number match is the hard key, name is corroboration only, KYC fires only on a triggering signal, and the founder has accepted on record that a determined dodger with a fresh SIM still escapes. The VS-1 security review carried a specific fix: weight declared numbers **below** payment-verified numbers precisely to blunt the false-declaration attack.
- **Evidence:** `/home/kiyingijmc/zuka/docs/superpowers/specs/2026-07-23-vendor-commission-settlement-antidodge-design.md` §5 · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:117`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-CONSUMER-07 — Denial of entry through scanner failure or a stale offline manifest
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. If a valid ticket-holder is refused entry because of a scanner failure, a QR payload mismatch or a stale offline manifest, what is ZUKA's liability to the buyer — and the organiser's?
  2. What redress must be offered (refund, re-entry, complaint route), and must it be stated in the terms?
  3. Conversely, a **revoked** scanner session keeps admitting on a cached offline manifest until reconnect. Does that create liability toward the organiser?
  4. Are there record-keeping obligations for admission decisions, and how long may attendance logs be kept (interacting with CL-DPPA-11)?
- **ZUKA's current position:** The system is deliberately fail-closed at the gate (an unrecognised payload is refused, never falsely admitted) — meaning the error mode is **denial of honest attendees**, which ZUKA has documented as an accepted design trade. Two open items: a cached manifest keeps admitting after `deactivate_scanner_session` until reconnect (`scanner-manifest-lifetime-bound-a-scanner`), and the attendee QR payload contract is unbuilt with a documented total-denial failure mode if it ever encodes a wrapper (`qrcard-bare-uuid-payload-contract`).
- **Evidence:** `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:75,101` · `/home/kiyingijmc/zuka/docs/design/ZUKA_DESIGN_LIVING_DOC.md` §10.10

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-CONSUMER-08 — Vendor per-event terms: click-wrap enforceability and versioning
- **Part:** E Consumer & competition
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. Is an in-app affirmative acceptance of organiser-authored vendor terms an enforceable contract in Uganda? What presentation is required (full text shown, scroll-to-end, positive act)?
  2. ZUKA pins the accepted `(template_id, terms_version)` so amending the template never retroactively changes what a past vendor agreed to. Is that the correct approach, and how long must acceptance evidence be retained?
  3. Who is the contracting party for vendor terms — the organiser or ZUKA? ZUKA authors the template mechanism but the organiser authors the content.
  4. Must ZUKA police the content of organiser-authored terms (e.g. an organiser clause that is itself unlawful)?
- **ZUKA's current position:** Built (S020/S043). Acceptance is recorded twice — an INSERT-only read-model row with `ON DELETE RESTRICT`, and an immutable `VendorTermsAccepted` domain event — retaining only a bare Person UUID, never raw PII. Retention is **permanent by design**; the lawful basis is recorded as a candidate, explicitly for counsel to confirm (see CL-DPPA-04).
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/DPPA_RETENTION_REGISTER.md` entry 1 · `/home/kiyingijmc/zuka/supabase/migrations/20260706100000_vendor_organiser_setup.sql:172-186`

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

# PART F — TAX & RECORDS

### CL-TAX-01 — EFRIS e-invoicing and receipts on ZUKA's own revenue
- **Part:** F Tax & records
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Is ZUKA required to issue EFRIS-compliant e-invoices/receipts for its own revenue (vendor credential fees, commission, platform fees), and from what registration threshold?
  2. Does ZUKA need EFRIS integration before the first chargeable transaction, and what is the onboarding lead time with URA?
  3. Who issues the receipt to the **attendee** for a ticket — the organiser (whose sale it is) or ZUKA (who ran the checkout)? Does the subaccount-split model change the answer?
  4. Do the same duties attach to a **free** ticket claim (no consideration)?
  5. What must a compliant receipt contain, so the unbuilt receipt screen can be specified correctly?
- **ZUKA's current position:** **No invoicing or receipt generation exists at all.** The `my_ticket_receipt` RPC is an open backlog row and receipt screens are designed but unbuilt. Vendor-facing "EFRIS-/tax-ready documents" are named as a future value proposition in the marketplace concept, and EFRIS/VAT was recorded as a HIGH counsel carry gating fee activation. No fee has yet been charged, so nothing is currently unissued.
- **Why it matters:** Invoicing obligations attach to the first chargeable transaction and cannot be retrofitted to past sales. Lead time on URA integration is unknown.
- **Evidence:** `/home/kiyingijmc/zuka/docs/session-reviews/RS025.md:137-139` · `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md:299,773,965` · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:49-50`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-TAX-02 — VAT and income tax on commissions and fees
- **Part:** F Tax & records
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Is ZUKA's ticketing commission (5% MVP, rising to 6.5%) a VATable supply of services, and at what registration threshold must ZUKA register?
  2. Must the commission be quoted VAT-inclusive to organisers, and how must it appear on the buyer's receipt?
  3. Are vendor listing/credential fees and the order commission treated the same way?
  4. Does any digital-services or withholding regime apply to ZUKA's payments **to** foreign suppliers (Supabase, Flutterwave, Cloudflare, Sentry, Africa's Talking)?
  5. What tax registrations must the entity hold before the first chargeable transaction?
- **ZUKA's current position:** The commission rates are specified in Vol 23 Ch 7 but no rate has been activated and no tax registration is recorded. Fee rate configuration (`rate_bps`) is inert at zero by design, precisely so that pricing and tax treatment are decided consciously.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 7 · `/home/kiyingijmc/zuka/docs/sessions/_BACKLOG.md:34` (`seed-vendor-credential-fees` — launch checklist, fees unseeded)

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-TAX-03 — Marketplace-facilitator VAT on facilitated sales
- **Part:** F Tax & records
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. May URA deem ZUKA a **marketplace facilitator** owing VAT duties on sales it facilitates (organiser ticket sales, vendor orders, future resales) even where ZUKA never holds the principal amount?
  2. Does the answer differ between (a) ticket sales where ZUKA runs the checkout, (b) vendor orders where the attendee pays the vendor offline and ZUKA only records the order, and (c) peer resales?
  3. If so, what collection and reporting obligations follow, and can they be contracted onto the organiser?
- **ZUKA's current position:** Flagged internally as a LOW/informational risk explicitly distinct from the NPS question, with the warning "don't assume seller-direct settles tax". No position taken.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_Secondary_Ticket_Marketplace.md:404` (risk row 5)

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-TAX-04 — Tax record retention against DPPA erasure
- **Part:** F Tax & records
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. What minimum retention period applies to transaction records, invoices and payment references under tax law?
  2. Where a Person exercises DPPA erasure, which fields may ZUKA lawfully **retain** on the "records we must keep by law" ground — and does that include the payer's identity, or only the transaction facts?
  3. Does the retained record have to remain **attributable** to a named person for tax purposes, which would defeat the pseudonymisation posture in CL-DPPA-04?
- **ZUKA's current position:** The rights screen already promises deletion "except records we must keep by law" without knowing what those records are. The retention register has no tax entry. This is the direct collision between CL-DPPA-04 and CL-TAX-01.
- **Evidence:** `/home/kiyingijmc/zuka/lib/features/account/data_rights_screen.dart:63-67` · `/home/kiyingijmc/zuka/docs/architecture/DPPA_RETENTION_REGISTER.md` ("Future entries")

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-TAX-05 — Withholding and reporting on organiser and vendor payouts
- **Part:** F Tax & records
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. Under the subaccount-split model the organiser leg never passes through ZUKA. Does ZUKA nonetheless have any withholding or information-reporting duty in respect of organiser earnings?
  2. If ZUKA ever collected and paid out (Alt B), would withholding obligations attach?
  3. Must ZUKA collect a TIN from organisers or vendors before they can transact?
  4. Do individual (non-incorporated) organisers change the analysis?
- **ZUKA's current position:** No organiser payout infrastructure exists; no TIN is collected anywhere. Vol 14 Ch 13 specifies payout within 48–72h with commission and processing deductions "shown before payout", but the deduction set has never been tax-reviewed.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/14_Ticketing_Commerce.md` Ch 13 · `/home/kiyingijmc/zuka/docs/architecture/ADR-026.md` Consequences

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

# PART G — STRATEGIC / CORPORATE

### CL-STRAT-01 — Does ZUKA ever pursue a PSP / aggregator licence under the NPS Act 2020?
- **Part:** G Strategic/corporate
- **Priority:** ADVISORY (founder-designated strategic matter — **not now**, but the answer shapes 2–3 years of architecture)
- **Question(s) for counsel:**
  1. **Threshold** — what business facts would make a licence *necessary* rather than optional? Which of ZUKA's roadmap features cross that line: holding organiser funds, in-app vendor order payment, the Event Wallet, secondary-market settlement, multi-currency FX?
  2. **Category** — which authorisation class would ZUKA fall into (payment service provider, payment system operator, e-money issuer, agent of a licensee), and are there lighter classes such as a payments-service agent or a sandbox route?
  3. **Path** — what is the actual application process with Bank of Uganda: prerequisites, documentation, fit-and-proper tests on directors, systems audit, and realistic **end-to-end lead time**?
  4. **Capital** — what minimum paid-up capital and ongoing capital/liquidity requirements attach to each class? (Internal documents cite a "UGX 50M–500M class" — please confirm or correct.)
  5. **Ongoing burden** — what compliance functions would a licence impose (AML/CFT programme, MLRO, reporting, audit, safeguarding of customer funds), and what does that cost annually for a small team?
  6. **Alternatives** — could ZUKA achieve the same product outcomes as an **agent of a licensed PSP**, or through a partnership, without holding its own licence? What does Flutterwave's own licence cover on ZUKA's behalf, and where does that cover stop?
  7. **Sequencing** — is there a business scale at which not holding a licence becomes the more expensive option?
- **ZUKA's current position:** ZUKA is architected specifically to **avoid** needing a licence: SOUL red line 4 forbids sitting in the buyer→seller flow, the wallet is frozen, vendor money is vendor-direct, and ADR-026 chose organiser-direct splits over collect-then-pay-out for exactly this reason. The concept documents state the position bluntly: "a solo pre-launch startup cannot carry that. This is non-negotiable **until/unless Zuka deliberately pursues that licence as a much later strategic step**." That sentence is the origin of this question. The founder's position is explicitly **not now** — the ask is to know the shape of the door, not to open it.
- **Why it matters:** Every architectural constraint in Part B exists to stay outside the licensing perimeter. Those constraints cost real product capability (no wallet, no in-app vendor payment, no escrow, no resale settlement). Knowing the threshold, capital and lead time converts a permanent constraint into a **dated strategic choice** — and tells ZUKA which features are permanently off the table versus merely deferred.
- **Evidence:** `/home/kiyingijmc/zuka/docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md:793-805` · `/home/kiyingijmc/zuka/SOUL.md:37-40` · `/home/kiyingijmc/zuka/docs/architecture/ADR-026.md` (Alt B, Consequences) · `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 6
- **Brief jointly with:** CL-STRAT-02 Q6–Q10 and CL-NPS-01 — the entity's stated objects
  and the PSP-licensing question are the same conversation (Tranche 1, see "Briefing order").

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-STRAT-02 — Corporate form, contracting entity and founder liability
- **Part:** G Strategic/corporate
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Is ZUKA incorporated? If not, what vehicle is appropriate (private company limited by shares under the Companies Act 2012), and what is the registration lead time?
  2. Which legal person contracts with Flutterwave, Africa's Talking, Supabase, Cloudflare and Sentry — and which holds the Flutterwave merchant account? Are any of those contracts currently in an individual's name?
  3. What personal liability does a solo founder carry, pre-incorporation, for the data-protection, payments, tax and consumer obligations above?
  4. Who owns the intellectual property in the codebase and brand today, and what assignment is needed to move it into the company?
  5. Are there any foreign-investment, licensing or sector-registration requirements for an online platform operating in Uganda?
  6. **Objects clause.** Given ZUKA's model — Gathering (event) discovery, ticketing facilitation, a
     platform fee on paid tickets, no custody of buyer→organiser funds (ADR-026 Alt-A) —
     **but** refund posture X (locked 2026-07-26: ZUKA fronts buyer refunds from its own
     funds and recovers from the organiser), what should the memorandum's objects recite —
     or should objects be omitted entirely, as s.7(1)(c) Companies Act 2012 permits — so the
     public record neither contradicts the non-aggregator posture nor misdescribes the
     refund-fronting activity?
  7. **Holding-out.** Does reciting payment-flavoured objects ("payment services", "money
     transfer", "e-wallet", "financial services") — or selecting a payment-adjacent ISIC
     activity on OBRS — itself create licensing, holding-out, or regulatory-classification
     exposure under the NPS Act 2020, absent licensable conduct? (We found no published
     BoU/FIA doctrine either way; the licensing trigger in the Act is conduct.)
  8. **Cost of narrowing.** If objects are stated narrowly or omitted, what are the
     mechanics, cost and timeline of later alteration by special resolution under s.10 —
     whose permitted grounds are enumerated — should ZUKA ever pursue CL-STRAT-01 (PSP
     licence) or CL-STRAT-03 (wallet thaw)? Note the BoU NPS FAQ requires a licence
     applicant's objects to include delivery of payment services.
  9. **Statutory officers (single-member company).** Confirm the nominee-director +
     alternate-nominee-director requirements (SMC Form 1, Reg. 6, SI 72/2016 — consent
     wording is "in case of death of the single member"), who is disqualified (not the
     member, not the secretary), what consent/disclosure documents each signs, and whether a
     nominee or alternate is an "officer" for any default-fine purpose (e.g. the
     beneficial-ownership daily default fine) while the single member is alive.
  10. **Entity form.** Single-member company vs private company with two shareholders —
     given (i) the BoU NPS FAQ's requirement that licence applicants be limited liability
     companies with a minimum of two shareholders, (ii) the reportedly mandatory public
     "SMC LTD" name suffix (practitioner sources, unverified — see the briefing pack §2
     provenance note), (iii) the re-registration path both ways in the Companies Regulations 2023
     (regs 18–19, Form 9) — which form should ZUKA open with, and what does each cost the
     founder in control, complexity and later conversion?
- **ZUKA's current position:** The repo identifies a **solo founder** and contains no incorporation, share, or IP-assignment document. Every registration and contract obligation in this dossier presupposes a legal person that may not yet exist.
- **Why it matters:** This is logically prior to almost every other matter here — registration, DPAs, licences, tax registration and terms of service all need a counterparty.
- **Evidence:** `/home/kiyingijmc/zuka/SOUL.md:21` · `/home/kiyingijmc/zuka/CLAUDE.md` (header) · absence of any corporate document in the repository · briefing pack `docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md` (verified-facts annex F1–F15; its Caveat 2 applies — statutory pinpoints from the laws.africa consolidated copy, spot-check against the Gazette text).

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-STRAT-03 — Wallet thaw path with Bank of Uganda
- **Part:** G Strategic/corporate
- **Priority:** ADVISORY
- **Question(s) for counsel:** 1. What exactly would ZUKA have to do to lawfully launch the closed-loop Event Wallet — authorisation, safeguarding, balance cap, redemption terms? 2. Is there an engagement route with Bank of Uganda short of a full licence (no-objection, sandbox, guidance)? 3. What is the lead time? 4. Does the loyalty-points scheme (Pulse Points) need any of this?
- **ZUKA's current position:** Frozen by hard constraint. The closed-loop classification and UGX 500,000 cap are internal assumptions awaiting verification (CL-NPS-07).
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 6 · `/home/kiyingijmc/zuka/CLAUDE.md` Hard Constraints

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-STRAT-04 — Regional expansion and diaspora exposure
- **Part:** G Strategic/corporate
- **Priority:** ADVISORY
- **Question(s) for counsel:** 1. What changes on entry to Kenya — Kenya Data Protection Act 2019 registration, local establishment, a second legal addendum? 2. Do cross-border payment rails within the EAC add licensing requirements beyond the Ugandan analysis? 3. Does serving diaspora users from the EU/UK pull GDPR obligations (representative, transfer mechanism) onto a Ugandan controller, and at what threshold? 4. Should the terms and privacy notice be drafted now to accommodate multi-jurisdiction use, or re-papered at entry?
- **ZUKA's current position:** The three-layer data protection model already reserves "Addendum 002 — Kenya/KDPA (pending market entry)". No expansion is imminent; no diaspora-specific handling exists.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 4 Layer 2

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-STRAT-05 — Physical-gathering liability and insurance posture
- **Part:** G Strategic/corporate
- **Priority:** ADVISORY
- **Question(s) for counsel:** 1. Does ZUKA carry any duty of care or liability for what happens at a gathering it lists, ticketed or promoted — injury, overcrowding, an unlicensed or unsafe venue? 2. Must ZUKA verify that an organiser holds required event permits or venue licences, or may it rely on organiser warranties? 3. What insurance should ZUKA carry (professional indemnity, cyber, public liability), and should organisers be required to carry any? 4. Does the "verified venue" badge create a representation ZUKA becomes answerable for?
- **ZUKA's current position:** No verification of organiser permits, venue licensing or capacity limits exists; venues can be self-service pin-dropped by any signed-in Person. A "verified venue badge" is a Stage-1 revenue line in Vol 23 Ch 7 with no verification process defined behind it. No insurance is recorded.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 7 · `/home/kiyingijmc/zuka/supabase/migrations/` (`create_venue` — creator-only, no verification)

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

### CL-STRAT-06 — Legal Addendum 001: the deliverable itself
- **Part:** G Strategic/corporate
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. Please produce **Legal Addendum 001** — the Uganda market-specific data-protection floor that ZUKA's architecture is explicitly built to receive: consent architecture, lawful bases per processing purpose, data-subject rights process, retention schedule per store, breach-notification runbook, cross-border transfer basis, and DPO requirement.
  2. Please deliver alongside it: privacy notice, terms of service, organiser terms, vendor terms template, refund and cancellation policy, DPA templates for processors, and a law-enforcement/legal-process response procedure.
  3. Please indicate which of the matters in this dossier you consider **blocking** for a first hosted launch, so ZUKA can sequence engineering against your answer rather than guessing.
  4. Please state a review cadence — what triggers a re-look (new feature class, new processor, new market, volume threshold).
- **ZUKA's current position:** The Bible names this as *"the single most time-sensitive item in the entire Bible"* and *"⚠ The Most Urgent Real-World Action"*. The architecture has been built to receive it — a retention register exists with a defined entry format, ADR-026 has an unchecked compliance-check block waiting for a counsel opinion, and every legal output in this repository is labelled as an input for counsel rather than advice. **The addendum itself has never been produced.** This dossier is the accumulated input for it.
- **Why it matters:** Every matter above resolves into this one document. Producing it is the close-out condition for this development phase.
- **Evidence:** `/home/kiyingijmc/zuka/docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` Ch 4 Layer 2, Ch 5 · `/home/kiyingijmc/zuka/CLAUDE.md` §8 · `/home/kiyingijmc/zuka/docs/architecture/DPPA_RETENTION_REGISTER.md`

Verify with qualified Ugandan legal counsel before proceeding.

---


> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

---

## Part H — Matters surfaced while designing the Legal Document System

These three matters were raised during the LDS design (2026-07-24) and are new to the
dossier at v1.2. Each is cross-referenced by a row in the LDS register. As everywhere in
this document, the positions are a non-lawyer founder's, not legal conclusions.

### CL-LDS-01 — AML/CFT accountable-person status and suspicious-activity handling
- **Part:** H LDS-surfaced
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. Is a ticketing-and-vendor-marketplace platform an **accountable person** (or otherwise a reporting entity) under Uganda's Anti-Money Laundering Act (as amended) and its regulations, at any of ZUKA's revenue points — organiser-direct ticket splits, the vendor credential fee collected to ZUKA, or vendor commission settlement?
  2. If it is, what are the concrete obligations — customer due diligence, record-keeping, a nominated officer, and **suspicious-transaction reporting to the Financial Intelligence Authority (FIA)** — and at what threshold do they attach?
  3. ZUKA has **already built** a fraud-detection apparatus (the VS-1 vendor mobile-money **fingerprint**, VS-3 **Sybil** matching, and Smile Identity **KYC-on-trigger**) **without** first establishing whether it is required to have one. When a fingerprint or Sybil match fires, **what must ZUKA do** — is there a duty to report, a duty to freeze, or a prohibition on acting on the signal alone — and does acting on it (e.g. flagging or refusing a vendor) create liability if the match is wrong?
  4. Do **sanctions / PEP screening** obligations apply to organiser subaccount onboarding or to diaspora payers?
- **ZUKA's current position:** ZUKA's built posture is *detect-and-flag, never auto-act* (revocation is human — ADR-014), and it holds a mobile-money fingerprint store additively with no removal path (a MED carry from the VS-1 security review). Whether any of this is **required**, **permitted**, or **regulated** as AML machinery has never been assessed. The dossier previously touched AML only inside the hypothetical "if ZUKA ever seeks a PSP licence" branch of `CL-STRAT-01`; that framing assumed AML duty follows licensing, which is an assumption, not a finding.
- **Why it matters:** ZUKA built the apparatus of an AML programme (fingerprinting, Sybil detection, KYC) without the governance of one (no accountable-person determination, no FIA reporting route, no nominated officer). Either the apparatus needs that governance, or some of it may not be lawfully held at all — and both directions are counsel calls.
- **Evidence:** `docs/legal/lds/LDS_REGISTER.md` (LDS-I-09) · the VS-1…VS-4 vendor-settlement track · `CL-DPPA-08` (fingerprint, no erasure path) · `CL-DPPA-09` (KYC-on-trigger) · `CL-STRAT-01` Q5.

Verify with qualified Ugandan legal counsel before proceeding.

---

> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

---

### CL-LDS-02 — Attendee image rights at gatherings (photograph and film)
- **Part:** H LDS-surfaced
- **Priority:** BLOCKS-SCALE
- **Question(s) for counsel:**
  1. `CL-DPPA-12` covers bystander **voice** in ambient audio. What is the position on bystander **image** — attendees photographed or filmed at a Gathering — under the DPPA and any personality/publicity or defamation exposure? Consider four distinct uses: (a) an organiser's crowd photos, (b) an attendee uploading a photo as a Gathering poster, (c) **ZUKA's own marketing use** of Gathering imagery, and (d) the "Memory" surface implied by ADR-009 (Memory ≠ Media).
  2. What must be **disclosed or posted** — is door signage that filming/photography occurs required, and must it name who may use the images and for what?
  3. Where must the media/consent terms live — a clause in the **Ticket Terms** (which the attendee accepts), an **organiser obligation** to post signage, and an **internal rule** bounding ZUKA's marketing use — and can consent to image use be bundled into ticket acceptance or must it be separate?
- **ZUKA's current position:** No instrument addresses attendee image rights today; the design reserves `LDS-P-11` for it. ZUKA's posture is that image use should be transparent and that ZUKA's own marketing use of Gathering imagery needs a stated basis, but no basis has been chosen.
- **Why it matters:** This is nearer-term than the dormant streaming feature — organiser photos and attendee-uploaded posters are a launch-adjacent reality, and ZUKA's marketing will want to use Gathering imagery. Getting the consent/notice shape wrong exposes both ZUKA and organisers.
- **Evidence:** `docs/legal/lds/LDS_REGISTER.md` (LDS-P-11) · `CL-DPPA-12` (bystander voice) · `CL-IP-04` (user-uploaded posters) · ADR-009 (Memory ≠ Media).

Verify with qualified Ugandan legal counsel before proceeding.

---

> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

---

### CL-LDS-03 — Chargeback and payment-dispute loss allocation
- **Part:** H LDS-surfaced
- **Priority:** BLOCKS-LAUNCH
- **Question(s) for counsel:**
  1. When a payer disputes or reverses a mobile-money ticket charge (an MTN/Airtel reversal or a Flutterwave dispute), **who bears the loss**, and how should that be stated to the payer and the organiser?
  2. The hardest case: the ticket was **already scanned / admitted** before the reversal. Is the entitlement clawed back, and from whom?
  3. Under the ADR-026 organiser-direct subaccount split, once money has settled organiser-direct it is **no longer ZUKA's to claw back**. How does a chargeback interact with a split that has already paid out, and does this change who is merchant of record (`CL-NPS-09`)?
  4. Does a chargeback / dispute policy need to be a **published consumer term**, and what must it contain to be enforceable?
- **ZUKA's current position:** No chargeback or payment-dispute policy exists in either the dossier or the product. Paid ticketing is currently behind a `const false` flag and the subaccount split is unbuilt, so no real reversal has occurred — but the policy must exist before the first paid sale. The design reserves `LDS-M-01` for it.
- **Why it matters:** Chargebacks are the one money flow where the loss lands on *somebody* by default; leaving the allocation unwritten means it lands on ZUKA (or on a dispute with the organiser) by accident rather than by design. It also sits directly on the merchant-of-record question that `CL-NPS-09` leaves open.
- **Evidence:** `docs/legal/lds/LDS_REGISTER.md` (LDS-M-01) · `CL-NPS-06` (REFUND_QUEUED payable) · `CL-NPS-09` (merchant of record) · `lib/core/config/feature_flags.dart` (`paidTicketingEnabled = const false`).

- **See also:** CL-NPS-06 Update (2026-07-26) — refund posture X ("ZUKA fronts, then recovers") predates any chargeback policy and constrains its loss-allocation answers. Note also the Flutterwave research finding (refund-engine spec §14) that a chargeback on a split transaction debits ZUKA's main account, not the organiser — Q3's premise that organiser-settled funds are beyond ZUKA's reach is stale on that point. **2026-08-01:** written confirmation of the chargeback-debit-path finding is now `docs/ops/FLUTTERWAVE_QUESTION_PACK.md` question **E1**; the merchant-of-record cross-question (Q3, shared with CL-NPS-09) is pack question **C5**.

Verify with qualified Ugandan legal counsel before proceeding.

---

> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**

---

## Appendix A — Principal source documents

Each matter block above carries its own **Evidence** line with the exact repository
paths that ground it; those inline pointers are authoritative. The documents most
frequently cited across matters, for counsel's orientation:

| Reference | What it is |
|---|---|
| `SOUL.md` | ZUKA's identity and red lines, including the money posture. |
| `CLAUDE.md` (§8) | The standing DPPA compliance flag. |
| `docs/architecture/bible-v4/23_Legal_Compliance_Monetization.md` | The internal legal/monetization volume (Vol 23). |
| `docs/architecture/DPPA_RETENTION_REGISTER.md` | Data-retention register. |
| `docs/architecture/ZUKA_AUTH_HARDENING_CHECKLIST.md` | Pre-deploy hardening items (all currently unticked). |
| `docs/architecture/ADR-026.md` + `ADR-026-COLLECTION-ADDENDUM-S065.md` | Paid-ticketing money flow and the organiser subaccount split (compliance-open). |
| `docs/architecture/ADR-032-atmosphere-audio-segment-push-hls.md` | Live/atmosphere audio design. |
| `docs/concepts/CONCEPT_In_Event_Vendor_Marketplace.md` | Vendor marketplace, money posture (Ch 9), commission lock (Ch 3G). |
| `docs/superpowers/specs/2026-07-23-vendor-commission-settlement-antidodge-design.md` | Vendor commission settlement + anti-dodge (third-party MoMo names, KYC-on-trigger). |

## Appendix B — Counsel Response Log

Every counsel review is recorded here as the engagement proceeds, so this dossier
becomes the durable record of what was asked, what was ruled, and what ZUKA did in
response. Cite the matter ID in each row.

| Date | Matter ID | Advocate | Ruling summary | Resulting action / ADR |
|---|---|---|---|---|
| | | | | |

## Revision history

| Version | Date | Change |
|---|---|---|
| v1.0 | 2026-07-24 | Initial compilation: 53 matters across Parts A–G, drawn from the backlog counsel gates, ADRs, concept and design specs, and the DPPA retention register. |
| v1.1 | 2026-07-24 | CL-NPS-04 updated: VS-2 Channel A now built (dark, unmerged, `zuka-security` PASS); added two questions on the new HELD / unapplied-payment reconciliation state (hold-vs-refund duty; double-payment obligation). Matter count unchanged (53). |
| v1.2 | 2026-07-24 | Added **Part H** (3 matters surfaced during the LDS design): CL-LDS-01 (AML/CFT accountable-person status), CL-LDS-02 (attendee image rights), CL-LDS-03 (chargeback loss allocation). Cross-referenced by the LDS register. Matter count **53 → 56**. No existing matter altered. |
| v1.3 | 2026-07-26 | Incorporation tranche: CL-STRAT-02 Q6–Q10; new CL-IP-06 (trade mark); CL-NPS-06 refund-posture-X update; CL-LDS-03 pointer; briefing-order tranches; non-discharge rule. Matter count **56 → 57**. |

---

*End of dossier. This document is ZUKA's own preparatory record and is not legal
advice; counsel's written ruling governs.*
