> **ARCHIVED — 2026-08-01.** This is the 2026-07-28 pre-merge draft, superseded by
> the merge documented in `docs/legal/lds/MERGE_PLAN_2026-07-31.md`. The current
> instrument lives under `docs/legal/lds/instruments/`. Kept for historical record
> only — not part of the LDS manifest, not the graft source for any future edit.

---
lds_id: LDS-P-0S
title: ZUKA Plain Summary (English + Luganda)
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
surface: [signup_consent, settings_legal]
requires_acceptance: false
acceptance_type: notice-only
supersedes: null
hash: null   # computed at manifest build; body only, canonical form (acceptance model §5)
---

# LDS-P-0S — Plain Summary

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

**What this is.** The surface a Person actually reads at sign-up: roughly 150 words,
English and Luganda behind one toggle, one tap from the full instruments. It summarises;
it does not replace. **English governs — the Luganda is never the legal text of
record** [CL-DPPA-05].

---

## English (governing text)

ZUKA helps you find Gatherings in Kampala and claim a ticket.

To make your account we keep your name, phone number, email, and the Gatherings you
claim. We keep these because we need them to run your account and your ticket — not
because you agreed to advertising.

Advertising is separate. It is off unless you tick it, and you can untick it any time.
Nothing else changes if you say no.

Your details are stored on servers outside Uganda, in London.

You can ask to see your details, correct them, or have them deleted. Write to
[[DPO_CONTACT]].

We never show anyone a score for you.

You must be 18 or older to make an account.

This summary is short on purpose. The full Terms and Privacy Notice are one tap away in
Settings → Legal, and those are the documents that count.

---

## Luganda — DRAFT ONLY, NOT FOR USE

> ### ⚠ THIS LUGANDA TEXT IS AN UNVERIFIED MACHINE DRAFT
>
> It was **not** produced by a certified human translator. It is a working draft to
> price and brief a paid human translation — nothing more. It **must not be shown to any
> Person**, bundled into any build, hashed into the manifest, or treated as a
> translation until a qualified human translator has produced and verified the final
> text against the governing English above, and counsel has cleared this instrument.
>
> The drafting standard budgets for paid human translation of this one artefact
> precisely because a wrong or stale translation actively harms the Person reading it —
> it is worse than no translation. Do not ship this.
>
> **Owed:** commission a certified Luganda translation of the English text above;
> re-verify on every English change (translation drift is the failure mode). Verify with
> qualified Ugandan legal counsel before proceeding.

ZUKA ekuyamba okuzuula Emikuŋŋaano mu Kampala n'okufuna tikiti.

Okutondawo akawunti yo, tukuuma erinnya lyo, ennamba ya ssimu yo, email yo,
n'Emikuŋŋaano gy'osabye. Tubikuuma kubanga tubyetaaga okuddukanya akawunti yo ne tikiti
yo — si lwa kukkiriza kwo okufuna obubaka bw'okulanga.

Obubaka bw'okulanga bwa njawulo. Tebukuweerezebwa okuggyako ng'oteekawo akabonero, era
osobola okukajjulula ekiseera kyonna. Tewali kirala kikyuka bw'ogaana.

Ebikwata ku ggwe bitererekebwa ku sseva eziri ebweru wa Uganda, mu London.

Osobola okusaba okulaba ebikwata ku ggwe, okubitereeza, oba okubisazaamu. Wandiika ku
[[DPO_CONTACT]].

Tetulaga muntu yenna namba ey'obwesigwa bwo.

Olina okuba nga olina emyaka 18 oba egisukkiridde okutondawo akawunti.

Obufunze buno bumpi mu bugenderevu. Ebiragiro ebijjuvu n'Ekiwandiiko ky'Eby'ekyama biri
wansi wa Settings → Legal, era bye bikola omuwendo.

---

## Notes on this instrument

- Notice-only. No acceptance is recorded against it; acceptance attaches to `LDS-P-06`.
- Bundled as an app asset, readable offline, and reachable without login.
- If the English changes, the Luganda is **stale until re-verified**. A stale translation
  must be withdrawn, not left showing.
- The summary asserts no legal position beyond the lawful-basis framing in `LDS-P-06`
  [CL-DPPA-05]; anything narrower or more confident belongs in `LDS-P-02`.

## Version block

```
lds_id:         LDS-P-0S
version:        1.0.0
counsel_status: DRAFT
date:           2026-07-27
matters:        CL-DPPA-05 (consent design at sign-up)
contingent_on:  CL-DPPA-02 (privacy notice contents)
placeholders:   [[DPO_CONTACT]]
translation:    Luganda = UNVERIFIED MACHINE DRAFT — human translation owed
```
