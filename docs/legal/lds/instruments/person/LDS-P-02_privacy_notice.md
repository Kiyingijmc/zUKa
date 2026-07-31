---
lds_id: LDS-P-02
title: Privacy Notice
audience: person
version: 1.0.0
counsel_status: DRAFT
requires_acceptance: false
effective_date: null
cl_matters: [CL-DPPA-02, CL-DPPA-03, CL-DPPA-06, CL-DPPA-07, CL-DPPA-11, CL-DPPA-14]
scope_note: Drafted for the free-ticket Kampala pilot. Processors listed are those in the locked stack; several are marked pending approval in the connector register and must be confirmed live-or-not before this reaches CLEARED.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# ZUKA Privacy Notice

## 1. Purpose

This Notice explains what information ZUKA holds about you, why we hold it, who else
sees it, how long we keep it, and what you can ask us to do about it. It applies from
the moment you open the app — including while you are browsing without an account.

It is available at any time from **settings → Legal** and works offline. A short plain
summary, in English and Luganda, is shown when you sign up (LDS-P-0S).

## 2. Who is responsible

**[[ENTITY]]**, registration number **[[ENTITY_REG_NO]]**, of **[[ENTITY_ADDRESS]]**,
decides how and why your information is used and is the controller of it
`[CL-DPPA-01]`.

Data protection contact: **[[DPO_CONTACT]]**.

> `[[PLACEHOLDER]]` Whether ZUKA is required to register with the Personal Data
> Protection Office, and whether it must designate a Data Protection Officer, is an
> open counsel question `[CL-DPPA-01]`.

## 3. Browsing without an account

You can discover Gatherings without logging in and without telling us who you are. On
that path we handle only what is needed to show you the app and keep it working —
approximate area for what is nearby, device and connection information, and error
reports.

If you tap to use your precise location, we read it at that moment to show you what is
close by. **We do not store your precise location** `[CL-DPPA-11]`.

## 4. What we collect, why, and on what basis

| What | Why | Basis |
|---|---|---|
| Your account details — phone number, name or display name, and password credential | To create and secure your account | Necessary to perform our agreement with you |
| Your Ticket records — which Gathering, when claimed, ticket state | To issue your Ticket and let you show it at the door | Necessary to perform our agreement with you |
| Check-in records — that you entered a Gathering, and when | To admit you, to prevent duplicate or fraudulent entry, and to give Organisers attendance counts | Necessary to perform our agreement with you `[CL-DPPA-11]` |
| Approximate area, and precise location only on your tap | To show you what is happening near you | Necessary to provide the feature you asked for |
| Device, app and diagnostic information, including crash reports | To keep the app working on low-end devices and weak connections | Our legitimate interest in a working, secure service |
| Your Content — posters, images, text you post | To display it, and to moderate it | Necessary to perform our agreement with you |
| Reports and moderation records | To act on reports and protect people, especially children | Legal obligation and our legitimate interest in safety |
| Marketing preference | To send you optional messages if you asked for them | **Your consent**, freely given, withdrawable at any time |

**Consent is used only where the processing is genuinely optional.** Running your
account, issuing your Ticket and checking you in do not depend on consent, and you are
not asked to consent to them as a condition of using ZUKA `[CL-DPPA-05]`.

> `[[PLACEHOLDER]]` The lawful bases stated above rest on a reading of the Data
> Protection and Privacy Act 2019 that has not been confirmed by counsel. They are
> subject to ruling before this Notice reaches CLEARED `[CL-DPPA-05]`.

## 5. A note on how we identify you internally

To let a door scanner check a Ticket without holding a list of names, ZUKA gives each
Person a long random reference that carries no information about you. Door devices
receive only a scrambled form of it, never your name. That reference stays the same
over time, which lets your Tickets work across Gatherings `[CL-DPPA-11]`.

> `[[PLACEHOLDER]]` Whether a persistent per-Person reference of this kind is
> acceptable as designed, or must be rotated, is an open counsel question
> `[CL-DPPA-11]`.

## 6. Trust and profiling

ZUKA maintains an internal view of how reliably an account behaves — for example
whether Tickets claimed are actually used. This is used to keep the platform usable
and to reduce abuse. **It is never shown as a score to anyone**, including you,
Organisers and Vendors. Decisions that restrict or close an account are made by a
person, not automatically `[CL-DPPA-11]`.

> `[[PLACEHOLDER]]` Whether profiling that is never disclosed nonetheless engages
> rights of access or objection is an open counsel question `[CL-DPPA-11]`.

## 7. Who else sees your information

**Organisers.** An Organiser sees who holds a Ticket to their Gathering and who
checked in. They must not use that information for their own marketing without their
own lawful basis, must not export it beyond what we permit, and must delete it after
the Gathering. Whether an Organiser acts alongside us or on their own account for this
purpose is **[[ORGANISER_DATA_ROLE]]** `[CL-DPPA-01]`.

**Service providers.** We use the following to run ZUKA. Each handles information only
for the purpose shown.

