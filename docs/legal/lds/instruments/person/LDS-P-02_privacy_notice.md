---
lds_id: LDS-P-02
title: ZUKA Privacy Notice
audience: person
status: NOW
trigger: null
version: 1.0.0
effective_date: null
counsel_status: DRAFT
cl_matters: [CL-DPPA-01, CL-DPPA-02, CL-DPPA-03, CL-DPPA-04, CL-DPPA-05, CL-DPPA-06, CL-DPPA-07, CL-DPPA-10, CL-DPPA-11, CL-DPPA-14, CL-IP-05, CL-STRAT-04]
contingent_on: [CL-DPPA-01, CL-DPPA-04, CL-DPPA-05]
counterparty_role: null
jurisdiction: UG
language: [en]
surface: [signup_consent, settings_legal, discovery]
requires_acceptance: false
acceptance_type: notice-only
supersedes: null
hash: null   # computed at manifest build; body only, canonical form (acceptance model §5)
scope_note: Drafted for the free-ticket Kampala pilot. Processors listed are those in the
  locked stack; several are marked pending approval in the connector register and must be
  confirmed live-or-not, with a signed DPA, before this reaches CLEARED.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# ZUKA — Privacy Notice

## 1. Purpose of this notice

This notice explains what personal data ZUKA collects about you, why, on what lawful
basis, who it is shared with, that it leaves Uganda, how long it is kept, and how you can
exercise your rights under the Data Protection and Privacy Act 2019 (the "DPPA")
[CL-DPPA-02]. It applies from the moment you open the app — including while you are
browsing without an account.

This is a notice, not a contract. You are not asked to agree to it. Your agreement with
ZUKA is the Terms of Service.

It is available at any time from **settings → Legal** and is bundled to work offline. A
short plain-language summary, in English and Luganda, is shown at sign-up (`LDS-P-0S`).

## 2. Who is responsible for your data

The controller is **[[ENTITY]]**, registration number [[ENTITY_REG_NO]], of
[[ENTITY_ADDRESS]] [CL-DPPA-01].

Two facts are stated plainly because they are true today:

- **ZUKA is not yet incorporated.** There is no company behind the placeholders above yet.
- **ZUKA has not appointed a data protection officer and is not registered with the
  Personal Data Protection Office (PDPO).** Registration and appointment are outstanding
  actions, not completed ones. Contact for data matters in the meantime is
  [[DPO_CONTACT]].

> `[[PLACEHOLDER]]` Whether ZUKA is required to register with the PDPO, and whether it
> must designate a Data Protection Officer before launch, is an open counsel question
> [CL-DPPA-01].

## 3. Definitions

- **Gathering** — an event listed on ZUKA (the app may say "Events").
- **Person** — an individual account holder. That is you.
- **Organiser** — the Person or business running a Gathering.
- **Processor** — a company that handles data on ZUKA's instructions, such as a hosting or
  messaging provider.
- **Trust information** — ZUKA's internal assessment of participation history, held as a
  state, never as a number.

## 4. Browsing without an account

You can discover Gatherings without logging in and without telling us who you are. On
that path ZUKA handles only what is needed to show you the app and keep it working —
approximate area for what is nearby, device and connection information, and error
reports.

If you tap to use your precise location, it is read at that moment to show you what is
close by. **ZUKA does not store your precise location** [CL-DPPA-11]. Whether this
zero-login processing needs its own DPPA notice point, or is adequately covered by this
one, is an open counsel question [CL-DPPA-02].

## 5. What ZUKA collects, why, and on what basis

| What | Why | Lawful basis |
|---|---|---|
| Account details (name or display name, email address, phone number where given) | To create and operate your account | Necessary to perform our contract with you |
| Ticket records (which Gathering, which ticket, when claimed) | To issue and display your ticket | Necessary to perform our contract with you |
| Check-in records (scan time, gate, outcome) | To admit you at the door and prevent duplicate use | Necessary to perform our contract with you |
| Device and technical data (app version, device model, crash and error reports) | To keep the app working and diagnose faults | Our legitimate interest in a functioning, secure service |
| Approximate or precise location, when you tap "Use my location" | To show Gatherings near you | Your action requesting it; the reading is used and discarded, not stored |
| Your Content — posters, images, text you post | To display it, and to moderate it | Necessary to perform our contract with you |
| Reports and moderation records | To act on reports and protect people, especially children | Legal obligation, and our legitimate interest in safety [CL-IP-05] |
| Trust information | To keep participation safe and to decide, with human review, on restrictions | Our legitimate interest in platform safety |
| Marketing preferences | To send you optional updates | **Your consent** — off by default, withdrawable at any time |

Core processing — creating your account, issuing your ticket, checking you in — is done
because it is **necessary to perform the contract** between you and ZUKA, not because you
consented. ZUKA does not treat these as consent-based, and refusing "consent" is not what
would stop them; ending the agreement is. Consent is used only where the processing is
genuinely optional [CL-DPPA-02] [CL-DPPA-05].

