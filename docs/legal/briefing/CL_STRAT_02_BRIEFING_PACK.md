# CL-STRAT-02 Counsel Briefing Pack — Entity, Objects, Money Posture, Marks (Tranche 1)

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

**Version:** 1.0 · **Date:** 2026-07-26 · **Dossier:** v1.3 · **LDS row:** LDS-C-01

## 1. Scope — one conversation

This pack briefs **Tranche 1** of the Counsel Clearance Dossier (v1.3, "Briefing order"):
**CL-STRAT-02** (corporate form, contracting entity, founder liability — including its new
Q6–Q10) · **CL-NPS-01** (does the organiser-direct subaccount split avoid PSP licensing?) ·
**CL-STRAT-01** (does ZUKA ever pursue a PSP/aggregator licence?) · **CL-IP-06** (the ZUKA
trade mark) · **CL-NPS-06** (its 2026-07-26 refund-posture update). These five are one
conversation: the entity's form, its stated objects, the payment-licensing perimeter, the
refund posture and the brand's registrability answer each other. Rulings here
change what Tranche 2 (CL-DPPA-01 · CL-DPPA-02 · CL-NPS-09 · CL-TAX-01/02 ·
CL-CONSUMER-05 · CL-STRAT-06) must be asked.

ZUKA is a Kampala-built platform for discovering Gatherings and buying tickets to them,
run today by a solo founder. Nothing is incorporated: the repository contains no
incorporation, share or intellectual-property-assignment document, so the counterparty to
every contract, registration and licence question in the dossier does not yet exist
(dossier CL-STRAT-02, "ZUKA's current position"). That is the gap this conversation
closes — and only that gap (§7).

Read this pack alongside the dossier itself. Where a question is stated here it is a
pointer to the dossier's matter block, not a replacement for it.

## 2. Entity form — the decision we need first

Every other question in this pack (objects wording, who holds the Flutterwave merchant
account, in whose name the trade mark is filed) presupposes an answer to one prior
question: **single-member company (SMC) or private company limited by shares with two
shareholders?** Dossier CL-STRAT-02 Q10 puts it to counsel. The verified facts that bear
on it are set out below; the fact numbers are the annex in §4.

| Factor | Single-member company (SMC) | Private company, two shareholders | Fact |
|---|---|---|---|
| Future NPS licence eligibility | BoU's published FAQ says licence applicants "must be incorporated as limited liability companies in Uganda with a **minimum of two shareholders**" — on its face an SMC does not meet the entry condition and would have to convert first | Meets the stated shareholder-count condition on day one | F8 (entry condition) · F6 (the conversion route) |
| Public name suffix | Ugandan practitioner sources report a mandatory **"SMC LTD" / "Single Member Company Limited"** name suffix, carried on the register and reportedly on public-facing documents in practice (same practitioner sources, unverified) — so single-member status is **public while the form lasts** (convertible per F6). The regulation text behind the suffix was **not read in this sweep** — see the provenance note below | Ordinary "LTD" suffix; ownership concentration is not announced in the name | (secondary, unverified — provenance note below) |
| Statutory officers the founder must recruit | A **nominee director and an alternate nominee director** must be named at incorporation on SMC Form 1 (Reg. 6). Per Form 1's consent wording — "in case of death of the single member" (F7) — the nominees appear to be succession machinery, dormant until the member's death; whether any officer-status duties or default-fine exposure attach while the member is alive is open (Q-a / dossier Q9). Fields captured: name, physical address, sex, occupation, age | A second shareholder (and the board composition counsel advises) — a live relationship, not a dormant one | F7 |
| Reversibility | Re-registration exists **both ways** between private limited company and SMC under the Companies Regulations 2023 (regs 18–19, Form 9 + certificate) — an SMC is convertible, not a dead end. Cost, timing and any interruption to contracts in the company's name are a counsel question | Same path available in the other direction if the founder later wants sole ownership | F6 |
| Founder control | Sole member; control is undiluted; per Form 1's consent wording (F7) the nominees appear to be succession machinery, dormant until the member's death — whether any officer-status duties or default-fine exposure attach while the member is alive is open (Q-a / dossier Q9) | Requires a second shareholder — control depends entirely on the share split, and any protective arrangement is itself a drafting matter for counsel, not something ZUKA proposes here | F7 (nominee dormancy); the rest is definitional of each form |
| Incorporation cost and lead time | URSB fee schedule and OBRS route as recorded in F13: UGX 105,000 registration at capital ≤ 5M, plus UGX 35,000 name reservation; end-to-end ≈ 2–5 working days | F13 records no form-specific difference — counsel to confirm none applies | F13 (fees confirmed; the 2–5 day timeline is a practitioner report, not official) |
| Preserved regime | The Companies Regulations 2023 preserve the 2016 SMC Regulations ("incorporation of a single member company shall be in accordance with the Companies (Single Member) Regulations, 2016"; SI 72/2016 listed as retained), so the SMC route is live, not superseded | n/a | F5 |

