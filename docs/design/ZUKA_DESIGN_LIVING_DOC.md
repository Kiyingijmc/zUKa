# ZUKA — Living Design Specification
> The authoritative UX/UI/GUI spec for ZUKA. Maintained by the zuka-designer
> agent, appended to as the backend grows. Specs only — no code.
> ZUKA is Human Participation Infrastructure. The city just came alive.

## How to use this document
Frontend and visual-design work starts here. Each screen/flow has its own
section with flow, components, states, copy, colour logic, and UX rules.
The Status Index below shows what's designed and what's pending.

---

## Status Index
| Screen / Flow | Status | Last updated | Section |
|---------------|--------|--------------|---------|
| Feed System Architecture (contracts) | DRAFTED | 2026-07-04 | §0 |
| City Pulse — Home Feed | DRAFTED | 2026-07-04 | §1 |
| Nearby / Map | DRAFTED | 2026-07-04 | §2 |
| Dynamic Action Matrix | DRAFTED | 2026-07-04 | §3 |
| Saved · Following (secondary) | PLANNED | 2026-07-04 | §4 |
| Go Live — Organiser Sign-in → Create → Publish → Live | DRAFTED | 2026-07-07 | §5 |
| (more appended as backend grows) | — | — | — |

Status values: PLANNED · DRAFTED · REVIEWED · BUILD-READY · BUILT

---

## Design Foundations

### Voice & Tone
Direct · present-tense · local-first · warm, never hype · specific over clever.
Empty states give direction, not mood. Names real places, real numbers.

### Colour as Information (hard rule)
- **Coral** — live right now (reserved; never decorative)
- **Gold** — starting soon / primary action / active state
- **Forest** — tonight / scheduled
- **Neutral** — free / general info
- **Midnight** — base background (the city at 2am)

### Global UX Laws
Invisible sophistication · 3–5 taps per core action · most actions < 30s ·
progressive disclosure · **no login wall to browse** · offline + SMS-fallback
states are first-class · never show raw scores (use human-readable states) ·
AI is invisible · no dark patterns · designed for 2GB-RAM Android on 3G.

### The Three Sacred Proofs (every relevant flow honours these)
1. **60-second Go Live** — organiser taps Go Live → discoverable ≤ 60s.
2. **Zero-friction discovery** — first open shows live events, no signup gate.
3. **3-tap ticket** — detail → pay (saved method) → confirm.

### Shared Component Library
Reusable components catalogued here as designed, so screens reference them
instead of redefining.

- **EventCard** (seed) — the core feed unit. Shows: title, venue, distance,
  time/live-status, price or "Free", one information-colour status pill.
  Variants: live · starting-soon · scheduled. Tap → detail.
- **StatusPill** (seed) — small rounded label carrying an information-colour.
  Live (coral, optionally pulsing) · Starting soon (gold) · Tonight (forest) ·
  Free (neutral).
- **CityPulseStrip** (seed) — top-of-feed summary bar: live-count + 6-hour
  activity sparkline. Communicates city energy before any event is read.
- **FeedItem** (2026-07-04) — the ONE polymorphic card the feed renders. Data
  shape `{ id, kind, provenance, state, title, when, where, price, statusPill,
  actions[], badges[] }`. EventCard is its `kind:gathering` render; Signal, Digital,
  Promoted, (future) Vendor/Memory are other `kind`+`provenance` values. New content
  type = new data, never a new card codepath (§0 contract 1).
- **SignalCard** (2026-07-04) — the `provenance:external-unverified` FeedItem
  variant: ghosted/dashed edge, *"Unconfirmed · spotted on [source]"* ribbon,
  confidence shown as a human state ("a few people confirm"), corroborate-first
  action row. Never a number, never above a real Gathering.
- **ActionRow** (2026-07-04) — the dynamic action strip on a FeedItem, resolved
  from the `(kind × provenance × state) → policy` table (§3). Each action declares
  its login requirement + DRL gate; the soft-wall is enforced here, once.
- **LensControl** (2026-07-04) — slim segmented control (`All · Live · Nearby ·
  Tonight · Free`) + Map toggle. Re-emphasises the *same* feed; not page navigation.
- **ProvenanceRibbon / ConfidenceState** (2026-07-04) — the source ribbon and the
  human-readable confidence label used by SignalCard. State words only.