ZUKA does not currently take payments; paid ticketing is switched off. When it is
switched on, payment-related processing and its lawful basis will be added to this notice
before any payment is taken.

> `[[PLACEHOLDER]]` The lawful bases stated above rest on a reading of the DPPA that has
> not been confirmed by counsel and are subject to ruling before this notice reaches
> CLEARED [CL-DPPA-05].

## 6. Attendance, location and the lifelong credential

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
venues or other Persons. Decisions that restrict or close an account on this basis are
made by a person, not automatically.

The age position stated in clause 12 below is decided once, for every ZUKA instrument
that touches it, as [[AGE_ASSURANCE_POSITION]].

## 7. Who your data is shared with

**Organisers.** An Organiser whose Gathering you claim a ticket for receives the
information needed to admit you and to run the Gathering, and sees who checked in. What
an Organiser may do with that information beyond running the Gathering — including that
they must not use it for their own marketing, must not export it beyond what ZUKA
permits, and must delete it after the Gathering — is the substance of a separate
arrangement, [[ORGANISER_DATA_ROLE]], not yet settled [CL-DPPA-01].

**Processors.** ZUKA uses the following service providers, and names them rather than
describing them as a category:

| Processor | What it does | Where |
|---|---|---|
| Supabase | Database, authentication and file hosting | Outside Uganda (London, `eu-west-2`) |
| Flutterwave | Payment processing (contemplated; not live) | Outside Uganda |
| Africa's Talking | SMS delivery — ticket confirmations, notices [CL-DPPA-07] | Kenya |
| Firebase Cloud Messaging | Push notifications | Outside Uganda |
| Mapbox | Maps and location display | Outside Uganda |
| Sentry | Error and crash monitoring | Outside Uganda |
| Cloudflare | Network delivery and protection | Outside Uganda |
| Smile Identity | Identity verification (contemplated; not live) | Outside Uganda |

**ZUKA has not yet signed a written data processing agreement with any of these
providers, and several are marked pending approval in ZUKA's own connector register.**
Both are outstanding actions [CL-DPPA-06].

For SMS, ZUKA does not store your phone number for that purpose: it is resolved at send
time and discarded, and no name or other personal detail is placed in the message body
[CL-DPPA-07].

**Others.** ZUKA may disclose data where required by valid legal process, under a
documented verification procedure (`LDS-I-08`), or to protect a person from harm, or to
establish or defend a legal claim.

ZUKA does not sell your personal data.

## 8. Your data leaves Uganda

**ZUKA's database and most of its service providers are located outside Uganda.** The
primary database is hosted in London, United Kingdom (region `eu-west-2`). Other
providers listed above operate from outside Uganda as well.

This means your personal data is transferred out of Uganda, and the DPPA's cross-border
transfer requirements — which repository documents have been citing as section 19 —
apply. The correct provision, the lawful ground relied on for each provider, whether PDPO
authorisation is needed, and whether any data must be held in-country, are open questions
put to counsel and not resolved here [CL-DPPA-06] [CL-DPPA-07].

If you use ZUKA from outside Uganda, additional laws may apply to that use
[CL-STRAT-04].

## 9. How long data is kept

| Record | Kept | Status |
|---|---|---|
| Account details | While open, then 90 days after closure | Founder's proposed value — offered to counsel for overruling |
| Ticket and check-in records | 12 months after the Gathering | Founder's proposed value — offered to counsel for overruling |
| Content you posted | Until you delete it, or your account closes | Founder's proposed value |
| Moderation and safety records | 3 years | Founder's proposed value — outlasts the pattern it exists to detect |
| Crash and diagnostic reports | 90 days | Founder's proposed value |
| Records of what you agreed to, and when | Kept as evidence — see clause 10 | Permanence basis unresolved [CL-DPPA-04] |
| Records ZUKA must keep by law, including tax records | For the period the law requires | Statutory floor overrides the rest |

None of the periods above have been ruled on by counsel; they are ZUKA's own proposals,
recorded in full — including the periods this notice does not summarise — in the
internal retention register (`LDS-I-0A` Part B). ZUKA's event records are append-only,
so a correction is made by adding a new record rather than deleting an old one.

> `[[PLACEHOLDER]]` Which of the periods above are legally sound, and which records may
> lawfully be withheld from deletion and for how long, are open questions [CL-DPPA-03]
> [CL-DPPA-04].

## 10. Your rights

Under the DPPA you may ask ZUKA to:

- **give you access** to the personal data it holds about you;
- **correct** it where it is wrong or incomplete;
- **delete** it, except where ZUKA must keep it by law or to defend a legal claim;
- **withdraw a consent** you gave, such as marketing, at any time and without penalty;
- **object** to processing ZUKA carries out on the basis of its legitimate interests.

**How to exercise them.** Email [[DPO_CONTACT]], or use the data screen in the app under
settings. ZUKA will respond within [[RIGHTS_RESPONSE_DEADLINE]] — the founder's proposed
value is 30 days, offered to counsel for overruling, not yet a ruled position.

