# Competitive Audit — Quicket (quicket.co.ug)

> **Subject:** Quicket — ZUKA's primary MVP competitor in the Kampala ticketing market
> **Type:** Competitive intelligence (growth / strategy). Not authority — does not amend the Bible.
> **Compiled:** 2026-07-26 · **Author:** ZUKA session (zuka-researcher agents + synthesis)
> **Status:** v1 — several figures single-sourced; see §11 for verification gaps.
> **Method:** Quicket help centre, terms, blog, third-party walkthroughs, and corporate
> registries. Live SPA pages did not render server-side, so some product facts rest on the
> help KB and secondary sources rather than a live page render. Confidence flags throughout.

---

## 1. Executive summary

Quicket is the most mature, most entrenched ticketing platform operating in Uganda — roughly a
**decade** in-market (entered ~2015 via football e-ticketing), deep feature set, and a working
offline scanner. But it is **not a Kampala-native product**: it is a South-African-built platform
(Munyhub Online Ticketing Services Pty Ltd) run locally through a Kampala franchisee (Easyticket
Ltd), and as of **24 July 2024 it is owned by Ticketmaster / Live Nation** — the world's largest
ticketing conglomerate.

**The single most important strategic fact:** Quicket's operating model is the *mirror image* of
ZUKA's locked posture. Quicket **aggregates and holds attendee funds through the event and pays
organisers by bank transfer ~3 working days afterward**. ZUKA's constitutional stance — *not a
payment aggregator, vendor money is vendor-direct* (NPS Act 2020) — is a genuine, defensible
differentiator, not marketing.

Quicket wins on **feature depth**. ZUKA can win on **friction, Africa-readiness, local ownership,
and money posture.**

---

## 2. Company & market position

| Dimension | Finding | Confidence |
|---|---|---|
| Operating entity | Munyhub Online Ticketing Services (Pty) Ltd t/a Quicket — **South African**, reg. 2011/110621/07, Cape Town | High |
| Local operator | **Easyticket Ltd (Kampala)** — a Quicket SA franchisee | Med (secondary) |
| Ownership | **Acquired by Ticketmaster / Live Nation, 24 Jul 2024** | High |
| Founded / funding | 2011, Cape Town; ~$6.4M raised, backed by Knife Capital | High |
| Africa footprint | SA (home) + Nigeria, Uganda, Kenya, Zambia, Botswana | High |
| Uganda tenure | ~2015 → present (pioneered KCCA FC / Ugandan football e-ticketing) | High |
| Live UG catalogue | **~51 events** at snapshot, Kampala-dominant; Music / parties / conferences lead | Low (single JS-rendered snapshot) |
| Local rivals also present | **Pesapal** (strong local payment rails), **Ticketyo**, **TAG Ticketing**, Eventbrite (weak localisation) | Med |

**Read:** Quicket is a foreign, now US-conglomerate-owned incumbent with a thin (~50-event) but
Kampala-centred live catalogue. Its brand strength is real but its "African platform" positioning
is now vulnerable to a *"Ticketmaster-owned vs. Kampala-born"* counter-narrative.

---

## 3. Fees & monetization

| Item | Uganda | South Africa (contrast) |
|---|---|---|
| Commission (organiser) | **7.0% per paid ticket** | ~4.9% ex VAT (2.4% platform + 2.5% processing) |
| Booking fee (buyer) | **UGX 1,000 flat / ticket** | R7.50 / ticket |
| Absorb vs pass-on | Organiser's choice (default: buyer pays) | Same |
| Free events | **Free — no commission, no booking fee** | Same |
| Setup / subscription / contract | **None** — pay-per-event | Same |
| Ancillary charges | Field/scanning staff, printed tickets, SMS, refund processing billed extra | Same |

> ⚠️ **Flag:** The **7% + UGX 1,000** figure rests on a single secondary source (Dignited). It
> should be corroborated with a live checkout on quicket.co.ug before ZUKA cites it competitively.
> Notably, **Uganda's 7% is materially higher than SA's ~4.9%** — a pricing seam ZUKA can undercut
> or out-transparent.

