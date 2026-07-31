---
lds_id: LDS-P-10
title: ZUKA Notice-and-Takedown & Repeat-Infringer Policy
audience: person
status: NOW
trigger: null
version: 1.0.0
effective_date: null
counsel_status: DRAFT
cl_matters: [CL-IP-04, CL-IP-05]
contingent_on: [CL-IP-05]
counterparty_role: null
jurisdiction: UG
language: [en]
surface: [settings_legal]
requires_acceptance: false
acceptance_type: notice-only
supersedes: null
hash: null   # computed at manifest build; body only, canonical form (acceptance model §5)
scope_note: Person-facing. The route by which anyone tells ZUKA that Content breaches
  their rights or the Terms, and what ZUKA does next. Paired with LDS-I-08, which
  handles demands arriving from authorities rather than from people.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# LDS-P-10 — Notice-and-Takedown & Repeat-Infringer Policy

## 1. Purpose

ZUKA carries content created by third parties. This policy states how a rights-holder
tells ZUKA that content on the platform infringes their rights, what ZUKA does when told,
how the person who posted it answers back, and how ZUKA handles someone who keeps doing
it. It exists so the first bad listing is handled by a written process rather than ad hoc
[CL-IP-05]. It applies alongside the Terms of Service (`LDS-P-01`), whose Acceptable-use
clause sets out what may not be posted in the first place.

**This policy states no conclusion about ZUKA's liability for third-party content.**
Whether a safe-harbour equivalent exists in Uganda, and on what conditions, is with
counsel [CL-IP-05]. Nothing here should be read as ZUKA claiming one.

## 2. Parties and roles

- **ZUKA** — [[ENTITY]], [[ENTITY_ADDRESS]]. Operates the platform; hosts and displays
  content submitted by others.
- **Poster** — the Person, organiser or vendor who submitted the content.
- **Notifier** — the person reporting it, whether a rights-holder, an affected Person,
  or their authorised agent.

ZUKA is not a court. ZUKA does not decide who owns a copyright or a trade mark, and does
not adjudicate harassment, defamation or contract disputes between third parties. ZUKA
decides one narrower thing: whether content stays visible on ZUKA while a dispute runs.

## 3. Scope — what this covers

3.1 This policy applies to content displayed on ZUKA, including:

- Gathering titles, descriptions and other free-text fields;
- posters, banners and other Gathering artwork, including artwork produced from ZUKA's
  own resource templates;
- vendor listings, vendor names, product names and vendor artwork;
- venue listings and venue descriptions;
- share images ZUKA generates from the above.

Template-derived artwork and ZUKA-generated share images are treated as the Poster's
Content, not ZUKA's own speech — a distinction not yet put to counsel [CL-IP-05].

3.2 **What can be reported.** Six categories are handled through this policy, with the
first — intellectual property — carrying the formal Notice machinery in §5 below, and
the rest carrying the same intake with lighter elements:

- **Rights infringed** — copyright, trade mark, or other IP in a photograph, artwork,
  design, music, logo or mark used without permission [CL-IP-04].
- **Impersonation** — someone posing as you, your business, or your Gathering.
- **Unlawful content** — content that breaks Ugandan law for a reason other than IP.
- **Harm to a person** — harassment, threats, incitement, or content endangering
  someone.
- **Child safety** — see §7, which has its own faster route.
- **Privacy** — personal information posted without a basis. A request about your own
  data held by ZUKA is a data-subject request, not a takedown notice, and goes through
  `LDS-P-02` clause 10 to [[DPO_CONTACT]] instead.

A report in the non-IP categories should say where the content is, which category
applies, your standing (why you are the right person to report it), and your contact
details. ZUKA may come back for more if a report is too thin to act on, and does not
require a particular form of words for these categories.

A demand arriving from a court, a regulator or law enforcement — rather than from a
person — is not a report under this policy at all; it is routed to `LDS-I-08`.

3.3 Personal-data complaints are handled as in §3.2 above.

3.4 **Current state, stated plainly:** no image-upload path is built today, and no
moderation queue, reporting flow or takedown mechanism exists in the product. This policy
is written ahead of those surfaces so they are built against it, rather than the reverse
[CL-IP-04, CL-IP-05].

