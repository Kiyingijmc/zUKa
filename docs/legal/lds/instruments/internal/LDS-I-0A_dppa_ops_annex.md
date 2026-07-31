---
lds_id: LDS-I-0A
title: DPPA Operations Annex — ROPA · Retention · Breach Runbook
audience: internal
version: 1.0.0
counsel_status: DRAFT
requires_acceptance: false
effective_date: null
cl_matters: [CL-DPPA-01, CL-DPPA-04, CL-DPPA-10]
scope_note: Internal instrument. Not shown to any Person. Supersedes nothing — it extends docs/architecture/DPPA_RETENTION_REGISTER.md, which remains authoritative for the store-level entries it already records.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# DPPA Operations Annex

Three things in one file, because they are the same subject looked at three ways:
what ZUKA processes (Part 1), how long it keeps it (Part 2), and what happens when it
goes wrong (Part 3).

**Relationship to the retention register.** `docs/architecture/DPPA_RETENTION_REGISTER.md`
records store-level entries with file:line precision and remains authoritative for
those. This annex is the processing-level view a regulator or advocate would ask for.
Where they overlap, the register wins on mechanism; this annex wins on purpose and
basis. Neither may contradict the other — a divergence is a defect.

---

# Part 1 — Record of Processing Activities

Scope: the free-ticket Kampala pilot. Activities marked **NOT ACTIVE** are built or
partly built but not running; they are listed so the record is complete and so the
switch-on is a decision, not a drift.

| # | Activity | Personal data | Subjects | Lawful basis | Recipients | Outside Uganda |
|---|---|---|---|---|---|---|
| A1 | Account creation and authentication | Phone number, display name, credential | Persons | Contract necessity | Supabase | Yes |
| A2 | Ticket issuance | Person reference, Gathering, ticket state, timestamps | Persons | Contract necessity | Supabase | Yes |
| A3 | Check-in and attendance | Person reference, Gathering, entry time, device | Persons | Contract necessity | Supabase, Organiser | Yes |
| A4 | Discovery and maps | Approximate area; precise location on tap, not stored | Persons and visitors | Contract necessity / feature requested | Mapbox, Cloudflare | Yes |
| A5 | Content hosting | Uploaded posters, images, text | Persons, Organisers | Contract necessity | Supabase Storage | Yes |
| A6 | Moderation and safety escalation | Content, reporter and subject references, decision record | Persons, reporters, third parties in content | Legal obligation / legitimate interest in safety | Supabase; authorities where required | Yes |
| A7 | Transactional SMS | Phone number in transit only, never persisted | Persons | Contract necessity | Africa's Talking (Kenya) | Yes `[CL-DPPA-07]` |
| A8 | Push notifications — **NOT ACTIVE** | Device token, Person reference | Persons | `[[PUSH_BASIS]]` | Firebase Cloud Messaging | Yes |
| A9 | Marketing messages — **NOT ACTIVE** | Phone number, preference flag | Persons who opted in | **Consent** | Africa's Talking | Yes |
| A10 | Trust profiling | Behavioural signals derived from A2/A3 | Persons | Legitimate interest in platform integrity | Internal only; never exposed to any client role | Yes `[CL-DPPA-11]` |
| A11 | Diagnostics and error reporting | Device, app version, stack traces; no PII by policy | Persons and visitors | Legitimate interest in a working service | Sentry | Yes |
| A12 | Acceptance evidence | Person reference, instrument id, version, hash, surface, timestamp | Persons | Legal obligation / legitimate interest in evidencing agreement | Supabase | Yes |
| A13 | Identity verification — **NOT ACTIVE** | Identity document, biometric selfie | Persons in KYC-triggered roles | `[[KYC_BASIS]]` | Smile Identity | Yes `[CL-DPPA-09]` |
| A14 | Payments — **NOT ACTIVE** | Payer reference, amount, MoMo identifiers | Persons, Organisers, Vendors | Contract necessity / legal obligation | Flutterwave | Yes |

**Controller.** `[[ENTITY]]` for all of the above. The Organiser's role in respect of
A3 is `[[ORGANISER_DATA_ROLE]]` and is unresolved `[CL-DPPA-01]`.

**Special-category data.** A13 involves biometric data and is gated on a completed
privacy impact assessment before activation `[CL-DPPA-09]`.

**Children's data.** ZUKA does not knowingly process a child's data; no age gate
currently exists in code, which is build finding B2 against LDS-P-06 `[CL-DPPA-14]`.

---

# Part 2 — Retention schedule

**Rule.** Retention is set per purpose, not per store. When a period expires, the
identifying columns in `person` are redacted; references surviving in append-only
stores become orphaned pseudonyms. This is the PII-by-reference posture — see
`CONCEPT_EventStore_PII_Erasure.md` and `[CL-DPPA-04]`.

