---
lds_id: LDS-I-08
title: Law-Enforcement and Legal-Process Response Procedure
audience: internal
status: NOW
trigger: null
version: 1.0.0
effective_date: null
counsel_status: DRAFT
cl_matters: [CL-IP-05, CL-STRAT-06]
contingent_on: [CL-IP-05]
counterparty_role: null
jurisdiction: UG
language: [en]
requires_acceptance: false
supersedes: null
scope_note: Internal. How ZUKA handles a demand for data or action arriving from
  police, a court, a regulator, or a civil party. Paired with LDS-P-10, which handles
  reports arriving from people. Exempt from surface/acceptance_type/hash per spec
  §5.1 v2.1 — internal, requires_acceptance false, never bundled into the app.
---

# LDS-I-08 — Law-Enforcement and Legal-Process Response Procedure

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

**Matters relied on:** `CL-IP-05` (intermediary liability, moderation, child-safety
reporting, and specifically Q3 "what legal-process regime applies … and what is the
correct verification and response procedure" and Q4 "what counts as valid legal process")
· `CL-STRAT-06` (Legal Addendum 001 — which expressly asks counsel to deliver "a
law-enforcement/legal-process response procedure"; **this document is the input to that
deliverable, not a substitute for it**).

---

## 0. Why this exists before it is needed

The first demand will arrive without warning, probably by phone or in person, probably
addressed to the founder personally, and probably framed as urgent. A procedure written
in that moment is a procedure written under pressure by someone who wants the
conversation to end. This document exists so the answer is already decided.

## 1. Purpose and standing warning

**1.1** This procedure governs what ZUKA does when someone with, or claiming, legal
authority asks ZUKA to hand over data about a Person, to take content down, to preserve
records, or to identify someone.

**1.2 The one-line rule this whole document exists to protect:**

> **A request from the police is not, by itself, a lawful basis to disclose personal data.**
> Whether a given instrument compels disclosure is a legal question, answered by counsel
> on the specific document, not by the person holding it `[CL-IP-05]`.

The pressure in the room at the moment of a request is exactly the reason the procedure is
written down now, while nobody is in the room.

**1.3 What this procedure is not.** It does not state Uganda's legal-process regime — that
is `CL-IP-05` Q3/Q4, unanswered. It states ZUKA's **operating discipline** pending that
answer: authenticate, involve counsel, disclose the minimum, log everything.

**1.4 Ground truth.** `[[ENTITY]]` does not exist — ZUKA is **not incorporated** — so there
are **no officers, no company secretary, and no registered office** to receive service.
There is one human. Every role below therefore resolves to the founder by default, and
every such default is a gap, not a design `[CL-STRAT-06]`.

---

## 2. Scope — what this covers

| In scope | Out of scope |
|---|---|
| Court orders, warrants, summonses, subpoenas and witness summonses | Ordinary customer support requests |
| Written demands from a statutory body or regulator (PDPO, UCC, URA, Bank of Uganda, FIA) | Data-subject rights requests from the Person themselves — those run under `LDS-I-0A` P-21 / `CL-DPPA-03` |
| Police or other investigator requests, written or in person | Media enquiries |
| Preservation / "do not delete" requests | Civil disputes between two Persons where nobody has legal process — ZUKA's posture is **preserve and freeze, never arbitrate** `[CL-IP-05]` |
| Emergency requests asserting imminent risk to life or safety (§8) | |
| Foreign-authority requests, incl. via a foreign processor (§9) | |
| Child-safety matters (§13) — which have their own escalation | |

---

## 3. What may constitute valid legal process in Uganda

**3.1 This section is a triage aid, not a legal determination `[CL-IP-05]`.** The
categories below are how ZUKA sorts an incoming document so counsel can be briefed
quickly. Whether any of them compels ZUKA to disclose, and on what conditions, is
`CL-IP-05` Q4.

| Category | Typical form | ZUKA's default handling |
|---|---|---|
| **A — Judicial order** | An order, warrant, summons or production order issued by a court of competent jurisdiction, bearing a case number, the court's seal/stamp, a named judicial officer and a signature. **Includes a court order made in the course of private civil litigation** — see §3.1a. | Highest authority tier. Still authenticated (§5) and still counsel-reviewed (§6) before any disclosure `[CL-IP-05]` |
| **B — Statutory demand** | A written demand from a regulator or statutory body citing the **specific provision** that empowers it | Counsel must confirm the cited power actually reaches ZUKA's data and this requester `[CL-IP-05]` |
| **C — Police / investigator request** | A letter on letterhead, a form, a WhatsApp message, or an officer at the door | **Treated as a request, never as an order**, unless and until counsel says otherwise. See §6.2 `[CL-IP-05]` |
| **D — Preservation request** | "Do not delete X pending an order" | May be actioned as a **hold** without disclosure (§7). Holding is not disclosing |
| **E — Emergency** | Assertion of imminent risk to life or serious physical harm | Narrow exception, §8. Still logged, still reviewed after the fact |
| **F — Foreign authority** | Foreign court order, foreign police request, or a request served on a processor (Supabase, Flutterwave, Cloudflare) rather than on ZUKA | §9. A foreign order does not automatically bind a Ugandan controller `[CL-IP-05]` `[CL-DPPA-06]` |
| **G — Civil / private, no process** | Advocate's letter with no court order behind it, a private investigator, an organiser demanding an attendee's details | **No disclosure.** Refer the requester to lawful process. Never a discretionary hand-over `[CL-IP-05]` |

**3.1a Category A vs Category G, stated once so §14's bright line #4 is read correctly.**
A subpoena or order **issued by a court in the course of private litigation** is
Category A — it is authenticated (§5) and minimised (§11) exactly like any other
judicial order, and is not refused. Category G is the **no-process** requester: an
advocate's letter, a private investigator, or an organiser who simply asks, with
nothing a court has ordered behind the request. ZUKA is not a party to other people's
disputes and does not volunteer data into them, but a real court order in a civil
matter is process, not a favour to decline.

**3.2 A document that is invalid on its face is still logged and still answered.** ZUKA
does not ignore requests; it declines them in writing, with a reason, through §6.

---

## 4. Receipt and first response

**4.1 Single intake point.** All legal process is directed to `[[LEGAL_PROCESS_INTAKE]]`
(to be established; until it exists, `privacy@zukaapp.com` — whose routing must be
confirmed live, tracked as a §16 readiness action, not relied on as a settled address).
Anyone at ZUKA who receives a request by any other route forwards it there **the same
day** and does nothing else.

**4.2 Who may handle a demand:**

| Role | May |
|---|---|
| `[[LEGAL_PROCESS_RESPONDER]]` — founder at pilot scale | Receive, log, acknowledge, refer to counsel, authorise a response |
| Anyone else — staff, contractor, scanner operator, venue partner | Receive and log only. **No disclosure, no confirmation that a person is a user, no informal help.** |

**The script for everyone else, verbatim:**

> "I'm not able to deal with that. Please send it in writing to
> `[[LEGAL_PROCESS_INTAKE]]` and it will be handled."

Nothing further. Do not confirm whether someone has an account. That confirmation is
itself a disclosure of personal data.

**4.3 First 30 minutes — the person receiving the request:**

1. **Do not disclose anything. Do not confirm or deny** that a named person has a ZUKA
   account, has a ticket, attended a Gathering, or exists in the system. Acknowledging
   existence *is* disclosure.
2. **Do not sign anything.** Do not sign a receipt that contains an admission, an
   undertaking, or an agreed timescale.
3. **Take a complete copy** — every page, both sides, all annexes; photograph a physical
   document including any seal or stamp.
4. **Record the delivery facts**: date, time, how it arrived, who delivered it, name and
   rank/title given, force/unit/agency, badge or ID number, contact details, any case or
   file reference.
5. **Acknowledge receipt within `[[LEGAL_ACK_WINDOW]]`**, giving the holding response
   below and nothing else.
6. **Open a register entry** (§10) immediately, before doing anything else.

**4.4 The holding response — say exactly this, in writing where possible:**

> "Thank you. ZUKA takes legal process seriously and will respond properly. This request
> has been logged and referred for verification and legal review. A response will be
> provided to the contact details you have given. ZUKA is not able to confirm or deny any
> information about any individual at this point."

**4.5 If an officer is physically present and pressing for immediate access:** repeat
§4.4, give the intake contact, do not unlock a device, do not run a query, and do not
show a screen. If the officer asserts an emergency, go to §8 — which still does not
permit handing over a device or a login.

---

## 5. Authentication — mandatory, no exceptions

**No disclosure may be made on an unauthenticated request, however plausible it looks
`[CL-IP-05]`.** Impersonation of authority is a known, cheap attack, and it is the exact
attack this step defeats.

**5.1 Document checks**

- Is the issuing body identified and competent on the face of the document?
- Is there a case/file number, a date, a legible seal or stamp, and a signature with a
  printed name and title?
- Does it name **ZUKA / `[[ENTITY]]`** as the addressee, or is it addressed to someone else
  (a processor, a different company, a bank)?
- Does it specify **what data**, about **whom**, over **what period** — or is it open-ended?
- Does it cite the provision or authority relied on?
- Is there a deadline, and is it realistic?
- Is it signed, and by someone with authority to sign it?

**5.2 Independent channel check.** Contact the issuing body **through a verifiable
contact route that is not the one they gave you** — a published court registry number,
an official agency switchboard — **never the phone number or email printed on the
request**. Confirm: the case exists, the named officer exists and is assigned to it,
and the document was issued.

**5.3 Record the result.** Who was called, on what independently-sourced number, when, what
they confirmed, and the name of the person who confirmed it. An authentication that is not
recorded did not happen.

**5.4 If authentication fails or is inconclusive**, do not disclose. Respond in writing
that ZUKA cannot verify the request and invite re-service through a verifiable channel.
A demand failing these checks goes back for correction; keep the register entry open.

---

## 6. Who may respond, and the mandatory counsel step

**6.1 Authorised responder.** Only `[[LEGAL_PROCESS_RESPONDER]]` may send a substantive
response or authorise any disclosure. Because `[[ENTITY]]` does not exist and has no
officers, no such person is formally appointed today; the founder acts by default and this
gap is recorded here deliberately `[CL-STRAT-06]`. Nobody else — no contractor, no
organiser, no scanner operator, no future employee — may respond, and this must appear in
`LDS-E-01` when a first hire happens.

**6.2 Counsel review is mandatory before ANY disclosure.** No personal data leaves ZUKA in
response to legal process until `[[COUNSEL_OF_RECORD]]` has reviewed the request and
confirmed in writing (a) that it is valid and binding on ZUKA, (b) what it actually
compels, and (c) the minimum data that satisfies it `[CL-IP-05]`. This applies to
Category A judicial orders as much as to Category C police requests: an order can be
overbroad, misaddressed, or directed at data ZUKA does not hold. This procedure decides
how ZUKA behaves; it does not decide whether an order is valid, and ZUKA must not
decide that for itself.

**6.3 The narrow exception is §8 (imminent harm) only** — and even there, counsel is
notified as soon as reachable and reviews after the fact.

**6.4 Deadline pressure is managed, not obeyed blindly.** If a deadline expires before
counsel can review, the responder writes to the issuer stating that ZUKA is taking legal
advice, is not refusing, and requests a short extension. Silence is worse than a holding
letter; premature disclosure is worse than both. A demand that fails authentication or
counsel review is declined in writing, with a reason, through §5.4 and §6.2 — not acted
on and not ignored.

**6.5 Brief counsel with:** the full document, the §5 authentication record, a plain
statement of what ZUKA actually holds (from `LDS-I-0A` Part A), what it would take to
produce it, and the deadline.

---

## 7. Preservation and legal hold (holding is not disclosing)

**7.1** On receipt of any request in Categories A–F, **suspend routine deletion** of the
records in scope while the matter is open, even if the request itself turns out to be
invalid. Retention periods in `LDS-I-0A` Part B are paused for those records for the
duration of the hold `[CL-IP-05]`. **Diarise the expiry of every hold and do not extend
it indefinitely by default** — an open-ended hold is itself a retention decision that
needs the same review as any other.

**7.2 What helps here.** `public.domain_events` is append-only (ADR-015) — the underlying
event history cannot be altered or destroyed, by anyone, including ZUKA. That is a genuine
evidentiary strength and should be stated to counsel.

**7.3 What does not exist yet.** There is **no `legal_hold` flag in the schema** and no
mechanism that pauses a deletion job for specific records. The Bible's "preserve and
freeze, never arbitrate" posture with a legal-hold flag is **designed, not built**
`[CL-IP-05]`. Until it is, a hold is enforced manually by the responder — which works only
because retention deletion is also not automated yet. **Both must be built together**: the
day an automated deletion job ships, the hold flag must ship with it, or the first hold
will silently fail.

**7.4 Never destroy data because a request has arrived.** Deleting records in the face of
legal process is a separate and far more serious problem than the underlying matter.

**7.5 Preservation must not defeat an erasure request silently.** Where a preservation
hold under this section conflicts with a data-subject deletion request under `LDS-P-02`
clause 10, the hold takes precedence for the records in scope, but that fact is
**recorded against the erasure request itself**, and the Person is told what ZUKA can
lawfully tell them about why their request has not been completed in full
`[CL-DPPA-04]`. A hold is never allowed to make an erasure request quietly disappear.

---

## 8. Emergency / imminent-harm exception

**8.1 Scope.** Where there is a credible assertion of **imminent risk of death or serious
physical harm** to an identifiable person, `[[LEGAL_PROCESS_RESPONDER]]` may disclose the
minimum data reasonably necessary to prevent or mitigate that harm **before** the full
authentication and counsel steps complete. Whether Ugandan law recognises such a disclosure
ground, and on what conditions, is `CL-IP-05` `[CL-IP-05]` — this clause is ZUKA's
operating posture, not a claim about the law.

**8.2 Conditions, all of which must hold:**

- The risk is **imminent**, not general or historical.
- The requester is identified by name, rank and agency, even if not yet independently
  verified.
- The disclosure is **narrow**: only what addresses the emergency (e.g. whether a person
  is currently checked in at a specific Gathering, and where that Gathering is), never a
  bulk export, never account credentials, never a device, never a login.
- The decision is made by `[[LEGAL_PROCESS_RESPONDER]]` personally.

**8.3 Mandatory follow-up:**

1. Write the decision and its reasoning **contemporaneously** — before the adrenaline fades.
2. Notify counsel as soon as reachable, and in any event within 24 hours.
3. Complete §5 authentication retrospectively and record the outcome.
4. Ask the requester to follow up with proper process in writing.
5. Review at the next post-incident review (`LDS-I-0A` §C.10) whether the exception was
   correctly used. A pattern of emergency claims from one requester is itself a signal.

**8.4 The exception is not a shortcut. This exception is for danger to a human being. It
is not for urgency, convenience, an officer's insistence, or an ongoing investigation.**
If the harm is financial, reputational, or investigative convenience, this section does
not apply.

---

## 9. Foreign requests and requests served on processors

**9.1** A foreign court order or foreign police request does not automatically bind
`[[ENTITY]]` as a Ugandan controller. Route it to counsel with the question of whether a
mutual-legal-assistance or comity route is required `[CL-IP-05]` `[CL-STRAT-04]`. Do not
respond to a foreign requester directly.

**9.2 The exposure nobody controls.** All of ZUKA's data sits outside Uganda (`LDS-I-0A`
§0.2). A foreign authority may serve **Supabase, Cloudflare, Flutterwave, Africa's Talking,
Sentry, FCM or Mapbox** directly, and — absent a DPA — **no contract obliges any of them to
notify ZUKA, to resist, or to give ZUKA the chance to object** `[CL-DPPA-06]`. This is a
structural gap, not a hypothetical, and it is a required clause for `LDS-D-00`: government
requests must be notified to ZUKA where legally permitted, and the processor must not
volunteer data absent compulsion. This channel — not a direct foreign demand on ZUKA
itself — is the realistic exposure, since every processor holding ZUKA's data sits
outside Uganda.