- **ZukaTextField** (2026-07-07) — the single text input. Surface `ink1`, border
  `ink2`, text `ink5`, label/placeholder `ink3`. States: default · focused (gold
  `emberGold` border) · error (`error` red border + FieldError below) · disabled
  (dimmed, during submit). Text-first, no heavy adornment (Africa-first).
- **ZukaButton** (2026-07-07) — the primary action button. Fill `emberGold` (gold =
  primary action, per the hard rule), label `ink0`. States: enabled · disabled
  (`ink2` fill / `ink4` label) · loading (inline spinner + label, NON-tappable —
  this is the disable-on-submit surface). NEVER coral — coral is a live *state*,
  never an action. Secondary variant: outline on `ink2`, `ink5` label.
- **ChoiceSelector** (2026-07-07) — single-select control. Segmented variant for
  `medium` (Physical · Digital · Hybrid); wrap-chip variant for `type`. Selected =
  gold outline/fill; unselected = `ink2` outline. One tap per choice.
- **DateTimeField** (2026-07-07) — opens the NATIVE platform date+time picker
  (low-memory, no custom calendar widget), renders the chosen local time as text.
  Owns the end-after-start rule client-side (see §5 validation).
- **VenuePicker** (2026-07-07) — searchable single-select over EXISTING venues
  (no venue-creation UI in scope). Hidden when `medium = Digital` (venue_id null).
  Backed by a venue-list source — a backend dependency (see Open Questions).
- **FieldError** (2026-07-07) — inline `error`-red helper line under a field.
  Present-tense, tells the person what to fix ("End time must be after the start").
