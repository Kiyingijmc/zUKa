# CL-STRAT-02 Counsel Briefing Pack + Repo Wiring — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the Tranche-1 counsel briefing pack for incorporation (CL-STRAT-02) and wire the verified incorporation facts into the dossier (v1.3), LDS register, and backlog.

**Architecture:** Docs-only. Dossier truth is fixed first (Tasks 1–4), then the register points at it (Task 5), then the pack cites the fixed dossier (Task 6), then the backlog (Task 7), then two read-only agent gates + remediation (Task 8) and a final oracle sweep (Task 9).

**Tech Stack:** Markdown · `scripts/registry/check_lds_register.sh` (the only machine oracle) · grep oracles · zuka-legal + zuka-reviewer agents.

**Spec:** `docs/superpowers/specs/2026-07-26-cl-strat-02-briefing-pack-design.md` (committed, `57c0dbd`). The spec's §2 table (F1–F15) and §2 questions (Q-a–Q-f) are transplanted verbatim into the pack — do not re-derive or reword facts.

## Global Constraints

- **Posture:** every artifact is ZUKA's own preparatory work product, **not legal advice**; the pack opens with the LDS posture wrapper *verbatim*: "ZUKA's own preparatory work product; not legal advice; no instrument in force until counsel clears it."
- **No proposed clause text anywhere** — the pack states constraints and questions; the advocate drafts. Oracle in Task 6 Step 4.
- **Every legal assertion carries a source (URL/statute pinpoint) or is phrased as a counsel question.** Never an invented conclusion (LDS_DRAFTING_STANDARD.md §1).
- **Locked terminology (CLAUDE.md §4):** Gathering not Event, Person not User (in ZUKA-voice text; quoted statute/official text is exempt). Trust state never appears at all here.
- **Commits:** straight to `main`, staged **by explicit path only**, **no AI co-author trailer** (founder convention). One commit per task.
- **`docs/sessions/_BACKLOG.md` mutates out-of-band** (parallel sessions): re-read the touched rows immediately before editing, and stage only that file.
- **Never edit inside the ZUKA ORCHESTRATION managed markers** in CLAUDE.md (not a target file anyway).
- **Oracle:** `bash scripts/registry/check_lds_register.sh` exits 0, printing `LDS-GUARD OK`. Run after every register/matters edit.
- Line numbers below were measured 2026-07-26 pre-edit; **locate by the quoted anchor text, not the number** — earlier tasks shift later lines.

---

### Task 1: Dossier — CL-STRAT-02 gains Q6–Q10; CL-NPS-01 + CL-STRAT-01 cross-links

**Files:**
- Modify: `docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` (CL-STRAT-02 block ≈ line 1306; CL-NPS-01 ≈ 502; CL-STRAT-01 ≈ 1280)

**Interfaces:**
- Produces: question ids `Q6`–`Q10` under CL-STRAT-02 (numbered `6.`–`10.` in its Question(s) list) — Task 6's pack §6 and Task 2's cross-references cite them.

- [ ] **Step 1: Append Q6–Q10 to CL-STRAT-02's "Question(s) for counsel" list** — after existing question `5.` ("Are there any foreign-investment, licensing or sector-registration requirements…"), insert exactly:

```markdown
  6. **Objects clause.** Given ZUKA's model — event discovery, ticketing facilitation, a
     platform fee on paid tickets, no custody of buyer→organiser funds (ADR-026 Alt-A) —
     **but** refund posture X (locked 2026-07-26: ZUKA fronts buyer refunds from its own
     funds and recovers from the organiser), what should the memorandum's objects recite —
     or should objects be omitted entirely, as s.7(1)(c) Companies Act 2012 permits — so the
     public record neither contradicts the non-aggregator posture nor misdescribes the
     refund-fronting activity?
  7. **Holding-out.** Does reciting payment-flavoured objects ("payment services", "money
     transfer", "e-wallet", "financial services") — or selecting a payment-adjacent ISIC
     activity on OBRS — itself create licensing, holding-out, or regulatory-classification
     exposure under the NPS Act 2020, absent licensable conduct? (We found no published
     BoU/FIA doctrine either way; the licensing trigger in the Act is conduct.)
  8. **Cost of narrowing.** If objects are stated narrowly or omitted, what are the
     mechanics, cost and timeline of later alteration by special resolution under s.10 —
     whose permitted grounds are enumerated — should ZUKA ever pursue CL-STRAT-01 (PSP
     licence) or CL-STRAT-03 (wallet thaw)? Note the BoU NPS FAQ requires a licence
     applicant's objects to include delivery of payment services.
  9. **Statutory officers (single-member company).** Confirm the nominee-director +
     alternate-nominee-director requirements (SMC Form 1, Reg. 6, SI 72/2016 — consent
     wording is "in case of death of the single member"), who is disqualified (not the
     member, not the secretary), what consent/disclosure documents each signs, and whether a
     nominee or alternate is an "officer" for any default-fine purpose (e.g. the
     beneficial-ownership daily default fine) while the single member is alive.
  10. **Entity form.** Single-member company vs private company with two shareholders —
     given (i) the BoU NPS FAQ's requirement that licence applicants be limited liability
     companies with a minimum of two shareholders, (ii) the mandatory public "SMC LTD" name
     suffix, (iii) the re-registration path both ways in the Companies Regulations 2023
     (regs 18–19, Form 9) — which form should ZUKA open with, and what does each cost the
     founder in control, complexity and later conversion?
```