**9.3** If ZUKA learns of a processor disclosure, log it in §10 as if it were a direct
request, and assess whether Persons should be told (§12).

---

## 10. Record-keeping — the legal-process register

**Every request is recorded, including those refused, withdrawn, unauthenticated, or
answered "we hold nothing" `[CL-IP-05]`.** Register location:
`[[LEGAL_REQUEST_REGISTER_LOCATION]]`. Retention: `[[RETENTION_LEGAL_REQUEST_LOG]]`. The
register itself contains personal data and is recorded as ROPA row P-22 in `LDS-I-0A`.

```
ref                   ZUKA-LP-<YYYY>-<NNN>
received_at           date/time and route of receipt
received_by           who took delivery
requester             agency/body, named individual, rank/title, ID number
requester_contact     as given (marked "as given — not verified")
category              A judicial | B statutory | C police | D preservation |
                      E emergency | F foreign | G civil (no process)
document              description; where the copy/photograph is stored
scope_requested       whose data, what data, what period
authenticated         yes | no | inconclusive — method, independent number used,
                      who confirmed, when (§5.3)
counsel_referred_at   date/time
counsel_advice        summary + where the written advice is filed
outcome               disclosed | partially disclosed | refused | withdrawn |
                      no responsive data | pending
data_disclosed        exact fields and record counts, by ROPA row (P-xx)
minimisation_note     what was requested but NOT disclosed, and why
legal_hold            records placed on hold; hold start; hold lifted (date); expiry
                      diarised (§7.1)
erasure_conflict      set where a hold under §7 overrides a pending erasure request;
                      cross-reference to the erasure request record (§7.5)
person_notified       yes | no | deferred — with the reason and the review date (§12)
emergency_used        yes/no; if yes, the §8.3 write-up reference
closed_at             date; by whom
```