## 4. Definitions

- **Notice** — an IP complaint under §5 that contains every required element.
- **Report** — a complaint in one of the other five §3.2 categories.
- **Counter-notice** — the Poster's answer under §6.
- **Substantiated notice** — a Notice or Report that a ZUKA human reviewer, having
  considered any counter-notice, has upheld.
- **Restriction** — removing content from public display, or unpublishing a Gathering.
  It is never automatic and never permanent by default.

## 5. How a Notice or Report is submitted, and what ZUKA does

5.1 Send to **[[TAKEDOWN_CONTACT]]**. There is no fee.

5.2 An IP Notice must contain **all** of the following, proposed elements pending
counsel confirmation against Ugandan law — including whether the Electronic
Transactions Act 2011 Part V (ss.29–33) supplies a statutory form, a designated-agent
requirement, or a "reasonable time" response standard that should govern this clause
instead of the list below:

1. The Notifier's full name, postal address, email address and telephone number.
2. Identification of the work or mark relied on, and the basis on which the Notifier
   holds the rights (owner, exclusive licensee, or authorised agent — if agent, for whom).
3. Identification of the ZUKA content complained of, precise enough for ZUKA to find it:
   the Gathering or vendor listing name, and the in-app link or share link.
4. What the Notifier wants: removal, correction, or attribution.
5. A statement that the Notifier believes in good faith that the use is not authorised by
   the rights-holder, its agent, or the law.
6. A statement that the information in the Notice is accurate.
7. The Notifier's signature (electronic is accepted).

A Report in one of the other five categories needs only what §3.2 asks for. An
incomplete Notice or Report is not refused outright — ZUKA will say what is missing and
the clock below starts when it is complete [CL-IP-04].

> `[[PLACEHOLDER]]` Counsel to confirm what a Notice must contain, what declaration a
> Notifier must give for ZUKA to rely on it, and whether any statutory form applies
> under Ugandan law — including the Electronic Transactions Act 2011 Part V question
> above [CL-IP-05].

5.3 **What ZUKA does:**

| Stage | What happens | Target |
|---|---|---|
| Acknowledge | ZUKA confirms the Notice or Report was received | [[TAKEDOWN_RESPONSE_WINDOW]] |
| Assess | A human reviewer — never a system — reads the Notice or Report and the content | Same window |
| Act | No action, restriction, or referral (see below) | Same window |
| Tell you | ZUKA tells the Notifier or reporter what was decided | On decision |
| Tell them | ZUKA tells the Poster what was restricted and why, and passes on the substance of the complaint | On restriction |

Automated tooling may **flag, sort or prioritise**; it never decides. Enforcement and
revocation are human acts — systems flag, people act (ADR-014) [CL-IP-05].

**Interim removal.** Where content appears to present a risk of serious harm, ZUKA may
remove it while it assesses, and restores it if the assessment does not bear the report
out.

**What ZUKA does not do.** ZUKA does not decide who owns a disputed copyright,
adjudicate a contract between an Organiser and a designer, or resolve a defamation
claim. Where a report turns on a question like that, ZUKA says so and points to the
route that can decide it — typically a court, or `LDS-I-08` if a legal demand follows.

5.4 Possible outcomes:

- **No action** — the complaint does not disclose an infringement or breach, or is out
  of scope. ZUKA tells the Notifier or reporter why.
- **Restriction** — the content is removed from public display pending the process
  below.
- **Referred** — the matter needs a decision ZUKA cannot make (competing ownership
  claims, live litigation). ZUKA tells both sides and does not arbitrate.

5.5 A restriction never destroys the Poster's own record of the Gathering, and never
invalidates a ticket a Person already holds. Attendance and admission are not IP
questions; a restricted poster image does not close a door on a ticket holder. **A
closed account does not delete a held Ticket** — someone already holding a valid Ticket
to a Gathering is not locked out of the door by an account action taken against someone
else, including where that action was taken against a different Person entirely.