| Provider | Purpose | Where |
|---|---|---|
| Supabase | Database, accounts, file storage | Outside Uganda |
| Cloudflare | Network delivery and protection | Outside Uganda |
| Sentry | Crash and error reporting | Outside Uganda |
| Firebase Cloud Messaging | Push notifications | Outside Uganda |
| Africa's Talking | SMS delivery | Kenya `[CL-DPPA-07]` |
| Flutterwave | Payments (not active during the free pilot) | Outside Uganda |
| Mapbox | Maps | Outside Uganda |
| Smile Identity | Identity verification (not active during the free pilot) | Outside Uganda |

**Others.** We disclose information where the law requires it, to protect a person
from harm, or to establish or defend a legal claim. Our procedure for handling
requests from law enforcement is LDS-I-08.

**We do not sell your personal information.**

> `[[PLACEHOLDER]]` Several providers above are marked pending approval in ZUKA's own
> connector register, and no written processing agreement has yet been signed with any
> of them. Both must be resolved before this Notice reaches CLEARED `[CL-DPPA-06]`.

## 8. Information leaving Uganda

ZUKA's systems run on infrastructure outside Uganda, so operating the service involves
transferring your information out of the country. We take steps to see that it remains
protected to the standard Ugandan law requires.

> `[[PLACEHOLDER]]` The lawful ground relied on for each transfer, whether any
> authorisation is needed, and whether any data must remain in Uganda are open counsel
> questions `[CL-DPPA-06]` `[CL-DPPA-07]`. This Notice must not be presented to a real
> person until they are answered.

If you use ZUKA from outside Uganda, additional local rules may apply to your
information `[CL-STRAT-04]`.

## 9. How long we keep things

| Record | Kept |
|---|---|
| Account details | While your account is open, then **90 days** after closure |
| Ticket and check-in records | **12 months after the Gathering** |
| Content you posted | Until you delete it, or your account closes |
| Moderation and safety records | **3 years** |
| Crash and diagnostic reports | **90 days** |
| Records of what you agreed to, and when | Kept as evidence of the agreement — see clause 10 |
| Records we must keep by law, including tax records | For the period the law requires |

The full schedule is maintained internally in ZUKA's retention register (LDS-I-0A).

## 10. Your rights

You may ask us to:

- **tell you** what information we hold about you and give you a copy;
- **correct** anything inaccurate or incomplete;
- **delete** your information;
- **stop** using it for a particular purpose, or **withdraw a consent** you gave;
- **complain** about how we have handled it.

Withdrawing a marketing consent is free and costs you nothing else — the service keeps
working.

**How to ask.** Write to **[[DPO_CONTACT]]**. We may need to check that the request
really comes from you before we act, and we will ask for no more than is needed to be
sure.

**How long we take.** We will respond within **30 days** of receiving it, or of receiving what we need to verify your identity.

**Deletion, honestly stated.** ZUKA keeps an unchangeable history of what happened —
this is how a Ticket can be trusted at a door. When you ask us to delete your
information, we remove the details that identify you, so what remains cannot be tied
back to you. Some records we must keep by law, such as tax records, survive that
process `[CL-DPPA-04]`.

> `[[PLACEHOLDER]]` Whether this approach satisfies the right to erasure, and which
> records may lawfully be withheld from it, are open counsel questions
> `[CL-DPPA-04]` `[CL-DPPA-03]`.

**Complaints.** You can complain to us at **[[DPO_CONTACT]]**, and you have the right
to complain to the **Personal Data Protection Office** in Uganda.

## 11. Children

ZUKA accounts are for people **18 and over** `[CL-DPPA-14]`. We do not knowingly
collect information from a child. If you believe a child has an account, tell us at
**[[DPO_CONTACT]]** and we will act on it.

## 12. Keeping information safe

We restrict who can reach your information, protect it in transit, and keep no more
than we need. Your phone number is not stored for SMS — it is fetched at the moment a
message is sent and then discarded. If a breach occurs that puts you at risk, we will
notify you and the regulator as the law requires; our breach procedure is LDS-I-0A
`[CL-DPPA-10]`.

## 13. Changes to this Notice

If we change this Notice in a way that affects you, we will tell you in the app before
the change takes effect. Older versions are kept so you can see what applied when.

## 14. Contact

**[[ENTITY]]**
[[ENTITY_ADDRESS]]
Privacy and data rights: **[[DPO_CONTACT]]**
General: **[[SUPPORT_CONTACT]]**

## Version block

| Field | Value |
|---|---|
| Instrument | LDS-P-02 — Privacy Notice |
| Version | 1.0.0 |
| Counsel status | DRAFT |
| Effective date | null — not in force |
| Governing text | English |
| Plain summary | LDS-P-0S (English and Luganda) |
| Prepared | ZUKA preparatory work product, drafting assistance used |

**Unresolved placeholders:** `[[ENTITY]]` `[[ENTITY_REG_NO]]` `[[ENTITY_ADDRESS]]`
`[[DPO_CONTACT]]` `[[SUPPORT_CONTACT]]` `[[ORGANISER_DATA_ROLE]]`

plus the open positions at
clauses 2, 4, 5, 6, 7, 8 and 10.