**10.1 Minimum-necessary discipline is evidenced here.** The `minimisation_note` field
exists so that ZUKA can later show what it declined to give, not only what it gave.

---

## 11. Minimum-necessary disclosure

**11.1 The rule.** Disclose only the specific records that the validated process actually
compels, for the specific Persons and the specific period named. Never a table dump, never
"everything you have on him", never a whole Gathering's attendee list to answer a question
about one attendee `[CL-IP-05]`.

**11.1a Resist a demand that is** vaguely scoped, seeks data on people not named in it,
**appears to target lawful expression or lawful assembly**, or seeks **bulk data on
attendance at Gatherings**.

> **Attendance data deserves specific resistance.** Records of who was physically
> present at which Gathering, at a city scale, are capable of mapping association and
> movement. A bulk demand for them should be met with a request for narrowing and a
> counsel referral, not compliance `[CL-DPPA-11]`.

**11.2 What ZUKA can produce, mapped to `LDS-I-0A` Part A** — brief counsel with this so the
scope negotiation is concrete:

| If asked for | ZUKA actually holds | Notes |
|---|---|---|
| Identity of an account | `person`: `display_name`, `email` (optional), `phone_e164` (where later given), timestamps (P-01) | Email or display name is the primary identifier at sign-up; phone is not collected there |
| Whether X attended a Gathering | `ticket.status = CHECKED_IN` + `redeemed_at` + `gathering_id` (P-05, P-07) | This is movement data — the most sensitive linkage ZUKA holds `[CL-DPPA-11]` |
| A Person's movement history | Derivable across `ticket` rows (P-07) | Producing this is building a profile on request. Insist on a period limit and a specific justification |
| Payment records | Transaction reference only; the money data sits with **Flutterwave** (P-06) | ZUKA is not the payment record of origin. Say so — the requester may be at the wrong door |
| Message content | **Nothing.** SMS bodies are never stored; the dispatch ledger holds correlators and a scrubbed status code (P-09) | State plainly that the content does not exist |
| Device/location history | **Nothing.** Location is tap-gated and never stored (P-03) | |
| Who created a listing | `gathering.organiser_id` → `person` (P-04) | The common `CL-IP-05` content case |
| Trust assessment of a Person | `trust_profile` raw dimensions (P-19) | Raw dimensions are an **RLS invariant readable by no client role**. Disclosing them requires an explicit counsel decision, and ZUKA's position is that a trust state is not evidence of anything `[CL-IP-05]` |
| Credentials / access | `pin_hash` is bcrypt; passwords are held by Supabase Auth, not by ZUKA in plaintext | ZUKA cannot produce a password. Never create an account or grant access for a requester |