---

## 4. Payments & settlement — *the core ZUKA contrast*

- **Quicket holds the money.** It collects buyer funds, holds them through the event, and disburses
  to the organiser **no later than 3 working days after the event ends** — net of commission,
  booking fees, and any equipment/SMS/refund charges. Organisers are **not** paid as sales come in.
- **Payout is bank-transfer only** (Manage → Payout Details). **No documented mobile-money payout**
  — a real gap in a MoMo-first market.
- **This is a payment-aggregator / intermediary posture.** Refund terms confirm it: cancelled-event
  refunds are "subject to availability of funds *held by Quicket*," and once funds disburse, refund
  liability shifts to the organiser. **No "funds held in trust" language** appears anywhere in the
  terms.
- **Buyer payment rails (UG):** Mobile Money is supported platform-wide (dedicated help article),
  plus card (Visa/Mastercard + 3D Secure OTP). But the **exact Ugandan MTN/Airtel rails and PSP are
  undocumented** — needs a live checkout probe.
- **Cross-border settlement chain:** UGX collected → SA-registered platform → organiser bank. **No
  published FX / trust-account / NPS Act 2020 authorisation** language — a material open question.

> **ZUKA's edge here is constitutional, not cosmetic.** ZUKA's *vendor-direct money,
> not-an-aggregator* stance (NPS Act 2020) directly attacks Quicket's hold-and-disburse model and
> its 3-day post-event payout. Whether Quicket/Munyhub actually holds a Ugandan payment
> authorisation is **a flag for qualified Ugandan counsel** — do not assert it either way in public
> claims.

---

## 5. Product & UX

**Discovery** — Browsing works **without login** (account needed only to *list*). Filters: date,
type, city, category, country, region, venue; SEO-friendly location paths
(`/events/uganda/central-region/kampala/`). Discovery is **web-first**; a consumer iOS app exists
but its scope (discovery vs. wallet) is unconfirmed. Event pages are **JS-heavy** (didn't render
server-side) — a data-weight risk on 3G.

**Buyer flow** — **Guest checkout: yes** (email → account auto-created; closer to ZUKA's zero-login
than a hard gate). But the **card path is ~6 steps** ending in a bank 3D-Secure OTP — heavier than
ZUKA's 3-tap ticket. Delivery = email with **barcode + QR**; retrievable via "My Tickets." No native
Apple/Google Wallet.

**Organiser flow** — **5 steps** (profile → event details → ticket types → review/create → **Submit
for Approval**). Publishing is **moderation-gated, not instant self-serve**. Supports drafts; bank
details deferrable. Vendor claims "minutes" but realistically slower than ZUKA's **60-second Go
Live** because of images + approval.

**Check-in / scanning** — **Strong.** "Quicket Go" + "Access Control" apps (Android/iOS,
organiser-only): camera QR/barcode scan, **manual entry + USB scanner** for high-volume gates, guest
search, check-in/out, live stats, **multi-device sync, and genuine offline operation**. This is
Quicket's most mature, hardest-to-beat surface.

**Feature depth** (much of it ZUKA has deliberately parked as dormant):

| Feature | Quicket | ZUKA MVP |
|---|---|---|
| Reserved/seated (drag-drop, stadium-scale) | ✅ | dormant |
| Recurring events | ✅ | dormant |
| Promo / access codes | ✅ | partial |
| Branded event pages | ✅ | Resource Templates (building) |
| Public REST API + WordPress plugin | ✅ | ❌ |
| Custom checkout questions | ✅ | ❌ |
| Ratings/reviews · waitlists | unconfirmed | — |

---

## 6. Africa-readiness — Quicket's soft underbelly

- **No confirmed SMS fallback** — no SMS ticket delivery, no SMS discovery. (3D-Secure OTP is the
  *bank's* SMS, not Quicket's.)
