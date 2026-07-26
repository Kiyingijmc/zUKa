# CL-STRAT-02 Counsel Briefing Pack + repo wiring — design

**Date:** 2026-07-26 · **Status:** approved by founder (shape 1 of 3 offered)
**Domain:** legal_compliance (careful gate · zuka-legal leads)
**Posture:** ZUKA's own preparatory work product; **not legal advice**; nothing herein
is in force until a qualified Ugandan advocate rules on it.

---

## 1. Problem

Incorporation (CL-STRAT-02) is the upstream blocker for most of the Counsel Clearance
Dossier, and the founder received five externally-drafted "incorporation traps"
(objects clause vs money posture · trademark ≠ name reservation · nominee directors ·
briefing order · launch posture). A zuka-legal gap map showed the traps are almost
entirely uncovered in the repo, and a zuka-researcher sweep (verified against primary
sources — Companies Act 2012 consolidated text, Companies Regulations 2023, URSB SMC
Form 1, URSB model SMC articles, URSB TM fee schedule, BoU NPS FAQ, OBRS FAQ; all
seven official PDFs extracted locally with pdftotext on 2026-07-26) both corrected the
traps and surfaced a bigger question the traps missed (entity form vs future NPS
licence eligibility).

The deliverable is **not** a MEMARTS. The advocate drafts that. The deliverable is the
pack that makes the advocate's first hour count, plus the repo wiring so the traps and
the verified facts live in the dossier/LDS, not in a chat transcript.

## 2. Verified factual baseline (from primary-source extraction)

These upgrade or overturn the pasted traps. Each carries its source; **all remain
subject to counsel confirmation** — "confirmed" means read verbatim in the official
text, not legally settled for ZUKA's facts.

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

**Corrections to the pasted traps:** Trap 1's premise is partly inverted (the NPS Act's
licensing trigger is conduct, not objects wording; whether payment-flavoured objects
create other exposure is open — Q7/Q-c; their absence blocks a future licence
application; the OBRS ISIC business-activity pick is the de-facto objects statement
regardless). Trap 2's "9–18 months" is unconfirmed (F15). Trap 3 is confirmed but per
Form 1's wording the nominees appear to be death-triggered successors (F7;
officer-status while the member is alive is open — Q-a). Trap 4 stands. Trap 5 stands
and is reinforced by repo state.

**Open counsel questions (survive the extraction):**
Q-a nominee/alternate as "officer in default" for F14 fines while member alive;
Q-b the reported 49% single-holder cap for NPS licensees (unverified, single source);
Q-c whether payment-adjacent objects/ISIC picks are ever used by BoU/FIA as a
classification signal (no published doctrine found — absence of evidence only);
Q-d multi-class TM filing availability;
Q-e whether refund posture X ("ZUKA fronts, then recovers", locked 2026-07-26)
is consistent with a technology-facilitation objects statement and with the
non-aggregator posture at all (newest, sharpest question — dossier CL-NPS-06 is stale
on it);
Q-f SMC vs two-shareholder private ltd as the opening entity form, given F6/F8 and the
reportedly mandatory public "SMC LTD" name suffix (practitioner sources, unverified).

## 3. Deliverables

### A. `docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md` (new)

The Tranche-1 document the advocate receives first. Sections:

1. **Posture wrapper** (LDS_DRAFTING_STANDARD §1 verbatim) + scope statement:
   Tranche 1 = CL-STRAT-02 (incl. new Q6–Q10) · CL-NPS-01 · CL-STRAT-01 · CL-IP-06 ·
   CL-NPS-06 (refund-posture update), briefed as one conversation.
2. **Entity-form decision memo** — SMC vs two-shareholder private ltd decision table:
   F8 two-shareholder rule; reportedly mandatory "SMC LTD" public suffix (unverified);
   F7 nominee mechanics; F6 conversion path and its cost/timing. ZUKA's *leaning*
   stated (facts favour weighing two-shareholder ltd seriously despite solo-founder
   identity), decision explicitly reserved for counsel + founder.
3. **Objects-clause instruction** — what ZUKA does (event discovery, ticketing
   facilitation, platform fee; refund posture X fronts-then-recovers); what wording
   must stay consistent with (ADR-026, SOUL red line 4, CLAUDE.md §5); the
   general-objects/no-objects options (F1–F3) vs the licence-enabler consideration
   (F9) vs the s.10 amendment cost (F2); the OBRS ISIC-pick reality. Presented as
   drafting questions with constraints, never proposed clause text.
4. **Verified-facts annex** — the F1–F15 table with pinpoint quotes + URLs, conflicts
   flagged. Source PDFs stay out of the repo; URLs suffice (official public docs).
5. **Founder sequencing checklist** — TM class 41/42 search (UGX 25k, URSB IP Online,
   **before** name reservation, F11) → nominee + alternate written consents (Form 1
   fields listed) → name reservation (30-day clock, F4) → OBRS incorporation (F13) →
   BO register within 14 days (F14) → re-papering chain (PDPO → URA TIN/VAT/EFRIS →
   Flutterwave merchant account in company name → UCC sender ID).
6. **Explicit counsel questions** — Q-a … Q-f above, verbatim.
7. **Non-discharge statement** — incorporation closes CL-STRAT-02 only; every Part A
   BLOCKS-LAUNCH item stays blocking; `paidTicketingEnabled` flips only per CL-NPS-01
   + CL-NPS-09 ruling + built subaccount split.