- [ ] **Step 2: Add the joint-briefing cross-link to CL-NPS-01** — in the CL-NPS-01 block (anchor: `### CL-NPS-01`), append to its **Evidence** line (or as a final line of the block before the ruling template):

```markdown
- **Brief jointly with:** CL-STRAT-02 Q6–Q10 and CL-STRAT-01 — the entity's stated objects
  and the PSP-licensing question are the same conversation (Tranche 1, see "Briefing order").
```

- [ ] **Step 3: Add the same cross-link to CL-STRAT-01** (anchor: `### CL-STRAT-01`), same wording but pointing at "CL-STRAT-02 Q6–Q10 and CL-NPS-01".

- [ ] **Step 4: Verify**

Run: `grep -c "Brief jointly with" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` → expected `2`; `grep -n "10. \*\*Entity form" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` → 1 hit inside CL-STRAT-02.

- [ ] **Step 5: Commit**

```bash
git add docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md
git commit -m "dossier(v1.3-wip): CL-STRAT-02 Q6-Q10 (objects, holding-out, narrowing cost, officers, entity form) + Tranche-1 cross-links"
```

---

### Task 2: Dossier — new matter CL-IP-06 (trade mark) + executive-table row + counts

**Files:**
- Modify: `docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` (Part D ends after CL-IP-05 block ≈ 941–966, before `# PART E` ≈ 967; executive table CL-IP-05 row ≈ 124; "All 56 matters" ≈ 84)

**Interfaces:**
- Produces: matter id `CL-IP-06` — Task 5 appends it to the register (LDS-I-11 row) and to `DOCUMENT_SHAPED_MATTERS.txt`; Task 6's pack cites it; Task 7's new backlog row names it.

- [ ] **Step 1: Insert the CL-IP-06 matter block** at the end of Part D (immediately before the `# PART E` heading), matching the dossier's existing block format:

```markdown
### CL-IP-06 — Trade mark: the ZUKA word mark and logo
- **Part:** D Content & IP
- **Priority:** ADVISORY — but **start now**: the external pipeline is the longest in this
  dossier (sources conflict: 70–90 days unopposed vs 9–18 months; opposition window alone
  is 60 days from Gazette advertisement), and public use of the brand is already accruing
  (23-file brand asset system in `assets/brand/`; `zukaapp.com` registered 2026-07-25).
- **Question(s) for counsel:**
  1. Run (or direct) a URSB availability/conflict search for the ZUKA word mark and logo
     before the company-name reservation is filed — a conflicting registered mark can
     ground a petition against the company name itself. Search is UGX 25,000 via URSB IP
     Online (`iponline.ursb.go.ug`).
  2. Are Nice classes 41 (entertainment/events) and 42 (software/SaaS) the right classes
     for an events-discovery + ticketing platform, and is multi-class filing available or
     is it one application per class?
  3. Confirm that URSB company-name reservation/registration confers **no** trade-mark
     rights (Trademarks Act 2010 ss.34–35 — no infringement action for unregistered marks;
     passing-off preserved), and what interim exposure unregistered use carries.
  4. Should the applications be filed now in the founder's name pre-incorporation, and what
     assignment mechanics move them into the company later (ties CL-STRAT-02 Q4)?
  5. Confirm fees and pipeline: national-applicant fees per the URSB First Schedule
     (search 25,000 · application 50,000/class · advertisement 100,000 · certificate
     100,000 ≈ UGX 275,000/class before agent fees) and the realistic filing-to-certificate
     duration.
- **ZUKA's current position:** No trade-mark search or filing exists anywhere in the repo;
  the mark is in public use (brand assets, domain). The company-name step of incorporation
  is the *wrong* instrument for brand protection and must not be mistaken for it.
- **Why it matters:** If ZUKA is already taken in classes 41/42, the founder should learn
  that before the app ships and while the company name is still changeable.
- **Evidence:** `assets/brand/` (23 files) · `zukaapp.com` registration (2026-07-25) ·
  URSB IP fee schedule (`ursb.go.ug/intellectual-property-fees/`) · Trademarks Act 2010.

Verify with qualified Ugandan legal counsel before proceeding.

---

> **COUNSEL RULING** — _to be completed by counsel_
>
> - **Ruling:**
> - **Required action:**
> - **Deadline / trigger:**
> - **Advocate:**
> - **Date:**
```