5.6 ZUKA keeps a record of every Notice and Report, the reviewer's decision, the reason,
and the date. That record is appended, not overwritten (ADR-015). Whether the volume of
IP takedowns under this policy joins the aggregate transparency report published under
`LDS-I-08` §15, or is reported separately, is not yet decided.

> **OPEN — counsel question (High).** The response window Ugandan law requires or
> permits, and ZUKA's liability window once notified, are unresolved [CL-IP-04 Q2].
> [[TAKEDOWN_RESPONSE_WINDOW]] and [[COUNTER_NOTICE_WINDOW]] must not be filled with a
> guess, and this instrument may not reach CLEARED while they survive.
> Verify with qualified Ugandan legal counsel before proceeding.

## 6. Counter-notice

6.1 A Poster whose content was restricted may send a counter-notice to
[[TAKEDOWN_CONTACT]] within [[COUNTER_NOTICE_WINDOW]], containing:

1. Their name, address, email and telephone number.
2. Identification of the restricted content.
3. Why they believe the restriction is wrong — for example that they hold the rights,
   hold a licence, or that the use is permitted.
4. A statement that the information is accurate.
5. Their signature (electronic is accepted).

6.2 ZUKA passes the counter-notice to the Notifier and a human reviewer reconsiders. If
the reviewer restores the content, ZUKA tells both sides and the strike under §8 does
not count. If the reviewer maintains the restriction, ZUKA says so and says why.

6.3 ZUKA's decision is about **visibility on ZUKA only**. It settles nothing between the
parties and neither side gives up any right by using this process.

> `[[PLACEHOLDER]]` Counsel to confirm whether a formal counter-notice procedure, with
> any consequences for ZUKA's position, is available or advisable in Uganda, or whether
> Ugandan law contemplates a different mechanism entirely [CL-IP-05].

## 7. Child safety — separate and non-negotiable

7.1 Content involving the sexualisation, endangerment or exploitation of a child is not
handled through §§5–6. It goes to **human review immediately, ahead of every other
queue**, and every child-safety flag receives human review — no such flag is ever
closed by an automated system. Content is removed on identification and is not
restored on the basis of a reply alone.

7.2 ZUKA preserves the material and associated records for lawful disclosure and does
not return it to public display pending review.

7.3 Report to [[TAKEDOWN_CONTACT]], marked urgent. **If a child is in immediate danger,
contact the Uganda Police first — not ZUKA.**

> **OPEN — counsel question (High).** The correct mandatory reporting channel and body
> for a Ugandan operator — including whether reporting to an overseas body such as NCMEC
> is sufficient, additional to, or no substitute for a domestic obligation — is
> unresolved [CL-IP-05 Q2], as is the preservation-and-disclosure procedure and whether
> ZUKA may state a duty to "report to the competent authorities" before that channel is
> known.
> Verify with qualified Ugandan legal counsel before proceeding.

## 8. Repeat infringers

8.1 ZUKA records substantiated Notices and Reports against the Poster's account.

8.2 **There are no automated bans.** No counter, threshold or score suspends an account,
withdraws a capability, or removes a Gathering by itself. A repeat pattern produces a
**flag for a human reviewer**; a named human decides, records the reason, and that
decision is what takes effect (ADR-014) [CL-IP-05].

8.3 On review, a human reviewer may: warn the Poster; restrict specific content; withdraw
the ability to publish new Gatherings or listings; or, in a serious or persistent case,
close the account. Before any capability is withdrawn, the Poster is told and given a
chance to answer, unless doing so would frustrate a legal obligation. Serious breaches —
child-safety breaches, credible threats of violence, and fraudulent Gatherings — may
result in closure at the first substantiated notice, skipping the graduated steps below.

> PROPOSED — not operative. The table below is ZUKA's own working proposal for what
> "repeat" means in practice. It is not policy until counsel rules and the tokens below
> are resolved; nothing in this instrument authorises acting on these numbers today.
>
> | Substantiated notices | Proposed consequence |
> |---|---|
> | 1 | Content removed. Notice explaining what and why. |
> | 2 | Content removed. Formal warning that the next one restricts the account. |
> | 3 | Account restricted — no posting, no publishing a Gathering. Existing Tickets keep working. |
> | 4 | Account closed. |
>
> Proposed strike expiry: [[STRIKE_EXPIRY]] — ZUKA's working figure is 24 months,
> offered to counsel for overruling. The reference point for "repeat" at any step is
> [[REPEAT_INFRINGER_THRESHOLD]] substantiated notices — a review trigger, not an
> automatic consequence, whatever numbers this table is eventually resolved to.