- **FormBanner** (2026-07-07) — top-of-form banner for NON-field failures (RPC error
  / offline). Distinct from FieldError. Offline variant is calm ("You're offline —
  your details are safe here"), not alarming; never blocks the typed values.
- **LiveConfirmation** (2026-07-07) — the ONE place `liveCoral` appears in the Go
  Live flow: a full-bleed coral confirmation shown only AFTER `go_live` succeeds,
  because the gathering IS now live. Auto-routes to City Pulse. Not a generic green
  success — a live state wears coral (Vol 25 Ch4; see §5 colour logic).

---

## §0 — Feed System Architecture (the contracts)

*The feed is a small, data-driven renderer over governed contracts. All
sophistication lives server-side (policy · config · an append-only substrate); the
surface stays simple — one feed, tap to explore, no login. Invisible sophistication
made literal. Each contract below costs ~nothing at MVP and prevents a rewrite
later; where a contract could build dormant capability, we reserve it (define the
shape) rather than build it.*

**1 · One polymorphic FeedItem.** The renderer draws a stream of typed items (see
FeedItem in the component library). New content type = new `kind`+`provenance`
data, never a new card codepath. *Adopt now.*

**2 · Bands are declarative config.** Each band = `{ id, title, query,
layout: rail|stack, cap, provenanceFloor }`. Live Now / Starting Soon / Nearby /
Tonight / Digital / Signal are *data* — reorder/add/A-B without a client release
(eventually server-composed). MVP ships a static config; the seam is that the list
is data. *Adopt now.*

**3 · Ranking is a scored stream; the constitution is a post-ranker.** Score =
`combine(signals)`; at MVP `combine` = rules (proximity · freshness · live-status —
what the backend already returns). The constitutional rules — **provenance floor ·
anti-drain cap · exposure fairness** — run as a **constraint pass AFTER scoring**,
so a future smarter `combine` (DRL-3) **cannot silently lose them**. The invariants
are structural, not baked into the scoring math. *Adopt now — this is the key move.*

**4 · Actions resolve from a `(kind × provenance × state) → policy` table** (§3).
Each action declares `loginRequirement` + `drlGate`; the soft-wall and DRL gating
are enforced once, centrally. New action/type = extend the table. *Adopt now.*

**5 · Provenance is a first-class dimension.** Every item carries
`provenance = { source, verified, confidence_state }`. Real = organiser-verified;
Signal = external-unverified; future partner/friend/AI-suggested = the same governed
weighting. The founder's "weighted and measured impact" is this contract's floor +
confidence rules, applied to *any* source ZUKA ever absorbs. *Adopt the dimension
now; reserve the ingestion (see `CONCEPT_Signal_Gatherings.md`).*

**6 · A `capability(DRL)` gate + a reserved interaction substrate.** One resolver
gates personalization, engagement-in-ranking, heat-map, comment-writes, Signal
ingestion — each feature checks one flag, so "activate when ready" is a config flip
and dormant capability cannot leak early (three-axis readiness, enforced). Paired:
an append-only `Feed*` event schema (impression/tap/save/corroborate, ADR-015),
emitted minimally and **anon/device-aggregate at MVP** (DPPA-safe — no behavioural
profile), so DRL-3 personalization/fairness/fraud-discounting grow from it later
with zero re-instrumentation. *Gate: adopt now · substrate: reserve, don't build.*

> **What these buy (zero renderer rework later):** personalization (DRL-3), the
> Signal ingestion engine, heat-map, comments, vendor/in-event listings, boosted
> slots, new external sources, curated bands.
> **What they deliberately do NOT build now:** no learned ranking, no behavioural
> profiles, no ingestion, no Realtime. The surface stays: one feed · tap · no login.

---

## Screens & Flows

### §1 — City Pulse (Home Feed)

**1. PURPOSE**
Answer one question the instant the app opens: *what is alive in my city right
now that I'd enjoy?* This is the zero-friction-discovery proof made visible. One
feed, many lenses — never a maze of pages.

**2. ENTRY POINTS**
App launch (default screen) · "Home" · push ("a venue you follow just went live")
· deep link from a shared card.

**3. FLOW**
App opens → feed renders immediately, NO login prompt → person scrolls the bands
→ taps a card → detail. A slim **LensControl** (`All · Live · Nearby · Tonight ·
Free`) + **Map** toggle re-emphasises the *same* feed. Browsing needs zero account;
the **soft-wall** triggers only on the first *write* action (§3) and captures that
action optimistically — you never lose the tap to a wall.

**4. SCREEN INVENTORY**
Home feed (scroll) · Map toggle (§2, co-primary) · Saved/Following (§4, secondary,
post-signup) · event detail (future pass).

**5. COMPONENTS**
CityPulseStrip · LensControl (+ Map toggle) · band headers · FeedItem (polymorphic,
incl. SignalCard variant) · StatusPill · ActionRow (dynamic). All from the Shared
Component Library — do not redefine. Bands are declarative config (§0 contract 2).

**6. STRUCTURE (bands, priority order)**
`Live Now` (coral rail, horizontal) → `Starting Soon` → `Nearby (ranked)` →
`Tonight` → `Digital` → `Signal band` (floored). Mapped from the backend:
`discovery_feed_nearby` → Live/Nearby/Digital (+ distance, score, section);
`discovery_feed` → the Starting-Soon/Tonight time buckets (client thresholds,
tunable). The **Signal band always sits beneath real Gatherings** (§0 contract 3/5;
`CONCEPT_Signal_Gatherings.md`).

**7. STATES**
- *Default:* populated bands.
- *Loading:* skeleton cards (never a spinner on blank) — < 1.5s on 4G, < 3s on 3G.
- *Empty:* never blank — relax the tightest filter, show nearest activity →
  *"Nothing live in Ntinda right now. Kabalagala is 2km away and has 8 active spots."*
- *Offline:* last-cached **real** feed + quiet "showing your last view —
  reconnecting" ribbon. Signals are omitted offline (too volatile to show stale).
- *Low-data:* text-first cards, imagery suppressed.
- *Liveness:* MVP polls a **30s edge-cached `discovery_feed` snapshot** (Cloudflare
  edge TTL — see `CONCEPT_Distributed_Systems_Architecture_Register.md`); the client
  consumes a versioned snapshot regardless of transport, so Realtime push can be
  swapped in later (DRL-later) with no client change.
- *First-time vs returning:* first-time = location/popularity rules (DRL 1–2);
  personalisation is **DRL-3**, only after 3–5 real check-ins — seam reserved, not
  built (§0 contract 6).

**8. CONTENT / COPY**
Strip: *"47 events live in Kampala."* Band headers: *Live Now · Starting Soon ·
Tonight · Digital.* Signal ribbon: *"Unconfirmed · spotted on [source]."* No "Buy"
on the feed — the strongest action here is "Going"; buying is on Detail (the 3-tap
proof). No numbers for state/trust — words only.

**9. COLOUR LOGIC**
Live → coral pill (may pulse). Starting-soon → gold. Tonight/scheduled → forest.
Free → neutral. Signal → muted/ghosted, no information-colour claim. Background
Midnight. Strip bars gold→coral as energy climbs.

**10. UX RULES**
- Feed MUST render and scroll with no account (proof 2); MUST render *something*
  offline from cache.
- **Anti-drain:** Promoted ≤ 1 per 10 organic, never out-ranking the organic top 3
  by > 2 positions. **A Signal can never out-rank a live real Gathering.** Both are
  post-ranker invariants (§0 contract 3).
- **Exposure fairness:** a single organiser can't hold more than N cards in the
  first screen; round-robin overflow (Vol 15 Ch 2/7).
- Colour-as-information is literal — a coral card means live, nothing else.
- Engagement does NOT feed ranking at MVP (keeps the feed un-gameable; DRL-3 later).

**11. OPEN QUESTIONS**
- Heat-map view: deferred until venue crowd signals exist (map = pins only for now).
- Exposure-fairness N (cards-per-organiser cap): tune against real Kampala density.

**12. CHANGELOG**
- *2026-07-04:* Rebuilt from the seed into the full feed system — one-feed-with-
  lenses (structure A), the six architecture contracts (§0), declarative bands, the
  provenance floor, and the reserved Signal seam. From the feed brainstorm.
- *(seed)* Initial hand-written example establishing the section format.

---

### §2 — Nearby / Map

**PURPOSE** A spatial lens on the *same* feed — "what's around me?" Co-primary with
Pulse via the LensControl Map toggle; not a separate destination.
**FLOW** Tap Map → the current feed's items plot as **pins by venue geo** (PostGIS,
already in `discovery_feed_nearby`) → tap a pin → the same FeedItem card → detail.
**COMPONENTS** Map canvas · geo pins colour-coded by state (coral live / gold soon
/ forest tonight) · the same FeedItem card in a bottom sheet · Pulse toggle back.
**STATES** Loading (map skeleton) · empty (widen radius, mirroring the backend's
5→10km→city-wide auto-widen) · offline (last-cached pins) · low-data (list fallback,
no tiles). Digital gatherings have no pin — they stay a list affordance.
**DEFERRED** Heat-map (crowd-density shading) waits on crowd signals in the backend
(§Open Questions). Pins now; heat later — same screen, additive.
**UX RULES** Same anti-drain + provenance floor as §1 (a Signal pin never
visually dominates a live real pin). Zero-login (proof 2 holds on the map too).