- [ ] **Step 2: Add the executive-table row** — after the `| CL-IP-05 |` row:

```markdown
| CL-IP-06 | Trade mark: ZUKA word mark and logo | D | ADVISORY (start now — longest external lead time) | brand protection; company-name choice |
```

- [ ] **Step 3: Update matter counts** — change `All 56 matters (Parts A–H)` to `All 57 matters (Parts A–H)` (anchor ≈ line 84). Run `grep -n "56 matters" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` and fix every remaining hit except inside the revision-history rows (history rows describe past versions and stay as written).

- [ ] **Step 4: Verify**

Run: `grep -c "CL-IP-06" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` → expected ≥ 2 (table row + block); `grep -n "56 matters" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` → hits only in "## Revision history".

- [ ] **Step 5: Commit**

```bash
git add docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md
git commit -m "dossier(v1.3-wip): new matter CL-IP-06 (ZUKA trade mark, classes 41/42, search-before-reservation); 56->57"
```

---

### Task 3: Dossier — CL-NPS-06 refund-posture-X refresh + CL-LDS-03 pointer

**Files:**
- Modify: `docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` (CL-NPS-06 block ≈ 621–631; CL-LDS-03 block ≈ 1470–1480)

**Interfaces:**
- Consumes: refund posture X as recorded in `docs/superpowers/specs/2026-07-26-zuka-refund-engine-design.md` (decision locked 2026-07-26). Read its posture lines (≈ 4, 229–234) before writing, and quote it faithfully.
- Produces: an "Update (2026-07-26)" paragraph in CL-NPS-06 that Task 6's pack §3 cites.

- [ ] **Step 1: Read the refund spec's posture decision** (`docs/superpowers/specs/2026-07-26-zuka-refund-engine-design.md`, the decision-X and money-posture-flag passages) so the wording below is checked against the source, not from memory.

- [ ] **Step 2: Append a dated update paragraph to CL-NPS-06**, after its existing content and before its `Verify with qualified Ugandan legal counsel` line (do not delete or rewrite the original text — corrections append):

```markdown
- **Update (2026-07-26) — refund posture X supersedes the description above.** The refund
  engine design (spec `2026-07-26-zuka-refund-engine-design.md`) locked posture decision
  **X: "ZUKA fronts, then recovers"** — ZUKA advances the buyer's refund from its own funds
  and recovers from the organiser, carrying a receivable in the interim. Any statement in
  this matter that refund money "never moves through ZUKA" is stale as of that date. New
  question for counsel: is fronting-then-recovering defensible as short-term credit ZUKA
  extends to the organiser (not custody/aggregation under the NPS Act 2020), and does it
  change the answer to any question above? Brief together with CL-STRAT-02 Q6.
```

- [ ] **Step 3: Add a one-line pointer to CL-LDS-03** (chargeback/dispute matter), at the end of its Question(s) or position section:

```markdown
- **See also:** CL-NPS-06 Update (2026-07-26) — refund posture X ("ZUKA fronts, then
  recovers") predates any chargeback policy and constrains its loss-allocation answers.
```

- [ ] **Step 4: Verify**

Run: `grep -c "fronts, then recovers" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` → expected `2`.

- [ ] **Step 5: Commit**

```bash
git add docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md
git commit -m "dossier(v1.3-wip): CL-NPS-06 refreshed for refund posture X (fronts-then-recovers); CL-LDS-03 pointer"
```

---

### Task 4: Dossier — briefing order, non-discharge rule, v1.3 header + revision row

