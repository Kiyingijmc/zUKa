---
lds_id: LDS-P-06
title: ZUKA Sign-up Consent & Age Copy
audience: person
status: NOW
trigger: null
version: 1.0.0
effective_date: null
counsel_status: DRAFT
cl_matters: [CL-DPPA-05, CL-DPPA-14]
contingent_on: [CL-DPPA-02, CL-DPPA-06]
counterparty_role: null
jurisdiction: UG
language: [en]   # the affirmation line itself is not yet a translated artefact — see §4.4
surface: [signup_consent]
requires_acceptance: true
acceptance_type: click-wrap
supersedes: null
hash: null   # computed at manifest build; body only, canonical form (acceptance model §5)
scope_note: The affirmation lines on the sign-up screen. Sits below the plain summary
  (LDS-P-0S). Drafted as a notice for core contract-necessary processing, not as a
  consent gate for it — see drafting standard §7. Build findings against the current
  code are hosted in LDS-I-0A Part D, not in this hashable acceptance body.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# LDS-P-06 — Sign-up Consent & Age Copy

## 1. Purpose

This instrument fixes exactly what a Person is shown, asked and recorded as agreeing to
at account creation. It exists because the copy on that one screen decides whether
ZUKA's entire processing stack rests on a valid foundation: a mandatory tick-box framed
as "consent" to processing ZUKA cannot function without is very likely **invalid**
consent, and the defect is structural rather than a wording problem [CL-DPPA-05].

Accordingly, this instrument is drafted as a **notice** for core, contract-necessary
processing, and as a **real consent** only for the one genuinely optional purpose
(marketing). It is not a general privacy notice — that is `LDS-P-02` — and it does not
restate the Terms of Service (`LDS-P-01`); both are linked inline, never reproduced on
the sign-up screen.

## 2. Parties

- **ZUKA** — [[ENTITY]], registration number [[ENTITY_REG_NO]], of [[ENTITY_ADDRESS]].
  ZUKA is not yet incorporated; until it is, no instrument in this system may name a
  contracting entity, and the placeholder must survive to the build gate.
- **The Person** — the individual creating a ZUKA account (ADR-010: "Person", never
  "user").

## 3. Definitions

- **Gathering** — an event listed on ZUKA (ADR-011). The interface may print "Events";
  the agreement means Gathering.
- **Core processing** — the processing ZUKA cannot run the product without: creating and
  authenticating the account, issuing and displaying a ticket, admitting the Person at a
  Gathering door, and keeping the records ZUKA is required to keep.
- **Optional processing** — processing the Person can refuse with no loss of service.
  Today this is exactly one purpose: marketing messages.
- **Sign-up surface** — the account-creation screen. Discovery is zero-login; nothing in
  this instrument is shown before a Person chooses to create an account.

## 4. Lawful-basis structure (the substantive decision)

4.1 Core processing is carried out on the basis of **necessity for performance of the
contract with the Person, and steps taken at the Person's request before entering that
contract** — not on consent [CL-DPPA-05]. ZUKA does not ask a Person to "consent" to
processing that ZUKA will carry out regardless, because a consent a Person cannot refuse
without losing the service is not freely given [CL-DPPA-05].

**Hard rules for this surface, stated once so every line below is read against them:**

- No line may present core processing as something the Person agrees to.
- No line may block account creation on a consent.
- Refusing marketing must cost nothing and must not change any other behaviour.
- Nothing on this screen is pre-ticked except where stated (nothing currently is).

4.2 Consent is reserved for optional processing. A refusal of consent, or a later
withdrawal, must have **no effect** on account creation, ticket claim, ticket display or
door admission [CL-DPPA-05].

4.3 The sign-up surface therefore carries **one required affirmation** (agreement to the
Terms of Service and acknowledgement of the Privacy Notice, plus the 18+ statement) and
**one optional tick** (marketing, off by default). Granularity beyond this — separate
per-purpose consents for notifications, analytics or trust profiling — is an open
question for counsel [CL-DPPA-05].