---

### §3 — Dynamic Action Matrix (shared across all feed surfaces)

Actions surface by `(kind × provenance × state)` — the ActionRow reads this policy
(§0 contract 4). **Primary** action bold. Login: *none* / *soft-wall* (optimistic
signup on first write) / *required*. No "Buy" on any feed card.

| Content | Primary | Also | Suppressed |
|---|---|---|---|
| Live · real | **Tune in** (coral) | Share, Going, Save, Comment, Not-interested | — |
| Starting-soon · real paid | **Going** | Save, Share, Follow, Comment | Tune-in |
| Tonight/scheduled · real free | **Going** (=RSVP) | Save, Share, Follow, Comment | Tune-in |
| Sold-out · real | **Notify / waitlist** | Share, Save, Comment | Going/Buy |
| Any · Signal | **Corroborate** | **Claim** (organiser), Share, Save, Comment(=discuss), Not-interested | Going, Tune-in |
| Digital · live | **Tune in** (join) | Share, Going, Save, Comment | distance |
| Past · real | Share | Comment (reaction) | Going, Tune-in |

**Login lines:** Share = never gated (growth). Not-interested = none (session-
ephemeral; persists post-signup, informs ranking only at DRL-3). Save/Going/Follow/
Tune-in/Comment-write = soft-wall. Corroborate = none but device-rate-limited
(Vol 15 Ch 9 anti-brigade). Claim = required + ownership proof.
**Comment posture:** read + count on the feed (zero-login); write thread is a
tightly-scoped fast-follow needing a report→hide path (ADR-014) + DPPA care; a
comment is chatter, **not a Memory** (ADR-009).

---

### §4 — Saved · Following (secondary surfaces) — PLANNED