**11.3 Negotiate scope in writing, through counsel.** Where a request is overbroad, the
response is a written, reasoned narrowing proposal — not silent partial compliance and not
silent over-compliance.

**11.4 Format.** Produce a fixed export with a covering note stating exactly what is
included, the query basis, the period, and the date generated. **Where possible, prefer
disclosure of pseudonymous references over identifying data, and a targeted extract over
a database export.** Never grant direct database access, a login, an admin account, or a
device.

---

## 12. Notifying the affected Person

**12.1 Default: tell them.** ZUKA's posture is that a Person is told that their data was
disclosed, what was disclosed, and to whom — because a disclosure the subject never learns
of cannot be challenged by them `[CL-IP-05]`.

**12.2 Defer notification only where** the process itself prohibits notice, or where
counsel advises that notice would prejudice an active investigation or create a risk to
someone's safety `[CL-IP-05]`. Deferral is not permanent by default: record the
prohibition period and diarise it. **A prohibition that has expired is not a reason to
stay silent** — notify once it lapses.

**12.3 Never** notify where doing so would tip off a person suspected of harming a child
(§13) or of imminent violence (§8).

**12.4 Timing.** Where notice is given, give it **before** disclosure if the timetable
allows, so the Person has the practical opportunity to seek their own advice; otherwise
promptly afterwards.

