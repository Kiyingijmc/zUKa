# ZUKA Design Prompt System — Design Spec

**Date:** 2026-07-18
**Status:** APPROVED (brainstorm complete; awaiting implementation plan)
**Owner:** Founder (Ying) · brainstormed with Claude
**Authority:** Subordinate to SOUL.md, ZukaBibleV4 (esp. Vol 25 Brand & Identity),
ZUKA_DESIGN_LIVING_DOC.md, and docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md.

---

## 1. Problem

ZUKA needs every visual artifact of the app — pages, cards, clips, receipts,
forms, templates — designed to one coherent, brand-true system. Today design
work happens ad hoc per session: the living doc specifies flows well, but there
is no standing, reusable prompt that any Claude (the zuka-designer agent, a
Claude Code session with design skills, or a fresh claude.ai chat with no repo
access) can consume to produce consistent, founder-approvable design output.

## 2. Goal

A committed, self-contained **design prompt system** that:

1. Works in all four consumption contexts (zuka-designer agent · Claude Code +
   design skills · fresh claude.ai chat · loadable repo template).
2. Produces, per session: **visual HTML mockups** (browser-viewable, all states)
   **+ written spec sections** formatted for `ZUKA_DESIGN_LIVING_DOC.md`.
3. Runs a **design-system foundation session first**; every later artifact
   derives from it.
4. Covers **MVP + near-term backlog** scope only (reality before vision).
5. Treats Vol 25 as law while allowing the expressive layer (motion, card
   anatomy, texture, illustration) to be *proposed* and founder-approved —
   "evolve within brand."

## 3. Non-goals

- Designing dormant Bible capabilities (trust surfaces beyond state labels,
  community/opportunity coordination, wallet).
- Flutter implementation or Flutter-ready widget specs (build sessions map
  specs to code; ADR-028 governs that side).
- Amending Vol 25 directly — proposals feed the founder/ADR path, never
  silently lock.

## 4. Deliverables (what the implementation plan will build)

```
docs/design/prompts/
├── ZUKA_DESIGN_CONSTITUTION.md    standing design brief (~2 pages, self-contained)
├── ZUKA_DESIGN_BRIEF_TEMPLATE.md  one-page fill-in sheet for a single artifact session
└── ZUKA_ARTIFACT_CATALOGUE.md     prioritized inventory of every artifact (MVP + backlog)
```

Mockup outputs from design sessions land in `docs/design/mockups/<artifact-slug>/`
(self-contained HTML, no external hosts — viewable offline).

### 4.1 ZUKA_DESIGN_CONSTITUTION.md — seven blocks

1. **Identity** — ZUKA in one paragraph; tagline *The city just came alive*;
   essence *the city, alive*; Kampala, solo founder context.
2. **Non-negotiables (designer translation of the red lines)** — trust is a
   state label, never a number; no dark patterns / manufactured urgency
   (Vol 16); the three sacred proofs as UX budgets no design may regress
   (60-second Go Live · zero-login discovery · 3-tap ticket); locked
   terminology (Gathering not Event in semantics — UI may label "Events";
   Person not User; Memory ≠ Media); money always UGX integer minor units;
   vendor money is vendor-direct (never "ZUKA pays you").
3. **Africa-first design constraints** — reference device 2GB-RAM Android,
   360×800, on 3G; image weight budgets; no cellular autoplay; offline and
   SMS-fallback are *designed states*, not error states; sunlight-readable
   contrast (AA minimum); thumb-reach; data-cost honesty.
4. **Brand token sheet (inline, portable)** — compact tables pasted from
   `lib/core/theme/` + Vol 25 Ch4/Ch5: colors (liveCoral #FF4D4D **reserved
   LIVE-now only**, emberGold #F5A623 primary action, kampalaForest #1A3A2A,
   midnight #0E0C0A, ink0–ink5 ramp, distinct system success/warning/error/
   info); type trio SpaceGrotesk/Inter/SpaceMono + scale (display…micro,
   data); spacing xs4·sm8·md16·lg24·xl32·xxl48 (**marked PROPOSED** until the
   foundation session ratifies it); motion tiers per the approved Motion as
   Information section incl. the never-list.
5. **Evolve-within-brand rule** — tokens, coral rule, logo, voice = law;
   expressive layer may be proposed as named variants with rationale; founder
   approves; approved proposals are logged for the Vol 25 amendment path.
6. **Output contract** — every session produces (a) one self-contained HTML
   mockup file per artifact, mobile-framed, real UGX amounts and real Kampala
   names, **all states rendered** (default · loading · empty · offline ·
   error · success + artifact-specific), saved under
   `docs/design/mockups/<slug>/`; and (b) a written spec section formatted for
   appending to `ZUKA_DESIGN_LIVING_DOC.md` (same section conventions: status
   line, states, copy, interactions, backend dependencies).
