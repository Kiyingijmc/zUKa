# ZUKA — Compliance Opinion Memo: NOW Tranche

**Prepared for:** a qualified Ugandan advocate, for review, correction and sign-off
**Prepared by:** ZUKA (Kiyingi James, founder), with AI drafting assistance
**Date:** 2026-08-01 · **Jurisdiction:** Uganda
**Covers:** the seven NOW-tranche instruments of the ZUKA Legal Document System
**Companion documents:** Counsel Clearance Dossier v1.3 (57 matters) · LDS Register (44 rows)

> **Note on this revision.** Two independent drafting passes of these seven
> instruments existed briefly (2026-07-28 and 2026-07-31). A structured audit
> (`docs/legal/lds/MERGE_PLAN_2026-07-31.md`) compared both against the drafting
> standard and the shipped code, and each instrument was merged to take the stronger
> generation as its base and graft in the other's genuine improvements — never a
> wholesale pick of one file over the other. This memo, and the word counts and
> placeholder appendix below, describe the **merged** instruments actually being
> submitted, not either pre-merge draft.

---

> ## STATUS — READ BEFORE RELYING ON ANYTHING BELOW
>
> This memo is **ZUKA's own preparatory work product**, drafted with AI assistance by a
> non-lawyer founder. **It is not legal advice and contains no legal conclusions.**
> Every position stated is a position taken by ZUKA, not a determination of law.
> Statutes are named to help you locate an issue, not to assert that they apply or how.
> **Your written ruling governs and supersedes anything here.** No instrument
> referenced is in force; none has been shown to any real person.

---

## 1. What we are asking you to do

Three things, in order:

1. **Rule on the blocking questions** in §4 — these determine whether the pilot may
   proceed at all.
2. **Correct the seven drafted instruments** in §5 — mark them up, redraft where we
   have it wrong, tell us where we have invented a position we had no business
   inventing.
3. **Sign off** at §8, or tell us what must change before you can.

We would rather be told the drafts are unusable than have them cleared politely.

## 2. What ZUKA is

A mobile events-discovery and ticketing product for Kampala, built on Flutter with a
Supabase/PostgreSQL backend. Single founder. **Pre-launch.**

**The pilot we are seeking clearance for is deliberately narrow:**

| | |
|---|---|
| Tickets | **Free.** No money moves, in any direction. |
| Payments | Flutterwave integrated but **not active** |
| Identity verification | Smile Identity integrated but **not active** |
| Marketing messages | Flag captured but **no send path exists** |
| Users | Real people, in Kampala |
| Data | Real personal data, from the first user |

The narrowness is the point. Everything touching money, KYC or biometrics is held
behind named triggers in the register and is not before you in this tranche.

**Structural position ZUKA has adopted (SOUL red line 4):** ZUKA does not sit in the
buyer→seller money flow where doing so would make it a payment aggregator under the
NPS Act 2020. The ZUKA Wallet is frozen pending regulatory clearance. **We ask you to
confirm or reject this position** — it is load-bearing for the entire architecture, and
it is a founder's position, not a lawyer's.

## 3. Method, and its limits

The seven instruments were drafted against a written standard: posture wrapper on every
document, an inline `[CL-xxx]` handle on every clause asserting a legal position, and a
`[[PLACEHOLDER]]` wherever a fact or ruling is unsettled. **No placeholder has been
filled with a guess.** A build rule fails the manifest closed if an unresolved
placeholder survives into a cleared instrument.

**What this method cannot do.** It cannot tell you whether the underlying reading of
Ugandan law is right. Two foundational assumptions in particular — that the DPPA
recognises contract-necessity as a lawful basis, and that consent conditioned on access
to the service is not freely given — were drawn from secondary sources at PROBABLE
confidence, **not from the primary statutory text**. Every instrument in the tranche
inherits them. If either is wrong, the tranche is wrong.

## 4. Risk-ranked findings

Ranked by what stops the pilot, not by legal elegance.

### Tier 1 — blocks the pilot outright

