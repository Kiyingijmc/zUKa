# ZUKA Legal Document System (LDS) — Design

**Date:** 2026-07-24
**Version:** v2 (v1 revised after research + Africa-first reality check)
**Status:** Revised design; awaiting founder review before planning
**Author:** ZUKA (founder) with automated drafting assistance
**Related:** `docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` (v1.1) · Bible Vol 18 ·
Bible Vol 23

---

> ## POSTURE — READ FIRST
>
> This design, and every instrument it governs, is **ZUKA's own preparatory work
> product**, compiled internally with automated assistance. **It is not legal advice
> and contains no legal conclusions.** Every position stated is a position taken by a
> non-lawyer founder. **A qualified Ugandan advocate's written ruling governs and
> supersedes anything here.** No instrument produced under this system is in force
> until counsel clears it and the founder publishes it.

---

## 0. What changed in v2, and why

v1 was reviewed by a legal-coverage pass and an Africa-first reality check, and
grounded against the built product. **v1 was wrong in ways that mattered.** The
corrections below are the substance of this revision.

### 0.1 Corrections forced by the built reality

| v1 claim | Reality | Correction |
|---|---|---|
| "Unbundled consent flags" is a fix to build | **Already built.** `register_person` takes separate `p_consent_data_processing` / `p_consent_marketing`; `consent_checkbox.dart` is never pre-ticked | Credit and protect it; don't re-propose it |
| Marketing flag exists | `consent_marketing` has **13 references, all writes.** Nothing reads it — no suppression path | Honouring the flag is a **build**, filed as a dependency |
| CL-DPPA-05 is "bundled consent" | Consent is unbundled but **mandatory** — registration hard-fails without it. Consent you cannot refuse may not be freely given | Lawful basis itself is in question → `LDS-P-06` may become a *notice*, not a consent |
| Checkout click-wrap "rides an existing tap" | Paid ticketing is `const false`. The **live** path is `claim_free_ticket`, a **commit-once** controller — there is no confirm step to ride. Click-wrap there **adds a tap** | Ticket terms surface as a **notice line under the CTA — zero taps** |
| SMS fallback is an acceptance channel | `send-sms` is **outbound only**. No inbound, no shortcode, no USSD. A person cannot transact over SMS at all | `LDS-P-08` cut. STOP/HELP is a **build**, not a document |
| Offline acceptance implied | `pubspec.yaml` has **no local write store**; no mutation outbox exists | Make it explicit: **the server write IS the acceptance** |

### 0.2 The correction I got most wrong: data cost

v1 implied metered-connection cost argues for short legal text. **Uganda has among
the cheapest mobile data in Africa** (~UGX 6–7/MB; a 40KB ToS ≈ 0.25 UGX). The
data-cost objection to legal *text* is negligible.

The real cost is **delivery mechanism**, which v1 never specified: the same document
as a hosted web page with a CSS framework is 0.5–2MB and 20–60s on Kampala 3G. So the
binding constraint is not length — it is that **bodies must ship as bundled assets**
(§7.2), not be fetched.

### 0.3 The scope finding

v1 proposed 24 drafted instruments. Against the dossier's own **trigger** column and
the built state, **13 of 24 have triggers that have not fired** — paid ticketing is
dark, the organiser subaccount split is unbuilt, vendor onboarding is unreachable,
SMS is outbound-only. v1 used founder *priority* as the drafting gate; v2 uses the
**trigger**.

Capacity arithmetic: ~0.5–1 working day per external instrument ≈ **12–20 working
days** for v1's tranche — 3–4 weeks shipping no product, while
`organiser-subaccount-split-fail-closed` (the actual gate on revenue) sits in
`_BACKLOG` inbox. And counsel bills on review: handing an advocate 24 drafts, twelve
describing unbuilt features, multiplies the invoice and dilutes attention from the
four documents that gate the pilot.

### 0.4 Coverage gaps found (v1 taxonomy was incomplete)

The legal pass found the taxonomy missed, among others: notice-and-takedown +
law-enforcement response + child-safety reporting (on a BLOCKS-LAUNCH matter),
AML/CFT posture entirely, the third-party fingerprint data subject, dispute
resolution and complaints, chargeback policy, **venue** and **scanner-operator** as
audiences, information-security policy, employee/contractor IP assignment, a
registrations-and-licences register, insurance, and **image rights of attendees
photographed at gatherings**. §4 adds them.