**12.5 Content.** What was requested, by whom (where permitted), what ZUKA actually
disclosed, what it declined to disclose, the date, and the register reference.

---

## 13. Child-safety matters

**13.1** Child safety is a SOUL red line and takes priority over every convenience in this
procedure. Where a request or a report concerns child sexual abuse material or a child at
risk, escalate immediately to `[[LEGAL_PROCESS_RESPONDER]]` and to counsel.

**13.2** ZUKA's Moderation Constitution specifies image-hash matching and human review of
every child-safety flag; **none of it is built** — there is no reporting flow, no
moderation queue, no takedown mechanism `[CL-IP-05]`. Whether NCMEC is a correct or
sufficient reporting channel from Uganda, or whether a **mandatory domestic reporting
obligation and body** apply, is `CL-IP-05` Q2 and is unanswered `[CL-IP-05]`.

**13.3** Until answered: preserve everything, disclose nothing without counsel except under
§8, and do not delete the material — deletion may destroy evidence and may itself be an
offence.

---

## 14. Bright lines — never, under any circumstance

1. Never disclose without a completed §5 authentication and a §6.2 counsel confirmation —
   except under §8, which then requires the full §8.3 follow-up.
2. Never grant a requester a login, admin access, a device, or direct database access.
3. Never delete or alter records because a request arrived (§7.4).
4. Never disclose to a **Category G** requester with no court process behind them,
   however sympathetic (§3.1). A genuine court order made in civil litigation is
   Category A, not G, and is authenticated and minimised like any other judicial order
   (§3.1a) — this line is about the absence of process, not about the fact of a civil
   dispute.