> **OPEN — counsel question (High).** Whether a single required affirmation covering
> Terms + Privacy is adequate, or whether the DPPA requires per-purpose granularity, is
> unresolved. If granularity is required, the screen budget in §6 must be re-cut rather
> than the requirement waived.
> Verify with qualified Ugandan legal counsel before proceeding.

4.4 **`[[PLACEHOLDER]]`** Whether the affirmation line itself (§6.2) must be offered in
Luganda, or whether English-only is sufficient given that the plain summary immediately
above it (`LDS-P-0S`) is bilingual, is an open question. Standard §3 requires only the
summary to translate; a Person who reads a Luganda summary and then ticks an
English-only legal affirmation is a comprehension gap this instrument does not yet
resolve. Verify with qualified Ugandan legal counsel before proceeding.

## 5. Age

5.1 ZUKA operates no age gate, collects no date of birth and performs no age
verification today [CL-DPPA-14]. The 18+ statement below is an **affirmation by the
Person**, not a verification by ZUKA, and this instrument does not claim otherwise. The
age posture stated throughout this system is decided once and inherited here as
[[AGE_ASSURANCE_POSITION]].

5.2 The affirmation rides the single required line, per the screen budget.

> **OPEN — counsel question (High).** Whether age assurance may legitimately ride the
> required agreement line, or requires its own separate gate — and whether an
> affirmation without any verification is sufficient at all for a product that surfaces
> nightlife Gatherings — is unresolved [CL-DPPA-14]. Also unresolved: the age of consent
> for data processing in Uganda, whether parental consent is required below it, and
> whether accounts created without an age check are defective in a way that is not
> retro-fixable.
> Verify with qualified Ugandan legal counsel before proceeding.

5.3 Age verification at the door for age-restricted Gatherings is the organiser's, not
ZUKA's, unless counsel rules otherwise [CL-DPPA-14]. No instrument in this system may
state that ZUKA has verified any Person's age.

## 6. The screen (governing copy)

The following is the copy of record. It is written to the target device — roughly 360dp
wide, roughly 500dp usable with the keyboard up, each consent row 56–72dp. Links open
the full instruments; the instruments are never reproduced inline.

**6.1 Notice block (not a consent; no tick):**

> **What we do with your details**
> We keep your name or display name, your email address, and the Gatherings you claim
> so we can run your account and your ticket. We need this to give you the service — it
> is not something you are agreeing to separately.
> Your details are stored on servers outside Uganda.
> [Read the short summary] · [Privacy Notice]

**6.2 Required affirmation (one row, one tick, blocks sign-up):**

> ☐ I am 18 or older, I agree to the [Terms] and I have read the [Privacy Notice].

Both names are inline links to the bundled bodies. Neither document is reproduced on
this screen.

**6.3 Optional consent (one row, one tick, off by default, never blocks sign-up):**

> ☐ Send me messages about Gatherings. *Optional. You can turn this off any time and
> nothing else changes.*

**6.4 Age-refusal copy**, shown if a Person indicates they are under 18:

> ZUKA accounts are for people 18 and over. You can keep browsing what's happening in
> the city without an account.

Browsing remains available; account creation does not proceed.

**6.5 Below the button:**

> You can ask to see, correct or delete your details any time — Settings → Legal.

6.6 The optional row must be visually and functionally separable from the required row.
It must never be pre-ticked, never share a tick with the required row, and never be a
condition of the button becoming active [CL-DPPA-05].

**Placement:**

```
[ plain summary — LDS-P-0S, EN / Luganda toggle ]
[ notice line — §6.1, no tick ]
[ ☐ required — §6.2 ]
[ ☐ optional marketing — §6.3 ]
[ Create account ]
```

Two rows of legal furniture, roughly 120–145dp, inside the budget.

## 7. What is recorded