8.4 A notice or report that is withdrawn, successfully counter-noticed, or found
unsubstantiated does **not** count. Enforcement runs on substantiated notices only, and
a strike overturned on review under §6 is removed and does not count.

8.5 Nothing in this section is a trust score. Trust in ZUKA is a state, never a number,
and no enforcement record is exposed as a rating of any Person.

## 9. Abusing this process

Filing reports known to be false, or using takedown to suppress a competitor's lawful
Gathering, is itself a breach of the Terms (`LDS-P-01`, Acceptable use) and is treated
under §8 above, against the person who filed the false report.

## 10. Data and privacy

10.1 A Notice or Report contains the Notifier's personal data. ZUKA processes it to
handle the complaint and to keep a record of how it was handled, and passes its
substance to the Poster so they can answer — the process does not work otherwise. ZUKA
does not publish notices.

10.2 Records under this policy are hosted outside Uganda (London), engaging DPPA
cross-border transfer obligations; see `LDS-P-02` [CL-IP-05].

10.3 Retention of notice records is set in the DPPA ops annex (`LDS-I-0A`), including
the moderation-record retention token [[RETENTION_MODERATION_RECORD]] and, for
child-safety records specifically, [[RETENTION_CHILD_SAFETY]].

## 11. Money

Submitting a Notice or Report, or a counter-notice, is free. ZUKA charges nothing for
handling either and offers no payment for reporting. Restriction of content does not, by
itself, create any refund entitlement to any Person or organiser; refund terms live in
`LDS-P-03` and `LDS-O-03`. Paid ticketing is disabled at the date of this draft.

## 12. Disputes and governing law

This policy is governed by [[GOVERNING_LAW_FORUM]]. It is an internal platform process,
not an arbitration agreement and not a substitute for a court. ZUKA's posture is to
preserve and freeze, never to arbitrate, and to act on valid legal process through
`LDS-I-08` [CL-IP-05].

ZUKA hosts content that other people create and does not review it before it appears.
This policy states no conclusion about ZUKA's liability for that content (§1); the
question is with counsel and is not answered by resolving a placeholder.

## 13. Contact

Notices and reports: **[[TAKEDOWN_CONTACT]]**
Data-protection matters: **[[DPO_CONTACT]]**
General: **[[SUPPORT_CONTACT]]**
Postal: [[ENTITY]], [[ENTITY_ADDRESS]]

## 14. Version block

```
lds_id:         LDS-P-10
version:        1.0.0
counsel_status: DRAFT
date:           2026-08-01
matters:        CL-IP-04 (user-uploaded posters/templates: rights, takedown, licensing),
                CL-IP-05 (intermediary liability, moderation, child-safety reporting,
                Electronic Transactions Act 2011 Part V research item)
placeholders:   [[ENTITY]] [[ENTITY_ADDRESS]] [[TAKEDOWN_CONTACT]] [[DPO_CONTACT]]
                [[SUPPORT_CONTACT]] [[TAKEDOWN_RESPONSE_WINDOW]]
                [[COUNTER_NOTICE_WINDOW]] [[REPEAT_INFRINGER_THRESHOLD]]
                [[STRIKE_EXPIRY]] [[GOVERNING_LAW_FORUM]] [[RETENTION_MODERATION_RECORD]]
                [[RETENTION_CHILD_SAFETY]]
changelog:      2026-07-27 | initial draft (2026-07-28 generation, bodies/)
                2026-08-01 | generation merge per MERGE_PLAN_2026-07-31 (base 07-28,
                grafts from 07-31: six-category report taxonomy, stage table, child-
                safety fast lane, strike ladder demoted to PROPOSED, [[ABUSE_CONTACT]]
                and [[INTERMEDIARY_POSITION]] retired per standard §6 alias rule)
```
