---
lds_id: LDS-I-08
title: Law-Enforcement and Legal-Process Response Procedure
audience: internal
version: 1.0.0
counsel_status: DRAFT
requires_acceptance: false
effective_date: null
cl_matters: [CL-IP-05, CL-STRAT-06]
scope_note: Internal. How ZUKA handles a demand for data or action arriving from police, a court, a regulator, or a civil party. Paired with LDS-P-10, which handles reports arriving from people.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# Law-Enforcement and Legal-Process Response Procedure

## 1. Why this exists before it is needed

The first demand will arrive without warning, probably by phone or in person, probably
addressed to the founder personally, and probably framed as urgent. A procedure
written in that moment is a procedure written under pressure by someone who wants the
conversation to end.

This document exists so the answer is already decided.

## 2. Standing position

**ZUKA does not hand over personal data on an informal request.** Not to a police
officer who calls, not to someone who arrives at a venue, not to a person who says
they are from a government body. The requirement is a written demand ZUKA can verify,
issued under a power that exists.

The one exception is clause 7 — imminent risk to life.

## 3. Who may handle a demand

| Role | May |
|---|---|
| `[[LEGAL_RESPONSE_LEAD]]` — founder at pilot scale | Receive, log, acknowledge, refer to counsel, authorise a response |
| Anyone else — staff, contractor, scanner operator, venue partner | Receive and log only. **No disclosure, no confirmation that a person is a user, no informal help.** |

**The script for everyone else, verbatim:**

> "I'm not able to deal with that. Please send it in writing to `[[LEGAL_CONTACT]]`
> and it will be handled."

Nothing further. Do not confirm whether someone has an account. That confirmation is
itself a disclosure of personal data.

## 4. On receipt

Log immediately, before assessing: date and time, who delivered it, which authority,
what is demanded, what deadline is stated, and where the paper now is. Photograph it.

Acknowledge receipt within **[[LEGAL_ACK_WINDOW]]** without agreeing to anything.

**Refer to counsel** at **[[COUNSEL_CONTACT]]** for anything other than clause 7. This
procedure decides how ZUKA behaves; it does not decide whether an order is valid, and
ZUKA must not decide that for itself.

## 5. Validating a demand

Before any disclosure, establish and record:

1. **Who** is demanding — the authority, the named officer, a verifiable contact route
   that is not the one they gave you.
2. **Under what power** — the statute or rule relied on. A demand citing nothing is
   not a demand.
3. **What exactly** is sought — specific accounts, specific records, a specific period.
4. **Whether it is signed** and by someone with authority to sign it.
5. **Whether a court has ordered it**, or whether it is a request ZUKA may decline.

A demand failing any of these goes back for correction. Declining an invalid demand is
not obstruction.

## 6. What ZUKA discloses

**The minimum the demand actually requires.** Not the account, when the demand is for
one record. Not all logs, when the demand is for one date.

Record what was disclosed, to whom, under what authority, and who authorised it. This
record is permanent.

**Where possible, prefer** disclosure of pseudonymous references over identifying
data, and a targeted extract over a database export.

**Resist a demand that is** vaguely scoped, seeks data on people not named in it,
appears to target lawful expression or lawful assembly, or seeks bulk data on
attendance at Gatherings.

> **Attendance data deserves specific resistance.** Records of who was physically
> present at which Gathering, at a city scale, are capable of mapping association and
> movement. A bulk demand for them should be met with a request for narrowing and a
> counsel referral, not compliance `[CL-DPPA-11]`.

> `[[PLACEHOLDER]]` Counsel to advise which Ugandan powers compel disclosure by an
> operator of this kind, which permit refusal pending a court order, what penalties
> attach to non-compliance, and whether any obligation to retain or intercept applies
> `[CL-IP-05]`.

## 7. Emergency — imminent risk to life

Where there is credible reason to believe a person faces imminent risk of death or
serious physical harm, `[[LEGAL_RESPONSE_LEAD]]` may disclose what is necessary to
prevent it, without waiting for paper.

Conditions: disclose only what addresses the emergency; record the basis contemporaneously,
including who claimed what; refer to counsel within 24 hours after; notify the person
afterwards unless clause 8 prevents it.

**This exception is for danger to a human being. It is not for urgency, convenience,
an officer's insistence, or an ongoing investigation.**

## 8. Telling the person

**Default: we tell them.** A person whose data ZUKA disclosed is told what was
disclosed, to whom, and when.

**We do not, where** a court or a valid legal instrument prohibits it, or telling them
would create a risk to someone's life or to a child-safety investigation.

Where notice is prohibited for a period, record the period and diarise it. Notify when
it lapses. A prohibition that has expired is not a reason to stay silent.

## 9. Preservation demands

A demand to preserve, without a demand to disclose, is answered by preserving — it is
lower-risk than disclosure and buys time. Preserve the specified records, log it,
diarise the expiry, and do not extend it indefinitely by default.

Preservation must not be allowed to defeat a data-subject deletion request silently:
if a preservation demand blocks an erasure, that is recorded against the request and
the person told what we can lawfully tell them `[CL-DPPA-04]`.

## 10. Requests from outside Uganda

A foreign authority has no direct power over a Ugandan company. Route through counsel;
do not respond directly `[CL-STRAT-04]`.

## 11. Civil demands

Subpoenas and orders in private litigation follow the same validation as clause 5 and
the same minimisation as clause 6. ZUKA is not a party to other people's disputes and
does not volunteer data into them.

## 12. Record and review

Every demand — including those declined and those withdrawn — is logged permanently:
what was sought, what was given, who authorised it, and whether the person was told.

Review the log annually. Once volume makes it meaningful, publish a transparency
summary in aggregate, naming no one.

## Version block

| Field | Value |
|---|---|
| Instrument | LDS-I-08 — Law-Enforcement and Legal-Process Response Procedure |
| Version | 1.0.0 |
| Counsel status | DRAFT |
| Effective date | null — not in force |
| Prepared | ZUKA preparatory work product, drafting assistance used |

**Unresolved placeholders:** `[[LEGAL_RESPONSE_LEAD]]` `[[LEGAL_CONTACT]]`
`[[COUNSEL_CONTACT]]` `[[LEGAL_ACK_WINDOW]]` plus the open position at clause 6.