| Ref | Record | Period | Status |
|---|---|---|---|
| R1 | Account details | While open, then **90 days** after closure | Settled |
| R2 | Ticket and check-in records | **12 months after the Gathering** | Settled |
| R3 | Content posted | Until deleted by the Person, or account closure | Settled |
| R4 | Moderation and safety records | **3 years**; child-safety records `[[RETENTION_CHILD_SAFETY]]` | Settled, except child-safety |
| R5 | Diagnostics and crash reports | **90 days** | Settled |
| R6 | Acceptance evidence (A12) | Permanent by design | Open — `[CL-DPPA-04]` asks whether permanent retention has a basis |
| R7 | Vendor terms acceptance | Permanent by design | Per retention register entry 1 |
| R8 | Tax and financial records | Statutory period, once money is live | `[CL-TAX-04]` |

**Why 90 days for R1.** Long enough to restore an account closed in error or by
compromise, short enough that a closed account is genuinely gone. A shorter window
makes accidental deletion unrecoverable; a longer one is retention without a purpose.

**Why R4 is longer.** A repeat-infringer policy that cannot see past incidents cannot
identify a repeat infringer. The period must outlast the pattern it exists to detect.

**Conflict to resolve.** R6 says permanent; the DPPA requires retention no longer than
necessary. ZUKA's position is that evidencing what a person agreed to is a continuing
purpose for as long as the agreement could be disputed. That is a position, not a
ruling `[CL-DPPA-04]`.

---

# Part 3 — Breach runbook

A personal-data breach is any loss, unauthorised access, alteration, or disclosure of
personal data — including one caused by ZUKA, a processor, or a lost device holding a
door manifest.

## Step 0 — Standing readiness

| Item | Value |
|---|---|
| Breach lead | `[[BREACH_LEAD]]` — solo founder at pilot scale |
| Reporting inbox | `[[DPO_CONTACT]]` |
| Regulator | Personal Data Protection Office |
| Notification deadline | `[[BREACH_DEADLINE]]` `[CL-DPPA-10]` |
| Log | Append-only breach log, one entry per incident, kept regardless of notifiability |

## Step 1 — Detect and record (immediately)

Open a log entry the moment a breach is *suspected*, not confirmed. Record time of
discovery, how it surfaced, and who is handling it. Starting the clock late is the
most common failure in breach handling.

## Step 2 — Contain (first hour)

Revoke credentials, rotate keys, disable the affected path, pull the compromised
device from the manifest distribution. Containment precedes assessment — do not wait
to understand the breach fully before stopping it.

Do not destroy evidence while containing. Snapshot logs first.

## Step 3 — Assess (first 24 hours)

Determine and record:

- what categories of data, and roughly how many Persons;
- whether the data was identifying, pseudonymous, or neither;
- whether it left ZUKA's processors;
- what harm is plausible — impersonation, unwanted contact, physical safety where
  attendance data is involved;
- whether the breach is ongoing.

**Attendance data raises severity.** A leak revealing who was physically where, at a
city scale where singling-out is easy, is more harmful than its volume suggests
`[CL-DPPA-11]`.

## Step 4 — Notify

**Regulator.** Notify the Personal Data Protection Office within `[[BREACH_DEADLINE]]`
of becoming aware, where the threshold for notification is met. If the assessment is
incomplete at the deadline, notify anyway with what is known and supplement.

**Persons affected.** Notify directly where there is a risk to them. Plain language,
in the app and by SMS where a route exists: what happened, what data, what ZUKA has
done, what they should do, who to contact. No minimising, no passive voice about
whose fault it was.

**Processor breaches.** If the breach originates with a processor, ZUKA still notifies
as controller. `[[PLACEHOLDER]]` — processor notification duties to ZUKA are a term
that must appear in every DPA, none of which are yet signed `[CL-DPPA-06]`.

## Step 5 — Review

Within 14 days of closure: what allowed it, what change prevents recurrence, whether
the change is made or ticketed. Append to the log entry. A breach with no recorded
remediation stays open.

---

# Part 4 — Registration and Data Protection Officer

| Item | Status |
|---|---|
| PDPO registration | **Not done.** Blocked on incorporation — LDS-C-01 `[CL-DPPA-01]` |
| Data Protection Officer designated | **No.** Whether one is required is open `[CL-DPPA-01]` |
| Processor DPAs signed | **None**, against 8 active or pending processors `[CL-DPPA-06]` |
| Data-subject request channel | Mailbox routing at `[[DPO_CONTACT]]` **not confirmed live** `[CL-DPPA-03]` |
| Access / correction / deletion RPC | **Not built** — backlog item open `[CL-DPPA-03]` |

**These five are the honest state of DPPA readiness.** Nothing in Parts 1–3 changes
the fact that the operable machinery behind them is largely absent. This annex
describes a system that must be built, not one that exists.

## Version block

| Field | Value |
|---|---|
| Instrument | LDS-I-0A — DPPA Operations Annex |
| Version | 1.0.0 |
| Counsel status | DRAFT |
| Effective date | null — not in force |
| Prepared | ZUKA preparatory work product, drafting assistance used |

**Unresolved placeholders:** `[[ENTITY]]` `[[ORGANISER_DATA_ROLE]]` `[[PUSH_BASIS]]`
`[[KYC_BASIS]]` `[[RETENTION_CHILD_SAFETY]]`
`[[BREACH_LEAD]]` `[[BREACH_DEADLINE]]` `[[DPO_CONTACT]]`
