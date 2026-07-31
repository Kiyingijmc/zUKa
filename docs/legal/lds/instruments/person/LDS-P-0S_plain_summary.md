---
lds_id: LDS-P-0S
title: Plain Summary (sign-up surface)
audience: person
status: NOW
trigger: null
version: 1.0.0
effective_date: null
counsel_status: DRAFT
cl_matters: [CL-DPPA-05]
contingent_on: [CL-DPPA-02]
counterparty_role: null
jurisdiction: UG
language: [en, lg]
governing_text: English
translations: [lg]
translation_status: PENDING-HUMAN
surface: [signup_consent, settings_legal]
requires_acceptance: false
acceptance_type: notice-only
supersedes: null
hash: null   # computed at manifest build; body only, canonical form (acceptance model §5)
scope_note: The ~150-word summary shown at sign-up in English and Luganda behind one
  toggle. Not the governing text — LDS-P-01 and LDS-P-02 govern. The affirmation lines
  themselves live in LDS-P-06.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# Plain Summary — shown at sign-up

**This is a summary, not the agreement.** The Terms of Service (LDS-P-01) and Privacy
Notice (LDS-P-02) are the governing texts, in English, one tap away and designed to be
readable offline once bundled. Where this summary and those documents differ, those
documents win.

## English (governing language)

> **Before you join ZUKA**
>
> ZUKA helps you find Gatherings — what's happening in your city — and get a ticket to
> one.
>
> To run your account and issue your ticket, we keep your name or display name, your
> email address, your phone number if you give us one, the tickets you claim, and a
> record of when you check in. We need this to give you the service — it isn't
> something you're asked to agree to separately.
>
> We never show anyone a score for you.
>
> Marketing messages are your choice. Say no and everything still works. Change your
> mind any time.
>
> Your information is stored outside Uganda, in the United Kingdom.
>
> You can ask us what we hold, fix it, or delete it. Write to [[DPO_CONTACT]].
>
> You must be 18 or over.
>
> **Read the full Terms and Privacy Notice** — one tap away in Settings → Legal. →

*(145 words in the quoted block.)*

**On the rights-response time deliberately left out of the summary above:** ZUKA's
proposed value is 30 days (see `LDS-P-02` clause 10, `[[RIGHTS_RESPONSE_DEADLINE]]`),
offered to counsel for overruling. It is not yet a counsel-ruled position, so it is not
stated as a settled number to a Person in this summary; the full Privacy Notice carries
the proposal, with that status made explicit.

## Luganda — NOT DRAFTED HERE

**No Luganda text is supplied in this file, deliberately.** Under the drafting
standard §3, this summary is the one artefact ZUKA translates, precisely because it is
the only thing most people will actually read. A machine or non-native rendering of
the single comprehension-bearing artefact would defeat the reason for translating it
at all, and — given this repository's fail-closed culture — a draft sitting in the
file is a draft that can ship by accident.

An illustrative prior machine draft exists at
`docs/legal/lds/translation/LDS-P-0S_luganda_reference_DO_NOT_SHIP.md`, kept only to
brief a paid human translator and to document one known failure mode: it renders
"score" as `namba ey'obwesigwa` — a trust **number** — inside a sentence whose whole
purpose is to deny that a number exists. That file is not part of this instrument, is
never bundled, and is never hashed.

The Luganda body here is filled by a paid human translator against the brief below,
then back-checked, then pasted here. Until then this field stays empty and
`translation_status` stays `PENDING-HUMAN`.

### Translation brief

**Register.** Everyday spoken Kampala Luganda, as a person would explain this to a
friend. Not formal, not churchy, not legalistic. Reading age around 12.

**Do not translate:** *ZUKA*.

**Terms needing care:**

| English | Guidance |
|---|---|
| Gathering | Use the ordinary Luganda word for an event or gathering people attend, not a borrowing. The English summary glosses it once as "what's happening in your city" — the Luganda may do the same rather than forcing the capitalised term. |
| check in | Describe the action — arriving and being let in at the door — rather than importing the English phrase. |
| marketing messages | Advertising or promotional messages. Must read as clearly optional. |
| delete | Must read as *remove permanently*, not *hide*. |
| score | Must NOT render as any word implying a number, rating or rank — see the known defect in the prior reference draft above. |

**Meaning that must survive intact:**

1. The core data handling is **not a consent** — it is what running the service
   requires. The Luganda must not read as "tick here to allow us."
2. Refusing marketing costs the person **nothing**.
3. Information **leaves Uganda**, to the United Kingdom.
4. The rights are **real and actionable** — you can ask, correct, or delete.
5. **18+** is a requirement, not a suggestion.
6. **No score is ever shown** — this must not render as a number of any kind.

**Length target.** 140–170 Luganda words. It must fit the sign-up screen budget
(§4 of the drafting standard) without scrolling on a 360dp-wide device.

**Deliverable.** Translation, plus an independent back-translation into English by a
second person, so ZUKA can check that all six meanings above survived. Both are filed
with this instrument.

## Placement

Shown inline on the sign-up screen with an EN / Luganda toggle, above the affirmation
lines carried by LDS-P-06. Both language versions ship bundled in the APK — no network
call on the sign-up path.

## Notes on this instrument

- Notice-only. No acceptance is recorded against it; acceptance attaches to `LDS-P-06`.
- Bundled as an app asset, readable offline, and reachable without login.
- If the English changes, the Luganda is **stale until re-verified**. A stale
  translation must be withdrawn, not left showing.
- The summary asserts no legal position beyond the lawful-basis framing in `LDS-P-06`
  [CL-DPPA-05]; anything narrower or more confident belongs in `LDS-P-02`.

## Version block

```
lds_id:         LDS-P-0S
version:        1.0.0
counsel_status: DRAFT
date:           2026-08-01
matters:        CL-DPPA-05 (consent design at sign-up)
contingent_on:  CL-DPPA-02 (privacy notice contents)
placeholders:   [[DPO_CONTACT]] [[RIGHTS_RESPONSE_DEADLINE]]
translation:    Luganda = PENDING-HUMAN; illustrative machine draft kept as a
                translator reference only, never bundled — see
                docs/legal/lds/translation/LDS-P-0S_luganda_reference_DO_NOT_SHIP.md
changelog:      2026-07-27 | initial draft (2026-07-28 generation, bodies/)
                2026-08-01 | generation merge per MERGE_PLAN_2026-07-31 (base 07-31 —
                translation brief, conflict rule, placement spec all kept whole;
                grafted from 07-28: full data list, no-score line, contact route,
                Settings -> Legal signpost, transfer destination named, Notes block,
                version-block matters/contingent_on rows, closing verify line).
                Machine Luganda NOT ported into this instrument — moved to a
                separate translator-reference file, never hashed, never bundled.
```

Verify with qualified Ugandan legal counsel before proceeding.