- **Offline exists only on the organiser scanner** — no offline *buyer* discovery or purchase.
- **JS-heavy event pages** → data-weight risk on 2G/3G.
- **Mobile-money payout to organisers undocumented** in a MoMo-dominant market.

These four gaps map **exactly** onto ZUKA's first-class commitments (SMS fallback, offline-first,
2GB-Android/3G budget, MTN/Airtel-via-Flutterwave).

---

## 7. Legal / compliance posture

- Uganda-specific Terms exist (some jurisdiction tailoring), but the **Privacy Policy references only
  POPIA (SA) and GDPR (EU) — no mention of Uganda's Data Protection & Privacy Act 2019.**
  Data-subject rights are offered, but framed under foreign law; **no explicit breach-notification
  procedure/timeline.**
- **Refund risk is shifted to buyer/organiser** once funds disburse; broad unilateral
  cancel-without-refund discretion; thin dispute-resolution.
- ZUKA's DPPA-2019-native schema (consent, DSAR, breach-notice readiness from first user) is a
  **local-trust and compliance advantage.** *(Any conclusion about Quicket's actual DPPA compliance
  is a flag for qualified Ugandan counsel, not a determination.)*

---

## 8. Head-to-head vs. ZUKA's three sacred MVP proofs

| ZUKA proof | Quicket today | ZUKA opportunity |
|---|---|---|
| **60-second Go Live** | 5 steps + images + **approval gate** → minutes, not seconds | Instant self-serve publish is a hard, demonstrable win |
| **Zero-login discovery** | ✅ browse without login (parity) | Match + beat on data-weight/offline |
| **3-tap ticket** | ~6-step, OTP-gated card checkout | Ruthless MoMo-first 3-tap flow is a clear win |

---

## 9. Where each side wins

**Quicket wins (respect these):** feature depth (seating, API, recurring, promo codes), a genuinely
offline multi-device scanner, ~decade of trust, marquee sports/football relationships, and
Ticketmaster's balance sheet.

**ZUKA can win (attack these):**
1. **Friction** — 60s Go Live + 3-tap ticket vs. approval-gated publish + 6-step OTP checkout.
2. **Money posture** — vendor-direct, not-an-aggregator vs. hold-and-disburse-T+3-by-bank.
3. **Africa-readiness** — SMS + offline + 3G-budget vs. JS-heavy, no SMS, no offline buyer path.
4. **Local ownership & compliance** — Kampala-born + DPPA-native vs. Ticketmaster-owned +
   POPIA/GDPR-framed.
5. **Pricing transparency** — undercut / out-transparent a possibly-7% UG commission.

---

## 10. Recommended actions for ZUKA

1. **Do NOT try to out-feature Quicket at MVP.** Seating charts, API, recurring events are exactly
   the dormant capabilities ZUKA's discipline says to leave dormant. Competing there plays to their
   strength.
2. **Weaponize the three proofs** in demos — a side-by-side "60-second Go Live vs.
   submit-for-approval" and "3-tap MoMo vs. 6-step OTP" is the sharpest wedge.
3. **Close the scanner gap deliberately.** Quicket's offline multi-device scanner is their moat
   surface; ZUKA's Scanner Pro / offline admission work (already on the roadmap) is the right
   counter — prioritise offline + multi-device.
4. **Lead with money posture and local ownership** in organiser sales — "your money is yours,
   direct, not held till 3 days after your event."
5. **Verify before claiming:** (a) live checkout on quicket.co.ug to confirm the **7% + UGX 1,000**
   fee and the **actual MoMo rails/PSP**; (b) hand the **DPPA-2019 / NPS-Act aggregator** questions
   to qualified Ugandan counsel before any public comparative claim.

---

## 11. Confidence & open verification items

- **Solid:** Ticketmaster ownership; aggregator/hold-and-disburse model; T+3 post-event **bank-only**
  payout; guest checkout; ~6-step card flow; approval-gated publish; offline organiser scanner; SA
  entity + no DPPA reference.