**Files:**
- Modify: `docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` (header line 3; "## Read these first" ≈ 68–80; BLOCKS-LAUNCH definition in the exec-table intro ≈ 84–86; "## Revision history" ≈ 1524)

**Interfaces:**
- Produces: the section heading `Briefing order — ask these first` and the Tranche-1/Tranche-2 lists — Task 6's pack §1 and Task 7's backlog edit cite them verbatim.

- [ ] **Step 1: Insert the briefing-order subsection** inside "## Read these first", after the two numbered facts and **before** the "Matters where ZUKA's built behaviour may ALREADY be non-compliant" paragraph:

```markdown
**Briefing order — ask these first.** Brief and obtain rulings in this order; Tranche 1 is
one conversation, and its rulings change what Tranche 2 must be asked:

- **Tranche 1 (entity, objects, money posture, marks):** CL-STRAT-02 (incl. Q6–Q10) ·
  CL-NPS-01 · CL-STRAT-01 · CL-IP-06. Delivered as the CL-STRAT-02 briefing pack
  (`docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md`).
- **Tranche 2 (unlocked by Tranche 1):** CL-DPPA-01 · CL-DPPA-02 · CL-NPS-09 · CL-TAX-01 ·
  CL-TAX-02 · CL-CONSUMER-05 · CL-STRAT-06 — then the remainder of this dossier.
```

- [ ] **Step 2: Retitle the non-compliant list** — change the line beginning `**Matters where ZUKA's built behaviour may ALREADY be non-compliant` to end `— counsel should read these first **once the entity is known**:` (preserving the matter list beneath it).

- [ ] **Step 3: Append the non-discharge sentence** to the executive-table intro paragraph (the one defining BLOCKS-LAUNCH, anchor "BLOCKS-LAUNCH items are the founder's triage"):

```markdown
Completing incorporation discharges **CL-STRAT-02 only**: it downgrades no other matter's
priority, unblocks no Part A item, and does not change the paid-ticketing gate —
`paidTicketingEnabled` flips only on a written CL-NPS-01 + CL-NPS-09 ruling plus a built
organiser subaccount split (ADR-026).
```

- [ ] **Step 4: Bump the header** — line 3 becomes:

```markdown
**Version:** v1.3  ·  **Date:** 2026-07-26  ·  **Jurisdiction:** Uganda (primary)
```

Leave the v1.2 changelog note in place; add above it (or as a sibling note) the v1.3 changelog line:

```markdown
> **v1.3 changelog.** Incorporation tranche: CL-STRAT-02 gains Q6–Q10 (objects clause,
> holding-out, narrowing cost, statutory officers, entity form); new matter **CL-IP-06**
> (ZUKA trade mark — search before name reservation); CL-NPS-06 refreshed for refund
> posture X; briefing-order tranches added; non-discharge rule added. Matter count
> **56 → 57**. Facts verified against extracted official texts (Companies Act 2012,
> Companies Regulations 2023, SMC Form 1, URSB model SMC articles, URSB TM First
> Schedule, BoU NPS FAQ, OBRS FAQ) — see the briefing pack's annex for pinpoints.
```

- [ ] **Step 5: Add the revision-history row** after the v1.2 row:

```markdown
| v1.3 | 2026-07-26 | Incorporation tranche: CL-STRAT-02 Q6–Q10; new CL-IP-06 (trade mark); CL-NPS-06 refund-posture-X update; CL-LDS-03 pointer; briefing-order tranches; non-discharge rule. Matter count **56 → 57**. |
```

- [ ] **Step 6: Verify**

Run: `grep -n "v1.3" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` → header, changelog, revision row all present; `grep -c "Tranche 1" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md` → ≥ 1.

- [ ] **Step 7: Commit**

```bash
git add docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md
git commit -m "dossier(v1.3): briefing-order tranches, non-discharge rule, version bump + revision history"
```

---

### Task 5: LDS register — CL-IP-06 back-reference, prose gloss table, LDS-C-01 body_path, matters oracle

**Files:**
- Modify: `docs/legal/lds/LDS_REGISTER.md` (LDS-I-11 row, line 67; LDS-C-01 row, line 74; below the fenced block, after line 82)
- Modify: `docs/legal/lds/DOCUMENT_SHAPED_MATTERS.txt` (append one line — **only after** the register edit, or invariant 8 fails)

**Interfaces:**
- Consumes: `CL-IP-06` (Task 2) · pack path `docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md` (created in Task 6 — the guard does **not** check body existence on non-CLEARED rows, so ordering is safe; verified against `check_lds_register.sh` invariants 5/7).
- Produces: gloss-table row titles; the LDS-C-01 `body_path`.