5. Never confirm or deny that a named individual exists in ZUKA before §6.2 (§4.3.1).
6. Never let an unnamed or unrecorded person make the decision (§6.1).
7. Never accept the requester's own printed contact details as the verification channel
   (§5.2).
8. Never leave a request out of the register, including refused and withdrawn ones (§10).

---

## 15. Transparency reporting

**15.1** From `[[TRANSPARENCY_REPORT_START]]`, ZUKA publishes a periodic transparency
report at `[[TRANSPARENCY_REPORT_CADENCE]]`, in aggregate form only, containing:

- number of requests received, by category (A–G);
- number authenticated, and number that failed authentication;
- number where ZUKA disclosed in whole, in part, or refused;
- number where ZUKA held no responsive data;
- number of emergency disclosures under §8;
- number of Persons affected;
- number of preservation holds opened and lifted;
- number of Persons notified, and number of deferrals still open.

**15.2** No report identifies a Person, a case, or an individual officer. Whether Ugandan
law permits, restricts or compels any part of such a report — and whether any specific
request is subject to a non-disclosure obligation that would bar even aggregate reporting —
is a counsel question `[CL-IP-05]`. A zero report is still published: publishing "we
received none" establishes the baseline that makes a later non-zero report meaningful.

**15.3** The report is prepared from the §10 register, and counsel reviews the first
edition before publication. Review the log at least annually regardless of whether a
report is due to be published.