### 0.5 RESEARCH DEBT — OWED, not delivered

**The Uganda statutory research did not complete** (terminated on an account session
limit; no findings returned, no salvageable artefacts). The following remain
**unverified against primary Ugandan sources** and MUST NOT be treated as settled:

- DPPA 2019 required privacy-notice contents; PDPO registration thresholds/process;
  whether a DPO is mandatory and at what threshold; DSR response timelines; breach
  notification window and addressee; cross-border transfer conditions; the age of
  consent for data processing; whether consent is even an available/appropriate basis
- Electronic Transactions Act 2011 / Electronic Signatures Act 2011: click-wrap
  contract formation; admissibility requirements for electronic records
- Consumer protection: which instrument actually applies; price-display rules;
  ticket refund obligations; unfair-terms doctrine
- Any language requirement for consumer contracts or notices
- Event-ticketing / public-entertainment licensing

**This debt is a precondition on drafting, not a footnote.** See §10.1.

---

## 1. Purpose

The Counsel Clearance Dossier records **the questions ZUKA puts to counsel** (53
`CL-*` matters). It does not contain **the instruments ZUKA issues to the world** —
and flags that absence as launch-blocking (`CL-DPPA-02`: no privacy notice and no
terms of service exist anywhere in the product).

The **ZUKA Legal Document System (LDS)** closes that gap with three parts: a
comprehensive **register** of every instrument ZUKA will ever issue, a **drafting
standard**, and an **acceptance/versioning model** that turns a document into
evidence.

**What this is not:** not an amendment to the Bible (it *proposes* an ADR where
governance changes); not legal advice; not a schema or Flutter build.

## 2. Scope decisions

| Decision | Resolution |
|---|---|
| Deliverable | Design the system **and** draft the first tranche (staged) |
| Taxonomy breadth | **Register comprehensive** (incl. dormant slots); **drafting trigger-gated** |
| Drafting gate | **The dossier's trigger, not founder priority** (v2 change) |
| Acceptance layer | In scope as design; **v1 = recording only**, delta engine deferred |
| Code in this effort | **None.** Documents + a proposed ADR |
| Precondition | **Incorporation (CL-STRAT-02) starts now, in parallel** |

## 3. Architecture and authority

Two artefacts, linked bidirectionally by `CL-*` handles: the **Dossier** (questions
ZUKA asks) and the **LDS** (instruments ZUKA issues). The LDS is **subordinate to**
the Bible and to counsel's rulings.

```
docs/legal/
  ZUKA_COUNSEL_CLEARANCE_DOSSIER.md        (exists)
  lds/
    LDS_REGISTER.md            comprehensive index (all instruments, status, CL-map)
    LDS_DRAFTING_STANDARD.md   posture, party-role, structure, language, length
    LDS_ACCEPTANCE_MODEL.md    delivery, recording, invariants
    instruments/
      person/ organiser/ vendor/ venue/ operator/
      processor/ internal/ corporate/
    manifest/
      legal_manifest.json      derived; bundled as a Flutter asset
```

## 4. Taxonomy

**Status vocabulary (v2 — trigger-honest):**

- `NOW` — trigger has fired or fires at the pilot; draft in this effort
- `TRIGGERED` — reserved, with a **named trigger** that has not fired; do not draft
- `DORMANT` — frozen capability
- `TRACK` — register watches it; counsel/founder/counterparty produces it
- `ACT` — not a document at all: a registration or a build

### 4.1 NOW — the pilot tranche (free-ticket Kampala pilot, real people, no money)

Four external artefacts and one internal annex. Several absorb what v1 split apart.

| id | Instrument | Absorbs | Matters |
|----|-----------|---------|---------|
| LDS-P-01 | **Terms of Service** | ticket-terms clause, acceptable use, moderation + takedown + child-safety reporting, free-tier cancellation, dispute/complaints route, liability + variation clauses | CL-DPPA-02, CL-IP-05, CL-CONSUMER-05/07 |
| LDS-P-02 | **Privacy Notice** | tracking/SDK section, retention summary, processor + cross-border list, DSR contact | CL-DPPA-02/03/06/07/11/14 |
| LDS-P-06 | **Sign-up consent + age copy** (~200 words) | — (80% built already) | CL-DPPA-05, CL-DPPA-14 |
| LDS-I-0A | **DPPA ops annex** (one file: ROPA table · retention schedule · breach runbook) | I-01, I-02, I-03 | CL-DPPA-01/04/10 |
| LDS-P-0S | **Plain summary** (~150 words, EN + Luganda) | the sign-up surface itself (§6.3) | CL-DPPA-05 |

