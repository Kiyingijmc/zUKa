# ZUKA Design Prompt System Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Create the three-file design prompt system (Constitution + Brief Template + Artifact Catalogue) in `docs/design/prompts/`, plus the mockup-output conventions, per the approved spec `docs/superpowers/specs/2026-07-18-zuka-design-prompt-system-design.md`.

**Architecture:** Pure documentation deliverable — three authoritative markdown files whose content is fully specified in this plan (token values copied verbatim from `lib/core/theme/` and Vol 25), a mockups directory README, and one cross-reference line added to the living design doc. No app code changes.

**Tech Stack:** Markdown only. Verification is `grep` against load-bearing strings and cross-checks against the token source files.

## Global Constraints

- Commit convention: stage by explicit path, commit straight to `main`, **no AI co-author trailer** (founder's standing convention).
- Terminology: Gathering not Event (semantics), Person not User, trust as state labels only.
- Token values must match `lib/core/theme/zuka_colors.dart`, `zuka_typography.dart`, `zuka_spacing.dart`, `lib/core/motion.dart` exactly — they are ported from Vol 25; do not invent or "improve" values.
- Spacing scale and the image-weight budgets are **PROPOSED**, and every file that mentions them must say so.
- The living doc (`docs/design/ZUKA_DESIGN_LIVING_DOC.md`) remains the single spec of record; nothing in these files may claim to supersede it.
- All paths relative to repo root `/home/kiyingijmc/zuka`.

---

### Task 1: ZUKA_DESIGN_CONSTITUTION.md

**Files:**
- Create: `docs/design/prompts/ZUKA_DESIGN_CONSTITUTION.md`

**Interfaces:**
- Produces: the standing design brief that Tasks 2–4 reference by exact filename `ZUKA_DESIGN_CONSTITUTION.md`, and the mockup output path convention `docs/design/mockups/<artifact-slug>/` that Task 4's README documents.

- [ ] **Step 1: Write the file with exactly this content**

````markdown
# ZUKA Design Constitution

> The standing design brief for every ZUKA design session. Pair this document
> with ONE filled `ZUKA_DESIGN_BRIEF_TEMPLATE.md` and design that artifact.
> Self-contained by design: it works pasted into a chat with no repo access.
>
> Authority: subordinate to SOUL.md and ZukaBibleV4 (Vol 25 Brand & Identity).
> The living spec of record is `docs/design/ZUKA_DESIGN_LIVING_DOC.md` — this
> file feeds it and never overrides it.
>
> Last synced: 2026-07-18 against Vol 25 Ch1/Ch3/Ch4/Ch5, `lib/core/theme/`,
> `lib/core/motion.dart`, docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md §5, and
> the living doc's Motion law. If tokens change there, re-sync this sheet.

---

## 1 · Identity

ZUKA is **Human Participation Infrastructure** — it begins as an entertainment
discovery and ticketing product for Kampala and grows into community, trust,
and opportunity coordination across Africa. It is not "an events app." It is
the infrastructure that makes a city's live energy visible and joinable.

```
Tagline   The city just came alive.
Essence   The city, alive.
Context   Kampala, Uganda · solo founder (Ying) · Africa-first, mobile-only.
```

Brand personality — five traits, each with its guardrail:

```
ALIVE         Energetic, present-tense, immediate.     Not manic or hype-y.
LOCAL         Of Kampala, in the language of Kampala.  Not parochial or excluding.
WARM          Welcoming, human, belonging-first.       Not saccharine or fake.
DIRECT        Plain, specific, honest.                 Not blunt or cold.
TRUSTWORTHY   Reliable, safe, transparent.             Not corporate or stiff.
```

## 2 · Non-negotiables (design red lines)

1. **Trust is a state label, never a number.** "Trusted Organiser", "New
   Member" — never "Trust: 84", never progress bars toward trust.
2. **No dark patterns.** No manufactured urgency, fake scarcity, hype emojis,
   countdown pressure, or engagement traps. Honest availability always.
3. **The three sacred proofs are UX budgets no design may regress:**
   - **60-second Go Live** — an organiser publishes a gathering in ≤ 60s.
   - **Zero-login discovery** — the feed, detail, and map need no account.
   - **3-tap ticket** — discovery → ticket in ≤ 3 taps.
   A design that adds a tap, a login wall, or a required field to these paths
   is wrong by definition.
4. **Locked vocabulary.** *Gathering* not "event" in semantic copy (UI may
   label the category "Events"); *Person* not "user"; Memory ≠ Media.
5. **Money is UGX, integer minor units.** Render as `UGX 20,000` — never
   decimals, never `$`, never abbreviations like "20k" in money contexts.
6. **Vendor money is vendor-direct.** Never write copy implying ZUKA holds,
   routes, or pays out vendor order money. The ZUKA Wallet is frozen — no
   wallet UI anywhere.
7. **Coral means LIVE.** See the colour law below — this is enforced like law.

Voice principles:

```
PRESENT-TENSE & IMMEDIATE   "47 events live in Kampala" — not "Discover events."
SPECIFIC OVER CLEVER        "8 spots in Kabalagala, 2km away" — not "Lots nearby!"
LOCAL-FIRST                 Real neighbourhoods, real venues, Kampala cadence.
WARM, NOT HYPED             "Sounds good?" — not "🔥 INSANE VIBES TONIGHT 🔥".
HONEST                      Never imply live-when-pre-launch or scale we lack.
SHORT                       Built for a phone. One idea per line.
```

We say / we never say:

```
WE SAY                              WE NEVER SAY
─────────────────────────────────────────────────────────────────────────
"live now"                          "trending" / "viral"
"the city came alive"               "unlock amazing experiences"
"47 events live in Kampala"         "join thousands of users"
"Sounds good? 3 spots left."        "🔥 Don't miss out! Selling fast!! 🔥"
"Gathering" (semantic copy)         "event" used to mean something disposable
"a quiet night in Ntinda"           a blank empty state
"New Member" / "Trusted Organiser"  "Trust score: 84"
"free entry"                        "FREE!!!" with manufactured excitement
honest availability                 "live now" when it's pre-launch
```

## 3 · Africa-first constraints

- **Reference device:** 2GB-RAM Android, 360×800 logical px, on 3G. Every
  mockup is designed at 360×800 first; larger screens are the adaptation.
- **Body text never below 16px** — an accessibility floor, not a style choice.
- **Contrast:** WCAG AA minimum (4.5:1 body text) — sunlight-readable.
- **Thumb reach:** primary actions live in the bottom half of the screen.
- **No cellular autoplay.** Video/heavy media loads on tap, with its data
  cost shown ("12 MB"). Wi-Fi may autoplay muted.
- **Offline and SMS-fallback are designed states, not error states.** Every
  artifact renders something useful and honest with no connection.
- **Image weight budgets (PROPOSED):** hero/poster ≤ 80 KB, card thumb ≤ 25 KB,
  icon/avatar ≤ 8 KB. Flag the first real violation instead of silently
  shipping it.

## 4 · Token sheet (portable brand law)

Ported from Vol 25 Ch4/Ch5 via `lib/core/theme/`. **No new brand colours
without a Vol 25 amendment.**

### Colour — "Colour as Information" (LOCKED)

| Token | Hex | Means | Hard rule |
|---|---|---|---|
| liveCoral | `#FF4D4D` | LIVE right now | **Reserved.** Never decorative, never "featured", never success/confirmation. |
| emberGold | `#F5A623` | Starting soon · primary action · energy rising | Not a caution colour. |
| kampalaForest | `#1A3A2A` | Tonight · scheduled · calm-but-coming | Not a success colour. |
| midnight | `#0E0C0A` | Primary background — "the city at 2am" | — |
| ink0–ink5 | `#0E0C0A` `#1A1815` `#2A2724` `#6B6863` `#A8A49E` `#F2EFEA` | base bg · raised surface/cards · borders · secondary text · tertiary/disabled · primary text | — |
| success | `#3A9D5C` | confirmations ("ticket secured") | NOT kampalaForest. |
| warning | `#E08A2B` | cautions | NOT emberGold. |
| error | `#D64545` | failures | NOT liveCoral. |
| info | `#4A90B8` | neutral system messages | — |

### Typography — the Type Trio (LOCKED roles)

Space Grotesk = display/headlines/the Pulse count · Inter = body/UI workhorse ·
Space Mono = data/timestamps/codes, sparingly.
HTML mockup fallback stacks: `'Space Grotesk', 'Arial Narrow', sans-serif` ·
`Inter, system-ui, sans-serif` · `'Space Mono', monospace`.

| Style | Family | Size/Line | Weight |
|---|---|---|---|
| display | Space Grotesk | 32/38 | 700 |
| h1 | Space Grotesk | 26/32 | 600 |
| h2 | Space Grotesk | 21/28 | 600 |
| h3 | Inter | 18/24 | 600 |
| body | Inter | 16/24 | 400 |
| bodyStrong | Inter | 16/24 | 600 |
| caption | Inter | 14/20 | 400 |
| micro | Inter | 12/16 | 500 |
| data | Space Mono | 14/20 | 400 |

### Spacing (PROPOSED — not yet locked in Vol 25)

`xs 4 · sm 8 · md 16 · lg 24 · xl 32 · xxl 48` (8px grid). The Phase-0
foundation session ratifies this via the founder/Vol 25 amendment path.

### Motion — "Motion as Information" (approved 2026-07-16)

Three tiers: **T0 structure is silent** (navigation, tabs, chrome: silent or
near-instant) · **T1 feedback** (quick 120ms / standard 200ms / route 280ms /
routeBack 220ms, easeOut/easeIn/easeInOut cubic — route pushes like Feed →
Gathering Detail are T1) · **T2 life** (bloom 700ms easeOutBack) is the ONLY
expressive motion, reserved for liveness (the LIVE pulse, the Pulse count).
Never-list: money/trust surfaces never animate (instant); bloom on a non-life
surface is the same violation class as decorative coral; motion never gates a
sacred proof (transitions interruptible; the 3-tap path never waits); no
stagger cascades on lists; opacity+transform only; every animation collapses
under reduce-motion.

## 5 · Evolve within brand

**Law (apply, never propose against):** the colour system + coral rule, the
type trio + scale, the motion never-list, the wordmark/logo, the voice tables,
every non-negotiable in §2.

**Proposable (the expressive layer):** card anatomy, surface texture,
illustration style, expressive layouts, new motion *within* the tiers, poster
template aesthetics. Propose as **named variants** (2–3) with one-line
rationale each; the founder picks; approved proposals are logged in the living
doc and flagged for the Vol 25 amendment path. Never silently extend brand law.

## 6 · Output contract (every session)

**(a) HTML mockups** — one self-contained `.html` file per artifact variant:
no external hosts (inline CSS, system/fallback fonts, placeholder images as
inline SVG/data URIs; render the ZUKA logo as a labelled placeholder — real
assets live in `assets/brand/`); a 360×800 mobile frame; real Kampala venue and
neighbourhood names, real UGX amounts; **all states rendered on one page** —
default · loading · empty · offline · error · success, plus the brief's
artifact-specific states. Saved to `docs/design/mockups/<artifact-slug>/`.

**(b) Living-doc spec section** — written ready to append to
`docs/design/ZUKA_DESIGN_LIVING_DOC.md`, matching its conventions: a Status
Index row (PLANNED · DRAFTED · REVIEWED · BUILD-READY · BUILT), then flow,
components, states, copy, colour logic, UX rules, backend dependencies.

## 7 · Quality bar — self-check before presenting

- [ ] All required states rendered, including offline?
- [ ] No sacred proof regressed (taps counted, no login added, no new
      required field on Go Live)?
- [ ] Terminology clean (Gathering/Person, trust as state label)?
- [ ] Money as `UGX n,nnn` integer; no wallet UI; vendor-direct language?
- [ ] Coral only on LIVE; system colours not substituted for brand colours?
- [ ] Contrast AA at 360×800; body ≥ 16px; primary actions thumb-reachable?
- [ ] No invented data — every field shown exists in the brief's DATA AVAILABLE?
- [ ] No dark patterns; copy passes the We Say / We Never Say table?
- [ ] Expressive-layer choices presented as named variants, not silently locked?
````

- [ ] **Step 2: Verify load-bearing strings**

Run:
```bash
grep -c "FF4D4D\|F5A623\|1A3A2A\|0E0C0A" docs/design/prompts/ZUKA_DESIGN_CONSTITUTION.md
grep -n "PROPOSED" docs/design/prompts/ZUKA_DESIGN_CONSTITUTION.md | head -3
grep -n "360×800" docs/design/prompts/ZUKA_DESIGN_CONSTITUTION.md | head -2
```
Expected: first grep ≥ 4 matches; "PROPOSED" appears for both spacing and image budgets; "360×800" present.

- [ ] **Step 3: Cross-check hex values against the theme source**

Run: `grep -o "0xFF[0-9A-F]\{6\}" lib/core/theme/zuka_colors.dart | sort -u`
Expected: every hex in the Constitution's colour table appears in the output (FF4D4D, F5A623, 1A3A2A, 0E0C0A, 1A1815, 2A2724, 6B6863, A8A49E, F2EFEA, 3A9D5C, E08A2B, D64545, 4A90B8).

- [ ] **Step 4: Commit**

```bash
git add docs/design/prompts/ZUKA_DESIGN_CONSTITUTION.md
git commit -m "docs(design): ZUKA Design Constitution — standing brief for all design sessions"
```

---

### Task 2: ZUKA_DESIGN_BRIEF_TEMPLATE.md

**Files:**
- Create: `docs/design/prompts/ZUKA_DESIGN_BRIEF_TEMPLATE.md`

**Interfaces:**
- Consumes: Constitution filename from Task 1 (referenced in the header).
- Produces: the slot names (ARTIFACT CLASS … OPEN QUESTIONS) that the Catalogue's "how to run a session" section (Task 3) references verbatim.

- [ ] **Step 1: Write the file with exactly this content**

````markdown
# ZUKA Design Brief — Template

> Copy this file, fill every slot, and pair it with
> `ZUKA_DESIGN_CONSTITUTION.md` to run ONE design session for ONE artifact.
> Pick the artifact from `ZUKA_ARTIFACT_CATALOGUE.md` (its row pre-fills
> class, prior art, proof tie, and flags).
>
> Two binding rules:
> 1. **No invented data.** DATA AVAILABLE lists only fields the backend
>    provides today; mockups may not show anything else.
> 2. **Prior art is binding.** If a living-doc § exists, this session evolves
>    it and marks superseded parts — it never writes a competing spec.
>    In a fresh chat with no repo access, paste the prior-art § below.

```
ARTIFACT NAME     ______________________________________________
ARTIFACT CLASS    page | card | clip-video | clip-social | clip-listrow |
                  receipt | form | template-message | template-poster |
                  template-scaffold | template-document
PURPOSE           one sentence: what a Person accomplishes with it
ENTRY POINTS      where it appears / what navigates here
DATA AVAILABLE    exact fields the backend provides today (name : type : example)
STATES REQUIRED   default · loading · empty · offline · error · success
                  + artifact-specific: ______________________________
SACRED-PROOF TIE  none | 60s-go-live | zero-login-discovery | 3-tap-ticket
                  budget statement: e.g. "this screen is tap 2 of 3"
MONEY/TRUST FLAG  no | yes → UGX integer minor units · vendor-direct language ·
                  trust only as state labels · surface never animates (motion:
                  instant)
SHARE SURFACE     none | WhatsApp | IG story | print/PDF — target aspect + format
PRIOR ART         living-doc § ___ (paste the section text if no repo access)
DELIVERABLES      ___ HTML mockup(s) — which variants — + living-doc spec section
OPEN QUESTIONS    what must be resolved (or asked) before rendering
```

## Session flow

1. Read the Constitution, then this filled brief. Ask the OPEN QUESTIONS
   before designing if they block layout or copy.
2. Where the expressive layer is involved, produce 2–3 named variants with
   one-line rationale each.
3. Render the HTML mockup(s) per the Constitution's output contract →
   `docs/design/mockups/<artifact-slug>/`.
4. Write the living-doc spec section (status line first).
5. Run the Constitution §7 quality bar. Present for founder review.
````

- [ ] **Step 2: Verify**

Run:
```bash
grep -c "ARTIFACT CLASS\|DATA AVAILABLE\|SACRED-PROOF TIE\|MONEY/TRUST FLAG\|PRIOR ART" docs/design/prompts/ZUKA_DESIGN_BRIEF_TEMPLATE.md
grep -n "No invented data\|Prior art is binding" docs/design/prompts/ZUKA_DESIGN_BRIEF_TEMPLATE.md
```
Expected: first grep = 6 ("DATA AVAILABLE" matches both its slot line and binding-rule 1's prose); second grep shows both binding rules.

- [ ] **Step 3: Commit**

```bash
git add docs/design/prompts/ZUKA_DESIGN_BRIEF_TEMPLATE.md
git commit -m "docs(design): design brief template — one artifact per session"
```

---

### Task 3: ZUKA_ARTIFACT_CATALOGUE.md

**Files:**
- Create: `docs/design/prompts/ZUKA_ARTIFACT_CATALOGUE.md`

**Interfaces:**
- Consumes: brief slot names from Task 2; Constitution filename from Task 1.
- Produces: catalogue row IDs (`A-00` … `A-19`) that future design sessions cite.

- [ ] **Step 1: Write the file with exactly this content**

````markdown
# ZUKA Artifact Catalogue

> The prioritized inventory of every design artifact (MVP + near-term backlog
> only — reality before vision; dormant Bible capabilities are out of scope).
> To run a session: pick a row, copy `ZUKA_DESIGN_BRIEF_TEMPLATE.md`, pre-fill
> it from the row, pair with `ZUKA_DESIGN_CONSTITUTION.md`.
>
> Status here mirrors the living doc's Status Index; on conflict the living doc wins.
> Update a row's Status when its session's spec section lands.

Classes: page · card · clip-video · clip-social · clip-listrow · receipt ·
form · template-message · template-poster · template-scaffold ·
template-document

## Phase 0 — Foundation (always first)

| ID | Artifact | Class | Prior art | Status | Proof tie | Money/trust |
|---|---|---|---|---|---|---|
| A-00 | Visual Foundation Sheet — token gallery, card anatomy, universal state set, motion-tier demos; **ratifies the PROPOSED spacing scale** (founder/Vol 25 amendment path, never silently locked) | page (HTML sheet) | Design Foundations + docs/flutter/ZUKA_FLUTTER_DESIGN_TOKENS.md | PLANNED | none | no |

## Priority 1 — the money path (specified, unbuilt)

| ID | Artifact | Class | Prior art | Status | Proof tie | Money/trust |
|---|---|---|---|---|---|---|
| A-01 | Purchase & Pay flow (MoMo hosted checkout) | page | §7 (REVIEWED) | PLANNED | 3-tap-ticket | **yes** |
| A-02 | My Ticket + QR card + PendingMeter | page + card | §8 (REVIEWED) | PLANNED | 3-tap-ticket | **yes** |
| A-03 | My Tickets list | page | §8.2 | PLANNED | none | yes |
| A-04 | Purchase receipt — in-app view | receipt | §7/§8 (new sub-§) | PLANNED | none | **yes** |
| A-05 | Purchase receipt — WhatsApp-shareable image | clip-social + receipt | A-04 | PLANNED | none | **yes** |
| A-06 | Purchase receipt — document export (PDF) | template-document | A-04 | PLANNED | none | **yes** |
| A-07 | Scanner check-in (M0) | page | §10 (REVIEWED) | PLANNED | none | no |

## Priority 2 — near-term backlog on built surfaces

| ID | Artifact | Class | Prior art | Status | Proof tie | Money/trust |
|---|---|---|---|---|---|---|
| A-08 | Go-Live form evolution — poster upload, description, richer validation (**behind** go-live; the 60s path gains zero required fields) | form | §5 (BUILT baseline) | PLANNED | 60s-go-live | no |
| A-09 | Organiser poster templates (pick-a-layout) | template-poster | §5 + assets/brand/ | PLANNED | 60s-go-live | no |
| A-10 | Nearby / Map | page | §2 (DRAFTED; F013/S051 groundwork) | PLANNED | zero-login-discovery | no |
| A-11 | Shelves (Saved · Following) routing + polish | page | §4 (REVIEWED, built unrouted) | PLANNED | none | no |
| A-12 | AccountSheet polish | page (sheet) | §5D law | PLANNED | none | no |

## Priority 3 — clips & templates

| ID | Artifact | Class | Prior art | Status | Proof tie | Money/trust |
|---|---|---|---|---|---|---|
| A-13 | Compact list rows (search · notifications · inbox) | clip-listrow | §0 contracts | PLANNED | zero-login-discovery | no |
| A-14 | Social snippets — ticket flex · gathering announce · "I'm going" | clip-social | assets/brand/social + og-share | PLANNED | none | no |
| A-15 | Message templates — SMS · push · WhatsApp (ticket confirm, reminder, gift) with Vol 25 Ch3 voice + length rules | template-message | Vol 25 Ch3 | PLANNED | none | yes (confirmations name UGX) |
| A-16 | Screen scaffold templates (list · detail · form · empty/offline/error) codified from built screens | template-scaffold | §1/§6/§5 built patterns | PLANNED | none | no |
| A-17 | Video moment preview card (cellular-autoplay-off default state) | clip-video | §0/§1 | PLANNED | zero-login-discovery | no |
| A-18 | Ticket-with-QR document (printable) | template-document | §8 | PLANNED | none | yes |
| A-19 | Vendor statement document (vendor-direct language law) | template-document | §11 | PLANNED | none | **yes** |
````

- [ ] **Step 2: Verify**

Run:
```bash
grep -c "^| A-" docs/design/prompts/ZUKA_ARTIFACT_CATALOGUE.md
grep -n "living doc wins\|reality before vision" docs/design/prompts/ZUKA_ARTIFACT_CATALOGUE.md
```
Expected: first grep = 20 (A-00 … A-19); second shows both governance lines.

- [ ] **Step 3: Commit**

```bash
git add docs/design/prompts/ZUKA_ARTIFACT_CATALOGUE.md
git commit -m "docs(design): artifact catalogue — prioritized MVP + backlog design inventory"
```

---

### Task 4: Mockups directory conventions + living-doc cross-reference

**Files:**
- Create: `docs/design/mockups/README.md`
- Modify: `docs/design/ZUKA_DESIGN_LIVING_DOC.md` ("How to use this document" section, lines ~6-9)

**Interfaces:**
- Consumes: mockup path convention from Task 1 (`docs/design/mockups/<artifact-slug>/`), catalogue IDs from Task 3.

- [ ] **Step 1: Write `docs/design/mockups/README.md` with exactly this content**

```markdown
# ZUKA Design Mockups

HTML mockup output from design-prompt sessions (see `../prompts/`).

Conventions:
- One folder per artifact slug, named after its catalogue row,
  e.g. `a-04-purchase-receipt/`.
- Files are self-contained HTML (inline CSS, no external hosts, fallback
  fonts, inline SVG/data-URI images) — viewable offline in any browser.
- One file per variant, e.g. `variant-ledger.html`, `variant-stub.html`;
  the approved variant is renamed `approved.html`.
- All states render on one page (default · loading · empty · offline ·
  error · success + artifact-specific).
- Superseded mockups are deleted, not accumulated — git history keeps them.
- Mockups are visual truth for build sessions, but the spec of record is
  `../ZUKA_DESIGN_LIVING_DOC.md`.
```

- [ ] **Step 2: Add the cross-reference to the living doc**

In `docs/design/ZUKA_DESIGN_LIVING_DOC.md`, change:

```markdown
## How to use this document
Frontend and visual-design work starts here. Each screen/flow has its own
section with flow, components, states, copy, colour logic, and UX rules.
The Status Index below shows what's designed and what's pending.
```

to:

```markdown
## How to use this document
Frontend and visual-design work starts here. Each screen/flow has its own
section with flow, components, states, copy, colour logic, and UX rules.
The Status Index below shows what's designed and what's pending.
Design sessions are run with the prompt system in `prompts/` (Constitution +
Brief + Catalogue); HTML mockups land in `mockups/`. This document remains
the spec of record.
```

- [ ] **Step 3: Verify**

Run:
```bash
grep -n "spec of record" docs/design/mockups/README.md docs/design/ZUKA_DESIGN_LIVING_DOC.md | head -3
ls docs/design/prompts/ | sort
```
Expected: "spec of record" in both files; `ls` shows exactly `ZUKA_ARTIFACT_CATALOGUE.md`, `ZUKA_DESIGN_BRIEF_TEMPLATE.md`, `ZUKA_DESIGN_CONSTITUTION.md`.

- [ ] **Step 4: Portability self-check (fresh-chat test)**

Read `ZUKA_DESIGN_CONSTITUTION.md` top to bottom and confirm: every repo path
it mentions is either (a) an output destination or (b) explicitly marked as
the in-repo authority it defers to — never an *input* a fresh chat would need
and lack. The brief template covers the only repo input (prior art) with its
paste-it-in instruction. Fix inline if not.

- [ ] **Step 5: Commit**

```bash
git add docs/design/mockups/README.md docs/design/ZUKA_DESIGN_LIVING_DOC.md
git commit -m "docs(design): mockup output conventions + living-doc pointer to prompt system"
```