> `[[PLACEHOLDER]]` Whether ticking §6.2 writes **one** `SubjectAcceptedDocument` event
> covering both `LDS-P-01` and `LDS-P-02` together, or **one event per accepted
> instrument**, is not settled by the acceptance model as drafted (which defines
> `lds_id`/`version`/`hash` per event). Recommended reading, pending counsel and
> engineering sign-off: **one event per instrument id** — a single tick may cause
> multiple appended events, each independently reproducible as evidence of what was
> agreed for that specific instrument. This also bears on whether `LDS-P-06` is itself
> an accepted artefact or a copy specification for the screen that surfaces `LDS-P-01`
> and `LDS-P-02` — if the latter, `requires_acceptance: true` on this instrument's own
> register row may be the wrong value. Put both questions to counsel and to the
> register maintainer together.

7.1 On successful sign-up ZUKA appends the acceptance event(s) recording the Person's
GUID, role, the instrument id(s) and exact version(s) accepted, the canonical hash of
each body, the surface (`signup_consent`), the server timestamp, and any optional
consent flags set. The event is appended, never updated (ADR-015).

7.2 Withdrawal of the marketing consent is recorded as a **new appended event**, never
as a mutation or deletion of the original. The history of what was agreed, and when it
was withdrawn, is itself the evidence.

7.3 Acceptance is a server write. If the write fails, the Person is not accepted and
sign-up does not complete. There is no client-only acceptance and no queued-for-later
acceptance.

7.4 Marketing consent is recorded but, today, **read by no send path**. Whether a
consent captured now is a valid basis for a send that happens much later, against a
notice that may have changed in between, is an open question [CL-DPPA-05]. Engineering
findings against the current code that this instrument depends on — including this one
— are tracked in `LDS-I-0A` Part D, not restated here.

## 8. Data and privacy

8.1 Personal data collected here is hosted **outside Uganda (London)**. ZUKA treats this
as a cross-border transfer engaging DPPA transfer obligations; the correct provision,
its conditions and whether any authorisation is required are with counsel [CL-DPPA-05,
and see `LDS-P-02`].

8.2 ZUKA has **no Data Protection Officer appointed and no PDPO registration**. The
contact in §11 is a placeholder until both are settled.

8.3 Trust is a **state, never a number**, and raw trust dimensions are readable by no
client role. No sign-up copy may imply a Person is scored.

## 9. Money

Nothing on this surface takes money. Paid ticketing is disabled; the live path is
free/RSVP claim. Where money later applies, every amount is stated in UGX and every fee
is disclosed before commit, never after the Person has acted.

## 10. Disputes and governing law

This instrument is governed by, and construed under, [[GOVERNING_LAW_FORUM]]. Nothing in
it limits any right a Person has under the DPPA or under Ugandan consumer law, and
nothing in it may be read as a waiver of a data-subject right.

## 11. Contact

Data-protection contact: [[DPO_CONTACT]] · [[ENTITY]], [[ENTITY_ADDRESS]].
A Person may also complain to Uganda's Personal Data Protection Office.
Breach notification is made within [[BREACH_DEADLINE]].

## 12. Version block

```
lds_id:         LDS-P-06
version:        1.0.0
counsel_status: DRAFT
date:           2026-08-01
matters:        CL-DPPA-05 (consent design at sign-up),
                CL-DPPA-14 (children's data / no age gate)
contingent_on:  CL-DPPA-02 (privacy notice contents),
                CL-DPPA-06 (cross-border transfer)
placeholders:   [[ENTITY]] [[ENTITY_REG_NO]] [[ENTITY_ADDRESS]]
                [[DPO_CONTACT]] [[GOVERNING_LAW_FORUM]] [[BREACH_DEADLINE]]
                [[AGE_ASSURANCE_POSITION]]
open positions: §4.3 (per-purpose granularity), §4.4 (is the affirmation line itself
                translated), §5.2 (age gate vs affirmation), §7 (one event or many)
changelog:      2026-07-27 | initial draft (2026-07-28 generation, bodies/)
                2026-08-01 | generation merge per MERGE_PLAN_2026-07-31 (base 07-28,
                grafts from 07-31); build findings B1-B4 relocated to LDS-I-0A Part D
```

*Not in force. `requires_acceptance: true` — may not surface to any Person until
`counsel_status: CLEARED`.*

Verify with qualified Ugandan legal counsel before proceeding.