- [ ] **Step 1: Edit the LDS-I-11 row** — append `,CL-IP-06` to its `cl_matters`:

```
LDS-I-11 | internal | ACT       | -                                   | DRAFT | false | CL-DPPA-01,CL-COMMS-01,CL-TAX-01,CL-TAX-02,CL-IP-06 | -
```

- [ ] **Step 2: Edit the LDS-C-01 row** — set its `body_path`:

```
LDS-C-01 | corporate | ACT      | -                                   | DRAFT | false | CL-STRAT-02,CL-STRAT-01 | docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md
```

- [ ] **Step 3: Run the guard**

Run: `bash scripts/registry/check_lds_register.sh`
Expected: exit 0, `LDS-GUARD OK: <N> rows; all invariants hold.` (whatever N the guard prints — the invariant is exit 0, not the count)

- [ ] **Step 4: Add the prose gloss table** below the fenced block's closing ``` ``` `` (the guard parses only the fence — the table is guard-invisible). Insert under a new heading:

```markdown
## Instrument gloss (reading aid — the fenced block above is the machine truth)

| lds_id | What it is |
|---|---|
| LDS-P-01 | Terms of Service |
| LDS-P-02 | Privacy Notice |
| LDS-P-06 | Sign-up consent + age copy |
| LDS-P-0S | Plain summary (EN + Luganda) shown at sign-up |
| LDS-P-03 | Refund & cancellation terms (standalone) |
| LDS-P-04 | Ticket terms (role decided by counsel — see drafting standard §2) |
| LDS-P-07 | Cookie/SDK tracking notice |
| LDS-P-08 | SMS terms incl. STOP/HELP |
| LDS-P-09 | Fee disclosure |
| LDS-P-10 | Notice-and-takedown + repeat-infringer policy |
| LDS-P-11 | Attendee image-rights clause + door signage copy |
| LDS-O-01 | Organiser terms |
| LDS-O-02 | Organiser payout/settlement terms |
| LDS-O-03 | Organiser cancellation/refund obligations |
| LDS-V-01 | Vendor onboarding terms |
| LDS-V-02 | Vendor per-event terms |
| LDS-V-03 | Vendor credential-fee terms |
| LDS-V-04 | Vendor settlement / anti-dodge terms |
| LDS-V-05 | Vendor fingerprint (VS-1) data-subject notice |
| LDS-V-06 | Vendor fingerprint removal route |
| LDS-N-01 | Venue listing terms + verified-badge disclaimer |
| LDS-R-01 | Scanner-operator undertaking |
| LDS-D-00 | ZUKA controller-side DPA / processing-instructions addendum |
| LDS-D-09 | Organiser data roles & sharing arrangement |
| LDS-I-0A | DPPA ops annex (ROPA · retention · breach runbook) |
| LDS-I-04 | DPIA/PIA templates |
| LDS-I-07 | EFRIS receipt template |
| LDS-I-08 | Law-enforcement / legal-process response procedure |
| LDS-I-09 | AML/CFT & suspicious-activity posture |
| LDS-I-10 | Information Security Policy |
| LDS-I-11 | Registrations & licences register (PDPO · UCC sender ID · URA TIN/VAT/EFRIS · URSB · **trade mark**) |
| LDS-I-12 | Insurance register |
| LDS-I-13 | Wind-down / data-exit plan |
| LDS-M-01 | Chargeback / payment-dispute policy |
| LDS-E-01 | Employee/contractor agreement + IP assignment + NDA |
| LDS-C-01 | **Incorporation act**: MEMARTS, name reservation, statutory-officer consents — body: the CL-STRAT-02 briefing pack |
| LDS-C-02 | **Founder IP assignment**: code, brand assets, marks, domain → the company |
| LDS-X-01…05 | Dormant/reserved: wallet · secondary marketplace · streaming IP · B2B data export · regional expansion |

Titles derive from the LDS design spec (`docs/superpowers/specs/2026-07-24-legal-document-system-design.md` §7–§8); if a title and that spec ever disagree, the spec wins and this table is corrected.
```

