---
lds_id: LDS-P-06
title: Sign-up Consent + Age Copy
audience: person
version: 1.0.0
counsel_status: DRAFT
requires_acceptance: true
effective_date: null
cl_matters: [CL-DPPA-05, CL-DPPA-14]
scope_note: The affirmation lines on the sign-up screen. Sits below the plain summary (LDS-P-0S). Drafted as a notice for core contract-necessary processing, not as a consent gate for it — see drafting standard §7.
---

> ZUKA's own preparatory work product; not legal advice; no instrument in force until
> counsel clears it.

# Sign-up Consent + Age Copy

## 1. What this instrument is

The exact copy shown on the sign-up screen, and the rules governing what each line
may and may not do. It is short by design: the screen budget is roughly 500dp with the
keyboard up, and each affirmation row costs 56–72dp.

## 2. The design rule this copy enforces

Core processing — creating the account, issuing a Ticket, checking a Person in — rests
on **necessity to perform the agreement**, not on consent `[CL-DPPA-05]`. It is
therefore **described**, never **asked for**. Consent appears on this screen exactly
once, for marketing, which is genuinely optional and defaults to off.

**Hard rules for this surface:**

- No line may present core processing as something the Person agrees to.
- No line may block account creation on a consent.
- Refusing marketing must cost nothing and must not change any other behaviour.
- Nothing on this screen is pre-ticked except where stated (nothing currently is).

## 3. The copy

### 3.1 Notice line (not a checkbox, no tick)

> To run your account and give you tickets, ZUKA keeps your phone number, your
> tickets, and a record of when you check in. We need this to provide the service.
> See the [Privacy Notice].

### 3.2 Required affirmation (one checkbox, unticked by default)

> ☐ I am **18 or over** and I agree to the [Terms of Service] and the
> [Privacy Notice].

Both names are inline links to the bundled bodies. Neither document is reproduced on
this screen.

**Blocking behaviour:** account creation is blocked until this box is ticked. That is
a block on **agreeing to the contract and affirming age** — not a block on a consent
`[CL-DPPA-05]` `[CL-DPPA-14]`.

> `[[PLACEHOLDER]]` Counsel to rule whether the 18+ affirmation may ride this single
> required line, or requires its own separate gate. A nightlife product with no age
> gate cannot safely rely on acceptances given by under-18s `[CL-DPPA-14]`.

### 3.3 Optional consent (one checkbox, unticked by default)

> ☐ Send me messages about gatherings I might like. *(Optional — you can turn this
> off any time.)*

**Blocking behaviour:** none, ever. This box being unticked has no effect on anything
except marketing sends.

### 3.4 Age-refusal copy

Shown if a Person indicates they are under 18:

> ZUKA accounts are for people 18 and over. You can keep browsing what's happening in
> the city without an account.

Browsing remains available; account creation does not proceed.

## 4. What gets recorded

Ticking 3.2 writes one `SubjectAcceptedDocument` event per the acceptance model,
carrying `lds_id`, `version`, canonical `hash`, `surface: signup_consent`, server
timestamp, and the marketing flag in `consent_flags[]` if set. The write is
server-side and fail-closed: if it fails, the Person is not signed up.

Withdrawing marketing consent later is recorded as a **new appended event**, never as
a mutation of the original.

## 5. Build findings this instrument depends on

These are engineering changes required before this copy can ship truthfully. They are
findings against the current code, not questions for counsel.

| # | Finding | Required change |
|---|---|---|
| B1 | `consent_data_processing` is captured as a **required** boolean and blocks account creation | Retire it as a consent. Core processing is contract-necessity; the flag becomes acceptance of the agreement, or is removed entirely in favour of the acceptance event `[CL-DPPA-05]` |
| B2 | No age field, no attestation, nowhere in sign-up | Add the 18+ affirmation to the required line and the refusal path at §3.4 `[CL-DPPA-14]` |
| B3 | `consent_marketing` is captured but **read by no send path** | Either wire the send path to check it before any marketing send, or do not present the box until a send path exists `[CL-DPPA-05]` |
| B4 | Legacy accounts carry no stashed consent and are treated as "not set up" | Confirm they are never defaulted true, and decide the re-acceptance route for them before the pilot |

**B3 is the sharpest of these.** A consent box that no code consults is worse than no
box: it collects a preference the product then ignores, and evidences a permission
ZUKA cannot show it honoured.

## 6. Placement

```
[ plain summary — LDS-P-0S, EN / Luganda toggle ]
[ notice line — §3.1, no tick ]
[ ☐ required — §3.2 ]
[ ☐ optional marketing — §3.3 ]
[ Create account ]
```

Two rows of legal furniture, roughly 120–145dp, inside the budget.

## Version block

| Field | Value |
|---|---|
| Instrument | LDS-P-06 — Sign-up Consent + Age Copy |
| Version | 1.0.0 |
| Counsel status | DRAFT |
| Effective date | null — not in force |
| Governing text | English |
| Plain summary | LDS-P-0S (English and Luganda) |
| Prepared | ZUKA preparatory work product, drafting assistance used |

**Unresolved placeholders:** the age-gate position at §3.2.
**Open build findings:** B1, B2, B3, B4.