**Provenance note — the "SMC LTD" suffix.** That row is the one row in the table with no
primary-source fact number behind it. It rests on two Ugandan practitioner write-ups
(confidence: *likely*) — `lawyers-uganda.com` and `ugandalawblog.wordpress.com`, both
listed under F7 in §4 — and the sweep did **not** read the regulation text imposing the
suffix. Counsel to confirm against the Companies (Single Member) Regulations 2016,
SI 72/2016. If the suffix is not in fact mandatory, this consideration falls away.

**ZUKA's leaning.** The verified facts make the two-shareholder form worth serious
weighing despite the solo-founder identity. The weighting is F8 against F6: the only
verified regulatory door that entity form closes is the NPS licence entry condition, and
while F6 shows that door can be reopened by conversion, ZUKA has not costed that
conversion and CL-STRAT-01 (whether ZUKA ever pursues a PSP licence) is unruled. The
"SMC LTD" suffix is a second, softer consideration — it publishes the company's
single-member character to every counterparty for as long as the form lasts — and it
carries less weight than F8 precisely because it is unverified (provenance note above).

**This is not ZUKA's decision to record.** Entity form is counsel's advice and the
founder's call, per dossier CL-STRAT-02 Q10 — which asks which form ZUKA should open with
and what each costs the founder in control, complexity and later conversion. Nothing in
this section is a conclusion; it is the fact set the ruling should be made against.

## 3. Objects — constraints, not drafting

### What ZUKA does today — and what is designed but not yet operating

ZUKA is **pre-hosted-deploy**, and the list below is build-state, not operating behaviour.
Zero-login discovery and free/RSVP ticketing are built; paid ticketing sits behind a
`const false` feature flag (`lib/core/config/feature_flags.dart`) over an unbuilt organiser
subaccount split, so the platform fee is **designed, not yet collected**, and refund
posture X is a locked **design decision** recorded in a spec — dark and inert, not a built
or running flow. Nothing below should be read as money ZUKA has moved or activity it has
carried on.

- **Gathering discovery.** Any Person can browse Gatherings without logging in; a
  zero-login discovery path is a constitutional MVP proof (CLAUDE.md §5).
- **Ticketing facilitation.** ZUKA issues tickets for a Gathering (ticketing facilitation
  — whose contract the ticket is remains an open Tranche-2 question: CL-CONSUMER-05 /
  `[[TICKET_CONTRACT_ROLE]]`). Free/RSVP ticketing ships; paid ticketing is gated behind a
  `const false` feature flag and an unbuilt organiser subaccount split (§7).
- **A platform fee on paid tickets.** ZUKA's revenue leg, designed to be taken at
  settlement — designed, not yet collected (paid ticketing is flag-off).
- **Refund posture X.** Locked 2026-07-26: **ZUKA fronts the buyer's refund from its own
  funds and recovers from the organiser**, carrying a receivable in the interim
  (dossier CL-NPS-06, "Update (2026-07-26)"). This is a locked **design decision**
  recorded in a spec — not yet a build, dark and inert, not operating behaviour. Any
  earlier ZUKA statement that refund money "never moves through ZUKA" is stale as of that
  date, and the dossier says so.

### What any objects wording must stay consistent with

- **ADR-026 Alt-A (accepted 2026-07-04).** Ticket revenue settles directly into the
  organiser's own Flutterwave subaccount; ZUKA takes only its platform-fee leg and never
  holds organiser funds. The compliance gate on that ADR is explicitly still open pending
  counsel (CL-NPS-01).
