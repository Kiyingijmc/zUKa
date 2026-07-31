# ZUKA Business Model Strategy — 4-Agent Audit Synthesis

**Audited:** `docs/ZUKA_BUSINESS_MODEL_STRATEGY.md` (2026-07-31)
**Date:** 2026-07-31 · **Method:** four parallel project agents — zuka-growth (revenue/market),
zuka-legal (compliance/citations), zuka-reality-checker (scope/MVP), zuka-reviewer
(Bible/ADR conformance) — synthesized here. The backlog rows minted from this audit
cite this file as `[STRATEGY_AUDIT]`.

**Overall verdict: DIRECTION SURVIVES, ARGUMENT DOES NOT, SEQUENCE IS DANGEROUS.**
The thesis — monetise beside the ticket, not on it; vendor + organiser B2B revenue
first — is probably right, and it exposes a genuine misallocation (all active money
work targets counsel-blocked ticketing commission while the two engines needing NO
clearance sit unprioritised). But the arithmetic that argues for it is built on a
cherry-picked commission rate, a gross-vs-net comparison, and two asserted UGX
numbers with zero field evidence; the §11 ninety-day list, executed as written,
would breach non-retrofittable tax law and run a real-user pilot past 5 of the 6
Tier-1 blockers in ZUKA's own NOW-tranche memo; and two §10 bullets propose building
what ADR-026 and SOUL red line 4 exist to forbid.

---

## 1. The findings that change decisions (cross-agent, deduplicated)

### HIGH — must be acted on or corrected before the doc informs any decision