7. **Quality bar self-check** — before presenting: states complete? sacred
   proofs untouched? terminology clean? contrast AA? works at 360×800? no
   invented data? coral rule intact? no dark patterns?

### 4.2 ZUKA_DESIGN_BRIEF_TEMPLATE.md — slots

```
ARTIFACT CLASS    page | card | clip (video / social-snippet / list-row) |
                  receipt | form | template (message / poster / scaffold / document)
PURPOSE           one sentence: what a Person accomplishes with it
ENTRY POINTS      where it appears / what navigates here
DATA AVAILABLE    fields the backend actually provides today (no invented data)
STATES REQUIRED   default · loading · empty · offline · error · success (+ specific)
SACRED-PROOF TIE  which proof this touches and its budget
MONEY/TRUST FLAG  yes/no → UGX minor units, vendor-direct language, trust states only
SHARE SURFACE     exports? (WhatsApp/IG/print) target aspect + format
PRIOR ART         existing living-doc § — evolve, don't fork; mark superseded parts
DELIVERABLES      N HTML mockups (which variants) + living-doc spec section
OPEN QUESTIONS    what must be resolved before rendering
```

Two binding rules baked in: **no invented data** (mockups never promise fields
the backend can't feed) and **prior art is binding** (evolve the existing spec
section; never create a competing spec).

### 4.3 ZUKA_ARTIFACT_CATALOGUE.md — prioritized inventory

Row schema: artifact · class · living-doc § (prior art) · build status ·
priority · sacred-proof tie · money/trust flag.

**Phase 0 — Foundation session (always first).** Visual foundation sheet as
HTML: full token gallery, card anatomy, universal state set, motion-tier
demos; **ratifies the spacing scale** as a proposal feeding a Vol 25
amendment (currently PROPOSED, never silently locked).

**Priority 1 — the money path (specified, unbuilt):**
- §7 Purchase & Pay pages (MoMo hosted checkout; money flag ON)
- §8 My Ticket / My Tickets (QR card, PendingMeter)
- Purchase receipt — in-app view + WhatsApp-shareable image + document export
- §10 Scanner check-in

**Priority 2 — near-term backlog on built surfaces:**
- Go-Live form evolution: poster upload, description, richer validation —
  all *behind* go-live, protecting the 60-second proof
- Organiser poster templates (pick-a-layout during/after go-live)
- §2 Nearby / Map (map-pins groundwork exists: F013/S051)
- Shelves (§4) + AccountSheet routing & polish passes

**Priority 3 — clips & templates:**
- Compact list rows (search, notifications, inbox)
- Shareable social snippets: ticket flex · gathering announce · "I'm going"
  (build on assets/brand/social + og-share shells)
- Message templates: SMS / push / WhatsApp (ticket confirm, reminder, gift)
  with Vol 25 Ch3 voice + length rules
- Screen scaffold templates codified from built screens (list · detail ·
  form · empty/offline/error)
- Video moment preview card — designed with cellular-autoplay-off as the
  default state
- Document templates: ticket-with-QR PDF, receipt export, vendor statement
  (vendor-direct language law)

## 5. How a session runs (any consumption context)

1. Load/paste the Constitution (+ in-repo contexts also read the living-doc §
   named as prior art).
2. Fill the Brief Template from a Catalogue row.
3. Designer works: research → propose (variants where the expressive layer is
   involved) → render HTML mockups → write the living-doc spec section.
4. Founder reviews mockups in browser; approves or iterates.
5. On approval: spec section appended to the living doc; catalogue row status
   updated; any brand-evolution proposal logged for the Vol 25 path.

## 6. Success criteria

- One paste of the Constitution + one filled brief yields a usable design
  session in a fresh claude.ai chat with zero repo access.
- Foundation sheet exists and every subsequent artifact visually derives from it.
- No artifact ships a mockup missing the offline state or using invented data.
- The three sacred proofs are named in every brief that touches them, with
  their budget stated.
- Living doc remains the single spec of record; the prompt system feeds it,
  never forks it.

## 7. Risks / mitigations

- **Constitution drift vs Vol 25 / theme code** — Constitution cites its
  sources (Vol 25 Ch4/Ch5, `lib/core/theme/`) and carries a "last synced"
  date; token changes require re-sync.
- **Spacing scale is PROPOSED** — Constitution marks it; Phase 0 ratifies via
  the founder/amendment path.
- **Fresh-chat sessions can't see prior art** — the brief's PRIOR ART slot
  requires pasting the relevant living-doc § into the chat.
- **Mockup sprawl** — one folder per artifact slug; catalogue row links to it;
  superseded mockups deleted, not accumulated.
