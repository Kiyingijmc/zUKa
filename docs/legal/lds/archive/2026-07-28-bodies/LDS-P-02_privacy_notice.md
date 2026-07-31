> **ARCHIVED — 2026-08-01.** This is the 2026-07-28 pre-merge draft, superseded by
> the merge documented in `docs/legal/lds/MERGE_PLAN_2026-07-31.md`. The current
> instrument lives under `docs/legal/lds/instruments/`. Kept for historical record
> only — not part of the LDS manifest, not the graft source for any future edit.

---
lds_id: LDS-P-02
title: ZUKA Privacy Notice
audience: person
status: NOW
trigger: null
version: 1.0.0
effective_date: null
counsel_status: DRAFT
cl_matters: [CL-DPPA-02, CL-DPPA-03, CL-DPPA-06, CL-DPPA-07, CL-DPPA-11, CL-DPPA-14]
contingent_on: [CL-DPPA-04, CL-DPPA-05]
counterparty_role: null
jurisdiction: UG
language: [en]
surface: [signup_consent, settings_legal, discovery]
requires_acceptance: false
acceptance_type: notice-only
supersedes: null
hash: <computed at build, canonical form per LDS_ACCEPTANCE_MODEL §5>
---

# ZUKA — Privacy Notice

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

## 1. Purpose of this notice

This notice explains what personal data ZUKA collects about you, why, on what lawful
basis, who it is shared with, that it leaves Uganda, how long it is kept, and how you can
exercise your rights under the Data Protection and Privacy Act 2019 (the "DPPA")
[CL-DPPA-02].

This is a notice, not a contract. You are not asked to agree to it. Your agreement with
ZUKA is the Terms of Service.

## 2. Who is responsible for your data

The controller is **[[ENTITY]]**, registration number [[ENTITY_REG_NO]], of
[[ENTITY_ADDRESS]].

Two facts are stated plainly because they are true today:

- **ZUKA is not yet incorporated.** There is no company behind the placeholders above yet.
- **ZUKA has not appointed a data protection officer and is not registered with the
  Personal Data Protection Office (PDPO).** Registration and appointment are outstanding
  actions, not completed ones. Contact for data matters in the meantime is
  [[DPO_CONTACT]] [CL-DPPA-02].

## 3. Definitions

- **Gathering** — an event listed on ZUKA (the app may say "Events").
- **Person** — an individual account holder. That is you.
- **Organiser** — the Person or business running a Gathering.
- **Processor** — a company that handles data on ZUKA's instructions, such as a hosting or
  messaging provider.
- **Trust information** — ZUKA's internal assessment of participation history, held as a
  state, never as a number.

## 4. What ZUKA collects, why, and on what basis

| What | Why | Lawful basis |
|---|---|---|
| Account details (name or display name, email address, phone number where given) | To create and operate your account | Necessary to perform our contract with you |
| Ticket records (which Gathering, which ticket, when claimed) | To issue and display your ticket | Necessary to perform our contract with you |
| Check-in records (scan time, gate, outcome) | To admit you at the door and prevent duplicate use | Necessary to perform our contract with you |
| Device and technical data (app version, device model, crash and error reports) | To keep the app working and diagnose faults | Our legitimate interest in a functioning, secure service |
| Approximate or precise location, when you tap "Use my location" | To show Gatherings near you | Your action requesting it; the reading is used and discarded, not stored |
| Trust information | To keep participation safe and to decide, with human review, on restrictions | Our legitimate interest in platform safety |
| Marketing preferences | To send you optional updates | **Your consent** — off by default, withdrawable at any time |

Core processing — creating your account, issuing your ticket, checking you in — is done
because it is **necessary to perform the contract** between you and ZUKA, not because you
consented. ZUKA does not treat these as consent-based, and refusing "consent" is not what
would stop them; ending the agreement is. Consent is used only where the processing is
genuinely optional [CL-DPPA-02].

ZUKA does not currently take payments; paid ticketing is switched off. When it is
switched on, payment-related processing and its lawful basis will be added to this notice
before any payment is taken.

## 5. Attendance, location and the lifelong credential

Attendance data — which Gatherings you attended, and when — accumulates over time into a
picture of your movements. ZUKA states this plainly rather than burying it.

Your entry credential uses a stable, long-lived pseudonymous identifier that is unique to
you. It contains no name and no relationship to any other identifier, and scanner devices
receive only salted hashes of it, never names. Whether a lifelong per-person correlation
key is acceptable without rotation, what retention applies to attendance records, and
whether trust profiling that is never disclosed to you nonetheless engages your rights of
access or objection, are open questions ZUKA has put to counsel and has not answered for
itself [CL-DPPA-11].

Raw trust dimensions are readable by no ZUKA client and are never shown to Organisers,
venues or other Persons.

## 6. Who your data is shared with

**Organisers.** An Organiser whose Gathering you claim a ticket for receives the
information needed to admit you and to run the Gathering. The precise boundary of what an
Organiser may receive and may do with it is being settled in a separate arrangement.

**Processors.** ZUKA uses the following service providers, and names them rather than
describing them as a category:

| Processor | What it does |
|---|---|
| Supabase | Database, authentication and file hosting |
| Flutterwave | Payment processing (contemplated; not live) |
| Africa's Talking | SMS delivery — ticket confirmations, notices [CL-DPPA-07] |
| Firebase Cloud Messaging | Push notifications |
| Mapbox | Maps and location display |
| Sentry | Error and crash monitoring |
| Cloudflare | Network delivery and protection |
| Smile Identity | Identity verification (contemplated; not live) |