| # | Finding | Matter |
|---|---|---|
| **1** | **No legal entity exists.** ZUKA is unincorporated. Every instrument names `[[ENTITY]]` as the contracting party. There is nothing to contract with, nothing to register with the PDPO, no TIN, and no entity to hold a merchant account. Founder liability is presently personal and unlimited. | CL-STRAT-02 |
| **2** | **No PDPO registration; DPO status undetermined.** Not attempted, blocked on finding 1. | CL-DPPA-01 |
| **3** | **Zero processor agreements against eight processors**, every one of them outside Uganda, several already running in the shipped client while ZUKA's own connector register marks them "pending approval." | CL-DPPA-06, CL-DPPA-07 |
| **4** | **The consent architecture in live code is structurally defective.** Account creation is refused unless a data-processing consent is ticked. If consent conditioned on service access is not freely given, this is invalid consent — and every downstream processing activity inherits the defect. | CL-DPPA-05 |
| **5** | **No age gate anywhere.** No date of birth, no attestation, in a product whose core use case is nightlife. If parental consent is required below a threshold, every account created without a check is defective and not retro-fixable. | CL-DPPA-14 |
| **6** | **Data-subject rights are stated but not operable.** No access, correction or deletion mechanism is built. The rights screen names a mailbox whose routing is unconfirmed; an earlier version named a domain **owned by an unrelated third party**, to which any request sent would have been delivered. | CL-DPPA-03 |

### Tier 2 — must be ruled before clearance, not before code

| # | Finding | Matter |
|---|---|---|
| 7 | **Erasure against an append-only store.** ZUKA erases by redacting identifying columns so surviving references become orphaned pseudonyms. Whether this satisfies the erasure right, and whether an orphaned pseudonym remains personal data in ZUKA's hands, is unresolved. If inadequate, the remedy is architectural and expensive. | CL-DPPA-04 |
| 8 | **ZUKA's role in the ticket contract is undetermined.** Drafted once as `[[TICKET_CONTRACT_ROLE]]` so a single ruling propagates. | CL-CONSUMER-05 |
| 9 | **ZUKA's position as host of third-party content is undetermined**, as is whether any statutory notice-and-takedown form applies. | CL-IP-05 |
| 10 | **The organiser's data role is undetermined** — processor, joint controller, or independent controller. Organisers receive attendee identity and check-in data. | CL-DPPA-01 |
| 11 | **Attendance plus a lifelong correlation key** is the most re-identifiable dataset ZUKA holds, at a city scale where singling-out is easy. Whether a persistent per-person key is acceptable, or must rotate, is unresolved. | CL-DPPA-11 |
| 12 | **Permanent retention of acceptance evidence** sits against the DPPA's retention limits. ZUKA's position is that evidencing agreement is a continuing purpose; that is a position, not a ruling. | CL-DPPA-04 |

### Tier 3 — engineering defects, not legal questions

| # | Finding | Fix |
|---|---|---|
| 13 | `consent_marketing` is captured at sign-up but **read by no send path**. A consent box no code consults collects a permission ZUKA cannot show it honoured. | Wire the check, or remove the box |
| 14 | `check_in_ticket` returns `person_id` to an **anonymous** gate scanner, letting a door device accumulate a scan→Person map. | Known open item; drop the return |
| 15 | Legacy accounts carry no stashed consent. | Confirm never defaulted true |

## 5. Instruments submitted for clearance

All seven are `counsel_status: DRAFT`, `effective_date: null`. None has been shown to
anyone.

| id | Instrument | Words | Acceptance recorded? |
|---|---|---|---|
| LDS-P-01 | Terms of Service | 2,357 | Yes |
| LDS-P-02 | Privacy Notice | 2,440 | No |
| LDS-P-06 | Sign-up consent + age copy | 1,729 | Yes |
| LDS-P-0S | Plain summary (EN; Luganda pending human translation) | 889 (145-word quoted summary + translation brief) | No |
| LDS-P-10 | Notice-and-takedown + repeat-infringer policy | 2,496 | No |
| LDS-I-0A | DPPA ops annex — ROPA · retention · breach runbook | 8,136 | Internal |
| LDS-I-08 | Law-enforcement and legal-process response | 4,433 | Internal |

Word counts exclude each instrument's version block. LDS-I-0A and LDS-I-08 are
internal, `audience: internal`, never shown to a Person, and are exempt from the
2,500-word external-facing cap (drafting standard §4); the five person-facing
instruments are each inside it.

