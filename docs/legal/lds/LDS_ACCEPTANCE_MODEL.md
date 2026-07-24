# ZUKA Legal Document System — Acceptance Model

> **POSTURE:** ZUKA's own preparatory work product; **not legal advice**; no instrument
> is in force until a qualified Ugandan advocate clears it. See `LDS_REGISTER.md` for
> the authoritative instrument list and `LDS_DRAFTING_STANDARD.md` for how instruments
> are drafted.

This document defines how a drafted instrument becomes something a person actually
sees, how their acceptance is recorded, and what that record can later prove. v1 of
this model **records** acceptance; it does not compute version-delta re-acceptance
logic — that engine is deferred to a session triggered by the first MAJOR bump of a
`CLEARED` instrument (§4).

## 1. One event type

An earlier draft of this system proposed three event types — one each for a person
accepting as themselves, as an organiser, and as a vendor. That is wrong: Organiser
and Vendor are **roles a Person holds** (ADR-010), not separate entities. Three event
types would make "has this human accepted document X" a three-way union query, and
would complicate erasure (a data-subject deletion request would need to reach into
three tables instead of one).

**v2 uses a single event type**, with the role carried as an attribute:

```
SubjectAcceptedDocument {
  subject_guid,      # the Person accepting, GUID form
  role,              # which role they were acting in: person | organiser | vendor | ...
  lds_id,            # which instrument, e.g. LDS-P-01
  version,           # the exact version accepted, e.g. 1.2.0
  hash,              # canonical hash of the body accepted (see §5)
  surface,           # where acceptance happened, e.g. signup_consent
  accepted_at,       # server timestamp
  consent_flags[]    # any optional flags bundled with this acceptance (e.g. marketing)
}
```

Consistent with ADR-015, this event is **appended, never updated**. Withdrawing a
consent is likewise recorded as a new appended event, never as a mutation or deletion
of the original acceptance — the history of what was agreed, and when it was
withdrawn, is itself part of the evidence. Fields are minimised to exactly what is
needed to evidence the acceptance; nothing incidental rides along.

## 2. Delivery — bundled assets, not fetched

The single most consequential gap in the prior design was leaving unstated *where* the
manifest and instrument bodies live. A manifest fetched from the network puts a
round-trip in front of **zero-login discovery** on Kampala 3G — one of the three
sacred MVP proofs — which is not acceptable.

**Binding constraint:** the manifest (`manifest/legal_manifest.json`) and every
`CLEARED` instrument body ship as **Flutter assets bundled inside the APK**. The
version check described in §4 is a **local** comparison against the bundled manifest —
it never calls the network to find out what version of a document exists. The network
is used for exactly one thing in this whole system: **writing the acceptance event**.

At the scale of this register (roughly two dozen instruments at 4–10KB of governing
text each, plus the small Luganda summaries), that is on the order of 100–250KB added
to the APK — trivial, and it buys instruments that are always readable offline,
including on the discovery path where no one has logged in yet.

## 3. The server write IS the acceptance

There is no local write store for acceptance anywhere in the app, and no mutation
outbox that could later replay one. Offline acceptance is currently impossible — and
that is deliberate, not an oversight to fix later:

> Acceptance is never recorded client-side-only and never queued for later sync. If
> the write fails, the person is not accepted, and the gated action does not complete.
> Fail-closed — the same posture already applied to payments and to scanning.

The alternative — accept locally, sync the acceptance event later when connectivity
returns — was considered and ruled out. It produces "consent evidence" with no server
timestamp at the moment of acceptance, and a silent lost-acceptance failure mode: if
the sync never happens, ZUKA has a person exercising a gated capability with **no
record at all** that they ever agreed to anything. That is worse than blocking the
action until connectivity allows a real write.

This is a separate concern from the scanner's offline manifests (`CL-CONSUMER-07`),
which exist to let a door keep admitting valid ticket holders without connectivity —
that path never touches consent and is out of scope here.

## 4. Re-acceptance