**Deletion, honestly stated.** ZUKA keeps an unchangeable history of what happened — this
is how a Ticket can be trusted at a door. When you ask ZUKA to delete your information,
it removes the details that identify you, so what remains cannot be tied back to you.
Some records ZUKA must keep by law, such as tax records, survive that process
[CL-DPPA-04].

> `[[PLACEHOLDER]]` Whether this approach satisfies the right to erasure, and which
> records may lawfully be withheld from it, are open questions [CL-DPPA-04]
> [CL-DPPA-03].

**Two honest disclosures.** ZUKA's rights-handling channel is currently manual, and the
in-app screen is interim; automated access, correction and deletion are not yet built
[CL-DPPA-03]. Separately, **before 25 July 2026 ZUKA's rights screen displayed a privacy
address on a domain ZUKA has never owned** and that belongs to an unrelated third party;
any request sent to that address would not have reached ZUKA. If you sent one, please
send it again to [[DPO_CONTACT]] [CL-DPPA-03].

ZUKA may ask you to confirm your identity before acting on a request, and will ask for no
more than is needed to do so.

**Complaints.** You can complain to ZUKA at [[DPO_CONTACT]], and you have the right to
complain to the **Personal Data Protection Office (PDPO)**, Uganda: [[PDPO_CONTACT]].

## 11. Security

ZUKA holds data on a single managed Postgres database with row-level access rules,
enforces access controls at the database rather than only in the app, keeps raw trust
information unreadable by any client, and keeps personal details out of error logs and
monitoring. Transport is encrypted. Acceptance and consent records are append-only, so
they cannot be quietly altered.

No system is perfectly secure. ZUKA's full information security policy is a separate
internal instrument (`LDS-I-10`).

## 12. If there is a data breach

If a breach affects your personal data and is likely to cause you harm, ZUKA will notify
the Personal Data Protection Office and, where required, you, within [[BREACH_DEADLINE]].
The notice will say what happened, what data was involved, and what you can do. ZUKA
maintains an internal breach runbook (`LDS-I-0A` Part C); the applicable statutory
deadline is not yet confirmed and is left as a placeholder rather than guessed
[CL-DPPA-10].

## 13. Children and age

**ZUKA operates no age gate.** There is no date-of-birth field, no age attestation and no
age verification anywhere in browsing, sign-up or ticket claim.

ZUKA lists nightlife Gatherings that are commonly restricted to persons aged 18 or over.
Age restriction and admission are enforced by the Organiser at the door, not by ZUKA.
ZUKA's stated posture on age assurance — including whether an 18+ requirement may be
asserted anywhere while nothing verifies it — is decided once and inherited here as
[[AGE_ASSURANCE_POSITION]].

Whether Uganda sets an age of consent for data processing, whether parental consent is
required below it, whether an age gate is legally required and at which surface, and what
duties attach where a child's data is incidentally captured, are open questions put to
counsel. ZUKA makes no claim that it has verified any Person's age [CL-DPPA-14].

## 14. Marketing

Marketing messages are optional, are off unless you switch them on, and can be switched
off at any time in settings without affecting anything else you can do on ZUKA.

## 15. Changes to this notice

ZUKA will update this notice when its processing changes — in particular before payments,
identity verification, or any business-intelligence use of data begins. Material changes
will be notified to you in the app; older versions are kept so you can see what applied
when.

## 16. Contact

- Data protection and rights requests: [[DPO_CONTACT]]
- General: [[SUPPORT_CONTACT]]
- Postal: [[ENTITY]], [[ENTITY_ADDRESS]]

This notice is written in English. English is the governing text. A short plain-language
summary is available in English and Luganda at sign-up; the summary is a reading aid, not
the governing text.

## Version block

| Field | Value |
|---|---|
| lds_id | LDS-P-02 |
| version | 1.0.0 |
| counsel_status | DRAFT |
| date | 2026-08-01 |
| requires_acceptance | false (notice-only) |
| matters relied on | CL-DPPA-01, CL-DPPA-02, CL-DPPA-03, CL-DPPA-04, CL-DPPA-05, CL-DPPA-06, CL-DPPA-07, CL-DPPA-10, CL-DPPA-11, CL-DPPA-14, CL-IP-05, CL-STRAT-04 |
| changelog | 2026-07-27 \| initial draft (2026-07-28 generation, bodies/) |
|  | 2026-08-01 \| generation merge per MERGE_PLAN_2026-07-31 (base 07-28, grafts from 07-31) |

**Unresolved placeholders:** `[[ENTITY]]` `[[ENTITY_REG_NO]]` `[[ENTITY_ADDRESS]]`
`[[DPO_CONTACT]]` `[[SUPPORT_CONTACT]]` `[[PDPO_CONTACT]]` `[[RIGHTS_RESPONSE_DEADLINE]]`
`[[BREACH_DEADLINE]]` `[[ORGANISER_DATA_ROLE]]` `[[AGE_ASSURANCE_POSITION]]` — plus the
open positions marked `[[PLACEHOLDER]]` at clauses 2, 4, 5, 9, 10.

Verify with qualified Ugandan legal counsel before proceeding.