**ZUKA has not yet signed a written data processing agreement with any of these
providers.** That is an outstanding action [CL-DPPA-06].

For SMS, ZUKA does not store your phone number for that purpose: it is resolved at send
time and discarded, and no name or other personal detail is placed in the message body
[CL-DPPA-07].

**Others.** ZUKA may disclose data where required by valid legal process, under a
documented verification procedure.

ZUKA does not sell your personal data.

## 7. Your data leaves Uganda

**ZUKA's database and most of its service providers are located outside Uganda.** The
primary database is hosted in London, United Kingdom (region eu-west-2). Other providers
listed above operate from outside Uganda as well.

This means your personal data is transferred out of Uganda, and the DPPA's cross-border
transfer requirements — which repository documents have been citing as section 19 —
apply. The correct provision, the lawful ground relied on for each provider, whether PDPO
authorisation is needed, and whether any data must be held in-country, are open questions
put to counsel and not resolved here [CL-DPPA-06] [CL-DPPA-07].

If you use ZUKA from outside Uganda, additional laws may apply to that use.

## 8. How long data is kept

Retention periods are set out in ZUKA's retention schedule: [[RETENTION_SCHEDULE]].

In outline: account data is kept while your account is open; ticket and check-in records
are kept after a Gathering so that admission and attendance can be evidenced; error logs
are kept for a short diagnostic period. Some records — including proof of what you agreed
to and when — are kept after account closure, and ZUKA's event records are append-only,
so a correction is made by adding a new record rather than deleting an old one. Which
records may lawfully be withheld from deletion, and for how long, is an open question
[CL-DPPA-03].

## 9. Your rights

Under the DPPA you may ask ZUKA to:

- **give you access** to the personal data it holds about you;
- **correct** it where it is wrong or incomplete;
- **delete** it, except where ZUKA must keep it by law or to defend a legal claim;
- **withdraw a consent** you gave, such as marketing, at any time and without penalty;
- **object** to processing ZUKA carries out on the basis of its legitimate interests.

**How to exercise them.** Email [[DPO_CONTACT]], or use the data screen in the app under
settings. ZUKA will respond within [[RIGHTS_RESPONSE_DEADLINE]].

**Two honest disclosures.** ZUKA's rights-handling channel is currently manual, and the
in-app screen is interim; automated access, correction and deletion are not yet built
[CL-DPPA-03]. Separately, before 25 July 2026 ZUKA's rights screen displayed a privacy
address on a domain ZUKA has never owned and that belongs to an unrelated third party;
any request sent to that address would not have reached ZUKA. If you sent one, please
send it again to [[DPO_CONTACT]] [CL-DPPA-03].

ZUKA may ask you to confirm your identity before acting on a request, and will ask for no
more than is needed to do so.

## 10. Security

ZUKA holds data on a single managed Postgres database with row-level access rules,
enforces access controls at the database rather than only in the app, keeps raw trust
information unreadable by any client, and keeps personal details out of error logs and
monitoring. Transport is encrypted. Acceptance and consent records are append-only, so
they cannot be quietly altered.

No system is perfectly secure. ZUKA's full information security policy is a separate
internal instrument.

## 11. If there is a data breach

If a breach affects your personal data and is likely to cause you harm, ZUKA will notify
the Personal Data Protection Office and, where required, you, within [[BREACH_DEADLINE]].
The notice will say what happened, what data was involved, and what you can do. ZUKA
maintains an internal breach runbook; the applicable statutory deadline is not yet
confirmed and is left as a placeholder rather than guessed [CL-DPPA-02].

## 12. Children and age

**ZUKA operates no age gate.** There is no date-of-birth field, no age attestation and no
age verification anywhere in browsing, sign-up or ticket claim.

ZUKA lists nightlife Gatherings that are commonly restricted to persons aged 18 or over.
Age restriction and admission are enforced by the Organiser at the door, not by ZUKA.

Whether Uganda sets an age of consent for data processing, whether parental consent is
required below it, whether an age gate is legally required and at which surface, and what
duties attach where a child's data is incidentally captured, are open questions put to
counsel. ZUKA makes no claim that it has verified any Person's age, and does not assert an
18+ position here [CL-DPPA-14].

## 13. Marketing

Marketing messages are optional, are off unless you switch them on, and can be switched
off at any time in settings without affecting anything else you can do on ZUKA.

## 14. Changes to this notice

ZUKA will update this notice when its processing changes — in particular before payments,
identity verification, or any business-intelligence use of data begins. Material changes
will be notified to you in the app.

## 15. Contact and complaints

- Data protection and rights requests: [[DPO_CONTACT]]
- Postal: [[ENTITY]], [[ENTITY_ADDRESS]]

If you are not satisfied with ZUKA's response, you may complain to the **Personal Data
Protection Office (PDPO)**, Uganda: [[PDPO_CONTACT]].

This notice is written in English. English is the governing text. A short plain-language
summary is available in English and Luganda at sign-up; the summary is a reading aid, not
the governing text.

## Version block

| Field | Value |
|---|---|
| lds_id | LDS-P-02 |
| version | 1.0.0 |
| counsel_status | DRAFT |
| date | 2026-07-27 |
| requires_acceptance | false (notice-only) |
| matters relied on | CL-DPPA-02, CL-DPPA-03, CL-DPPA-06, CL-DPPA-07, CL-DPPA-11, CL-DPPA-14 |

Verify with qualified Ugandan legal counsel before proceeding.