- **Needs a live-browser / checkout probe:** exact UG fee (7% + UGX 1,000), UG buyer rails + PSP,
  whether 7% bundles processing, mobile-money payout availability, event-page data-weight, live
  catalogue size, consumer-app scope, ratings/waitlists.
- **Needs Ugandan counsel:** Quicket's actual DPPA-2019 and NPS-Act-2020 authorisation status (flag
  only, not a finding).

---

## 12. Adoption decisions — what ZUKA takes, defers, refuses

Filter applied: adopt mechanics that serve the MVP user cheaply; refuse anything that breaks a
locked proof (60s Go Live · zero-login discovery · 3-tap ticket) or the money posture. Do **not**
fight Quicket on feature depth — that plays to its strength (reality-checker discipline).

### ✅ Adopt now (MVP-aligned, cheap, high-leverage)
| From Quicket | Adopt for ZUKA | Why it's safe/aligned |
|---|---|---|
| Auto-account-on-email/phone at checkout | Silently provision a Person at ticket time; ticket stays recoverable, no login wall | Reinforces zero-login discovery + 3-tap ticket; reuse `register_person` self-provision (ADR-010) |
| Absorb-vs-pass-on fee toggle | Organiser chooses to eat the ZUKA fee or add it to ticket price | Tiny build, big organiser goodwill; feeds the revenue model |
| Free Gatherings are free | No commission on free-entry Gatherings | Acquisition wedge — try ZUKA at zero risk, monetise paid |
| Offline scanner robustness | Manual code entry + USB scanner + multi-device sync + true offline | Quicket's real moat; Scanner Pro must match, not lag — Africa-gate reality |
| SEO-friendly geo discovery URLs | Clean location-addressable web pages (`/kampala/…`) Google indexes | Cheap, compounding; feeds zero-login discovery from search |
| Promo / access / comp codes | Reveal hidden tiers, discounts, VIP comps | Useful at MVP — keep **behind** Go Live, off the 60s critical path |
| Radical fee transparency | Publish "no setup fee, no contract, pay-per-Gathering" up front | ZUKA can out-transparent them; vendor-direct money is a better story |

### 🕓 Adopt later / keep dormant (respect readiness)
Reserved seating, recurring Gatherings, public REST API + integrations, custom checkout questions
(DPPA-sensitive — consent framing), ratings/reviews (trust-adjacent — gated by DRL/CRL). Branded
event pages already in progress via Resource Templates (ADR-037) — continue. None belong in the MVP.

### ❌ Do NOT adopt (breaks a locked rule)
- **Holding attendee funds / aggregator settlement** — Quicket collects money and pays organisers
  T+3 by bank. ZUKA's constitution is the opposite: *not an aggregator, vendor money is
  vendor-direct* (NPS Act 2020, wallet frozen). Biggest "don't copy."
- **Approval-gated publish ("Submit for Approval")** — would kill 60-second Go Live. Stay instant
  self-serve; handle trust/safety as *post-publish* flagging (ADR-014: systems flag, people act).
- **~6-step OTP-heavy card checkout** — heavier than the 3-tap proof. Keep MoMo-first minimal flow.
- **Foreign/SA-governed privacy posture** — ZUKA is DPPA-native; that's a differentiator.

### First three to act on
1. Match Quicket's offline scanner robustness (defensible parity).
2. Ship the absorb/pass-on fee toggle + free-Gathering pricing (organiser acquisition).
3. Add geo-addressable discovery pages (cheap, compounding, on-brand).