---

## 16. Readiness actions before launch

1. Establish `[[LEGAL_PROCESS_INTAKE]]` and confirm it is monitored — §4.1 fails without
   it. Confirm live whether `privacy@zukaapp.com` is in fact the correct routing, or
   whether a dedicated address is needed.
2. Create the §10 register file and record its location.
3. Identify `[[COUNSEL_OF_RECORD]]` and confirm an out-of-hours contact route — §6.2 assumes
   counsel is reachable inside a deadline.
4. Appoint `[[LEGAL_PROCESS_RESPONDER]]` the day `[[ENTITY]]` exists, and put the §14 bright
   lines into `LDS-E-01` for any future hire.
5. Print the §4.4 holding response and the §14 bright lines as a one-page card. A procedure
   that has to be looked up while an officer waits is a procedure that will not be followed.
6. Build the `legal_hold` mechanism **before** any automated retention deletion ships (§7.3).
7. Ask counsel for `CL-IP-05` Q3/Q4 early — this document's entire Category framework
   (§3.1) is provisional until they answer.

**Verify with qualified Ugandan legal counsel before proceeding.**

---

## Version block

```yaml
lds_id: LDS-I-08
title: Law-Enforcement and Legal-Process Response Procedure
version: 1.0.0
counsel_status: DRAFT
date: 2026-08-01
audience: internal
requires_acceptance: false
effective_date: null
supersedes: null
matters_relied_on:
  - CL-IP-05      # intermediary liability, moderation, child-safety reporting;
                  # Q3 legal-process regime + verification procedure; Q4 what counts
                  # as valid legal process
  - CL-STRAT-06   # Legal Addendum 001 — counsel is asked to deliver this procedure;
                  # this draft is the input, not the substitute
matters_referenced:
  - CL-DPPA-03, CL-DPPA-04, CL-DPPA-06, CL-DPPA-10, CL-DPPA-11, CL-LDS-01, CL-STRAT-02, CL-STRAT-04
open_placeholders:
  entity:    [[ENTITY]], [[ENTITY_ADDRESS]]
  people:    [[LEGAL_PROCESS_RESPONDER]], [[COUNSEL_OF_RECORD]], [[DPO_CONTACT]]
  channels:  [[LEGAL_PROCESS_INTAKE]], [[LEGAL_REQUEST_REGISTER_LOCATION]]
  windows:   [[LEGAL_ACK_WINDOW]]
  reporting: [[TRANSPARENCY_REPORT_START]], [[TRANSPARENCY_REPORT_CADENCE]]
  retention: [[RETENTION_LEGAL_REQUEST_LOG]]
governing_law_forum: [[GOVERNING_LAW_FORUM]]
related_instruments: LDS-I-0A, LDS-D-00, LDS-P-10, LDS-P-02, LDS-E-01, LDS-I-10
changelog:
  - "2026-07-27 | initial draft (2026-07-28 generation, bodies/)"
  - "2026-08-01 | generation merge per MERGE_PLAN_2026-07-31 (base 07-28, grafts from
     07-31: attendance/assembly resistance clause, pseudonymisation preference,
     preservation-vs-erasure interaction, role table + non-responder script,
     [[LEGAL_ACK_WINDOW]], civil-order clarification, expired-prohibition line,
     opening preamble). Retired per standard §6 alias rule: [[LEGAL_RESPONSE_LEAD]],
     [[LEGAL_CONTACT]], [[COUNSEL_CONTACT]]. Dropped: 'declining an invalid demand is
     not obstruction'; 'a foreign authority has no direct power over a Ugandan
     company' (see §9.2 for the actual exposure)."
```

*Subordinate to SOUL.md and ZukaBibleV4. Legal outputs are inputs for qualified Ugandan
counsel, never final advice (CLAUDE.md §8).*
