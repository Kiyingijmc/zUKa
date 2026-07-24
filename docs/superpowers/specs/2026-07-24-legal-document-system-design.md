# ZUKA Legal Document System (LDS) — Design

**Date:** 2026-07-24
**Status:** Design approved in brainstorm; awaiting founder review before planning
**Author:** ZUKA (founder) with automated drafting assistance
**Supersedes:** nothing
**Related:** `docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` (v1.1) · Bible Vol 18
(Legal Governance Architecture) · Bible Vol 23 (Legal, Compliance & Monetization)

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

## 1. Purpose and problem

ZUKA's Counsel Clearance Dossier records **the questions ZUKA must put to counsel**
(53 matters, `CL-*`). It does not contain the **instruments ZUKA issues to the world**.
The dossier itself flags the gap as launch-blocking:

- `CL-DPPA-02` — *"No privacy notice and no terms of service exist anywhere in the
  product"* — BLOCKS-LAUNCH.
- `CL-CONSUMER-02` — no refund/cancellation policy — BLOCKS-LAUNCH.
- `CL-CONSUMER-05` — whose contract is a ticket? — BLOCKS-LAUNCH.
- `CL-CONSUMER-08` — vendor click-wrap enforceability — BLOCKS-SCALE.

The **ZUKA Legal Document System (LDS)** closes that gap: a comprehensive register of
every legal instrument ZUKA will ever issue, a drafting standard that makes those
instruments consistent and counsel-reviewable, and an acceptance/versioning model that
turns a document into evidence.

### What this design is NOT

- It is not an amendment to the Bible. Where a governance change is required, the LDS
  **proposes an ADR**; it never acts as one.
- It is not legal advice, and no instrument it produces is in force pre-clearance.
- It does not build schema or Flutter surfaces. Those are named, deferred sessions.

## 2. Scope decisions (settled in brainstorm)

| Decision | Resolution |
|---|---|
| Deliverable | Design the system **and** draft the LIVE tranche (staged) |
| Taxonomy breadth | **Register is comprehensive** (incl. dormant slots); **drafting is LIVE-only** |
| Acceptance layer | **In scope as design** — versioning, acceptance events, in-product surfaces |
| Architecture | **Structured source-of-truth manifest** (frontmatter → derived manifest) |
| Code in this effort | **None.** Documents + a proposed ADR only |

## 3. Architecture and authority placement

Two distinct artefacts, linked bidirectionally by `CL-*` handles:

- **Counsel Clearance Dossier** — questions ZUKA asks counsel (*issues*).
- **LDS** — instruments ZUKA issues to the world (*documents*), plus acceptance and
  versioning.

Every LDS instrument cites the matter(s) that govern it; every document-shaped dossier
matter points at its LDS instrument. The LDS is **subordinate to** the Bible and to
counsel's future rulings.

### Layout

```
docs/legal/
  ZUKA_COUNSEL_CLEARANCE_DOSSIER.md        (exists)
  lds/
    LDS_REGISTER.md            the comprehensive index (all instruments, status, CL-map)
    LDS_DRAFTING_STANDARD.md   posture, structure, plain-language + bilingual rules
    LDS_ACCEPTANCE_MODEL.md    versioning + event-store acceptance + in-app surfaces
    instruments/
      person/      organiser/      vendor/
      processor/   internal/       corporate/
    manifest/
      legal_manifest.json        derived source of truth the app reads
```

## 4. Taxonomy — the register contents

Status vocabulary: `LIVE` = draft now · `LIVE-track` = register tracks it, counsel/founder
produce it · `PLANNED` = reserved slot, trigger named · `DORMANT` = frozen capability.

### 4.1 Person-facing (consumer)

| id | Instrument | Status | Governing matter |
|----|-----------|--------|-----------------|
| LDS-P-01 | Terms of Service (master Person agreement) | LIVE | CL-DPPA-02, CL-CONSUMER-05 |
| LDS-P-02 | Privacy Notice | LIVE | CL-DPPA-02/03/06 |
| LDS-P-03 | Refund & Cancellation Policy | LIVE | CL-CONSUMER-02, CL-NPS-06 |
| LDS-P-04 | Ticket Terms (ticket-as-contract; ZUKA-as-non-party) | LIVE | CL-CONSUMER-05 |
| LDS-P-05 | Community Guidelines / Acceptable Use | LIVE | CL-IP-05 |
| LDS-P-06 | Sign-up Consent & Age-gate copy | LIVE | CL-DPPA-05, CL-DPPA-14 |
| LDS-P-07 | Cookie/SDK & tracking notice (push, analytics) | LIVE | CL-DPPA-06, CL-COMMS-06 |
| LDS-P-08 | SMS terms + STOP/HELP + sender-ID notice | LIVE | CL-COMMS-01/02/03 |
| LDS-P-09 | Fee-disclosure copy (price shown = price charged) | LIVE | CL-CONSUMER-01/03 |