### On the founder refund note (`docs/NOTES.md`, 2026-07-27)
Two ideas — only one is adoptable as-is:
- ✅ **Refund toggle** (Quicket's per-event refund on/off) — adopt; cheap, organiser-friendly.
- ❌ **ZUKA holding funds 48h post-event** — that *is* the aggregator pattern above. Cannot ship
  without a formal ADR + `zuka-legal` + `zuka-security`, because it puts ZUKA in custody of vendor
  money (NPS Act exposure). Compliant path to the same goal: a **PSP-side hold/refund window
  (Flutterwave)** or a **vendor-direct reversal flow** ZUKA orchestrates without custodying cash.
  → Being worked up as an ADR candidate (see companion brief).

---

## 13. Sources

**Quicket (primary):**
- [quicket.co.ug/events/uganda](https://www.quicket.co.ug/events/uganda/)
- [Kampala events path](https://www.quicket.com/events/uganda/central-region/kampala/)
- [Uganda Terms & Community Guidelines](https://help.quicket.com/portal/en/kb/articles/website-terms-and-community-guidelines-uganda)
- [Privacy Policy](https://help.quicket.com/portal/en/kb/articles/privacy-policy)
- [Fee structure KB](https://help.quicket.com/portal/en/kb/articles/how-does-our-fee-structure-work)
- [Event payout KB](https://help.quicket.com/portal/en/kb/articles/your-event-payout)
- [Buy a ticket with a card](https://help.quicket.com/portal/en/kb/articles/buy-a-ticket-with-a-card)
- [Buy a ticket using Mobile Money](https://help.quicket.com/portal/en/kb/articles/buy-a-ticket-using-mobile-money)
- [How to create an event](https://help.quicket.com/portal/en/kb/articles/how-to-create-an-event)
- [Download the Quicket Go scanning app](https://help.quicket.com/portal/en/kb/articles/download-the-quicket-go-scanning-app)
- [Quicket Access Control (Google Play)](https://play.google.com/store/apps/details?id=com.quicket.quicketaccesscontrol)
- [Quicket consumer app (App Store)](https://apps.apple.com/us/app/quicket/id6760141034)
- [Creating discount & access codes](https://help.quicket.com/portal/en/kb/articles/creating-discount-and-access-codes)
- [Reserved seating (Organiser Academy)](https://blog.quicket.com/2019/08/27/quicket-event-starter-course-bonus-lesson-reserved-seating/)
- [Collect custom info at checkout](https://help.quicket.com/portal/en/kb/articles/collect-custom-information-from-guests)
- [Quicket API (help)](https://help.quicket.com/portal/en/kb/articles/api) · [API docs](https://docs.quicket.com/)
- [Refund policy](https://quicket.me/refund-policies/) · [refund KB](https://help.quicket.com/portal/en/kb/articles/can-i-get-a-refund)
- [Uganda football e-ticketing case study](https://blog.quicket.com/2018/06/29/case-study-going-for-goal-with-ugandan-footballs-e-ticketing-journey/)

**Corporate / ownership:**
- [Ticketmaster acquisition press release](https://business.ticketmaster.com/press-release/ticketmaster-expands-presence-in-africa-with-acquisition-of-quicket/)
- [Music Business Worldwide — acquisition](https://www.musicbusinessworldwide.com/ticketmaster-acquires-self-service-ticketing-platform-quicket-bolstering-african-presence1/)
- [Disrupt Africa — SA's Quicket acquired](https://disruptafrica.com/2024/07/25/sas-quicket-acquired-by-worlds-leading-ticket-marketplace-ticketmaster/)
- [Crunchbase — Quicket](https://www.crunchbase.com/organization/quicket-2)
- [Diligencia — Munyhub Online Ticketing Services](https://clarifiedby.diligenciagroup.com/company/summary/5021951-munyhub-online-ticketing-services--pty--ltd/)

**Third-party / market:**
- [Dignited — Quicket organizer walkthrough (UGX figures)](https://www.dignited.com/99762/quicket-how-to-create-and-sell-event-tickets-online/)
- [Dignited — Uganda e-ticketing companies](https://www.dignited.com/10131/5-companies-offering-online-electronic-ticket-payments-in-uganda/)
- [Pesapal Uganda ticketing](https://www.pesapal.com/ug/business/online/event-ticketing)
- [Ticketyo](https://ticketyo.com/)
- [Facebook @QuicketUG](https://www.facebook.com/QuicketUG/)

---

*Competitive intelligence, not legal advice. Regulatory and DPPA/NPS-Act points are flags for
qualified Ugandan counsel. Figures marked single-source require live-checkout corroboration before
external use.*
