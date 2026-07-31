# LDS Generation Merge Plan — 2026-07-31

> **POSTURE:** ZUKA's own preparatory work product; **not legal advice**; no instrument
> is in force until a qualified Ugandan advocate clears it.

Two generations of the seven NOW-tranche instruments exist:

- **OLD** = `docs/legal/lds/bodies/` (2026-07-28, untracked, 18-field spec §5.1
  frontmatter, minted-token placeholder vocabulary, standard §5 skeleton).
- **NEW** = `docs/legal/lds/instruments/{person,internal}/` (2026-07-31, register
  `body_path` points here, thinner 8–9-field frontmatter, better plain language,
  `[[PLACEHOLDER]]` open-position markers, but fills several placeholders with
  unruled numbers and asserts positions counsel has not reached).

Four parallel zuka-legal audits (this date) compared every pair against
`LDS_DRAFTING_STANDARD.md`, `LDS_ACCEPTANCE_MODEL.md`, the design spec §5.1
frontmatter schema, and the shipped code. Verdicts below. **Merged output lands at
the `instruments/<audience>/` paths** (register rows then need no path edit);
`bodies/` is archived after the merge (LDS-C-04 excepted — see §4).

---

## 1. Per-instrument verdicts

| Instrument | BASE | One-line rationale |
|---|---|---|
| LDS-P-01 Terms of Service | **NEW** | NEW carries ~6 clause blocks OLD lacks (content licence, acceptable-use list, scanner-fault position, cancellation mechanics, complaints, PDPO route) and fail-closed placeholder markers; porting 10 clauses in is cheaper than porting 6 sections out. |
| LDS-P-0S Plain Summary | **NEW** | NEW's translation brief (register, glossary, 5 must-survive meanings, back-translation requirement) is the best artefact in either tranche; its refusal to ship machine Luganda is the correct fail-closed posture. |
| LDS-P-02 Privacy Notice | **OLD** | OLD is schema-complete, code-accurate on what sign-up collects, and candid (wrong-domain remediation notice, no-DPA state). NEW's defects are assertive: adequacy claim it contradicts, "30 days" filling an OWED item, organiser obligations no instrument backs. |
| LDS-P-06 Sign-up Consent + Age | **OLD** | OLD is the only version that is an instrument (full §5 skeleton, governing law + non-waiver, severity-graded OPEN blocks). NEW is an excellent build spec — take its refusal path, placement diagram, findings table. |
| LDS-P-10 Notice-and-Takedown | **OLD** | OLD conforms to skeleton, minted tokens, ADR citations, register duty. NEW hard-codes a strike ladder and windows the standard says must not be guessed — but its 6-category report taxonomy fixes OLD's harassment/impersonation routing dead end. |
| LDS-I-08 Legal-Process Response | **OLD** (decisively) | OLD has the A–G triage table, the §11.2 "what ZUKA actually holds" map, the 20-field register schema, child-safety section, bright lines. NEW is a good summary of a document it does not contain; two of its flat assertions are dangerous. |
| LDS-I-0A DPPA Ops Annex | **OLD** (decisively) | OLD alone carries the 22 `[[RETENTION_*]]` placeholders the standard §6 enumerates, the real-schema ROPA (P-01…P-23), detection table, SEV model, 18-field incident register, drill cadence. NEW's Part 2 marks founder-decided periods "Settled" with no provenance. |

Score: OLD base ×5, NEW base ×2. **Neither generation may be adopted wholesale.**

## 2. Graft lists (port INTO the base)

Full detail lives in the audit transcripts; this is the execution checklist.

### LDS-P-01 (base NEW ← graft OLD)
1. Full 18-field frontmatter block (status, trigger, contingent_on `[CL-CONSUMER-05, CL-STRAT-02]`, counterparty_role, jurisdiction, language, **surface**, **acceptance_type: click-wrap**, supersedes, **hash**) — keep NEW's `scope_note`.
2. `cl_matters` = union of handles actually cited (add CL-DPPA-05, CL-CONSUMER-01, CL-STRAT-05, CL-DPPA-01; cite CL-DPPA-02 at §10 or drop it); mirror into register row.
3. OLD §9 **Trust information** clause, whole (SOUL red line — NEW ToS has zero trust coverage).
4. OLD §5 descriptive what-ZUKA-provides/does-not paragraphs → head of NEW §12, replacing the bare exculpation.
5. OLD §5 offline/SMS staleness disclaimer → NEW §12.
6. OLD §11 **Money** wholesale (integer minor units, `[[VAT_STATUS]]`, `[[REFUND_WINDOW]]`, three named forthcoming instruments, "nothing here creates a charge").
7. OLD §4 "ZUKA does not verify age" disclaimer `[CL-DPPA-14]` — alongside, not replacing, NEW's 18+ line.
8. OLD §1 free-version/paid-off scoping into body (not just scope_note).
9. OLD §12 retention pointer; OLD §14 MAJOR/MINOR/PATCH ladder; OLD §15 preserve-and-freeze posture; OLD §16 language clause; closing verify-counsel line.
10. Fixes: resolve Privacy-Notice-contractual contradiction (see §3.4); convert NEW §2 organiser carve-out + §12 liability sentences into `[[PLACEHOLDER]]`-marked proposals under `[CL-CONSUMER-05]`; rename `[[ABUSE_CONTACT]]`→`[[TAKEDOWN_CONTACT]]` or amend standard §6; fix §8 "clause 13"→14; flag §9 photography with an OPEN block; reword the three unbuilt promises (ticket release, SMS cancel notice, confirm-to-door + incident record) and the offline claim; split "Ending the agreement" out of §12.