### 4.2 TRIGGERED — reserved, named trigger, not drafted now

| id | Instrument | Trigger that unblocks |
|----|-----------|----------------------|
| LDS-P-03 | Refund & Cancellation (standalone) | paid flag ON **and** subaccount split built |
| LDS-P-04 | Ticket Terms (standalone; see §6.2 on naming) | paid flag ON |
| LDS-P-07 | Cookie/SDK notice (standalone) | FCM/analytics live |
| LDS-P-08 | SMS terms + STOP/HELP | first live outbound SMS — **and inbound keyword handling built** |
| LDS-P-09 | Fee disclosure | paid flag ON |
| LDS-O-01…03 | Organiser suite | `organiser-subaccount-split-fail-closed` + ADR-026 sign-off |
| LDS-V-01…05 | Vendor suite | vendor onboarding reachable + credential fees seeded |
| LDS-I-04 | DPIA/PIA templates | Smile Identity KYC / biometric processing live |
| LDS-I-07 | EFRIS receipt template | first real fee |
| LDS-N-01 | **Venue listing terms + verified-badge disclaimer** (NEW) | venue self-service at scale |
| LDS-R-01 | **Scanner-operator undertaking** (NEW) | operator door live to third parties |
| LDS-D-09 | **Organiser Data Roles & Sharing Arrangement** (NEW, retitled role-neutral) | hosted deploy — see §6.2 |

### 4.3 NEW instruments the v1 taxonomy missed

| id | Instrument | Status | Matters |
|----|-----------|--------|---------|
| LDS-P-10 | Notice-and-takedown + counter-notice + repeat-infringer policy | NOW (in P-01) | CL-IP-04/05 |
| LDS-I-08 | Law-enforcement / legal-process response procedure | NOW | CL-IP-05, CL-STRAT-06 |
| LDS-I-09 | **AML/CFT & suspicious-activity posture** (accountable-person question, FIA route, sanctions/PEP) | TRIGGERED (money live) | *new matter needed* |
| LDS-I-10 | Information Security Policy (access control, key rotation, logging, backup/DR) | TRIGGERED (hosted deploy) | CL-DPPA-06 |
| LDS-I-11 | Registrations & Licences register (PDPO, UCC sender ID, URA TIN/VAT/EFRIS, URSB, trade mark) | NOW (`ACT` rows) | CL-DPPA-01, CL-COMMS-01, CL-TAX-01/02 |
| LDS-I-12 | Insurance register (PI, cyber, public liability) | TRIGGERED (scale) | CL-STRAT-05 |
| LDS-I-13 | Wind-down / data-exit plan | TRIGGERED | CL-STRAT-02 |
| LDS-P-11 | **Attendee image rights** (media clause + door signage copy + ZUKA marketing-use rule) | TRIGGERED | *new matter needed* |
| LDS-V-06 | **Third-party fingerprint data-subject notice + removal route** | TRIGGERED (VS-1…4) | CL-DPPA-08 |
| LDS-E-01 | Employee/contractor agreement **with IP assignment** + NDA + staff DP undertaking | TRIGGERED (first hire) | CL-STRAT-02 |
| LDS-D-00 | **ZUKA controller-side DPA / processing-instructions addendum** | TRACK | CL-DPPA-06/07 |
| LDS-M-01 | Chargeback / payment-dispute policy | TRIGGERED (paid) | *new matter needed* |

`LDS-C-01/02` (entity, founder IP) move from T5 to **T0 founder action** — see §8.1.

### 4.4 DORMANT

`LDS-X-01` Wallet (+ Pulse Points loyalty) · `LDS-X-02` secondary-marketplace seller
terms · `LDS-X-03` ambient-audio/streaming IP licences · `LDS-X-04` B2B data-product
export clauses. `LDS-X-05` regional-expansion/GDPR addenda is **TRIGGERED**, not
dormant (v1 filed it under a heading that contradicted its status).

## 5. Register mechanics

