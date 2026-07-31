# ZUKA Legal Document System — Drafting Standard

> **POSTURE:** ZUKA's own preparatory work product; **not legal advice**; no instrument
> is in force until a qualified Ugandan advocate clears it. See `LDS_REGISTER.md` for
> the authoritative instrument list and `LDS_ACCEPTANCE_MODEL.md` for how an accepted
> document becomes evidence.

This standard binds every instrument drafted under the LDS. It exists so that one
posture, one naming discipline, one language policy, and one screen budget apply
uniformly — instead of being re-litigated, and re-drifted, per document.

## 1. Posture and traceability

Every draft opens with the posture wrapper verbatim:

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

Every clause that asserts a legal position — a right, an obligation, a liability
allocation, a jurisdictional claim — carries an inline `[CL-xxx]` handle pointing back
to the Counsel Clearance Dossier matter it depends on. A clause with no settled
counsel position gets a `[[PLACEHOLDER]]` (§5) instead of an invented answer. Nothing
in a draft states a legal conclusion counsel has not reached.

## 2. Party-role stated once

No instrument's *name* may bake in an unruled legal conclusion. Calling something
"ZUKA-as-non-party Ticket Terms" decides, in the title, a question counsel has not
answered — and worse, other instruments in the same tranche can quietly assume the
opposite (a promise of ZUKA-side refunds in one place, ZUKA named merchant-of-record
in another), producing internally contradictory instruments nobody notices until
counsel does.

The fix: ZUKA's role in the ticket contract is decided **once**, in this document, and
every instrument that needs it inherits the decision through the placeholder
`[[TICKET_CONTRACT_ROLE]]`. One counsel ruling then flips one place, not a dozen
documents. Instrument names stay descriptive ("Ticket Terms", "Terms of Service") and
carry no legal conclusion.

The same discipline applies to the organiser data role (`LDS-D-09`). ZUKA determines
what attendee data is collected, designs the lifelong `bucket_id`, runs trust
profiling organisers never see, and contemplates B2B intelligence on that data — none
of which is obviously "a processor acting on instruction." Until counsel rules, the
Organiser Data Roles & Sharing Arrangement is drafted in three alternative shapes
(processor / joint controller / independent controllers), plus an **Organiser
Data-Protection Annex** that constrains what an organiser may do with attendee data
regardless of which shape counsel picks: no re-use for the organiser's own marketing
without the organiser's own lawful basis, an export limit, post-event deletion, and a
security floor. That constraint does not exist in the product today and is the
highest-frequency real-world leak in event ticketing — it is drafted defensively, not
deferred alongside the role question.

## 3. Language

Ground truth: national literacy is roughly 74% (urban ~86.7%), Ugandan English is
spoken by roughly 30% of the population, and comprehension is materially lower in
English than in local languages even among readers. Luganda is Kampala's commercial
lingua franca (~5.6M native speakers, ~5.4M as a second language). ZUKA's launch
audience — urban, young, Kampala — is the best-case English cohort the product will
ever have, but "can read English" is not the same claim as "can parse an indemnity
clause."

Treating Luganda as a non-governing appendix to full-length instrument bodies is
tokenism that nobody actually costs: translating three 5,000–15,000-word documents is
not a rounding error. The standard inverts that:

- **English governs.** Every instrument's governing text is English; no translation is
  ever the legal text of record.
- **The surface at sign-up is the plain summary** (`LDS-P-0S`), roughly 150 words,
  shown in **both English and Luganda** behind one toggle — this is what a person
  actually reads before accepting anything.
- **The full governing instrument is one tap away**, always reachable from
  `settings → Legal`, and bundled offline (§7.2 of the acceptance model) so reading it
  never costs a network round-trip.
- **Translate one artefact, not three.** A 150-word summary is an affordable paid
  human translation; a 15,000-word bundle of Terms + Privacy + annexes is not, and
  attempting it invites a stale, drifting, unreviewed translation that undermines
  rather than serves the person reading it.

Luganda does not generalise beyond Kampala — roughly 11M speakers against Uganda's
~48M, let alone a future multi-country footprint. Regional expansion (additional
languages, e.g. Swahili, or jurisdiction-specific addenda) is the named trigger on
`LDS-X-05`, not a problem this standard tries to solve now.

## 4. Length and screen budget

The target device is roughly 360dp wide with roughly 500dp usable once the keyboard is
up, and each consent row runs 56–72dp. A blanket "unbundle everything, bundle nothing"
rule, applied without a budget, would push 250–300dp of legal furniture into a 500dp
column — turning sign-up into a scroll-and-hunt wall on exactly the low-end-Android/3G
device class SOUL names as first-class.

**The tension is named, not hidden:** unbundling consent is not free. It costs screen
space, comprehension, and completion rate, and those costs are real even though they
are not the reason to skip unbundling where it is legally required.

The smallest shape that ships — **pending counsel clearance** — is:

- One **required** affirmation covering the agreement (Terms of Service + Privacy
  Notice, linked inline, not reproduced).
- One **optional** marketing tick, already built, already off by default.
- The 18+ affirmation carried on the required line. Whether age assurance may
  legitimately ride that single required line, or needs its own separate gate, is an
  open counsel question (see the Dossier and finding F7 — a nightlife app with no age
  gate cannot safely rely on under-18 acceptances).

**Length discipline:** every external-facing instrument stays under **2,500 words**.
Anything that cannot fit that budget is split, not compressed into unreadability.

## 5. Standard clause structure

Every instrument follows the same skeleton so a reader (and counsel) can navigate any
of them the same way:

```
purpose → parties → definitions → substantive clauses → data/privacy → money →
disputes & governing law → contact → version block
```

Money terms are always stated in UGX, integer minor units, with every fee disclosed
before commit — never revealed after the person has already acted.

## 6. Placeholder vocabulary

Placeholders mark facts an instrument depends on that are not yet settled — an
unincorporated entity, an unassigned DPO, an unruled contract role. They are never
filled with a guess:

```
[[ENTITY]]  [[ENTITY_REG_NO]]  [[ENTITY_ADDRESS]]  [[DPO_CONTACT]]
[[TICKET_CONTRACT_ROLE]]  [[VAT_STATUS]]  [[GOVERNING_LAW_FORUM]]
[[REFUND_WINDOW]]  [[BREACH_DEADLINE]]
```

Minted during the first drafting tranche (2026-07-27), same rules apply:

```
contacts/channels  [[SUPPORT_CONTACT]]  [[TAKEDOWN_CONTACT]]  [[PDPO_CONTACT]]
                   [[REGULATOR_CHANNEL]]  [[MAILBOX_PROVIDER]]
                   [[LEGAL_PROCESS_INTAKE]]  [[INCIDENT_REGISTER_LOCATION]]
                   [[LEGAL_REQUEST_REGISTER_LOCATION]]
people/roles       [[INCIDENT_OWNER]]  [[LEGAL_PROCESS_RESPONDER]]  [[COUNSEL_OF_RECORD]]
windows            [[RIGHTS_RESPONSE_DEADLINE]]  [[TAKEDOWN_RESPONSE_WINDOW]]
                   [[COUNTER_NOTICE_WINDOW]]  [[REPEAT_INFRINGER_THRESHOLD]]
                   [[DRILL_CADENCE]]  [[TRANSPARENCY_REPORT_START]]
                   [[TRANSPARENCY_REPORT_CADENCE]]
retention          [[RETENTION_SCHEDULE]] and the [[RETENTION_*]] family enumerated in
                   LDS-I-0A Part B (22 unset periods)
investor/NDA       [[FOUNDER_ADDRESS]]  [[COUNTERPARTY_NAME]]  [[COUNTERPARTY_REG_NO]]
                   [[COUNTERPARTY_ADDRESS]]  [[NDA_TERM_YEARS]]
```

Note the deliberate split in the last group: `[[ENTITY]]*` refers **only** to the future
ZUKA entity. A counterparty's name, registration number and address take their own tokens,
so a single-valued placeholder resolver can never fill one side with the other's details.

**Fail-closed build rule:** the manifest build fails closed if any unresolved
`[[…]]` placeholder survives into an instrument whose `counsel_status` is `CLEARED`.
This turns the whole "we shipped a document that still says `[[ENTITY]]`"
entity-sequencing risk into a build-time error instead of a silent embarrassment.

## 7. Lawful-basis note (research findings F1/F2)

Uganda's DPPA recognises lawful bases for processing beyond consent, including
performance of a contract to which the data subject is party and steps taken prior to
entering a contract (finding F1, confidence PROBABLE — read consistently across
reputable secondary sources, not the primary statutory text directly; not a
substitute for counsel). Consent must additionally be *freely given* — no penalty for
refusal or withdrawal, no bundling, and specific per purpose (finding F2).

**Consequence for drafting:** core processing needed to run the product — account
creation, ticket issuance, check-in, the things ZUKA cannot function without — rests
on **contract-necessity**, not consent. Mandatory consent at registration, framed as a
hard-fail gate a person cannot get past, is very likely **invalid** consent under F2
regardless of how the copy is worded; the defect is structural, not a wording problem.

Consent is reserved for **genuinely optional** processing — marketing communications
being the clear example already built (off by default, opt-in). `LDS-P-06`
(sign-up consent + age copy) is drafted as a **notice** for the core, contract-necessary
processing it covers, not as a consent gate for it; where it also touches optional
processing, that portion remains a real, freely-given, specific consent.

This note is drafting guidance, not a settled legal position — F1 and F2 are both
PROBABLE-confidence secondary-source readings and remain subject to counsel
confirmation before any instrument that relies on them reaches `CLEARED`.
