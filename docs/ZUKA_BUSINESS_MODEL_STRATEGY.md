# ZUKA — Business Model Strategy

**Prepared:** 2026-07-31 · Preparatory strategy work, founder-directed
**Grounded in:** SOUL red lines · Bible Vol 23 (Monetization Constitution) · Quicket competitive audit · Counsel Clearance Dossier v1.3
**Status:** argument for the founder to accept, reject or amend. Not a plan of record.

---

## 1. The fact everything else follows from

ZUKA has voluntarily given up the two things that make ticketing platforms financially
valuable:

1. **Merchant-of-record economics** — SOUL red line 4 keeps ZUKA out of the
   buyer→seller money flow.
2. **Float** — the wallet is frozen; ZUKA never holds customer funds, so it never earns
   on the balance between sale and payout.

Quicket, per your own audit, is the mirror image: it sits in the flow, holds the money,
and pays out after. That is not a moral difference — it is a **business model**
difference, and it is the one that funds a ticketing company.

**The conclusion is uncomfortable and I think it is correct: ticketing is not ZUKA's
business.** Ticketing is ZUKA's *distribution* — the reason a Person installs the app
and the reason a venue tolerates a scanner at the door. The business has to be
something else, monetised beside the ticket rather than on it.

Volume 23 Chapter 7 currently opens the revenue ladder with "Stage 1 — ticketing
commission (5%)." That stage is in tension with red line 4, and where it survives it
does so only through a PSP-level subaccount split that is not yet built and not yet
cleared. **I would demote it.**

## 2. Where the money actually is in Kampala

This is the part I would push hardest on.

A commission-on-tickets model assumes a paid-admission market. Kampala's dominant
gathering economics are **free or cheap entry, with the real spend at the bar, the
food stalls, and the table service.** A promoter frequently makes nothing at the door
and everything on bar minimums and sponsor money. Ticketed concerts exist, but they are
the visible minority of a much larger informal calendar.

Run the arithmetic on the commission model at realistic Kampala numbers:

| | |
|---|---|
| Mid-size ticketed gathering | 300 attendees |
| Average ticket | UGX 50,000 |
| Gross ticket value | UGX 15,000,000 |
| ZUKA at 5% | **UGX 750,000** (~USD 200) |

To reach USD 20,000/month of gross revenue you need roughly **100 ticketed gatherings
of that size every month**, sustained. That is plausibly most of Kampala's entire
formal paid-events calendar, captured, before ZUKA covers a small team. And it is
revenue earned on the *narrowest* slice of the market.

Now the same gathering, seen through the vendor lens: 300 attendees spending an average
of UGX 30,000 each at bars and stalls is **UGX 9,000,000 of vendor turnover at a single
gathering** — comparable to the door, occurring at *every* gathering including the free
ones, and currently served by nobody. Quicket does not touch it.

**Your `CONCEPT_In_Event_Vendor_Marketplace` and the VS-1/VS-2/VS-3 engines are not a
side feature. On these numbers they are the business, and ticketing is the wedge that
gets you the right to build them.**

Two further advantages compound this. Vendor credential fees and vendor commissions are
already **ZUKA's own B2B revenue collected to ZUKA's own account** — they do not touch
the buyer→seller flow and so do not strain red line 4. And they are payable at free
gatherings, which is where most of the market actually is.

## 3. Revenue architecture, resequenced

I would rewrite the Volume 23 ladder as follows. The principle — compounding before
extraction — stays. The order changes.

| Stage | Engine | Why here | Legal weight |
|---|---|---|---|
| **0** | Free. No revenue. Build density in 2–3 Kampala venue clusters. | Nothing monetises a thin marketplace. | None |
| **1** | **Vendor credential fees** — flat, per vendor, per period | ZUKA's own revenue, own account, works at free gatherings, no NPS strain | CL-NPS-03 |
| **2** | **Organiser SaaS** — flat monthly for scanner-pro, dashboards, attendee feed, templates | Predictable, defensible, unaffected by whether tickets are paid | Light |
| **3** | **Vendor commission** on facilitated vendor turnover | Larger pool than the door; needs the anti-dodge engine to be real | CL-NPS-04/05 |
| **4** | **Venue subscriptions + verified badge** | Venues have budgets and renew; badge risk is defamation-shaped, manageable | CL-STRAT-05 |
| **5** | **Ticketing commission** via PSP subaccount split | Only once paid ticketing has real volume; keep it low | CL-NPS-01, ADR-026 |
| **6** | **Sponsorship and brand matching** — breweries, telcos, beverage brands already fund this calendar | Highest-value, requires audience proof, not personal data | CL-DPPA-13 |
| **7** | **City intelligence** — aggregate, k-anonymised | Genuinely valuable; also your largest reputational and DPPA exposure | CL-DPPA-13 |

**On Stage 7, a caution your Bible under-weights.** Chapter 8 prices Government &
Policy Intelligence at up to USD 500K. Selling movement and assembly patterns to
government — even aggregated — is the single fastest way to lose the trust that the
rest of the model rests on. Attendance data maps association. I would ring-fence
government as a buyer category entirely, and say so publicly. Tourism boards and brands
are a different question; a ministry asking who gathers where is not.