### 5.1 Frontmatter (v2 adds five fields)

```yaml
---
lds_id: LDS-P-01
title: ZUKA Terms of Service
audience: person            # person|organiser|vendor|venue|operator|processor|internal|corporate
status: NOW                 # NOW|TRIGGERED|DORMANT|TRACK|ACT
trigger: null               # required when status: TRIGGERED
version: 0.1.0
effective_date: null
counsel_status: DRAFT       # DRAFT → WITH-COUNSEL → INTERIM → CLEARED → SUPERSEDED
cl_matters: [CL-DPPA-02, CL-IP-05]
contingent_on: [CL-CONSUMER-05]   # NEW — matters that change the instrument's SHAPE
counterparty_role: null           # NEW — processor|independent_controller|joint_controller
jurisdiction: UG                  # NEW
language: [en, lg]                # NEW
surface: [signup_consent, settings_legal]
requires_acceptance: true
acceptance_type: click-wrap # click-wrap|notice-line|browse-wrap|notice-only
supersedes: null
hash: <sha256, canonical form per §5.5>
---
```

`INTERIM` (new) expresses what ZUKA already does — ship a counsel-pending notice
rather than nothing. **Hard rule: `INTERIM` may never carry `requires_acceptance: true`.**

### 5.2 Version semantics

| Bump | Meaning | Consequence |
|---|---|---|
| MAJOR | Changes rights or obligations | Re-acceptance required (subject to §7.4) |
| MINOR | Clarification | Notice only |
| PATCH | Typo / formatting | Silent |

**Added rule: a change of contracting entity is ALWAYS MAJOR** — v1's definition
("changes rights or obligations") would have let an entity swap pass silently, which
is plainly wrong: it changes the counterparty.

### 5.3 Placeholder vocabulary + fail-closed build

`[[ENTITY]]`, `[[ENTITY_REG_NO]]`, `[[ENTITY_ADDRESS]]`, `[[DPO_CONTACT]]`,
`[[TICKET_CONTRACT_ROLE]]`, `[[VAT_STATUS]]`, `[[GOVERNING_LAW_FORUM]]`,
`[[REFUND_WINDOW]]`, `[[BREACH_DEADLINE]]`.

**The manifest build fails closed if any unresolved `[[…]]` survives into a `CLEARED`
instrument.** This converts the whole entity-sequencing risk into a build-time error.

### 5.4 Clearance gate

No instrument with `requires_acceptance: true` may be surfaced unless
`counsel_status: CLEARED`. `effective_date` stays `null` until then. The manifest
contains **only CLEARED** instruments.

### 5.5 Hash canonicalisation (v1 left this undefined)

Hash is over the **body only, frontmatter excluded**, LF line endings, trailing
whitespace stripped, trailing newline enforced, UTF-8 NFC. Without this the §9
byte-identical check is flaky and the §7.5 evidence claim inherits the flakiness.

## 6. Drafting standard

### 6.1 Posture and traceability

Posture wrapper on every draft. Every clause asserting a legal position carries an
inline `[CL-xxx]` handle.

### 6.2 Party-role stated ONCE

v1 baked an **unruled conclusion into an instrument's name** ("ZUKA-as-non-party"),
which the posture wrapper forbids — and a non-party cannot set the terms of a
contract it is not party to. Worse, other instruments pulled the opposite way:
`LDS-P-03` promised ZUKA-side refunds, `LDS-O-02` named ZUKA merchant-of-record.

**v2:** the party-role position is stated **once** in `LDS_DRAFTING_STANDARD.md` and
inherited by every instrument, via `[[TICKET_CONTRACT_ROLE]]`. One counsel ruling
then flips one place. Instrument names carry no legal conclusion.

Same treatment for the **organiser data role** (`LDS-D-09`): ZUKA determines what is
collected, designs the lifelong `bucket_id`, runs trust profiling organisers never
see, and contemplates B2B intelligence on that data. That is not obviously a
processor acting on instruction. Draft the three shapes (processor / joint controller
/ independent controllers) as alternatives pending counsel — and add an **Organiser
Data-Protection Annex** constraining what an organiser may do with attendee data
(no re-use for their own marketing without their own basis, export limit,
post-event deletion, security floor). That constraint is absent today and is the
highest-frequency real-world leak in event ticketing.