### LDS-P-0S (base NEW ← graft OLD)
1. Full frontmatter (surface, acceptance_type: notice-only, hash: null-with-comment, language `[en, lg]` **kept alongside** NEW's `governing_text`/`translations`/`translation_status: PENDING-HUMAN`).
2. English block merge: full data list (name/display name, email, phone-where-given **plus** check-in record) · "We never show anyone a score for you." · `[[DPO_CONTACT]]` contact route · "Settings → Legal" · transfer named as "outside Uganda, in the United Kingdom" · decide the 30-day sentence vs `[[RIGHTS_RESPONSE_DEADLINE]]` (must match P-02) · re-check ~150-word budget · decide Gathering (ADR-011) vs "what's happening in your city" deliberately.
3. OLD "Notes on this instrument" block (stale-translation-must-be-withdrawn rule; acceptance attaches to LDS-P-06); OLD version-block matters rows; verify-counsel line.
4. **Do NOT port OLD's machine-Luganda block** — if kept at all, it goes in a translator briefing packet outside `instruments/`, never in a hashable body.

### LDS-P-02 (base OLD ← graft NEW; file moves to instruments/person/)
1. NEW §3 "Browsing without an account" → new section after Definitions.
2. NEW §9 retention table → replaces `[[RETENTION_SCHEDULE]]` prose, **reframed** as founder-proposed periods recorded in LDS-I-0A Part B, not settled; keep append-only sentence + `[CL-DPPA-03]`.
3. NEW "Deletion, honestly stated" paragraph; "Where" column on processor table (keep OLD's London/eu-west-2 specificity); offline/settings→Legal sentence; `scope_note`; posture-wrapper-before-H1; Content + Reports/moderation rows in §4 table; ADR-014 human-decision line; NEW's version-block placeholder inventory; NEW's `[[PLACEHOLDER]]` open-position blockquote device.
4. **Drop entirely:** NEW's adequacy claim ("standard Ugandan law requires"); organiser must-not/must-delete obligations (rephrase conditional on `[[ORGANISER_DATA_ROLE]]`); bare "30 days"; unqualified 18+ policy; phone-as-account-detail row.
5. Fix regardless: account details = email + display name (+ phone where later given) — verified against `auth_repository.dart` + `fn_register_person.sql`; reconcile `cl_matters` with inline handles + register row; keep the **wrong-domain remediation notice** (pre-25-July rights address) — deleting it forecloses a counsel question; word-budget check (~2,500 cap — split to annex if over).

### LDS-P-06 (base OLD ← graft NEW; adopt NEW filename `_signup_consent_age.md`)
1. NEW §3.4 under-18 refusal copy (preserves zero-login browsing) `[CL-DPPA-14]`.
2. NEW §6 placement diagram + 120–145dp budget line; §2 "hard rules" summary box; "neither document is reproduced on this screen" line; `scope_note`; posture-wrapper ordering.
3. NEW §5 build findings B1–B4 → **relocate** to clearance memo or LDS-I-0A Part 4 (a hashed acceptance body must not embed ZUKA's defect register — flag H5).
4. **Do NOT port:** NEW §3.1 notice line (wrong data categories, drops cross-border sentence); "gatherings I might like" marketing copy.
5. Fix regardless: correct collected categories; state whether one tick writes one or three `SubjectAcceptedDocument` events; add the is-the-affirmation-line-translated open question (standard §3 tension); resolve `language:` to match; put the P-06-as-copy-spec vs accepted-artefact question (requires_acceptance semantics) to counsel + register.

### LDS-P-10 (base OLD → file at instruments/person/)
1. NEW §2 six-category report taxonomy → new §3.2A (fixes harassment/impersonation dead end).
2. NEW §4 stage table as operating view of OLD §6 (windows re-tokened to `[[TAKEDOWN_RESPONSE_WINDOW]]` or mint the ack/assess split into standard §6); "What we do not do" paragraph; child-safety lines ("ahead of every other queue", "**contact the Uganda Police first — not us**", no restore-on-reply) — **not** "report to competent authorities" or auto-suspension; strike-clearing rule; "a closed account does not delete a held Ticket"; ladder as `> PROPOSED — not operative` bound to `[[REPEAT_INFRINGER_THRESHOLD]]`/`[[STRIKE_EXPIRY]]`; the two counsel placeholders (notice form / counter-notice availability), demoting OLD's DMCA-shaped 7-element list to "proposed elements pending CL-IP-05"; cross-ref to P-01 acceptable-use (re-verify clause number after P-01 merge); `scope_note`; `[[SUPPORT_CONTACT]]` in contact block.
3. Fix: transparency posture for IP takedowns (currently ungoverned in both); decide handling of ZUKA-generated share images / template artwork (ZUKA's own hand vs third-party content).

### LDS-I-08 (base OLD → file at instruments/internal/)
1. NEW §6 attendance/assembly bulk-demand resistance block, verbatim `[CL-DPPA-11]` — the most Uganda-relevant clause in either draft.
2. NEW: pseudonymous-reference preference; preservation-vs-erasure interaction `[CL-DPPA-04]` + diarised hold expiry; role table + non-responder script; `[[LEGAL_ACK_WINDOW]]` (mint into standard §6); civil-order clarification (Category A vs G); expired-prohibition line; emergency-exception phrasing ("not for urgency, convenience, an officer's insistence…"); §1 preamble; `effective_date` + `scope_note`.
3. **Do NOT port:** "Declining an invalid demand is not obstruction" (bare unruled conclusion); "A foreign authority has no direct power over a Ugandan company" (wrong frame — the processor-served channel is the real exposure, OLD §9.2).
4. Fix: move interim intake address (`privacy@zukaapp.com`) to §16 readiness checklist; complete frontmatter to spec §5.1 or record an internal-instrument exemption in the standard.

### LDS-I-0A (base OLD → file at instruments/internal/, keep Part A/B/C structure)
1. ROPA adds (do not renumber P-01…P-23): P-24 moderation row (from NEW A6, handles not bare bases); P-25 acceptance-evidence row (from NEW A12, permanence → CL-DPPA-04 Q4); children's-data paragraph (softened); Controller line + `[[ORGANISER_DATA_ROLE]]`; special-category callout on P-23; `[[PUSH_BASIS]]`/`[[KYC_BASIS]]` tokens.
2. Part B: `DPPA_RETENTION_REGISTER.md` reconciliation paragraph; EventStore-PII-erasure concept citation; `[[RETENTION_CHILD_SAFETY]]` (23rd token) + `[[RETENTION_MODERATION_RECORD]]` (24th); **founder's five decided periods carried as annotations** ("founder's proposed value … offered to counsel for overruling"), never as settled periods — port NEW's two rationale paragraphs as justification.
3. Part C: NEW Part 4 registration/DPO status table wholesale as new §C.12; "Personal Data Protection Office" named alongside `[[REGULATOR_CHANNEL]]`; reconcile review deadline (keep 10 business days) and triage target (keep 4 hours).
4. **Do NOT port:** literal `[[PLACEHOLDER]]` in NEW Step 4; `[[BREACH_LEAD]]` (duplicate of `[[INCIDENT_OWNER]]`); `[[DPO_CONTACT]]`-as-incident-inbox conflation; bare lawful-basis assertions; NEW Part 2 as a replacement schedule.
5. Frontmatter: swap `status: NOW` for `effective_date: null`; keep `supersedes: null`; add adapted `scope_note`; short title only if register gloss updated in same change.

## 3. Cross-cutting decisions (decide once, inherit everywhere)

1. **Frontmatter schema**: restore spec §5.1's 18 fields on every person-facing instrument; `hash`/`surface`/`acceptance_type` are load-bearing for the acceptance model (§1/§5/§7) — the manifest build consumes them from frontmatter only. Mint `scope_note` (+ P-0S's `translation_status`) into spec §5.1. Record explicitly whether internal instruments are exempt from surface/acceptance_type/hash.
2. **Placeholder vocabulary**: adopt NEW's `[[PLACEHOLDER]]` open-position blockquote as a registered marker class in standard §6; rename NEW's coined tokens to minted ones (`[[ABUSE_CONTACT]]`→`[[TAKEDOWN_CONTACT]]`, `[[BREACH_LEAD]]`→`[[INCIDENT_OWNER]]`, `[[LEGAL_RESPONSE_LEAD]]`→`[[LEGAL_PROCESS_RESPONDER]]`, `[[LEGAL_CONTACT]]`→`[[LEGAL_PROCESS_INTAKE]]`, `[[COUNSEL_CONTACT]]`→`[[COUNSEL_OF_RECORD]]`); mint the genuinely new ones (`[[ORGANISER_DATA_ROLE]]`, `[[PUSH_BASIS]]`, `[[KYC_BASIS]]`, `[[RETENTION_CHILD_SAFETY]]`, `[[LEGAL_ACK_WINDOW]]`, complaint windows) into standard §6 in the same commit.
3. **Age posture**: mint `[[AGE_ASSURANCE_POSITION]]` (standard §2 decide-once pattern) and have P-01 §4, P-02 §12, P-06, P-0S and I-0A inherit it. Today each generation is internally inconsistent and the two generations hold opposite postures.
4. **Privacy Notice: contractual or notice?** NEW P-01 §10 says it forms part of the agreement; OLD P-01 §1 + both P-02s say notice-not-contract `[CL-DPPA-02]`. One ruling, applied to P-01/P-02/P-06/P-0S together. (Audit lean: notice-not-contract — it underpins the contract-necessity lawful-basis architecture.)
5. **Identity-data correction, generation-wide**: sign-up collects **email + display name** (+ optional consents); phone only where later given. NEW P-02 §4, NEW P-06 §3.1 and P-0S all say phone. Fix all surfaces together (verified: `lib/features/organiser/auth_repository.dart:103-113`, `supabase/migrations/20260710090000_fn_register_person.sql:60-64`).
6. **Unruled numbers**: strip or demote to proposals every number NEW invented — 30-day rights window (`[[RIGHTS_RESPONSE_DEADLINE]]`), strike ladder 1/2/3/4, 24-month strike expiry, retention periods marked "Settled". Founder decisions may be *carried as proposals with provenance* (clearance memo §5 records them as "yours to overrule"), never as settled positions.
7. **Research item for the CL-IP-05 brief**: Uganda **Electronic Transactions Act 2011 Part V (ss.29–33)** appears to supply an intermediary-liability regime, a "reasonable time after being informed" takedown standard, a designated-agent concept, and bad-faith-notice liability (confidence PROBABLE, secondary sources). Both generations treat this as unmapped. Name it in the dossier.
8. **Guard gap (mechanism-level cause of the whole divergence)**: `check_lds_register.sh` never parses body frontmatter, so field loss is silent. Extend it: spec §5.1 field presence; `requires_acceptance: true ⇒ surface + acceptance_type + hash`; register-row ↔ frontmatter `cl_matters` agreement; one body file per `lds_id` on disk.

## 4. Execution order

1. **Commit `bodies/` as-is first** (it is untracked; a `git clean` destroys the graft source for 5/7 instruments). LDS-C-04 lives there and its register row points at it.
2. Merge one instrument per commit, output at the `instruments/<audience>/` path. Suggested order: I-0A first (P-02's retention framing and I-08's cross-refs depend on it), then P-02, P-06, P-10, I-08, P-01, P-0S.
3. Standard §6 + spec §5.1 amendments in the same pass as the first instrument that needs them.
4. True up register `cl_matters` rows; run `check_lds_register.sh` after every commit.
5. Restate `ZUKA_NOW_TRANCHE_CLEARANCE_MEMO.md` at the end — its word counts, placeholder tables and "42 rows" describe the pre-merge NEW generation; counsel must receive a memo describing the documents actually sent.
6. Archive `bodies/` (move to `docs/legal/lds/archive/2026-07-28-bodies/` or similar, outside any manifest glob; move LDS-C-04 to `instruments/corporate/` and repoint its register row). One body per `lds_id` on disk is an acceptance-evidence invariant, not tidiness.

## 5. High-severity flags to carry into the counsel engagement (survive the merge)

- H: Two live bodies per `lds_id` until §4.6 executes (acceptance-hash integrity).
- H: NEW P-02 adequacy claim / organiser obligations / 30-day promise — dropped by this plan, but P-0S and the memo repeat the 30-day figure; sweep all surfaces.
- H: Age posture asserted-but-unenforced (no age gate exists in code) — `[[AGE_ASSURANCE_POSITION]]` + counsel.
- H: Both P-06 generations hash a body containing ZUKA's own defect admissions — split per §2/P-06 graft 3.
- H: Wrong-domain rights-address remediation (pre-25-July) — whether notice is owed to affected persons is a counsel question; the disclosure must not be silently dropped.
- H: Processor-served foreign legal process (all data offshore, zero DPAs signed) — required clause for LDS-D-00.
- H: NEW P-10/I-08 flat conclusions ("declining is not obstruction", "no direct power") — excluded by this plan; do not resurrect.
- Standing Tier-1 items neither generation resolves: no entity, no PDPO registration/DPO, zero DPAs, rights stated but not operable.

*Verify with qualified Ugandan legal counsel before proceeding.*