## 4. Unit economics worth actually modelling

Build the model on these four numbers, not on GMV:

1. **Gatherings per venue per month** — density, not reach. Ten venues doing eight
   gatherings each beats a hundred venues doing one.
2. **Vendors per gathering, and their turnover** — this is your real GMV. You do not
   currently instrument it. You should, from the first pilot, even before you charge.
3. **Vendor retention across gatherings** — a vendor who works four gatherings a month
   is an annuity; one who works once is churn.
4. **Cost to serve a gathering** — support minutes, scanner failures, refund handling,
   SMS. Africa's Talking SMS at scale is a real line item, not a rounding error.

**The metric I would run the company on: revenue per active venue per month.** It
captures density, vendor depth and organiser retention in one number, and it is the
number that tells you whether to expand to a new city or deepen the one you have.

Ignore GMV. GMV flatters ticketing businesses and would flatter yours least.

## 5. Funding — sequence and honesty

**Nothing is raisable until incorporation.** This is not a formality. There is no entity
to hold shares, no entity to receive funds, no entity that owns the code — which today
is owned personally by you (LDS-C-02, unexecuted). An investor's first diligence
question is whether the company owns its IP, and the current answer is no.

A realistic sequence:

| Phase | Source | Instrument | Notes |
|---|---|---|---|
| Now | Incorporate; assign IP; execute founder vesting | — | 4-year vest with 1-year cliff *even as a solo founder*. Protects you if a co-founder joins, and investors expect it. |
| Pilot | **Non-dilutive**: ecosystem grants, accelerator programmes, innovation-hub support, competition prizes | Grant | Ugandan and pan-African startup-ecosystem programmes exist and change frequently — verify current openings rather than trusting any list. Grants at this stage are worth more than their cash: they buy time without cap-table cost. |
| Post-pilot, with vendor revenue | Angels — regional and diaspora | Convertible note, not SAFE | SAFEs are a US instrument with limited testing in Ugandan law. A convertible note under Ugandan or a familiar foreign law is safer. Take counsel on this specifically. |
| Traction | Pan-African seed funds, Africa-focused micro-VCs | Priced equity | They will ask about holdco structure — see §6. |
| Later | **Revenue-based finance** for vendor-credential working capital | RBF | Often a better fit than equity for a business with predictable recurring B2B revenue. Under-used in this market. |

**Do not raise institutional equity on a ticketing story.** The comparables are poor and
you will be valued against Quicket's model, which you have deliberately rejected. Raise
on the vendor-economy and trust-infrastructure story, with ticketing as the acquisition
channel.

## 6. Equity, shares and structure

**Cap-table discipline for a solo founder:**

- Keep pre-seed dilution under **15%**. Solo founders routinely over-dilute early
  because the first cheque feels existential. It is not.
- Create an **ESOP of 10–15%** before the first institutional round, not after. You will
  need it to hire the technical second, and hiring the second is the highest-value use
  of early capital.
- **Advisors: 0.25–1%**, vesting over two years, with a real scope of work. Never for
  introductions alone.
- **Never issue equity for services you could buy.** Cash-poor founders trade equity for
  design, legal and marketing and regret all three.

**The structure question you will face.** Investors outside Uganda will push for a
holding company in a familiar jurisdiction — Delaware or Mauritius — with the Ugandan
entity as an operating subsidiary. It genuinely eases fundraising. It also creates tax
complexity, transfer-pricing obligations, and a live question about which entity is the
data controller under the DPPA, which would ripple straight back through every
instrument we just drafted.

My view: **incorporate in Uganda now, structure the holdco only when a term sheet
requires it**, and treat any flip as a joint tax-and-data-protection exercise, not a
corporate-secretarial one. Do not pre-build a structure for an investor you have not
met. Add this to the dossier as a matter — it does not currently exist there.

**Key-person risk is your biggest fundability problem.** One founder, one machine, one
person who understands the architecture. Before a serious raise: document the recovery
path, get the code and infrastructure in the company's name, and identify the technical
second even if you cannot yet pay them.

## 7. Partnerships that actually move the model

Ranked by leverage:

1. **Beverage and brewery brands.** They already fund Kampala's nightlife calendar
   through promoters. ZUKA offers them something promoters cannot: verified attendance
   and vendor throughput. This is Stage 6 revenue and it is available earlier than the
   ladder implies.
2. **Telcos.** MTN and Airtel for mobile-money rails, and — the underrated one —
   **zero-rating or data bundling**. A "ZUKA runs without eating your data" deal is
   worth more than a marketing spend in a market where data cost is the real install
   barrier.
3. **Venue groups**, not single venues. One relationship, many gatherings, immediate
   density. Resist exclusivity: it caps you at your partner's ambition.
4. **Universities.** Enormous free-gathering volume, young install base, natural vendor
   activity. Low revenue, exceptional density and habit formation.
5. **Payment partners.** Flutterwave now. Direct MTN MoMo integration later reduces
   cost per transaction but adds compliance surface — a Stage 5 decision, not now.