### 4.2 Organiser-facing (B2B)

| id | Instrument | Status | Governing matter |
|----|-----------|--------|-----------------|
| LDS-O-01 | Organiser Agreement / Terms | LIVE | CL-CONSUMER-05, CL-NPS-01/09 |
| LDS-O-02 | Organiser Payout & Settlement Terms (subaccount, merchant-of-record) | LIVE | CL-NPS-09, CL-TAX-05 |
| LDS-O-03 | Organiser Cancellation & Refund Duties | LIVE | CL-CONSUMER-02 |

### 4.3 Vendor-facing (B2B)

| id | Instrument | Status | Governing matter |
|----|-----------|--------|-----------------|
| LDS-V-01 | Vendor Master Terms | LIVE | CL-CONSUMER-08 |
| LDS-V-02 | Vendor Per-Event Click-wrap Terms | LIVE | CL-CONSUMER-08 |
| LDS-V-03 | Vendor Credential Fee Terms | LIVE | CL-NPS-03 |
| LDS-V-04 | Vendor Commission & Settlement Terms (STK push, commission-lock) | LIVE | CL-NPS-04/05, CL-CONSUMER-04 |
| LDS-V-05 | Vendor Fingerprint / Sybil Data Notice | LIVE | CL-DPPA-08, CL-CONSUMER-06 |

### 4.4 Processor DPAs

These are the **counterparties' paper**. The register tracks and gap-checks them; ZUKA
does not draft their bodies.

| id | Instrument | Status | Governing matter |
|----|-----------|--------|-----------------|
| LDS-D-01…08 | DPA register: Supabase · Flutterwave · Africa's Talking · Smile Identity · Mapbox · Sentry · Cloudflare · FCM/Google | LIVE | CL-DPPA-06/07/09 |
| LDS-D-09 | ZUKA-as-processor DPA offered to organisers (attendee data) | PLANNED | CL-DPPA-06, CL-DPPA-13 |

### 4.5 Internal governance and tax