- **SOUL red line 4 / CLAUDE.md §5 — the money posture.** SOUL's fourth immutable red line
  states that ZUKA does not sit in the buyer→seller money flow where doing so would make
  it a payment aggregator under Uganda's NPS Act 2020: payments go through Flutterwave,
  vendor order money is vendor-direct, and the ZUKA Wallet stays frozen pending regulatory
  clearance. CLAUDE.md §5 carries the same rule as an operating constraint on every build.

Refund posture X sits in visible tension with both of those, which is why Q-e (§6)
exists and why CL-NPS-06 must be briefed with this section.

### The legal degrees of freedom

- **Objects are optional.** The memorandum "may also state the objects" — s.7(1)(c),
  Companies Act 2012 (F1). Omission is a lawful choice, not an oversight.
- **External ultra vires is defanged.** Third parties have no duty to enquire into
  capacity or limits — s.53 (F3). On ZUKA's reading of F3 (s.53), the exposure created by
  narrow objects appears internal and forward-looking rather than exploitable by
  counterparties — counsel to confirm the scope and exceptions of s.53 protection
  (with Q8).
- **Later alteration is costed.** Stated objects are alterable only by special resolution
  on enumerated grounds — s.10 (F2). Narrowing now has a real later cost.
- **Objects are a licence enabler.** BoU's NPS FAQ requires a licence applicant to show
  business objects related to delivery of payment services; the licensing *trigger*,
  however, is conduct under NPS Act 2020 s.10, not objects wording (F9). Absence of
  payment-related objects blocks a future licence application (F9). Whether the *presence*
  of payment-flavoured objects itself creates licensing or holding-out exposure is open —
  no published doctrine was found either way (Q7 / Q-c; counsel's call).
- **The model SMC articles carry no objects clause** — objects live in the memorandum,
  where F1 makes them optional (F12).
- **OBRS makes a de-facto objects statement regardless.** Incorporation requires picking
  an ISIC business activity on OBRS. Whatever the memorandum says or omits, that pick is
  on the public record as ZUKA's stated activity — so "omit the objects" does not mean
  "say nothing publicly about what the company does" (annex, corrections note). Source:
  practitioner OBRS guides plus the URSB OBRS FAQ (§4 Sources, "OBRS / ISIC") —
  practitioner description of the portal flow, unverified against a live filing;
  counsel/URSB to confirm.

### The questions — dossier CL-STRAT-02 Q6, Q7, Q8, verbatim

> 6. **Objects clause.** Given ZUKA's model — Gathering (event) discovery, ticketing facilitation, a
>    platform fee on paid tickets, no custody of buyer→organiser funds (ADR-026 Alt-A) —
>    **but** refund posture X (locked 2026-07-26: ZUKA fronts buyer refunds from its own
>    funds and recovers from the organiser), what should the memorandum's objects recite —
>    or should objects be omitted entirely, as s.7(1)(c) Companies Act 2012 permits — so the
>    public record neither contradicts the non-aggregator posture nor misdescribes the
>    refund-fronting activity?
>
> 7. **Holding-out.** Does reciting payment-flavoured objects ("payment services", "money
>    transfer", "e-wallet", "financial services") — or selecting a payment-adjacent ISIC
>    activity on OBRS — itself create licensing, holding-out, or regulatory-classification
>    exposure under the NPS Act 2020, absent licensable conduct? (We found no published
>    BoU/FIA doctrine either way; the licensing trigger in the Act is conduct.)
>
> 8. **Cost of narrowing.** If objects are stated narrowly or omitted, what are the
>    mechanics, cost and timeline of later alteration by special resolution under s.10 —
>    whose permitted grounds are enumerated — should ZUKA ever pursue CL-STRAT-01 (PSP
>    licence) or CL-STRAT-03 (wallet thaw)? Note the BoU NPS FAQ requires a licence
>    applicant's objects to include delivery of payment services.

ZUKA proposes **no wording**. This section states the activity, the constraints and the
facts; the memorandum is counsel's instrument to draft.

## 4. Verified-facts annex

Primary-source extraction performed 2026-07-26 against the official documents named in the
Source column. Each fact carries its source; **all remain subject to counsel confirmation.**

| # | Fact | Source | Status |
|---|------|--------|--------|
| F1 | Objects clause is **optional**: memorandum "may also state the objects" — s.7(1)(c) | Companies Act 2012 consolidated text | confirmed |
| F2 | Stated objects are alterable only by **special resolution on enumerated grounds** (s.10) — narrowing now has a real later cost | Act text | confirmed |
| F3 | Third parties have **no duty to enquire** into capacity/limits (s.53); ultra vires defanged externally | Act text | confirmed |
| F4 | Name reservation: **30 days**, registrar may extend to max **60** (s.36(1)); registrar may refuse undesirable names (s.36(2)) | Act text | confirmed |
| F5 | **Companies Regulations 2023 preserve the 2016 SMC Regulations** ("incorporation of a single member company shall be in accordance with the Companies (Single Member) Regulations, 2016"); SI 72/2016 listed as retained | Companies Regulations 2023 | confirmed |
| F6 | **Re-registration path exists both ways** between private ltd and SMC (2023 Regs regs 18–19, Form 9 + certificate) — an SMC is convertible, not a dead end | Companies Regulations 2023 | confirmed |
| F7 | SMC Form 1 (Reg. 6): nominee director + alternate nominee director named at incorporation with **consent wording "in case of death of the single member"** — on the form's face succession machinery dormant until death (whether officer-status duties attach while the member is alive is open — Q-a). Fields: name, physical address, sex, occupation, age | URSB SMC Form 1 | confirmed |
| F8 | NPS licence applicants "must be incorporated as limited liability companies in Uganda with a **minimum of two shareholders**" | BoU NPS FAQ (official) | confirmed |
| F9 | NPS applicants must show business **objects related to delivery of payment services** — the objects clause is a licence *enabler*; the licensing *trigger* is conduct (NPS Act s.10), not objects wording | BoU NPS FAQ · NPS Act 2020 | confirmed |
| F10 | URSB TM fees are **two-tier**: Foreign (US$) vs National (Shs) columns — national applicants pay Shs only (search 25,000 · application 50,000/class · advertisement 100,000 · certificate 100,000 ≈ **UGX 275k/class**) | URSB TM First Schedule + IP fees page | confirmed (fee rows); per-class arithmetic ours |
| F11 | A registered/reserved company name confers **no trademark rights** (Trademarks Act 2010 ss.34–35); practitioners advise TM search **before** name reservation | Trademarks Act (cited) · Bowmans | confirmed (substance) |
| F12 | URSB model SMC articles contain **no objects clause** (objects live in the memorandum, where they are optional per F1) | URSB model SMC articles | confirmed (absence) |
| F13 | Company registration UGX 105,000 (capital ≤ 5M) + name reservation UGX 35,000; OBRS end-to-end ≈ 2–5 working days (practitioner report) | URSB fee schedule · practitioner guides | confirmed (fees) / likely (timeline) |
| F14 | Beneficial-owner register: notice within **14 days** of creation; default fine reported UGX 500,000/day on company and "every officer in default" | Companies (Amendment) Act 2022 via EY/DLA summaries | confirmed (duty) / likely (quantum) |
| F15 | TM pipeline duration **conflicts across sources** (70–90 days unopposed vs 9–18 months); honest range 3–18 months; opposition window 60 days from Gazette | WTR vs commercial guides | conflicting — counsel/URSB question |

**Corrections to the pasted traps.** These facts corrected five externally-supplied
"incorporation traps" the founder received before this extraction. Trap 1's premise is
partly inverted (the NPS Act's licensing trigger is conduct, not objects wording; whether
payment-flavoured objects create other exposure is open — Q7/Q-c; their absence blocks a
future licence application; the OBRS ISIC business-activity pick is the de-facto objects
statement regardless — that OBRS/ISIC description rests on practitioner OBRS guides plus
the URSB OBRS FAQ (§4 Sources, "OBRS / ISIC"): practitioner description of the portal
flow, unverified against a live filing; counsel/URSB to confirm). Trap 2's "9–18 months"
is unconfirmed (F15). Trap 3 is confirmed but per Form 1's wording the nominees appear to
be death-triggered successors (F7; officer-status while the member is alive is open —
Q-a). Trap 4 stands. Trap 5 stands and is reinforced by repo state.

**Caveat 1 — what "confirmed" means.** "Confirmed" means the proposition was **read
verbatim in the official text**, not that it is legally settled for ZUKA's facts. Every
row is an input to counsel's own verification, never a conclusion ZUKA has reached.

**Caveat 2 — Companies Act pinpoints.** The Companies Act 2012 section numbers above are
taken from the **laws.africa consolidated copy** (free download via ULII, presented with
the Laws.Africa Legislation Collection, `www.laws.africa`). Counsel should **spot-check
the pinpoints against the Gazette text** before relying on them.

### Sources

Official/primary first; practitioner sources marked **(secondary)**. Source PDFs are
deliberately not committed to this repository — the published originals govern over the
extracted copies used here.

- **F1–F4 — Companies Act 2012 (consolidated text):**
  - https://commons.laws.africa/akn/ug/act/2012/1/eng@2012-09-18.pdf (laws.africa PDF — the copy actually extracted)
  - https://ulii.org/akn/ug/act/2012/1/eng@2015-07-01 (ULII)
- **F5, F6 — The Companies Regulations 2023 (URSB):**
  - https://ursb.go.ug/wp-content/uploads/2026/02/The-Companies-Regulations-2023.pdf
  - Companies (Single Member) Regulations 2016, SI 72/2016: https://ulii.org/akn/ug/act/si/2016/72/eng@2016-11-18
- **F7 — SMC Form 1 (nominee + alternate nomination, URSB):**
  - https://ursb.go.ug/wp-content/uploads/2025/01/notice-of-nomination-of-nominee-director-and-alternate-nominee-director-by-single-member-1639049007.pdf
  - (secondary) https://www.lawyers-uganda.com/registering-a-single-member-company-in-uganda-new-developments-in-the-law/
  - (secondary) https://ugandalawblog.wordpress.com/2021/04/30/an-introduction-to-the-single-member-company-in-uganda/
- **F8, F9 — BoU NPS FAQ + NPS Act 2020:**
  - https://bou.or.ug/uploads/Frequently_asked_Questions_on_the_NPS_ACT_2020_and_the_NPS_Regulations_2021_5818aec7f5.pdf
  - https://ulii.org/en/akn/ug/act/2020/15/eng@2023-12-31
- **F10 — URSB trademark fees:**
  - https://ursb.go.ug/wp-content/uploads/2025/01/Fees-TM.pdf (First Schedule, Regulation 3)
  - https://ursb.go.ug/intellectual-property-fees/
- **F11 — Trademarks Act 2010 + search-before-reserve practice:**
  - https://ulii.org/akn/ug/act/2010/17/eng@2010-09-03
  - (secondary) https://bowmanslaw.com/insights/protecting-business-identity-against-passing-off-and-other-abuses/
- **F12 — URSB model SMC articles:**
  - https://ursb.go.ug/wp-content/uploads/2025/01/single-member-company-articles-1661926020.pdf
- **F13 — URSB company fees + OBRS practitioner timeline:**
  - https://ursb.go.ug/business-company-and-document-registration-fees/
  - (secondary) https://robertconsulting.uk/how-to-register-a-single-member-company-smc-in-uganda-in-10-easy-steps-on-the-obrs-at-ursb/
- **F14 — Beneficial ownership (Companies (Amendment) Act 2022):**
  - (secondary) https://www.ey.com/en_gl/technical/tax-alerts/uganda-mandates-all-companies-to-file-beneficial-owner-s-informa
  - (secondary) https://www.dlapiperafrica.com/en/uganda/insights/2023/beneficial-ownership-in-Uganda-.html
- **F15 — Trademark pipeline (conflicting sources):**
  - (secondary) https://www.worldtrademarkreview.com/global-guide/the-wtr-yearbook/2020/article/uganda (70–90 days unopposed)
  - (secondary) https://globaladvisoryexperts.com/how-to-register-a-trademark-in-uganda/ (9–18 months)
- **OBRS / ISIC — the business-activity pick at incorporation** (practitioner description
  of the portal flow, unverified against a live filing; counsel/URSB to confirm):
  - (secondary) https://robertconsulting.uk/company-registration-in-uganda-step-by-step-obrs-guide-costs/
  - (secondary) https://robertconsulting.uk/how-to-register-a-single-member-company-smc-in-uganda-in-10-easy-steps-on-the-obrs-at-ursb/
  - URSB OBRS FAQ (official, extracted 2026-07-26): https://obrs.ursb.go.ug

**Also referenced in this pack:** OBRS itself, for the name check, incorporation filing
and ISIC business-activity pick — `https://obrs.ursb.go.ug` (URSB OBRS FAQ); and URSB IP
Online, for the trade-mark search at §5 step 1 — `iponline.ursb.go.ug` (dossier CL-IP-06).

## 5. Founder sequencing checklist (pre- and post-ruling)

**Before the Tranche-1 ruling (safe now):** steps 1–2.

1. TM classes 41/42 (assumed; CL-IP-06 Q2 asks counsel to confirm) search — URSB IP
   Online, UGX 25,000 (F10) — **before** name reservation (F11).
2. Identify nominee director + alternate; obtain written consents (Form 1 fields: name,
   physical address, sex, occupation, age) — **before** filing reservation (30-day clock,
   extendable to 60 for special reasons (F4; s.36(1) — "for special reasons")).
   - **DPPA 2019** applies to the prospective nominees' personal data from first
     collection: tell each nominee their particulars go onto a public register; keep
     completed consent forms and filled-in personal fields out of this git repository;
     retention per the DPPA ops annex (LDS-I-0A).

> **Stop line.** Do not reserve the name or file on OBRS before counsel rules on Q10
> (entity form) and Q7/Q-c (objects/ISIC exposure) — step 4's ISIC pick is a public
> statement of activity (see §3).

**Only after the Tranche-1 ruling:** steps 3–6.

3. Reserve name (UGX 35,000). Note the reportedly mandatory "SMC LTD" suffix (unverified)
   if the SMC route is chosen.
4. Incorporate on OBRS (UGX 105,000 at ≤ 5M capital; ≈ 2–5 working days, F13).
5. Beneficial-owner register + registrar notice within 14 days (F14).
6. Re-papering chain in the company's name: PDPO registration → URA TIN/VAT/EFRIS →
   Flutterwave merchant account → UCC sender ID (sequence per dossier CL-STRAT-02 and the
   LDS design spec §8.1
   (`docs/superpowers/specs/2026-07-24-legal-document-system-design.md`) — counsel to
   confirm order).

## 6. Questions for counsel

**A cross-walk, not additional questions.** These are the six open threads the
primary-source extraction could not close, each mapped to the dossier's ruling handle.
Counsel records rulings against the **dossier Q-numbers** — the COUNSEL RULING blocks are
keyed to matter + Q-number, not to the letters below.

- **Q-a** nominee/alternate as "officer in default" for F14 fines while member alive —
  *dossier Q9 (final limb)*;
- **Q-b** the reported 49% single-holder cap for NPS licensees (unverified, single source)
  — *additive; no dossier handle yet. Source: Koriat Law,
  https://koriatlaw.com/how-to-set-up-a-payment-systems-company-in-uganda/ — a single
  secondary source, hence "reported"*;
- **Q-c** whether payment-adjacent objects/ISIC picks are ever used by BoU/FIA as a
  classification signal (no published doctrine found — absence of evidence only) —
  *dossier Q7*;
- **Q-d** multi-class TM filing availability — *CL-IP-06 Q2*;
- **Q-e** whether refund posture X ("ZUKA fronts, then recovers", locked 2026-07-26)
  is consistent with a technology-facilitation objects statement and with the
  non-aggregator posture at all (newest, sharpest question — dossier CL-NPS-06 is stale
  on it) — *CL-NPS-06 Update (2026-07-26) + dossier Q6*;
- **Q-f** SMC vs two-shareholder private ltd as the opening entity form, given F6/F8 and the
  reportedly mandatory public "SMC LTD" name suffix (practitioner sources, unverified) —
  *dossier Q10*.

These sit alongside, and do not replace, the dossier's own numbered questions: **Q6–Q10
are stated in full under CL-STRAT-02 in the Counsel Clearance Dossier v1.3**
(`docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md`), together with CL-NPS-01, CL-STRAT-01,
CL-IP-06 and CL-NPS-06 — the other four Tranche-1 matters.

## 7. What this does NOT change

Completing incorporation discharges CL-STRAT-02 only. Every Part A BLOCKS-LAUNCH matter
stays blocking. `paidTicketingEnabled` remains `const false` and flips only on a written
CL-NPS-01 + CL-NPS-09 ruling plus a built organiser subaccount split (ADR-026) — and those
are necessary, not sufficient: other matters also block paid-flag ON (CL-NPS-02,
CL-CONSUMER-01, CL-CONSUMER-03) and first paid sale (CL-NPS-06, CL-CONSUMER-02). The
wallet stays frozen. The certificate of incorporation is not clearance.