### 6.3 Language — inverted from v1

Ground truth: national literacy ~74% (urban ~86.7%); Ugandan English spoken by ~30%
of the population; comprehension is materially **lower in English than in local
languages**; Luganda is Kampala's commercial lingua franca (~5.6M native + ~5.4M L2).
ZUKA's audience — urban, young, Kampala — is the best-case English cohort. But
"can read English" is not "can parse an indemnity clause."

v1 made Luganda a **non-governing appendix** to three full bodies. That is tokenism,
and it budgets a translation cost nobody costed. **v2 inverts it:**

- The **surface** at sign-up is `LDS-P-0S`, a ~150-word plain summary, shown in
  **English and Luganda**, one toggle.
- The governing English instrument is **one tap away**, always in `settings → Legal`,
  bundled offline.
- **Translate one artefact** (the summary), not three bodies. 150 words is an
  affordable paid human translation; 15,000 words is not.

Luganda does **not** generalise — ~11M speakers of ~48M. Regional expansion is a
named trigger on `LDS-X-05`, not a solved problem. Swahili is the `TRIGGERED` slot.

### 6.4 Length and screen budget

The target device is ~360dp wide with ~500dp usable when the keyboard is up. Each
consent row runs ~56–72dp. v1's blanket rule — *consent unbundled, nothing bundled*
— stated that broadly would push **250–300dp of legal furniture into a 500dp
column**, turning sign-up into a scroll-and-hunt wall on exactly the device class
SOUL names.

**v2 names the tension:** unbundling is not free — it costs screen, comprehension and
completion. The smallest shape that ships, **pending counsel**: one **required**
affirmation covering the agreement (ToS + Privacy linked inline), one **optional**
marketing tick (already built, already off by default), with the 18+ affirmation
carried on the required line. Whether age may ride that line is a counsel question
(§10).

Length discipline: external instruments **under 2,500 words**.

### 6.5 Money and structure

UGX, integer minor units; all fees disclosed before commit. Standard structure:
purpose → parties → definitions → substantive clauses → data/privacy → money →
disputes & governing law → contact → version block.

## 7. Acceptance model

### 7.1 One event type

v1 proposed three (`Person…` / `Organiser…` / `Vendor…`). But Organiser and Vendor
are **roles of a Person** (ADR-010) — three types make "has this human accepted X" a
three-way union and complicate erasure. **v2: one `SubjectAcceptedDocument`** with a
role attribute:

```
SubjectAcceptedDocument { subject_guid, role, lds_id, version, hash,
                          surface, accepted_at, consent_flags[] }
```

Appended, never updated (ADR-015). Withdrawal is likewise an append. Fields minimised
to what evidences consent.

### 7.2 Delivery — bundled assets, not fetched (the biggest v1 hole)

v1 said the manifest is "the source of truth the app reads" and **never said from
where.** That is the single most consequential omission, because a remote manifest
puts a network round-trip in front of **zero-login discovery** on Kampala 3G.

**v2 binding constraint:** the manifest **and** all CLEARED bodies ship as **Flutter
assets inside the APK**. The §7.4 version check is a **local** comparison. The network
is used **only** to write the acceptance event. 24 instruments × 4–10KB ≈ 100–250KB
of APK — trivial, even with Luganda summaries.

### 7.3 The server write IS the acceptance

There is no local write store in `pubspec.yaml` and no mutation outbox anywhere.
Offline acceptance is currently impossible — **and that is correct.** State it:

> Acceptance is never recorded client-side-only and never queued for later sync. If
> the write fails, the person is not accepted and the gated action does not complete.
> Fail-closed, consistent with payments and scanning.

The dangerous variant — accept locally, sync later — produces consent evidence with
no server timestamp and a silent lost-acceptance failure mode. Ruled out.
(Scanner offline manifests, `CL-CONSUMER-07`, are a separate path and never touch
consent.)

### 7.4 Re-acceptance — v1 recording only, plus hard never-block invariants

**v1 of the system records; it does not compute deltas.** Every instrument is at
v1.0.0 with zero users — a MAJOR delta cannot exist before a first version does. The
MAJOR/MINOR/PATCH engine is deferred to a session triggered by the **first MAJOR bump
of a CLEARED instrument**.