**Avoid:** hardware ownership (scanners on staff phones, never ZUKA capex), and
white-label deals before the core product is stable, which sell your roadmap to
someone else's priorities.

## 8. Risks your documents do not currently name

Your legal dossier is thorough. These are the *commercial* exposures I did not find
addressed anywhere.

| Risk | Why it bites | Mitigation |
|---|---|---|
| **The entire model rests on a regulatory posture that BoU could revise.** Red line 4 assumes staying outside the money flow keeps you outside licensing. If that view changes, your revenue architecture changes overnight. | Existential, and outside your control | Write the Plan B now: what ZUKA looks like if it *must* be licensed. Cost it. CL-STRAT-01 asks whether to pursue a licence; it does not ask what happens if you are compelled to. |
| **Organiser concentration.** A handful of promoters will drive most early volume and will discover their pricing power. | Margin compression exactly when you need proof of margin | Vendor and venue revenue are structurally more distributed. Another reason to lead with them. |
| **Seasonality.** The Kampala calendar peaks hard in December and around festivals; February and May are thin. | Cash-flow shape, not annual totals, kills small companies | Subscriptions (Stages 2 and 4) smooth this. Commission does not. |
| **Cash-dominant vendor economics.** Vendors paid in cash have every incentive to under-report turnover — which is precisely why the anti-dodge engine exists. | Your commission base is self-reported | Flat credential fees are collectible; percentage commission is contested. Weight toward the flat fee. |
| **Trust asymmetry.** You hold the reputational downside of every gathering listed. One unsafe event, one fraudulent organiser, and ZUKA is the named brand. | Reputational, and fast | Verified-badge criteria and organiser vetting are commercial infrastructure, not just compliance. CL-STRAT-05 touches insurance; it should also cover vetting. |
| **Diaspora and multi-market drift.** Each new country brings new payment rails, a new data-protection regime, and new competitors. | Expansion is not replication | Keep the jurisdictional layer modular. Do not hardcode Uganda. |

## 9. What compounds — the decades question

You asked for a model that runs for decades. Almost nothing in ticketing compounds:
events are transactional, organisers are promiscuous, and features get copied. A
ticketing company at year fifteen is a ticketing company with more features.

Three assets in your architecture do compound, and only one is currently instrumented:

1. **The trust graph.** Reliability of Persons, organisers and vendors, accumulated over
   years, verifiable by no one else. This is what makes ZUKA hard to replace rather than
   hard to copy — a competitor can clone the product and cannot clone the history.
2. **The venue knowledge graph.** Which venues work for what, at what capacity, with
   what recurring vendor set. `CONCEPT_Venue_Knowledge_Graph` exists and is dormant.
3. **The vendor relationship.** A vendor who has settled through ZUKA a hundred times
   has switching costs no ticketing feature creates.

**The strategic statement I would work toward:** *ZUKA is the trust and settlement layer
for informal urban commerce, which enters through gatherings.* Ticketing is how you get
in. Vendors are how you monetise. Trust is what you own in twenty years.

That framing also travels. Every African city has an informal gathering economy with
the same structure — free entry, vendor spend, cash, no reputation infrastructure. A
ticketing product exports poorly against local incumbents. A trust and settlement layer
exports on the strength of a pattern that repeats everywhere.

## 10. Designing for policy change

Since you asked specifically about adapting to different governments:

- **Keep the money-flow posture switchable.** The architecture should support ZUKA
  in-flow and out-of-flow without a rewrite. Today it assumes out-of-flow permanently.
- **Assume data localisation arrives.** Several jurisdictions are moving this way. A
  Supabase-only, foreign-hosted estate is a single regulatory decision away from being a
  problem. Know what a Uganda-resident primary would cost before you are asked.
- **Never let a single revenue engine exceed ~40% of revenue.** That is the real
  policy-shock defence. Concentration converts a rule change into an extinction event.
- **Modular jurisdiction layer.** Fee rules, tax treatment, consent surfaces, retention
  periods and payout rails all vary by country. They should be configuration, not code.
- **Keep the constitution short.** The Bible's five governance councils are a scale
  artefact that will slow a small company down. Governance that cannot be executed by
  the team you actually have is theatre.

## 11. What I would do in the next ninety days

1. Incorporate. Assign IP. Execute founder vesting. Everything else is blocked on this.
2. Run the free pilot in **two or three venues**, not twenty. Density is the only thing
   worth proving.
3. **Instrument vendor turnover from day one**, even with nothing charged. Without that
   data you cannot model, price, or raise on the thesis in §2.
4. Charge the **first vendor credential fee** during the pilot. One real fee, paid by a
   real vendor, is worth more than any projection.
5. Get the seven drafted instruments in front of an advocate.
6. Add the holdco-structure question to the dossier as a new matter.
7. Write the Plan B for a compelled BoU licence.

---

*Preparatory strategy work product, prepared with AI assistance. Contains no legal, tax
or investment advice. Fund names, programme availability and regulatory positions change
frequently and must be verified independently before any decision is taken on them.*
