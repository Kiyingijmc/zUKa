> **ARCHIVED — 2026-08-01.** This is the 2026-07-28 pre-merge draft, superseded by
> the merge documented in `docs/legal/lds/MERGE_PLAN_2026-07-31.md`. The current
> instrument lives under `docs/legal/lds/instruments/`. Kept for historical record
> only — not part of the LDS manifest, not the graft source for any future edit.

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
---

# LDS-P-10 — Notice-and-Takedown & Repeat-Infringer Policy

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

## 1. Purpose

ZUKA carries content created by third parties. This policy states how a rights-holder
tells ZUKA that content on the platform infringes their rights, what ZUKA does when told,
how the person who posted it answers back, and how ZUKA handles someone who keeps doing
it. It exists so the first bad listing is handled by a written process rather than ad hoc
[CL-IP-05].

**This policy states no conclusion about ZUKA's liability for third-party content.**
Whether a safe-harbour equivalent exists in Uganda, and on what conditions, is with
counsel [CL-IP-05]. Nothing here should be read as ZUKA claiming one.

## 2. Parties and roles

- **ZUKA** — [[ENTITY]], [[ENTITY_ADDRESS]]. Operates the platform; hosts and displays
  content submitted by others.
- **Poster** — the Person, organiser or vendor who submitted the content.
- **Notifier** — the rights-holder, or their authorised agent, submitting a complaint.

ZUKA is not a court. ZUKA does not decide who owns a copyright or a trade mark. ZUKA
decides one narrower thing: whether content stays visible on ZUKA while a dispute runs.

## 3. Scope — what this covers

3.1 This policy applies to content displayed on ZUKA, including:

- Gathering titles, descriptions and other free-text fields;
- posters, banners and other Gathering artwork, including artwork produced from ZUKA's
  own resource templates;
- vendor listings, vendor names, product names and vendor artwork;
- venue listings and venue descriptions;
- share images ZUKA generates from the above.

3.2 It covers claims that content **infringes intellectual property** (copyright, trade
mark, or other rights in the material) [CL-IP-04]. Claims that content is unlawful for
other reasons — defamation, fraud, impersonation, or a court/regulator demand — are
routed to the legal-process procedure (`LDS-I-08`) and, where a child is involved, to
§8 below.

3.3 Personal-data complaints ("this listing shows my details / my face") are
data-subject requests, not takedown notices. They are handled under `LDS-P-02` and go to
[[DPO_CONTACT]].

3.4 **Current state, stated plainly:** no image-upload path is built today, and no
moderation queue, reporting flow or takedown mechanism exists in the product. This policy
is written ahead of those surfaces so they are built against it, rather than the reverse
[CL-IP-04, CL-IP-05].

## 4. Definitions

- **Notice** — a complaint under §5 that contains every required element.
- **Counter-notice** — the Poster's answer under §7.
- **Substantiated notice** — a Notice that a ZUKA human reviewer, having considered any
  counter-notice, has upheld.
- **Restriction** — removing content from public display, or unpublishing a Gathering.
  It is never automatic and never permanent by default.

## 5. How a rights-holder submits a Notice

5.1 Send a Notice to **[[TAKEDOWN_CONTACT]]**. There is no fee.

5.2 A Notice must contain **all** of the following. An incomplete Notice is not refused
outright — ZUKA will say what is missing and the clock in §6 starts when the Notice is
complete [CL-IP-04]:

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

5.3 **Bad-faith notices.** By submitting a Notice the Notifier confirms it is made in
good faith. A Notice known to be false, or used to suppress a competitor's Gathering, may
itself carry liability for the Notifier and may cause ZUKA to decline to act on further
notices from the same source [CL-IP-04].

## 6. What ZUKA does, and when

6.1 ZUKA acknowledges a complete Notice within [[TAKEDOWN_RESPONSE_WINDOW]].

6.2 A ZUKA human reviewer assesses the Notice. Automated tooling may **flag, sort or
prioritise**; it never decides. Enforcement and revocation are human acts — systems
flag, people act (ADR-014) [CL-IP-05].

6.3 Possible outcomes:

- **No action** — the Notice does not disclose an infringement, or is out of scope. ZUKA
  tells the Notifier why.
- **Restriction** — the content is removed from public display pending the process below.
- **Referred** — the matter needs a decision ZUKA cannot make (competing ownership
  claims, live litigation). ZUKA tells both sides and does not arbitrate.

6.4 Where ZUKA restricts content, ZUKA notifies the Poster, tells them what was
restricted and why, passes on the substance of the Notice, and tells them about §7.

6.5 A restriction never destroys the Poster's own record of the Gathering, and never
invalidates a ticket a Person already holds. Attendance and admission are not IP
questions; a restricted poster image does not close a door on a ticket holder.

6.6 ZUKA keeps a record of every Notice, the reviewer's decision, the reason, and the
date. That record is appended, not overwritten (ADR-015).