**Invariant (design rule, not a counsel question):** re-acceptance may **never** block
Go Live, ticket display, or check-in/scanning. It may gate **new money-taking actions
only.** A person holding a valid ticket must never be locked out of the door by a
document version, and an organiser must never hit a legal wall at 9pm on a Friday.

### 7.5 Surfaces — corrected

| Proof | Constraint |
|---|---|
| Zero-login discovery | Bodies bundled, check local; **no network dependency on the discovery path**. Discovery-stage instruments readable without login |
| 3-tap ticket | The live free-claim path is **commit-once — there is no confirm tap to ride.** Ticket terms surface as a **notice line under the CTA (zero taps)**, not a click-wrap. The claim already requires an authenticated Person who accepted at sign-up |
| 60-second Go Live | Organiser terms accepted **once at onboarding**, never per-Gathering; and §7.4's never-block invariant protects publishing |

### 7.6 Evidence export

From an acceptance event, reproduce what was agreed: version + hash + the immutably
stored body. **Open:** what the hash pins when a non-governing Luganda summary was the
text actually read (§10). Retention of superseded CLEARED versions must be reconciled
with `LDS-I-0A`'s retention schedule — v1 implied "forever" and never checked.

## 8. Deliverables

### 8.1 T0 — founder actions, starting NOW in parallel (not T5)

v1 put the entity last. **It gates a chain with the longest external lead time:**
URSB → PDPO registration → URA TIN/VAT/EFRIS → Flutterwave merchant account in the
right name → UCC sender ID. The risk was never "drafting too early"; it is
**incorporation starting too late.**

1. **Incorporate** (`CL-STRAT-02`). Nothing publishes until it lands.
2. **Engage Ugandan counsel** — and close the §0.5 research debt (§10.1).
3. **Processor DPA gap-check** — download and file eight counterparties' standard
   DPAs. ~2 hours of admin at hosted deploy; *not* a drafting session.

### 8.2 Drafting sessions (documents only, zero code)

| # | Session | Produces |
|---|---------|----------|
| 1 | **LDS skeleton** | `LDS_REGISTER.md` (comprehensive, trigger-honest), `LDS_DRAFTING_STANDARD.md` (one page), `LDS_ACCEPTANCE_MODEL.md` (v1 recording + §7.2/7.3/7.4 invariants) |
| 2 | **Person core** | `LDS-P-01` ToS + `LDS-P-02` Privacy Notice, each <2,500 words, each with the `LDS-P-0S` plain summary (EN + Luganda) |
| 3 | **DPPA ops annex** | `LDS-I-0A`: ROPA table + retention schedule + breach runbook; plus `LDS-I-08` legal-process procedure |
| 4 | **Sign-up delta + ADR** | `LDS-P-06` consent copy, document links, age affirmation; proposed **ADR — LDS + acceptance ledger**. Pairs with queued `dppa-data-subject-rights-rpc-access` |

Everything else: register rows with named triggers. **Dormant is not deletion.**

### 8.3 Deferred to gated sessions

| Track | Work | Gate |
|---|---|---|
| S | `document_acceptance` recording schema + RPC + RLS | `zuka-backend` + `zuka-security`; careful gate |
| F | Sign-up consent delta, notice line, Legal screen | `zuka-designer` + flutter gate |
| Later | `lds-version-delta-engine` | first MAJOR bump of a CLEARED instrument |
| Later | `lds-organiser-tranche` | subaccount split built |
| Later | `lds-vendor-tranche` | vendor onboarding reachable |
| Docs | Dossier v1.2 — CL↔LDS links + new `CL-LDS-*` matters | `zuka-legal` |

### 8.4 Agent routing

`zuka-legal` leads drafting · `zuka-security` reviews the acceptance/evidence model,
the fingerprint notice and the operator undertaking · **`zuka-backend`** for the
recording schema (v1 omitted it) · `zuka-reviewer` for ADR conformance ·
`zuka-designer` for consent surfaces · `zuka-reality-checker` **on a measured device
run, not a document** (§9).

## 9. Verification

1. **Coverage** — every dossier matter with a document dimension names an instrument.
   *v1 FAILED this*: `CL-IP-04`, `CL-CONSUMER-07`, `CL-STRAT-05`, `CL-STRAT-06`,
   `CL-DPPA-12`, `CL-TAX-03`, `CL-NPS-02` (pilot branch), `CL-NPS-07` Q5, and the
   registration matters had no instrument. §4.3 fixes it; the check must pass.