### B. Dossier v1.3 (`docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md`)

- CL-STRAT-02: append **Q6–Q10** — Q6 what the objects should recite given
  facilitation + platform fee + no custody of buyer→organiser money **but** refund
  posture X; Q7 does payment-flavoured wording itself create licensing/holding-out
  exposure (Q-c); Q8 cost/mechanics of later amendment for the ajar doors
  (CL-STRAT-01 PSP, CL-STRAT-03 wallet thaw) given F2 and F8; Q9 statutory officers a
  single-member company must name, their exposure (Q-a), consent documents; Q10 SMC vs
  two-shareholder private ltd (Q-f).
- New matter **CL-IP-06 — "Trade mark: ZUKA word mark and logo"** in Part D
  (priority: ADVISORY with explicit start-now lead-time note): search-before-reserve,
  correct Nice classes (41/42 assumption to confirm), no rights from company name
  (F11), pipeline range (F15), interim unregistered-use exposure, file-now-in-founder-
  name + assignment mechanics (ties CL-STRAT-02 Q4).
- New subsection under "Read these first": **"Briefing order — ask these first"**
  (Tranche 1 = CL-STRAT-02 + CL-NPS-01 + CL-STRAT-01 + CL-IP-06 + CL-NPS-06
  (refund-posture update); Tranche 2 =
  CL-DPPA-01, CL-DPPA-02, CL-NPS-09, CL-TAX-01/02, CL-CONSUMER-05, CL-STRAT-06);
  retitle the existing non-compliant list "…once the entity is known."
- **CL-NPS-06 refresh** for refund posture X (and a pointer from CL-LDS-03): the
  "money never moves through ZUKA" description is stale as of 2026-07-26.
- Non-discharge sentence attached to the BLOCKS-LAUNCH definition in "How to use".
- Evidence-block cross-links in CL-NPS-01 and CL-STRAT-01: "brief jointly with
  CL-STRAT-02 Q6–Q10."
- Revision-history row v1.3.

### C. LDS register (`docs/legal/lds/LDS_REGISTER.md`) + oracle

- Append `CL-IP-06` to the LDS-I-11 row's `cl_matters`.
- Add the **prose gloss table** below the fenced block (guard parses only the fence):
  one-line title per row; LDS-C-01 = "incorporation act: MEMARTS, name reservation,
  statutory officer consents — body: the briefing pack"; LDS-C-02 = "founder IP
  assignment: code, brand assets, marks, domain".
- Set LDS-C-01 `body_path` → `docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md`
  **only if** `check_lds_register.sh` accepts a body on an ACT row; if the guard
  objects, the gloss-table pointer suffices (decided at build time, recorded in the
  session notes).
- Add `CL-IP-06` to `DOCUMENT_SHAPED_MATTERS.txt` **after** the register edit
  (coverage-oracle ordering).
- **Oracle:** `scripts/registry/check_lds_register.sh` green after each edit.

### D. Backlog (`docs/sessions/_BACKLOG.md`)

- Extend `lds-incorporate-contracting-entity-founder-gate`: prerequisite checklist
  (TM search first · nominee + alternate consents before reservation · 30-day clock ·
  BO 14-day duty) + the non-discharge sentence. Keep "Promote only when…" phrasing so
  the conditional-row detector fires.
- Extend `lds-engage-ugandan-counsel-clearance-gate`: Tranche-1-first briefing order;
  re-render dossier PDF from **v1.3**.
- New founder row: run the class 41/42 TM search before name reservation (conditional
  phrasing; founder-owned).

### E. Evidence extraction — **done during design** (2026-07-26)

poppler-utils installed; all seven official PDFs extracted and grepped; findings
folded into §2. Extracted text lives in the session scratchpad
(`scratchpad/legal-pdfs/`); the pack's annex carries the pinpoint quotes + URLs, so
nothing in the repo depends on the scratchpad surviving.

## 4. Build order & verification

**B → C → A → D** (dossier truth first; the pack cites the fixed dossier; backlog
last). Each step commits straight to main by explicit path (founder's commit
conventions; docs-only, no worktree needed unless a parallel session appears).
Verification: `check_lds_register.sh` green after C; dossier internal cross-refs
(Q-numbers, matter ids, tranche lists) grep-checked; pack contains zero proposed
clause text (grep for "objects clause:" style drafting is a manual review point);
every legal assertion in the pack carries a source or a `[[PLACEHOLDER]]`/counsel
question — never an invented conclusion (LDS_DRAFTING_STANDARD §1 discipline).

## 5. Out of scope

Skeleton MEMARTS or any proposed clause wording · any filing or registration · counsel
engagement itself · code/flag changes · wallet anything · committing source PDFs.

## 6. Risks / notes

- All "confirmed" facts are confirmed **as text read from official documents**, not as
  legal conclusions for ZUKA's facts; the pack's posture wrapper governs.
- The Companies Act consolidated text used is the laws.africa copy; section numbers
  should be spot-checked by counsel against the Gazette text (noted in the annex).
- Dossier v1.2 pre-condition: the register notes CL-LDS-01/02/03 "must be added to the
  dossier (v1.2)" — build step B verifies whether v1.2 landed; if not, v1.3 absorbs
  those three additions too (they already have assigned ids, so no renumbering).