| # | Finding | Agent(s) |
|---|---|---|
| H1 | **§1's foundational premise is stale.** "The wallet is frozen; ZUKA never holds customer funds" was retired by the dossier 5 days before the doc was written: CL-NPS-06 refund posture X (ZUKA fronts refunds, carries a receivable), CL-NPS-04 HELD state (VS-2 can hold a vendor's money), CL-LDS-03 (chargebacks debit ZUKA's main account). | legal |
| H2 | **SOUL red line 4 is misquoted as an absolute.** The real text is conditional — "…*where doing so makes it a payment aggregator under the NPS Act*". Dropping the qualifier manufactures the §1 "ticketing is in tension with red line 4" claim (ADR-026 Alt-A subaccount split is red line 4 *satisfied*, not strained) and drives the Stage-5 demotion on a mis-stated constraint. The real tension is CL-NPS-02 (built state collects to ZUKA, no split) — a build gap, not a constitutional conflict. | reviewer, legal, growth |
| H3 | **§10 "keep the money-flow posture switchable" = build ADR-026's REJECTED Alt B.** A dormant in-flow path is the exact "stumbled into" failure ADR-026 names and gates behind written counsel sign-off recorded in the ADR; red line 4 is Immutable-Zone (all five councils + founder to amend). The compliant form of the same concern is a *costed written* Plan B (CL-STRAT-01 already asks most of it — genuine residual gap is supervening reclassification/enforcement/grandfathering/wind-down). **Do not build. Ruling, not task.** | reviewer, legal, reality |
| H4 | **§10 "the five governance councils are a scale artefact" is factually wrong.** Vol 02 Ch 3 says in terms: "At solo-founder stage, the founder constitutes all five. The value is the five *questions*… not the headcount." The councils are already operationalised as the 9 project agents. Strike/rewrite the claim. | reviewer |
| H5 | **§11.4 "charge the first vendor credential fee during the pilot" is a legal trap.** Fires CL-TAX-01 EFRIS + CL-TAX-02 VAT (BLOCKS-LAUNCH, invoicing attaches to the first chargeable transaction and **cannot be retrofitted**), with no entity the fee is received personally, LDS-V-03/LDS-I-07 are undrafted, and it contradicts the free-pilot scope in the NOW-tranche memo §2 already framed for counsel. | legal |
| H6 | **§11's sequence runs the pilot ahead of counsel and omits 5 of 6 Tier-1 pilot blockers** (PDPO registration, processor DPAs, structurally defective consent architecture, no age gate — *not retro-fixable*, DSR operability). Re-order: instruments to advocate + Tier-1 clearance BEFORE any real-user pilot. | legal |
| H7 | **Time-critical window: B2B/city-intelligence purpose must be named in the privacy notice before LDS-P-02 clears** (CL-DPPA-13 Q3 — purpose disclosed at collection or the data is unusable later). Otherwise every pilot-cohort record is permanently unusable for Vol 23 Ch 8 products. | legal |
| H8 | **The §2 arithmetic has three category errors.** (a) It prices ticketing at 5% when the corpus holds 5% / 6.5% / ~10% / Quicket 7%+1k — the thesis is 2x sensitive to the pick; (b) it compares UGX 9m *gross* vendor turnover against UGX 750k *net* ZUKA commission with no vendor take-rate or trackability discount (at plausible 3% × 30% trackable ≈ UGX 81k — an order of magnitude *below* the door); (c) the 9m conflates the venue's own bar (a Stage-4 venue-subscription payer) with credentialed third-party vendors (the Stage-1 payer). USD 20k/mo is an untethered denominator (≈10-person company, not solo+infra). | growth |
| H9 | **The vendor thesis is structurally unreachable where it claims to live.** `vendor_feed`/`place_vendor_order` are attendance-gated on a `CHECKED_IN` ticket (S023/S025, anti-abuse, RS022-F2). At a door-less free gathering — the doc's own centre of the market — facilitated turnover is exactly zero; only the flat credential fee survives there. Do NOT loosen the gate. The unknown coverage ratio (in-app order value ÷ actual takings) is the single number that decides whether §2 is a business or an essay. | reality, growth |
| H10 | **§5–6 fundraising is silent on the CMA Act** (s.90G criminal offence; s.90E ad-sourced investors) and the CIM's CL-CAP-01..05 matters exist nowhere in the dossier (LDS-C-03/C-04 carry dangling refs). "Convertible note, not SAFE" and "revenue-based finance" are unsourced conclusions — the CIM names a revenue share as its CMA-risk *exemplar*, and a note may be a debenture (more security-like, not less). Founder vesting has no matter, no instrument, and US-style reverse vesting may be unconstructible in a single-member company under Companies Act 2012. | legal |
| H11 | **Stage 4 sells a trust signal.** Bundling the verified badge into a paid venue subscription breaches Vol 15 merit-before-money and is P1-adjacent (purchased social proof) — the one item in the ladder that is a rule breach rather than a judgement call. Unbundle: subscription sells tools; verification is earned, free, published criteria. The risk is also misrepresentation toward relying attendees (CL-STRAT-05 Q4), not "defamation-shaped". | growth, legal |
| H12 | **"Say so publicly" on the government ring-fence collides with compelled legal process.** The keepable commitment is "ZUKA does not *sell* data products to government buyers"; "government does not get ZUKA data" is false at the first warrant (LDS-I-08 exists for that case). Also: Ch 8 Product 1 already names "city councils" (government) and Product 4's buyer set includes NGOs/dev orgs — the ring-fence as drafted is under-specified. No public commitment before incorporation (binds the founder personally). | legal, reviewer, reality |

### MEDIUM (selection — the ones carried into rows)

- **The ladder rewrite is a Monetization-model change** (Vol 02 Ch 4: Arch Council REQ + Founder REQ) needing a formal ADR amending Vol 23 Ch 7; the doc silently drops Bible engines (gift/referral loops, Venue Reward Pool at ZUKA 20% margin, boosted listings) and carries no DRL/CRL floor per stage (Vol 07 Ch 9 requires Activation Contracts; Stage 6 matching = DRL 3, Stage 7 = DRL 2+, both two levels above today's DRL 1). Trust-graph *accumulation* is DRL-1-legal and correct; scoring/selling is forbidden until DRL 2+/3.
- **§2 conflates the settled and unsettled halves of vendor revenue**: credential fees are sound (ADR-026 §5, CL-NPS-03 BLOCKS-SCALE); vendor *commission* rests on open CL-NPS-04/05 (MDR risk) + CL-LDS-01 (AML apparatus without governance) + CL-CONSUMER-04/06 + CL-TAX-03 — four BLOCKS-SCALE matters converted to existential dependencies without saying so. The doc's own §8 ("weight toward the flat fee") contradicts its own Stage 3.
- **Flat-monthly organiser SaaS churns** against a pay-per-event incumbent in a December-peaked calendar; correct shape = per-gathering pass (episodic) + monthly (venues/weekly organisers). "Attendee feed" in a paid tier must never mean feed *presence* (Vol 15 exposure rules; anti-drain #2).
- **§10 localisation bullet downgrades a live BLOCKS-LAUNCH question** (CL-DPPA-06 Q3, gates hosted deploy) to a future trend. Costing an off-Supabase primary = stack-drift ADR; do not spike.
- **Universities ranked #4 for a "young install base" with no age gate anywhere** (CL-DPPA-14, BLOCKS-LAUNCH, not retro-fixable) — and §7.1 points the same audience at alcohol sponsorship. Telco zero-rating: no leverage pre-launch, UCC position unverified, technically hard across the 5-domain fan-out; the cheaper locked lever is the Africa's Talking SMS fallback.
- **LDS-C-02 is not "unexecuted" — it is undrafted** (register row = ACT, no body), and "owned personally by you" asserts what CL-STRAT-02 Q4 records as open (AI authorship, OSS provenance, brand assets). Holdco sequencing trap: assigning IP into the Ugandan opco then flipping = a second cross-border transfer with URA consequences.
- **Pre-existing drift surfaced by this audit:** CLAUDE.md §5 states the three-axis inequality (`BRL_built`) but **BRL appears nowhere in the 25 Bible volumes** — Vol 07 Ch 2 / Vol 03 / Master Index all state two axes. CLAUDE.md is ahead of the constitution it declares subordinate to.

### What the doc gets RIGHT that current priorities under-weight (reality-checker, confirmed by growth)

1. **The misallocation signal is real and is the doc's strongest content**: vendor credential
   fees + organiser SaaS are ZUKA-direct B2B receivables needing NO subaccount split, NO
   ADR-026 clearance, NO refund engine — while the entire active money workstream (S084,
   refund R1–R4, Flutterwave v3/v4, LDS-O tranche) targets ticketing commission that is
   counsel-blocked regardless and worth ~UGX 750k/mo at 100 gatherings by the doc's own math.
2. **Organiser SaaS monetises what is already built** (Scanner Pro + offline, dashboards,
   templates). Packaging, not engineering.
3. **Density over reach; seasonality → subscriptions; government ring-fence (policy, not
   public statement); key-person/IP urgency** — all sound.
4. Verified accurate: the doc's quotations of Vol 23 Ch 7 Stage 1 (5%) and Ch 8 ($2K–500K
   Government & Policy Intel), and its claim that the holdco matter is absent from the dossier.

---

## 2. Scope grades for §10/§11 (reality-checker)

DO-NOW: 2–3 venue pilot design (founder ops) · the four cheap doc/dossier edits.
SEED-ONLY: holdco question appended to the CL-STRAT-02 brief · government ring-fence
recorded internally · vesting as one brief question.
ALREADY-COVERED: incorporation, trademark, counsel engagement, credential-fee seeding,
Plan-B substance (CL-STRAT-01 Q1/3/4/5/7), localisation (CL-DPPA-06 Q3), instruments-to-advocate.
DORMANT — DO NOT BUILD: switchable money-flow posture · modular jurisdiction layer ·
off-Supabase costing spike · revenue-mix monitoring · vendor-turnover analytics subsystem ·
company-metrics layer · any trust surface · ESOP mechanics pre-entity.

**Proof impact: none.** The three sacred proofs are untouched by everything above; demoting
ticketing commission mildly *protects* the 3-tap proof. The only proof-adjacent hazard is
loosening the CHECKED_IN attendance gate to chase §2 — refused.

---

## 3. Disposition — backlog rows minted 2026-07-31

Twelve rows added to `docs/sessions/_BACKLOG.md`, each citing `[STRATEGY_AUDIT]`:

| slug | carries |
|---|---|
| `strategy-doc-audit-corrections` | H1 H2 H4 H8 (+all in-place citation fixes, Stage-7 standard, §7 flags, posture wrapper) |
| `vol23-ladder-resequence-founder-ruling-adr` | H8 ladder ADR + rate canonicalisation + commission demotion + DRL/CRL floors + dropped engines |
| `vol23-ch8-government-ring-fence` | H12 |
| `dossier-capital-part-i-holdco-vesting` | H10 + CL-STRAT-07 + CL-CAP-06 + CL-STRAT-01 Q8 + CL-CAP-02 Q3 |
| `pilot-scope-guard-tier1-before-fee` | H5 H6 |
| `privacy-notice-b2b-purpose-window` | H7 |
| `pilot-measurement-trackable-share-kill-criteria` | H9 + growth B1/B2/B5 (pre-registered kill numbers, RPAV proxy, concentration tripwire) |
| `scan-verified-attendance-certificate` | growth B4 (scan-derived only; k-suppressed; P1-safe) |
| `organiser-monetisation-packaging-concept` | right-list #1/#2 + pricing shape + published position vs Quicket |
| `lds-c02-founder-ip-assignment-draft` | LDS-C-02 undrafted + AI/OSS provenance + holdco sequencing trap |
| `readiness-inequality-brl-drift-reconcile` | BRL absent from Bible |
| `concept-vendor-marketplace-filename-adr011` | ADR-011 filename debt |

Explicitly NOT minted (rejected or already covered): switchable posture, jurisdiction
layer, localisation spike, 40% revenue-mix monitor, founder-authored Plan-B document
(strengthen CL-STRAT-01 in place via the dossier row), zero-rating pursuit (verify-or-drop
folded into doc corrections), university channel (gated by the age-gate Tier-1 blocker
already in the guard row), and every §11 item with an existing backlog row.

---

*Synthesis of agent output; legal findings are inputs for qualified Ugandan counsel,
never final advice. The strategy doc remains "not a plan of record" until the founder
takes the ladder ruling.*