2. **Back-reference** — every instrument names ≥1 matter.
3. **Id uniqueness** — no duplicates; no reuse after retirement.
4. **Manifest purity** — only `CLEARED` entries; byte-identical to a fresh derivation
   under §5.5 canonicalisation.
5. **Fail-closed** — nothing with `requires_acceptance: true` and
   `counsel_status != CLEARED` appears in any surface; **no unresolved `[[…]]`
   placeholder survives into `CLEARED`**.
6. **Status discipline** — no `DORMANT` instrument has a drafted body; every
   `TRIGGERED` row names a `trigger`.
7. **MVP proofs — MEASURED, not asserted.** v1 tried to certify proofs from a
   surface-map table. Conformance is measured on a 2GB device on throttled 3G
   against the existing baselines (16s / 8.1s Go Live). A table is not evidence.

## 10. Open matters for counsel

### 10.1 The research debt is a precondition

The §0.5 statutory questions must be answered — by counsel or by a completed research
pass — **before drafting session 2**. Drafting a privacy notice without knowing the
DPPA's required contents, or a consent screen without knowing whether consent is the
right basis, produces confident text that may be wrong. **Session 1 (skeleton) may
proceed; session 2 (Person core) should not, until this closes.**

### 10.2 New questions — to be assigned `CL-LDS-*` ids in dossier v1.2

Assigning ids on creation is required, or the bidirectional-linkage invariant cannot
hold for the design's own questions.

1. **Lawful basis.** Is consent the correct basis for core processing when
   registration hard-fails without it, or should contract-necessity carry it (making
   `LDS-P-06` a notice, not a consent)?
2. **Governing language.** Is a non-governing Luganda summary sufficient for informed
   consent, given comprehension is materially lower in English? The standard for an
   enforceable **contract** may differ from that for an intelligible **notice**.
3. **What the hash pins** when English governs but Luganda was the text read — should
   both be hashed as one artefact, and does an inaccurate summary create independent
   exposure?
4. **Unilateral amendment.** May ZUKA reserve a right to vary terms on notice, and is
   a variation clause enforceable against a consumer? *The entire versioning model
   presupposes this and v1 never asked.*
5. **Browse-wrap at zero-login discovery.** Can DPPA notice obligations be met by
   browse-wrap at all, when processing (analytics, Sentry, Cloudflare logs) begins
   before any account exists? Sits directly on `CL-DPPA-02` Q2.
6. **Admissibility of hash-based evidence** under the Electronic Transactions Act
   2011 / Evidence Act — certification, audit trail, trusted time source? *The
   central evidence claim rests entirely on this.*
7. **Age assurance, not age copy.** May the 18+ affirmation ride the same tick as
   ToS/Privacy? And what assurance standard applies to a nightlife audience where a
   self-declared DOB is trivially false? *A tick box is not an age gate.*
8. **Minors and click-wrap.** With no age gate, may an acceptance recorded from an
   under-age person be relied on at all?
9. **Re-acceptance refusal.** If a person refuses a MAJOR re-acceptance, does refusal
   terminate the account, and what happens to their ticket and their data?
10. **Pre-incorporation ratification.** Can a later-incorporated company ratify
    acceptances collected in the founder's personal name, or is re-acceptance/novation
    required? *Determines whether the pilot cohort must re-accept everything.*
11. **Withdrawal-as-append** — does it satisfy "withdrawal as easy as giving", and
    what must happen to processing already performed?
12. **B2B vs B2C presentation standard** — are organiser/vendor click-wraps held to a
    lower standard than a consumer one?
13. **Post-termination access** — must terms remain accessible after account deletion
    so a person can exercise rights over past acceptances?
14. **AML accountable-person status** — is a ticketing/marketplace platform an
    accountable person, what must happen when a Sybil match fires, and may ZUKA act on
    that signal alone? *ZUKA built the fraud apparatus without asking if it is
    required to have one.*

**Folded, not added** (already in the dossier): click-wrap sufficiency → `CL-CONSUMER-08`
Q1 (adding the notice-line fact); evidence retention vs erasure → `CL-DPPA-04` Q4.

---

*Subordinate to SOUL.md and ZukaBibleV4. Not legal advice. No instrument in force
until counsel clears it.*