> **OPEN — counsel question (High).** The response window Ugandan law requires or
> permits, and ZUKA's liability window once notified, are unresolved [CL-IP-04 Q2].
> [[TAKEDOWN_RESPONSE_WINDOW]] and [[COUNTER_NOTICE_WINDOW]] must not be filled with a
> guess, and this instrument may not reach CLEARED while they survive.
> Verify with qualified Ugandan legal counsel before proceeding.

## 7. Counter-notice

7.1 A Poster whose content was restricted may send a counter-notice to
[[TAKEDOWN_CONTACT]] within [[COUNTER_NOTICE_WINDOW]], containing:

1. Their name, address, email and telephone number.
2. Identification of the restricted content.
3. Why they believe the restriction is wrong — for example that they hold the rights, hold
   a licence, or that the use is permitted.
4. A statement that the information is accurate.
5. Their signature (electronic is accepted).

7.2 ZUKA passes the counter-notice to the Notifier and a human reviewer reconsiders. If
the reviewer restores the content, ZUKA tells both sides. If the reviewer maintains the
restriction, ZUKA says so and says why.

7.3 ZUKA's decision is about **visibility on ZUKA only**. It settles nothing between the
parties and neither side gives up any right by using this process.

## 8. Child safety — separate and non-negotiable

8.1 Content that sexually exploits or endangers a child is not handled through §§5–7. It
is removed on identification, and **every** child-safety flag receives human review — no
such flag is ever closed by an automated system.

8.2 ZUKA preserves the material and associated records for lawful disclosure and does not
return it to public display pending review.

> **OPEN — counsel question (High).** The correct mandatory reporting channel and body
> for a Ugandan operator — including whether reporting to an overseas body such as NCMEC
> is sufficient, additional to, or no substitute for a domestic obligation — is
> unresolved [CL-IP-05 Q2], as is the preservation-and-disclosure procedure.
> Verify with qualified Ugandan legal counsel before proceeding.

## 9. Repeat infringers

9.1 ZUKA records substantiated notices against the Poster's account.

9.2 **There are no automated bans.** No counter, threshold or score suspends an account,
withdraws a capability, or removes a Gathering by itself. A repeat pattern produces a
**flag for a human reviewer**; a named human decides, records the reason, and that
decision is what takes effect (ADR-014) [CL-IP-05].

9.3 On review, a human reviewer may: warn the Poster; restrict specific content; withdraw
the ability to publish new Gatherings or listings; or, in a serious or persistent case,
close the account. Before any capability is withdrawn, the Poster is told and given a
chance to answer, unless doing so would frustrate a legal obligation.

9.4 The reference point for "repeat" is [[REPEAT_INFRINGER_THRESHOLD]] substantiated
notices — a review trigger, not an automatic consequence.

9.5 A notice that is withdrawn, successfully counter-noticed, or found unsubstantiated
does **not** count. Enforcement runs on substantiated notices only.

9.6 Nothing in this section is a trust score. Trust in ZUKA is a state, never a number,
and no enforcement record is exposed as a rating of any Person.

## 10. Data and privacy

10.1 A Notice contains the Notifier's personal data. ZUKA processes it to handle the
complaint and to keep a record of how it was handled, and passes its substance to the
Poster so they can answer — the process does not work otherwise. ZUKA does not publish
notices.

10.2 Records under this policy are hosted outside Uganda (London), engaging DPPA
cross-border transfer obligations; see `LDS-P-02` [CL-IP-05].

10.3 Retention of notice records is set in the DPPA ops annex (`LDS-I-0A`).

## 11. Money

Submitting a Notice or a counter-notice is free. ZUKA charges nothing for handling either
and offers no payment for reporting. Restriction of content does not, by itself, create
any refund entitlement to any Person or organiser; refund terms live in `LDS-P-03` and
`LDS-O-03`. Paid ticketing is disabled at the date of this draft.

## 12. Disputes and governing law

This policy is governed by [[GOVERNING_LAW_FORUM]]. It is an internal platform process,
not an arbitration agreement and not a substitute for a court. ZUKA's posture is to
preserve and freeze, never to arbitrate, and to act on valid legal process through
`LDS-I-08` [CL-IP-05].

## 13. Contact

Notices and counter-notices: **[[TAKEDOWN_CONTACT]]**
Data-protection matters: **[[DPO_CONTACT]]**
Postal: [[ENTITY]], [[ENTITY_ADDRESS]]

## 14. Version block

```
lds_id:         LDS-P-10
version:        1.0.0
counsel_status: DRAFT
date:           2026-07-27
matters:        CL-IP-04 (user-uploaded posters/templates: rights, takedown, licensing),
                CL-IP-05 (intermediary liability, moderation, child-safety reporting)
placeholders:   [[ENTITY]] [[ENTITY_ADDRESS]] [[TAKEDOWN_CONTACT]] [[DPO_CONTACT]]
                [[TAKEDOWN_RESPONSE_WINDOW]] [[COUNTER_NOTICE_WINDOW]]
                [[REPEAT_INFRINGER_THRESHOLD]] [[GOVERNING_LAW_FORUM]]
```