The only genuinely separate surfaces (they're personal, post-signup). Both reuse
the **same FeedItem + ActionRow** system, filtered: **Saved** = bookmarked cards;
**Following** = cards from followed venues/organisers (powers the "went live" push).
Reachable from the profile, not the first-open chrome. Full spec in a later pass.

---

### §5 — Go Live (Organiser: Sign-in → Create → Publish → Live)

*Sacred Proof #1 made real. An organiser gets an authenticated session, describes
a gathering, and taps it live — and it surfaces in City Pulse (§1) within 60s.
Scope is hard-gated (ADR-027): minimal sign-IN only, one create form mapped
1:1 to `create_gathering`, then `publish_gathering` → `go_live`. No sign-up, no
pricing/tickets, no scanner, no profile/edit/delete, no second discovery screen.
Go Live is FREE to create.*

**1. PURPOSE**
Let a real Kampala organiser put their night in front of the city in under a
minute — describe it, tap live, done. The mirror of the zero-login browse proof:
the shortest honest path from "I'm hosting" to "it's on the feed."

**2. ENTRY POINTS**
A single quiet organiser affordance in the City Pulse chrome — *"Hosting
something?"* (not a competing nav tab; discovery stays the front door). Tapping it
requires an authenticated organiser session → routes to Sign-in (§5A) if not
signed in, else straight to Create (§5B). Deep link `zuka://host` lands the same
way. There is deliberately NO self-serve sign-up entry.

**3. FLOW (tap budget marked)**
```
[not signed in]  Hosting? → Sign-in screen → enter email+password → [Sign in] ①
                            → authenticated session
[signed in]      Create screen: title · venue · start · end · type · medium
                            → [Create gathering] ②     (calls create_gathering → DRAFT)
                 Ready screen (this one gathering, DRAFT):
                            → [Go Live now] ③           (publish_gathering → go_live)
                            → LiveConfirmation (coral)  → auto-route to City Pulse
                            → new gathering shows LIVE in Live Now band ≤ 60s
```
Core Go-Live action = **2 taps** from a filled form (Create → Go Live now), plus
one-time Sign-in. Well inside the 3–5 tap budget.

Publish and Go Live are TWO real RPCs but ONE primary intent for the organiser:
**"Go Live now"** chains `publish_gathering(id)` then `go_live(id)`. A secondary
**"Publish only — go live later"** performs just the publish (lists it,
discoverable, not yet live) for organisers scheduling ahead. Rationale below.

**4. SCREEN INVENTORY**
- **§5A Sign-in** — email + password, one primary button. Minimal (A-minimal,
  founder-confirmed): sign-in only, no reset/provisioning UI.
- **§5B Create Gathering** — one scrollable form, six fields, one primary button.
- **§5C Ready (single-gathering)** — the just-created DRAFT with the Go-Live
  actions and a plain summary. Not a "my gatherings" list (out of scope).
- **LiveConfirmation** overlay → City Pulse (§1) with a forced fresh feed fetch.

**5. COMPONENTS**
ZukaTextField · ZukaButton (primary/secondary) · ChoiceSelector · DateTimeField ·
VenuePicker · FieldError · FormBanner · LiveConfirmation — all from the Shared
Component Library (do not redefine). On loop-close, City Pulse reuses its own
FeedItem / StatusPill / CityPulseStrip unchanged.

**6. STRUCTURE (per screen)**
- **§5A Sign-in:** logo mark → one line of context (*"Sign in to host on ZUKA"*)
  → email field → password field (show/hide toggle) → **[Sign in]** primary →
  FormBanner slot above the fields for auth/offline errors. Nothing else — no
  "create account", no "forgot password" in this pass.
- **§5B Create:** single vertical stack, top→bottom in `create_gathering` param
  order so the mental model matches the write: **Title** (ZukaTextField) → **Medium**
  (ChoiceSelector: Physical · Digital · Hybrid) → **Venue** (VenuePicker; hidden
  when Medium = Digital) → **Starts** (DateTimeField) → **Ends** (DateTimeField) →
  **Type** (ChoiceSelector chips: Nightclub · Bar · Live music · Concert · Comedy ·
  Sports screening · Festival · Other…). Sticky **[Create gathering]** primary at
  the bottom. FormBanner slot at top.
- **§5C Ready:** plain text summary of what was entered + a DRAFT StatusPill
  (neutral — it is not live yet, so NO coral here) → primary **[Go Live now]** →
  secondary **[Publish only — go live later]** → a tertiary text link back to edit
  is OUT (corrections append, ADR-015; no destructive edit UI this pass).

**7. FIELD VALIDATION (client-side, before any RPC)**
| Field | Rule | FieldError copy |
|---|---|---|
| Title | required, trimmed non-empty, ≤ 120 chars | "Give it a name." |
| Medium | required; one of physical/digital/hybrid; default Physical | (default set, rarely errors) |
| Venue | required when Medium ∈ {Physical, Hybrid}; must pick from list; null when Digital | "Where is it? Pick a venue." |
| Starts | required; valid datetime | "When does it start?" |
| Ends | required (table NOT NULL); MUST be after Starts | "End time must be after the start." |
| Type | required; pick one chip (maps to free-text `gathering_type`) | "What kind of gathering?" |
Client validates end > start BEFORE calling — the backend's `23514` duration guard
is a backstop, not the first line of defence. Invalid fields block submit and mark
each offending field; the primary button stays enabled (so the tap surfaces the
errors) but the RPC does not fire until clean.

**8. STATES (every one reachable — §1 rigour)**
- **form** — clean default; typed values persisted in local screen state so a
  failed submit or a backgrounded app never loses them (3G reality).
- **submitting** — the tapped ZukaButton enters loading (spinner + label, NON-
  tappable); all fields disabled. **Disable-on-submit is a correctness control**
  here, not polish: `create_gathering` has no idempotency key, so a double-tap on
  3G would create two DRAFTs. One in-flight write at a time, always.
- **success = LIVE** — only after `go_live` returns: **LiveConfirmation** in
  `liveCoral` (*"You're live."*), because the gathering IS live. Never the green
  `success` token — a live state wears coral (hard rule). Auto-routes to City
  Pulse after ~1.5s or on tap **[See it live]**.
- **validation-error** — field-level (table above); FieldError under each field,
  no banner. Never a single vague "check your inputs".
- **RPC-error** — FormBanner with mapped copy from the client wrapper
  (`ZukaRpcClient.mapPostgrestError`). PRECISION FOR THE BUILDER: these three RPCs
  raise with STANDARD SQLSTATEs, not `P0001`, so their literal PL/pgSQL messages
  are deliberately NOT surfaced (which is correct — it keeps internal text like
  "impersonation blocked" off-screen):
  - `23514` check_violation (ends ≤ starts · gathering not in a valid state to
    publish/go-live, e.g. already published) → *"That's not something you can do
    right now."*
  - `42501` insufficient_privilege (ownership / missing Person record) → generic
    *"Something went wrong — try again."* + Sentry (treated as an app bug).
  - `no_data_found` (gathering vanished) → unmapped → generic + breadcrumb.
  - A future RPC that instead raises `P0001` WOULD surface its own human message
    verbatim — the wrapper already routes P0001 that way; none of §5's three do.
- **offline** — the RPC wrapper's 10s timeout (`kDefaultRpcTimeout`) fires, throws
  `isNetwork = true`; FormBanner shows the calm offline line, form values stay put,
  primary returns to enabled for retry. NEVER a spinner on a blank screen. Sign-in
  offline: Supabase Auth needs the network, so we show the offline banner and block
  submit — no fake "signed in".
- **submit-ambiguity (network drop mid-write)** — because there is no idempotency
  key, a timeout AFTER the write may have committed. We do NOT auto-retry
  `create_gathering` (could double-create); the banner says *"We couldn't confirm
  that saved — reconnect and check before creating again."* A proper fix
  (idempotency key or a reconcile view) is flagged as a backend dependency.
- **partial-chain (publish ok, go_live failed)** — the gathering is now PUBLISHED
  & discoverable but not LIVE. §5C detects this on return and offers **[Go Live]**
  alone (it must NOT call publish again — `23514` if it did). So the retry is safe
  and idempotent-by-state.

**9. CONTENT / COPY**
Voice: direct, present-tense, warm, no hype. Sign-in: *"Sign in to host on ZUKA."*
Create header: *"What are you putting on?"* Primary buttons: **Sign in** ·
**Create gathering** · **Go Live now** · secondary **Publish only — go live
later**. Auth error: *"That email and password don't match."* Offline (create):
*"You're offline — your details are safe here. Try again when you reconnect."*
Success: *"You're live. Kampala can see it now."* Terminology: this is the
semantic creation surface, so copy uses **gathering**, not the consumer-facing
"Events" label — a deliberate, in-Bible choice (ADR-011), not a deviation.

**10. COLOUR LOGIC**
- Primary actions (Sign in / Create / Go Live now) = **`emberGold`** — gold is the
  primary-action colour; these are actions, never live states.
- DRAFT / summary on §5C = **neutral** (`ink` ramp) — not live, so no coral.
- Field focus = gold border; field error = `error` red (system, not coral).
- **`liveCoral` appears exactly once**: the LiveConfirmation after `go_live`
  succeeds — the single moment the gathering IS live. This is the whole point of
  reserving coral: when it blooms, it MEANS something.
- Background Midnight throughout. Rejected: a coral **[Go Live now]** button — the
  button means "make it live", it is not itself live; coral before the RPC returns
  would cheapen the rule. Gold action → coral outcome is the correct grammar.

**11. UX RULES**
- Sign-in is minimal by mandate: NO sign-up, reset, or provisioning UI in this pass.
- Exactly one in-flight write at a time (disable-on-submit) — protects against
  double-create (no idempotency key) and double-publish.
- Typed form values survive an error/offline/background — never cleared on failure.
- No destructive edit/delete UI — corrections append (ADR-015); §5C offers no
  "delete draft" this pass.
- The 60s proof: on return to City Pulse, force a fresh (cache-bypassing)
  `discovery_feed` fetch so the organiser sees THEIR gathering live immediately,
  rather than waiting out the 30s edge-cached poll (§1). Other people may see it
  within ~30–60s as the edge TTL rolls — inside the proof window.
- Africa-first: text-first form, native OS date/time pickers (low memory), no
  images required to create, 10s timeout → honest offline state.

**12. OPEN QUESTIONS**
- **Person-id resolution:** `create_gathering` needs `p_organiser_id = person.id`
  (it re-checks `auth.uid()` → person). The client must know its own `person.id`
  post-sign-in. Is it returned at sign-in, or does it need a lookup RPC? Dependency.
- **Missing Person record:** the RPC raises `42501` if the authed account has no
  `person` row — with no provisioning UI in scope, how is an organiser's Person
  seeded? Founder/backend call. Until resolved this path shows the generic error.
- **Venue source:** VenuePicker needs a list of existing venues (search) — there is
  no venue-creation UI in scope. Which RPC/query backs it, and what if the
  organiser's venue isn't listed? Dependency.
- **Idempotency:** `create_gathering` has no idempotency key; the submit-ambiguity
  state is a mitigation, not a fix. An idempotency key or a reconcile/"my
  gatherings" view would close it. Dependency.

**13. CHANGELOG**
- *2026-07-07:* Section created for Flutter F002 — the 60-second Go Live organiser
  flow (Sacred Proof #1). Drafted §5A sign-in, §5B create form (mapped 1:1 to the
  post-S011 7-arg `create_gathering`), §5C ready + `publish_gathering`→`go_live`
  chaining, and the LiveConfirmation loop-close to City Pulse. Added eight shared
  form/confirmation components. Scope hard-gated per the F002 brief.

---

## Bible Deviations Register
| Date | Bible rule | What we did instead | UX reason | Ying's call |
|------|-----------|---------------------|-----------|-------------|
| (none yet) | | | | |

---

## Open Questions & Backend Dependencies
| Date | Question / dependency | Blocks | Owner |
|------|----------------------|--------|-------|
| 2026-07-04 | Live-status: **resolved → poll a 30s edge-cached snapshot at MVP**; Realtime push is a DRL-later transport swap (client model unchanged) | Live Now auto-update | backend |
| seed | Venue geo + crowd signals | Heat-map view (§2 pins → heat) | backend |
| 2026-07-04 | Signal ingestion: per-source ToS + DPPA + misinformation clearance | Signal engine Phase 1 (feed seam is unblocked) | zuka-legal |
| 2026-07-04 | `Feed*` interaction event schema (append-only, anon-aggregate) | DRL-3 personalisation/fairness substrate | backend |
| 2026-07-04 | Exposure-fairness cards-per-organiser cap (N) | first-screen ranking | backend + design |
| 2026-07-07 | Person-id resolution after sign-in — how the client learns its own `person.id` for `p_organiser_id` (returned at sign-in vs lookup RPC) | §5 Create → Go Live | backend |
| 2026-07-07 | Person-record provisioning — `create_gathering` raises 42501 if the authed account has no `person` row; no provisioning UI in scope | §5 whole flow | founder + backend |
| 2026-07-07 | Venue list source for VenuePicker (no venue-creation UI in scope); behaviour when organiser's venue isn't listed | §5B Create form | backend |
| 2026-07-07 | Idempotency key (or reconcile/"my gatherings" view) for `create_gathering` — closes the submit-ambiguity gap on 3G timeouts | §5 create safety | backend |