- [ ] **Step 5: Append to `DOCUMENT_SHAPED_MATTERS.txt`** the single line `CL-IP-06` (matching the file's one-id-per-line format).

- [ ] **Step 6: Run the guard again**

Run: `bash scripts/registry/check_lds_register.sh`
Expected: exit 0, `LDS-GUARD OK` — coverage invariant 8 now proves CL-IP-06 has an instrument (LDS-I-11).

- [ ] **Step 7: Commit**

```bash
git add docs/legal/lds/LDS_REGISTER.md docs/legal/lds/DOCUMENT_SHAPED_MATTERS.txt
git commit -m "lds(register): CL-IP-06 under LDS-I-11, instrument gloss table, LDS-C-01 body -> CL-STRAT-02 briefing pack"
```

---

### Task 6: The briefing pack — `docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md`

**Files:**
- Create: `docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md`

**Interfaces:**
- Consumes: dossier v1.3 ids (CL-STRAT-02 Q6–Q10, CL-IP-06, CL-NPS-06 update — Tasks 1–4) · spec §2 F1–F15 table and Q-a–Q-f (transplant **verbatim** from `docs/superpowers/specs/2026-07-26-cl-strat-02-briefing-pack-design.md`).
- Produces: the file LDS-C-01's `body_path` already points at (Task 5).

- [ ] **Step 1: Write the pack** with exactly these seven sections (structure below is normative; F-table and Q-a–Q-f are copied from the spec, not rewritten):

```markdown
# CL-STRAT-02 Counsel Briefing Pack — Entity, Objects, Money Posture, Marks (Tranche 1)

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

**Version:** 1.0 · **Date:** 2026-07-26 · **Dossier:** v1.3 · **LDS row:** LDS-C-01

## 1. Scope — one conversation

This pack briefs **Tranche 1** of the Counsel Clearance Dossier (v1.3, "Briefing order"):
**CL-STRAT-02** (corporate form, contracting entity, founder liability — including its new
Q6–Q10) · **CL-NPS-01** (does the organiser-direct subaccount split avoid PSP licensing?) ·
**CL-STRAT-01** (does ZUKA ever pursue a PSP/aggregator licence?) · **CL-IP-06** (the ZUKA
trade mark). These four are one conversation: the entity's form, its stated objects, the
payment-licensing perimeter and the brand's registrability answer each other. Rulings here
change what Tranche 2 (CL-DPPA-01 · CL-DPPA-02 · CL-NPS-09 · CL-TAX-01/02 ·
CL-CONSUMER-05 · CL-STRAT-06) must be asked.

## 2. Entity form — the decision we need first
[Decision table: SMC vs two-shareholder private ltd, rows = the F6/F7/F8 facts, the
"SMC LTD" suffix, conversion path/cost, founder control. Close with ZUKA's leaning —
"the verified facts make the two-shareholder form worth serious weighing despite the
solo-founder identity" — and the explicit reservation that this is counsel's + the
founder's decision, per dossier Q10.]

## 3. Objects — constraints, not drafting
[What ZUKA does today (event discovery; ticketing facilitation; platform fee; refund
posture X per CL-NPS-06 Update 2026-07-26). What any objects wording must stay consistent
with: ADR-026 Alt-A (no custody of buyer→organiser funds), SOUL red line 4 / CLAUDE.md §5
(not a payment aggregator; wallet frozen). The legal degrees of freedom: objects optional
(F1), external ultra vires defanged (F3), later alteration costed (F2), licence-enabler
consideration (F9), OBRS ISIC pick as de-facto objects (annex). Then the questions —
dossier Q6, Q7, Q8 restated verbatim. NO proposed clause text.]

## 4. Verified-facts annex
[The spec §2 table F1–F15 verbatim, including status column and the correction notes, plus
source URLs and the caveat: "confirmed" = read verbatim in the official text, not legally
settled for ZUKA's facts; Companies Act pinpoints are from the laws.africa consolidated
copy — spot-check against the Gazette text.]

## 5. Founder sequencing checklist (pre- and post-ruling)
1. TM classes 41/42 search — URSB IP Online, UGX 25,000 — **before** name reservation (F11).
2. Identify nominee director + alternate; obtain written consents (Form 1 fields: name,
   physical address, sex, occupation, age) — **before** filing reservation (30-day clock,
   extendable to 60 for special reasons, F4).
3. Reserve name (UGX 35,000). Note "SMC LTD" suffix if the SMC route is chosen.
4. Incorporate on OBRS (UGX 105,000 at ≤ 5M capital; ≈ 2–5 working days, F13).
5. Beneficial-owner register + registrar notice within 14 days (F14).
6. Re-papering chain in the company's name: PDPO registration → URA TIN/VAT/EFRIS →
   Flutterwave merchant account → UCC sender ID.

## 6. Questions for counsel
[Q-a–Q-f from the spec verbatim, then a pointer: Q6–Q10 in full under CL-STRAT-02 in the
dossier v1.3.]

## 7. What this does NOT change
Completing incorporation discharges CL-STRAT-02 only. Every Part A BLOCKS-LAUNCH matter
stays blocking. `paidTicketingEnabled` remains `const false` and flips only on a written
CL-NPS-01 + CL-NPS-09 ruling plus a built organiser subaccount split (ADR-026). The
wallet stays frozen. The certificate of incorporation is not clearance.
```

The bracketed passages are section briefs for the executor — expand each into full prose **using only** facts F1–F15, the dossier v1.3 text, and the named ZUKA sources; do not import new legal claims. Where §3/§4 say "verbatim", copy from the committed spec/dossier.

- [ ] **Step 2: Posture-wrapper oracle**

Run: `head -5 docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md | grep -c "not legal advice"` → expected `1`.

- [ ] **Step 3: Terminology oracle** (ZUKA-voice text; quoted statute text exempt — inspect hits)

Run: `grep -nE '\b(Users?)\b' docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md` → expected no hits in ZUKA-voice prose; `grep -n "Trust" docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md` → expected 0 hits.

- [ ] **Step 4: No-drafting oracle** — the pack must contain zero proposed clause language

Run: `grep -niE '"to (carry on|provide|engage in)|objects? shall be|hereby' docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md` → expected 0 hits (the s.7 "may also state the objects" statutory quote is fine; anything shaped like clause drafting is a defect).

- [ ] **Step 5: Cross-ref oracle**

Run: `for id in CL-STRAT-02 CL-NPS-01 CL-STRAT-01 CL-IP-06 CL-NPS-09 CL-STRAT-03; do grep -q "$id" docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md && grep -q "### $id" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md || echo "MISSING $id"; done` → expected: no output.

- [ ] **Step 6: Commit**

```bash
git add docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md
git commit -m "legal(briefing): CL-STRAT-02 Tranche-1 counsel briefing pack (entity form, objects constraints, verified facts F1-F15, sequencing)"
```

---

### Task 7: Backlog wiring

**Files:**
- Modify: `docs/sessions/_BACKLOG.md` (rows `lds-incorporate-contracting-entity-founder-gate` ≈ 118 and `lds-engage-ugandan-counsel-clearance-gate` ≈ 119; one new row). **Re-read the rows immediately before editing** — this file mutates out-of-band. Row grammar: `| slug | track | status | source | needs | unblocks | added | desc |`.

**Interfaces:**
- Consumes: pack path, dossier v1.3, CL-IP-06 (all committed by now).

- [ ] **Step 1: Extend the incorporate row's desc** (keep slug, track, status, and its "Promote only when…" tail so the conditional detector still fires). New desc:

```
lds incorporate contracting entity (founder gate): incorporate ZUKA's legal entity — CL-STRAT-02. Brief counsel with docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md (Tranche 1). Prerequisites before reserving the name: (i) run the CL-IP-06 class 41/42 trade-mark search; (ii) confirm with counsel the nominee-director + alternate requirements (SMC Form 1) and who is disqualified; (iii) obtain both written consents — the reservation clock is 30 days (max 60). Entity-form question (SMC vs two-shareholder ltd, dossier Q10) is decided in the same brief. Gates the URSB→PDPO→URA(TIN/VAT/EFRIS)→Flutterwave→UCC chain; any user acceptance collected before incorporation binds Kiyingi James personally and may need re-papering. Incorporation closes CL-STRAT-02 ONLY — no Part A item unblocks and paidTicketingEnabled stays const false pending CL-NPS-01+CL-NPS-09 rulings + built subaccount split. Promote only when the founder starts incorporation.
```

- [ ] **Step 2: Extend the counsel-engagement row's desc** — replace `Re-render ZUKA_COUNSEL_CLEARANCE_DOSSIER.pdf from the v1.2 markdown before sending.` with `Brief Tranche 1 FIRST (CL-STRAT-02 Q6–Q10 · CL-NPS-01 · CL-STRAT-01 · CL-IP-06 — the briefing pack), then Tranche 2. Re-render ZUKA_COUNSEL_CLEARANCE_DOSSIER.pdf from the v1.3 markdown before sending.` (rest of the desc unchanged).

- [ ] **Step 3: Add the trade-mark search row** (founder-owned, conditional phrasing; `added` = today):

```
| lds-trademark-search-classes-41-42-founder-gate | F | inbox | founder |  | lds-incorporate-contracting-entity-founder-gate | 2026-07-26 | lds trademark search classes 41/42 (founder gate): run the URSB IP Online availability/conflict search for the ZUKA word mark + logo in Nice classes 41 and 42 (UGX 25,000) — CL-IP-06. Do this BEFORE the company-name reservation: a conflicting registered mark can ground a petition against the company name, and company-name registration confers no mark rights (Trademarks Act 2010 ss.34–35). If clear, ask counsel whether to file now in the founder's name with assignment to the company later (dossier CL-IP-06 Q4). Promote only when the founder runs the search. |
```

Also set the incorporate row's `needs` field to `lds-trademark-search-classes-41-42-founder-gate` so the dependency is structural, not just prose.

- [ ] **Step 4: Verify**

Run: `grep -c "CL-IP-06" docs/sessions/_BACKLOG.md` → expected `2`; `awk -F'|' '$2 ~ /lds-trademark-search/ {print NF}' docs/sessions/_BACKLOG.md` → expected `10` (8 fields + 2 outer pipes).

- [ ] **Step 5: Commit**

```bash
git add docs/sessions/_BACKLOG.md
git commit -m "backlog(lds): incorporation prerequisites + tranche order + trademark-search founder gate (CL-IP-06)"
```

---

### Task 8: Agent gates — zuka-reviewer + zuka-legal, then remediate

**Files:**
- Possibly modify: any file from Tasks 1–7, per findings.

- [ ] **Step 1: Dispatch zuka-reviewer** (read-only) — prompt: "Review commits from `57c0dbd..HEAD` (dossier v1.3, LDS register, briefing pack, backlog) for: (1) conformance with LDS_DRAFTING_STANDARD.md §1–§2 (posture wrapper, no unruled legal conclusion baked into names or assertions, [CL-xxx] traceability); (2) locked-terminology drift (CLAUDE.md §4); (3) contradiction with ADR-026, SOUL red line 4, or the refund-engine spec's posture X; (4) internal cross-reference integrity (Q6–Q10, CL-IP-06, tranche lists, matter count 57). Flag only; do not fix."

- [ ] **Step 2: Dispatch zuka-legal** (read-only) — prompt: "Audit `docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md` against dossier v1.3: (1) every legal assertion carries a source or is phrased as a counsel question; (2) no proposed clause/drafting language anywhere; (3) the F1–F15 annex matches the spec §2 table; (4) the six counsel questions Q-a–Q-f and dossier Q6–Q10 are consistent and non-duplicative; (5) nothing states a conclusion counsel has not reached. Rank findings; do not fix."

- [ ] **Step 3: Remediate** every finding both agents agree is real (apply the LDS standard's rule when in doubt: replace any conclusion with a question). Re-run the Task 6 oracles after edits.

- [ ] **Step 4: Commit**

```bash
git add -A docs/legal docs/sessions/_BACKLOG.md
git commit -m "legal(briefing): remediate zuka-reviewer + zuka-legal gate findings"
```

(Skip the commit if both gates return zero findings — note that in the session log instead.)

---

### Task 9: Final oracle sweep

- [ ] **Step 1: Guard green**

Run: `bash scripts/registry/check_lds_register.sh` → exit 0, `LDS-GUARD OK`.

- [ ] **Step 2: Full cross-ref sweep**

Run:
```bash
grep -c "CL-IP-06" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md docs/legal/lds/LDS_REGISTER.md docs/legal/lds/DOCUMENT_SHAPED_MATTERS.txt docs/legal/briefing/CL_STRAT_02_BRIEFING_PACK.md docs/sessions/_BACKLOG.md
grep -n "v1.2 markdown" docs/sessions/_BACKLOG.md   # expected: no hits
grep -n "56 matters" docs/legal/ZUKA_COUNSEL_CLEARANCE_DOSSIER.md   # expected: revision-history rows only
```
Expected: every file ≥ 1 CL-IP-06 hit; the two negative checks clean.

- [ ] **Step 3: Working tree clean**

Run: `git status --short docs/legal docs/sessions/_BACKLOG.md` → only pre-existing unrelated modifications (e.g. `.gitignore`, design living doc) remain; nothing of ours unstaged.

- [ ] **Step 4: Report** — summarize to the founder: commits list, guard output, gate findings + dispositions, and the two founder actions now wired (TM search gate · incorporation gate with prerequisites).