**Decisions the founder has taken** (yours to overrule, and now labelled as proposals
rather than settled facts inside the instruments themselves — see LDS-P-02 clause 9 and
LDS-I-0A Part B): data-subject requests answered within 30 days; ticket and check-in
records retained 12 months post-Gathering; account details 90 days after closure;
moderation records 3 years; diagnostics 90 days; and, where ZUKA's own scanner wrongly
refuses a valid ticket holder, ZUKA confirms validity to the door but **the Organiser
decides admission**. We flag that last one as the weakest of the six: it allocates the
consequence of a ZUKA-side defect to a third party in a contract ZUKA wrote.

**Also submitted as a founder proposal, not yet operative:** LDS-P-10's repeat-infringer
ladder (1/2/3/4 strikes) is drafted as an explicitly non-operative `PROPOSED` table
bound to unresolved placeholders — it is not policy today and nothing in the instrument
authorises acting on it before you rule.

## 6. Rulings sought

**Blocking — needed before any real user:**

1. CL-STRAT-02 — entity form, and what ZUKA may lawfully do before incorporation
2. CL-DPPA-05 — is contract-necessity the correct basis for core processing, and is the current mandatory consent invalid?
3. CL-DPPA-14 — is an age gate required, at which surface, and may 18+ ride the single required affirmation line?
4. CL-DPPA-01 — PDPO registration and DPO designation
5. CL-DPPA-06 / 07 — transfer grounds per processor; mandatory DPA clauses; any localisation duty
6. CL-DPPA-03 — sufficiency of a manual rights channel and the correct response deadline

**Before clearance:**

7. CL-DPPA-04 — erasure posture; permanent retention of acceptance evidence
8. CL-CONSUMER-05 — `[[TICKET_CONTRACT_ROLE]]`
9. CL-IP-05 — intermediary position; notice and counter-notice requirements
10. CL-DPPA-11 — persistent correlation key; profiling and rights of access/objection
11. CL-CONSUMER-07 — may admission be left with the Organiser where the fault is ZUKA's?
12. Governing law and forum; permissible liability limits; child-safety retention; breach notification deadline

## 7. What we are not asking

Anything touching money, KYC, biometrics, streaming, the secondary marketplace or the
wallet is held behind named triggers and is **not before you**. If your view is that
one of them cannot wait, tell us and we will bring it forward.

## 8. Advocate sign-off

> **To be completed by the reviewing advocate.**
>
> I have reviewed this memo and the seven instruments listed at §5.
>
> - **Instruments cleared without change:** ______________________________
> - **Instruments cleared as amended:** ______________________________
> - **Instruments not cleared:** ______________________________
> - **Tier 1 findings I confirm as blocking:** ______________________________
> - **Positions at §2 and §4 I reject or qualify:** ______________________________
> - **Conditions attaching to clearance:** ______________________________
> - **Matters requiring a further engagement:** ______________________________
>
> **Advocate:** ____________________  **Practising certificate no.:** ____________
> **Firm:** ____________________
> **Signature:** ____________________  **Date:** ____________

**On clearance**, each instrument's `counsel_status` moves to `CLEARED`, an
`effective_date` is set, remaining placeholders must resolve or the manifest build
fails closed, and only then may the instrument reach a real person.

## 9. Appendix — open placeholders by instrument

| Instrument | Founder to supply | Counsel to rule |
|---|---|---|
| LDS-P-01 | entity details, 3 contacts, complaint windows, VAT status, refund window | ticket contract role, governing law, liability limits, scanner-fault position, Privacy-Notice-contractual-or-not, age-assurance position |
| LDS-P-02 | entity details, 2 contacts, PDPO contact | PDPO/DPO registration requirement, organiser data role, transfer grounds, erasure sufficiency, correlation key, profiling rights, rights-response deadline |
| LDS-P-06 | — | age-gate position, whether the affirmation line itself needs Luganda, one-vs-many acceptance events |
| LDS-P-0S | Luganda translation (paid human, brief attached) | — |
| LDS-P-10 | takedown contact, support contact, response window, counter-notice window, strike expiry, repeat-infringer threshold | intermediary position (stated as refused, not filled), notice contents incl. Electronic Transactions Act 2011 Part V applicability, counter-notice availability |
| LDS-I-0A | entity, incident owner, DPO contact, regulator channel | push and KYC bases, breach deadline, child-safety retention, acceptance-evidence permanence |
| LDS-I-08 | legal-process responder, legal-process intake, counsel of record, acknowledgement window | which powers compel disclosure; retention/interception duties; MLAT/comity route for foreign process |

---

*ZUKA preparatory work product. Not legal advice. Counsel's written ruling governs.*