| id | Instrument | Status | Governing matter |
|----|-----------|--------|-----------------|
| LDS-I-01 | Records of Processing (ROPA) | LIVE | CL-DPPA-01 |
| LDS-I-02 | Data Retention & Erasure Schedule | LIVE | CL-DPPA-04, CL-TAX-04 |
| LDS-I-03 | Breach Notification Runbook | LIVE | CL-DPPA-10 |
| LDS-I-04 | DPIA/PIA templates (incl. biometric PIA) | LIVE | CL-DPPA-09/11/12 |
| LDS-I-05 | Data-Subject-Rights procedure (access/correct/delete) | LIVE | CL-DPPA-03 |
| LDS-I-06 | DPO & regulator-registration record | LIVE | CL-DPPA-01 |
| LDS-I-07 | EFRIS e-invoice/receipt template (ZUKA's own revenue) | LIVE | CL-TAX-01 |

### 4.6 Corporate

| id | Instrument | Status | Governing matter |
|----|-----------|--------|-----------------|
| LDS-C-01 | Contracting entity + founder-liability record | LIVE-track | CL-STRAT-02 |
| LDS-C-02 | Founder→entity IP assignment | LIVE-track | CL-STRAT-02 |

### 4.7 Dormant / future (reserved slots, no drafting)

| id | Instrument | Status | Governing matter |
|----|-----------|--------|-----------------|
| LDS-X-01 | Event Wallet Terms (frozen) | DORMANT | CL-NPS-07 |
| LDS-X-02 | Secondary-marketplace Seller Terms | DORMANT | CL-NPS-08 |
| LDS-X-03 | Ambient-audio / streaming IP licences | DORMANT | CL-IP-01/02/03 |
| LDS-X-04 | B2B data-product export/anonymisation clauses | DORMANT | CL-DPPA-13 |
| LDS-X-05 | Regional-expansion / GDPR addenda | PLANNED | CL-STRAT-04 |

## 5. Register mechanics

### 5.1 Instrument frontmatter

```yaml
---
lds_id: LDS-P-01
title: ZUKA Terms of Service
audience: person            # person|organiser|vendor|processor|internal|corporate
status: LIVE                # LIVE|LIVE-track|PLANNED|DORMANT
version: 0.1.0
effective_date: null        # null until CLEARED and published
counsel_status: DRAFT       # DRAFT → WITH-COUNSEL → CLEARED → SUPERSEDED
cl_matters: [CL-DPPA-02, CL-CONSUMER-05]
surface: [signup_consent, settings_legal]
requires_acceptance: true
acceptance_type: click-wrap # click-wrap|browse-wrap|notice-only
supersedes: null
hash: <sha256 of body>      # computed at manifest build
---
```

### 5.2 Version semantics (legally meaningful)

The bump **decides** whether re-acceptance is compelled:

| Bump | Meaning | Consequence |
|---|---|---|
| MAJOR | Changes rights or obligations | **Re-acceptance required** |
| MINOR | Clarification, no change to rights | Notice only |
| PATCH | Typo / formatting | Silent |

Choosing the bump is therefore a reviewable act, not a formality. When in doubt,
bump MAJOR — the failure mode of over-asking consent is friction; the failure mode of
under-asking is unenforceable paper.

### 5.3 Fail-closed clearance gate

**No instrument with `requires_acceptance: true` may be surfaced in-app unless
`counsel_status: CLEARED`.** `effective_date` stays `null` until clearance. The app
therefore cannot present uncleared paper as binding. This mirrors ZUKA's existing
fail-closed posture on payments and scanning.

### 5.4 Derived manifest

`legal_manifest.json` is **generated, never hand-edited**, and contains **only CLEARED
instruments**: `{lds_id → version, hash, surface, acceptance_type}`. The hash pins the
exact body a person accepted, which is what makes evidence export possible (§7.5).

## 6. Drafting standard

- **Posture wrapper** on every draft (see top of this document), inherited from the
  dossier.
- **Traceability tags** — every clause asserting a legal position carries an inline
  `[CL-xxx]` handle, so counsel reviews each assertion against the matter that raised it.
- **Plain language, Africa-first** — short sentences, no Latin, no unexplained legalese.
  Each instrument carries a defined-terms table mapping plain words to ZUKA canonical
  terms (Gathering, Person, Organiser, Vendor — ADR-010/011).
- **Bilingual posture** — English governs. A Luganda **plain-language summary** is
  offered for the consent-critical instruments (LDS-P-01/02/06) and is **explicitly
  non-governing**. Open matter for counsel: a governing translation creates a
  which-text-wins problem, so the summary is deliberately declared non-governing.
- **Anti-dark-pattern rule (binding on all drafting)** — consent unbundled; marketing
  strictly opt-in; no pre-ticked boxes; no consent bundled into a mandatory flow. This is
  the `CL-DPPA-05` fix expressed as a drafting law.
- **Money** — UGX, integer minor units; all fees disclosed before commit
  (`CL-CONSUMER-01/03`).
- **Standard structure** — purpose → parties → definitions → substantive clauses →
  data/privacy → money → disputes & governing law → contact → version block.

## 7. Acceptance and versioning model

### 7.1 Acceptance is an append-only event

Per ADR-015, acceptance is never a mutable flag:

```
PersonAcceptedDocument   { subject_guid, lds_id, version, hash, surface,
                           accepted_at, consent_flags[] }
OrganiserAcceptedDocument{ … }
VendorAcceptedDocument   { … }
```

Withdrawal is **likewise an append**, never an update. Captured fields are minimised to
what evidences consent (DPPA data-minimisation).

### 7.2 Unbundled consent flags

ToS acceptance, privacy acknowledgement, and marketing opt-in are **separate,
independently revocable** signals. Revoking marketing must not disturb ToS acceptance.
This is the structural fix for `CL-DPPA-05`.

### 7.3 Re-acceptance logic

At the next gated action, compare the subject's accepted version against the manifest:

- **MAJOR delta** → block the gated action until re-accepted.
- **MINOR delta** → notice banner, no block.
- **PATCH delta** → nothing.

### 7.4 Surfaces — constrained by the three sacred MVP proofs

The acceptance layer must not regress a single MVP proof:

| Proof | Constraint it imposes |
|---|---|
| Zero-login discovery | ToS and Privacy Notice readable **without login**; browse-wrap only at discovery stage |
| 3-tap ticket | Checkout click-wrap rides an **existing** tap (the confirm action) — never adds a fourth |
| 60-second Go Live | Organiser terms accepted **once at onboarding**, never per-Gathering |

Vendor per-event terms are accepted at vendor onboarding / credential purchase.
`settings → Legal` always lists every instrument.

### 7.5 Evidence export

From any acceptance event, reproduce exactly what was agreed: version + hash + the
immutably-stored body of that cleared version. This requires that every CLEARED version
is retained immutably, including after supersession. That artefact is what
`CL-CONSUMER-05`, `CL-CONSUMER-08` and `CL-DPPA-05` ultimately need.

## 8. Deliverables and boundary

### 8.1 Produced by this effort (documents only, zero code)

1. `LDS_REGISTER.md`, `LDS_DRAFTING_STANDARD.md`, `LDS_ACCEPTANCE_MODEL.md`
2. The LIVE tranche, in stages. **34 LIVE register entries, split by kind of work:**
   - **24 drafted bodies** — Person (9) + Organiser (3) + Vendor (5) + Internal (7)
   - **10 tracked / gap-checked, not drafted** — processor DPAs (8, counterparty paper)
     + corporate `LIVE-track` (2, counsel/founder-produced)
3. A **proposed ADR — "Legal Document System + acceptance ledger"** (required: it touches
   the append-only Event Store and consent design)

### 8.2 Deferred to separately-gated sessions

| Track | Work | Gate |
|---|---|---|
| S-track | `legal_document` / `document_acceptance` schema, RPCs, RLS | `zuka-backend` + `zuka-security`; careful gate |
| F-track | Flutter consent gate, checkout click-wrap, Legal screen | `zuka-designer` + the flutter gate |
| Docs | Dossier bump to v1.2 linking each CL-matter to its LDS id | `zuka-legal` |

### 8.3 Drafting tranches (blocks-launch first)

- **T1** Person core — P-01, P-02, P-03, P-04, P-06, P-09
- **T2** Internal DPPA operations — I-01 … I-06
- **T3** Organiser (O-01…03) + processor-DPA gap-check (D-01…08)
- **T4** Vendor — V-01 … V-05
- **T5** Remainder — P-05, P-07, P-08, I-07, C-track tracking entries

### 8.4 Agent routing

| Agent | Role |
|---|---|
| `zuka-legal` | Leads drafting of every instrument |
| `zuka-security` | Reviews the acceptance/evidence model and the vendor fingerprint notice |
| `zuka-reviewer` | ADR conformance (ADR-010/011/015, three-axis readiness) |
| `zuka-reality-checker` | Confirms no MVP-proof regression from acceptance surfaces |
| `zuka-designer` | Consent surface copy and placement |

## 9. Verification

The system is coherent when all of the following hold, checked as a register self-audit:

1. **Coverage** — every dossier matter with a document dimension names an LDS instrument.
2. **Back-reference** — every LDS instrument names at least one `CL-*` matter.
3. **Id uniqueness** — no duplicate `lds_id`; no reused id after retirement.
4. **Manifest purity** — `legal_manifest.json` contains only `counsel_status: CLEARED`
   entries, and is byte-identical to a fresh derivation from frontmatter.
5. **Fail-closed** — no instrument with `requires_acceptance: true` and
   `counsel_status != CLEARED` appears in any surface list in the manifest.
6. **Dormant discipline** — no `DORMANT` instrument has a drafted body.
7. **MVP proofs** — the surface map introduces no new tap in checkout, no login
   requirement for discovery-stage instruments, and no per-Gathering organiser gate.

## 10. Open matters for counsel (new, raised by this design)

These are **new questions this design surfaces** and should be folded into the dossier at
v1.2:

- **Governing language.** Is a non-governing Luganda summary sufficient for informed
  consent under DPPA, or must the governing text itself be translated?
- **Click-wrap sufficiency.** Does a click-wrap riding an existing confirm tap
  (3-tap-ticket constraint) meet Ugandan standards for incorporating terms?
- **Re-acceptance on MAJOR.** Is blocking a gated action until re-acceptance lawful where
  the person has already paid for an entitlement (e.g. holds a valid ticket)?
- **Evidence retention vs erasure.** Acceptance evidence must survive an erasure request
  in some form; how does that reconcile with `CL-DPPA-04` and `CL-TAX-04`?
- **Corporate precondition.** Every instrument names a contracting entity. Until
  `CL-STRAT-02` resolves, drafts carry a `[[ENTITY]]` placeholder — confirm this is an
  acceptable drafting posture rather than a blocker on drafting itself.

---

*Subordinate to SOUL.md and ZukaBibleV4. Not legal advice. No instrument in force until
counsel clears it.*