Because this is v1 of a **recording**, not a **delta-computing**, system, and because
every instrument in this register starts at version 1.0.0 with zero prior acceptances,
a MAJOR delta cannot exist before a first version does. Building the MAJOR/MINOR/PATCH
diff engine now would be solving a problem that does not yet exist; it is deferred to
a session triggered by **the first MAJOR bump of a `CLEARED` instrument** — the first
moment the question "does this person need to re-accept?" becomes real.

**Version semantics** (applied once that engine is built):

| Bump | Meaning | Consequence |
|---|---|---|
| MAJOR | Changes rights or obligations | Re-acceptance required (subject to the never-block invariants below) |
| MINOR | Clarification | Notice only |
| PATCH | Typo / formatting | Silent |

**Entity change is always MAJOR.** "Changes rights or obligations" alone would let a
change of contracting entity — ZUKA operating under a different legal person — pass as
something less than MAJOR, which is plainly wrong: swapping the entity a person is
contracting with changes who they are dealing with, regardless of whether any clause
text moved.

**Hard invariants (design rules, not counsel questions — these hold regardless of what
counsel later decides about re-acceptance mechanics):**

- Re-acceptance may **never** block Go Live.
- Re-acceptance may **never** block ticket display.
- Re-acceptance may **never** block check-in or scanning.
- Re-acceptance may gate **new money-taking actions only**.

A person already holding a valid ticket must never be locked out of the door by a
document version bump, and an organiser must never hit a legal wall trying to publish
a Gathering at 9pm on a Friday because a Terms of Service MINOR notice is outstanding.

## 5. Hash canonicalisation

Every instrument's `hash` field, and every acceptance event's `hash` field, is computed
over a canonical form so that the same body always hashes identically regardless of
how it happened to be edited:

- Hash covers the **body only** — frontmatter is excluded.
- Line endings are normalised to **LF**.
- Trailing whitespace is **stripped** from every line.
- Exactly **one trailing newline** is enforced at end-of-file.
- Text is normalised to **UTF-8, NFC** form before hashing.

Without this rule, byte-identical comparisons between "the document a person accepted"
and "the document currently on file" become flaky on nothing more than a stray CRLF or
a trailing space — and every downstream evidence claim (§6) inherits that flakiness.

## 6. Surfaces

| Proof | Constraint |
|---|---|
| Zero-login discovery | Instrument bodies are bundled and the version check is local; there is no network dependency on the discovery path. Discovery-stage instruments are readable without login. |
| 3-tap ticket | The live free-claim path is commit-once — there is no confirmation tap to attach a click-wrap to. Ticket terms surface as a **notice line under the CTA** (zero extra taps), not a click-wrap; the claim already requires an authenticated Person who accepted the core Terms/Privacy at sign-up. |
| 60-second Go Live | Organiser terms are accepted **once, at onboarding**, never per-Gathering, and the §4 never-block invariants protect publishing regardless of outstanding document versions. |

## 7. Evidence export

From a single `SubjectAcceptedDocument` event, ZUKA can reproduce exactly what was
agreed: the instrument (`lds_id` + `version`), the canonical `hash` of the body in
force at that moment, the surface the acceptance happened on, and the server
`accepted_at` timestamp — an immutable, appended record. The precise evidentiary
conditions for relying on this in a Ugandan proceeding (certification, audit trail, or
trusted-timestamp requirements under the Evidence Act) remain OWED research (see the
spec's finding F8 tail) and are not resolved by this design.

## 8. The `INTERIM` rule

`counsel_status: INTERIM` exists to express what ZUKA may need to do in practice —
ship a counsel-pending notice to a person rather than showing nothing at all while a
matter is still with counsel. **Hard rule: an instrument with `counsel_status:
INTERIM` may never carry `requires_acceptance: true`.** An `INTERIM` instrument may be
shown, but nothing may be recorded as *agreed* to it — acceptance recording is reserved
for instruments counsel has actually cleared. This keeps an unfinished counsel review
from ever being misrepresented, in the evidence trail, as a settled agreement.
