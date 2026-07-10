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
| Gathering Detail (the 3-tap launchpad) | DRAFTED | 2026-07-10 | §6 |
| Purchase & Pay (MoMo via hosted checkout) | DRAFTED | 2026-07-10 | §7 |
| My Ticket · My Tickets (QR) | DRAFTED | 2026-07-10 | §8 |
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
- **PriceText** (2026-07-10) — THE money renderer, defined once. `price_ugx`
  is whole shillings (BIGINT; the Edge Function passes it to Flutterwave
  unconverted) → render `UGX 25,000` (thousands-separated, no decimals — UGX
  has no working subunit). `0` → **Free** (neutral pill, never "UGX 0"). No
  strikethroughs, no "was/now" theater (Vol 16). Server prices only — the
  client NEVER computes or edits an amount.
- **TierRow** (2026-07-10) — one selectable tier on §6: name · PriceText ·
  capacity state (plain words: *"Selling fast"* only if backend-derived,
  else nothing — no fake scarcity) · trailing radio-select. Sold-out variant:
  dimmed, "Sold out" neutral pill, not tappable. Vendor tiers never appear
  (S026 read-surface isolation — the backend guarantees it; the client never
  filters).
- **AccountSheet** (2026-07-10) — §5D's fields as a modal bottom sheet for the
  attendee auth moment (§7): display name · email · password · DPPA consent
  (required) · marketing consent (default OFF) · [Create account] + "Have an
  account? Sign in" swap. Same validation, same `register_person` chain, same
  states as §5D — ONE identity surface, two skins. Copy is attendee-context
  ("to hold your ticket"), not organiser-context.
- **CheckoutHandoff** (2026-07-10) — the honest bridge to Flutterwave's hosted
  checkout: what happens next in three short lines, the amount (PriceText),
  [Continue to payment] (gold), and the trust line naming Flutterwave. ZUKA
  never renders card/MoMo input fields itself.
- **PendingMeter** (2026-07-10) — the waiting state after checkout handoff:
  calm progress (indeterminate, no fake %), *"Approve the payment on your
  phone"* guidance, elapsed time in plain words, and a quiet [I've paid —
  check now] manual poke. Never a countdown clock (no urgency theater); TTL
  honesty appears only as the deadline approaches (§7 states).
- **QRCard** (2026-07-10) — the admission surface: full-brightness, max-size
  QR of the CURRENT `qr_token`, `ticket_ref` beneath in `SpaceMono` (the
  human-readable fallback a gate can type), gathering name + venue + start.
  Offline: renders from cache with a stale ribbon (*"Saved Xh ago — refresh
  when you're online"*). After check-in the token is NULL → QRCard swaps to
  the CHECKED_IN state, never a dead QR.
- **TicketStatusBanner** (2026-07-10) — one strip on §8 carrying the ticket
  state in words + state colour: PAYMENT_PENDING (gold, "Waiting for
  payment") · ISSUED (success green, "You're going") · CHECKED_IN (success,
  "You're in") · EXPIRED (error red, honest next step). Coral appears on §8
  ONLY as the gathering's own live pill (the gathering is live — the ticket
  state never wears coral).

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
way. **(F003 update)** Sign-in now offers a secondary route to **Sign up (§5D)** —
self-serve organiser provisioning is live; the F002 "NO self-serve sign-up" gate is
lifted. First-time hosts create an account, are provisioned a Person, and land in
Create — no dev seed.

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
- **§5D Sign up (F003)** — display name + email + password + DPPA consent, one
  primary button. Self-serve provisioning; siblings §5A. (Detailed spec below.)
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

**§5D — SIGN UP (self-serve organiser provisioning · F003)**

*The write side of organiser identity. F002 proved a seeded organiser can go live;
F003 lets a real first-time host create their own account and be provisioned a
Person — retiring the dev seed. Scope stays hard-gated (ADR-027): one sign-up
screen mapped to Supabase Auth + `register_person`, nothing more. No profile edit,
no avatar, no password reset, no OAuth.*

- **PURPOSE.** Turn "I want to host" into a real, self-provisioned organiser
  identity in one short screen — then drop them straight into Create (§5B).

- **ENTRY / EXIT.** A secondary text link on **§5A Sign-in** — *"New here? Create an
  account"* → §5D. §5D carries the mirror link back — *"Already have an account?
  Sign in"* → §5A. On success, the session flips (same host gate as sign-in) and
  routes to Create (§5B). No separate confirmation screen in the local/no-confirm
  posture; **coral is still reserved for `go_live`**, never for account creation.

- **FIELDS (top→bottom, `register_person` param order).**
  | Field | Component | Rule | Maps to |
  |---|---|---|---|
  | Display name | ZukaTextField | required, trimmed non-empty, ≤ 80 | `p_display_name` |
  | Email | ZukaTextField (email kbd) | required, valid email | Supabase Auth |
  | Password | ZukaTextField (show/hide) | required, ≥ policy min (8) | Supabase Auth |
  | Data-processing consent | Checkbox | **REQUIRED** — submit blocked until ticked | `p_consent_data_processing` |
  | Marketing consent | Checkbox | optional, **default OFF** (never pre-ticked) | `p_consent_marketing` |

- **FLOW (2 steps behind one intent).** Fill → **[Create account]** →
  `supabase.auth.signUp(email, password, data:{display_name})` → then
  `register_person(display_name, consentData, consentMarketing)` → resolve
  `person.id` → session flips → **Create (§5B)**. The two backend calls are ONE
  organiser intent; disable-on-submit guards the whole chain (a double-tap must not
  double-provision — `register_person` is idempotent, but the UI still serialises).

- **EMAIL-CONFIRMATION POSTURE (build note).** Local dev has
  `enable_confirmations=false`, so `signUp` returns a **session immediately** →
  `register_person` fires right away with the in-hand display name → straight to
  Create. Under a hosted posture with confirmations ON, `signUp` returns **no
  session** → §5D shows a **check-your-email** state and provisioning is deferred to
  the **first confirmed sign-in**, where the idempotent `register_person` is called
  with the `display_name` stashed in the auth user's metadata at sign-up. Same RPC,
  same idempotency — only *when* it fires differs. F003 builds the local immediate
  path + the metadata stash; the confirmation interstitial is a hardening-posture
  follow-on.

- **STATES (every one reachable — §1 rigour).**
  - **form** — clean; typed values persist in local screen state (3G reality).
  - **submitting** — button loading + fields disabled across the whole
    signUp→register_person chain (one in-flight write; no double-provision).
  - **success** — session flips → auto-route to Create (§5B). No coral.
  - **validation-error** — field-level FieldError (table above); consent-required
    is a field error on the checkbox, not a banner.
  - **email-already-registered** — Supabase Auth returns the duplicate signal →
    FormBanner: *"That email's already registered — sign in instead."* + a nudge
    back to §5A. (Never leak whether an email exists beyond this deliberate,
    standard sign-up affordance.)
  - **RPC-error** — `register_person` raises STANDARD SQLSTATEs, surfaced via
    `ZukaRpcClient.mapPostgrestError` (never the literal PL/pgSQL text): `23514`
    check_violation (consent refused / blank name — client validates first, so this
    is a backstop) → *"That's not something you can do right now."*; `42501` (no
    auth) → generic + Sentry (should not happen post-signUp).
  - **offline** — Supabase Auth needs the network; 10s timeout → calm offline
    banner, values kept, no fake "account created".
  - **provision-ambiguity (signUp ok, register_person dropped)** — the account
    exists but the Person may not. Because `register_person` is **idempotent**, the
    safe recovery is to retry it (not re-signUp): the banner offers a retry that
    calls `register_person` alone. On the next authenticated session the idempotent
    ensure also closes this. NEVER a duplicate account.

- **COLOUR LOGIC.** Primary **[Create account]** = `emberGold` (an action). Consent
  checkboxes + links = neutral `ink` ramp. `error` red for field errors. **No
  `liveCoral`** anywhere on §5D — coral belongs to `go_live` alone.

- **CONTENT / COPY.** Header *"Host on ZUKA."* Sub *"Create your organiser
  account."* Display-name hint *"Your name, or your venue's."* Consent line, plain
  and honest (DPPA §12): *"I agree ZUKA can process my account data to run my
  events."* Marketing (unticked): *"Send me occasional ZUKA updates."* Primary
  **Create account**. Terminology: **gathering**/**host**, never "user".

- **UX RULES (F003).**
  - **Data-processing consent is a hard gate** — the DPPA §12 requirement is made
    visible; submit is blocked until ticked and `register_person` refuses without
    it. This is the consent-before-processing invariant expressed in the UI.
  - **Marketing consent is OFF by default and never pre-ticked** (anti-dark-pattern,
    SOUL red line 8; DPPA freely-given consent).
  - One in-flight write across the whole signUp→provision chain.
  - Typed values survive error/offline/background — never cleared on failure.
  - No PII beyond name + email + consent; no phone (separately-gated verification,
    Vol 08 Ch10); text-first, low-memory, 10s timeout → honest offline.

**13. CHANGELOG**
- *2026-07-07:* Section created for Flutter F002 — the 60-second Go Live organiser
  flow (Sacred Proof #1). Drafted §5A sign-in, §5B create form (mapped 1:1 to the
  post-S011 7-arg `create_gathering`), §5C ready + `publish_gathering`→`go_live`
  chaining, and the LiveConfirmation loop-close to City Pulse. Added eight shared
  form/confirmation components. Scope hard-gated per the F002 brief.
- *2026-07-08 (F003):* Added **§5D Sign up** — self-serve organiser provisioning
  mapped to Supabase Auth + the new `register_person` RPC (display name + email +
  password + DPPA data-processing consent (required) + marketing consent (optional,
  off by default)). Lifted the F002 "no self-serve sign-up" gate in §2, added §5D to
  the screen inventory (§4), and documented the email-confirmation posture fork
  (local immediate provision vs hosted confirm-then-provision, both via the same
  idempotent RPC). Resolves the §5 Person-id-resolution + Person-provisioning open
  questions below. No coral on §5D — coral stays reserved for `go_live`.

---

### §6 — Gathering Detail (the 3-tap launchpad)

*Sacred Proof #3 starts here. The feed said "this looks alive"; Detail answers
"do I go?" and carries the only Buy affordance in the app (§3: no Buy on any
feed card). FDES-01, 2026-07-10.*

**1. PURPOSE** Give a person everything needed to commit in one screen-length:
what, where, when, who's hosting, what it costs — then one gold action.

**2. ENTRY POINTS** Feed card tap (§1) · map pin sheet (§2) · deep link /
shared card `zuka://g/<id>` · push. Zero-login: Detail renders fully without
an account (proof 2 extends here); identity enters only at the Get-ticket
write (§7).

**3. FLOW** Card tap → Detail renders (hero + facts + tiers) → person taps
**[Get ticket — UGX 25,000]** (or **[Count me in — Free]**) → §7 takes over.
Single-tier gatherings preselect the tier — the primary button IS the tier.
Multi-tier: TierRows select (1 tap), primary button reflects the selection.

**4. SCREEN INVENTORY** Detail (scroll) · tier selection inline (no separate
screen — a screen would spend a tap).

**5. COMPONENTS** StatusPill · PriceText · TierRow · ZukaButton ·
ProvenanceRibbon (Signal variant only) · ActionRow (§3 secondary actions:
Share · Save · Going · Follow).

**6. STRUCTURE (top→bottom)** Hero block (title, StatusPill live/soon/tonight,
venue + distance, start–end in local words: *"Tonight · 9 PM – late"*) →
organiser line (name + trust STATE in words when it exists — never a number,
never a placeholder score) → description (organiser text, read-more fold) →
**Tiers** (TierRow list or the single price) → sticky footer: primary
**[Get ticket — <PriceText>]** + the ActionRow. Signal items (§3) show
**Corroborate** here instead of any ticket affordance — a Signal sells nothing.

**7. STATES**
- *Default* · *Loading:* skeleton (hero + three ghost rows), <1.5s/4G.
- *Offline:* render from feed-cached fields + quiet ribbon; tiers need the
  network → tier area shows *"Connect to see tickets"*; Get-ticket disabled.
- *Sold out (all tiers):* primary swaps to **Notify/waitlist** posture (§3
  row) — backend seam, see Open Questions.
- *Ended/cancelled:* honest banner, actions collapse to Share.
- *Paid-gated (ADR-026 gates still open):* see §7.6 — tiers visible, price
  shown, primary disabled with *"Paid tickets open soon — free entry works
  now."* **Founder ruling logged (recommended: visible-but-gated, because
  hiding prices trains distrust; hiding is one config flip if counsel says
  otherwise).**
- *2GB/3G budget:* one image max (hero, low-res first, suppressed on
  low-data); everything else text. Target: interactive <2.5s on 3G from a
  warm feed.

**8. CONTENT / COPY** Facts before adjectives. *"Hosted by <name>"*, *"2.1 km
· Kabalagala"*. Never "Hurry", never "Only X left" unless X is a true
backend-derived count AND X ≤ 10 (then: *"8 tickets left"* — a fact, not a
push). Terminology: UI may say "ticket/event"; semantics stay Gathering.

**9. COLOUR LOGIC** Pills per the hard rule (coral only if live now). Primary
button gold always — buying is an action, not a state.

**10. UX RULES** No Buy on feed (pinned) — Detail is the only purchase
surface. One image budget. No comment thread this pass (§3 posture). Signal
detail never shows tiers.

**11. OPEN QUESTIONS (backend dependencies)**
- **Detail read RPC missing (API law 10):** rendering Detail today would
  compose `discovery_feed*` fields + a direct `gathering_tier` read (RLS
  public branch, S026). One `gathering_detail(p_gathering_id)` RPC returning
  gathering + venue + public tiers in one round-trip is the ask — one call,
  one screen, 3G-honest. **Blocks §6 build.**
- **Waitlist/notify:** §3 promises it for sold-out; no backend exists. Design
  degrades to Share until it does.

**12. CHANGELOG** *2026-07-10 (FDES-01):* created.

---

### §7 — Purchase & Pay (the 3-tap proof · MoMo via hosted checkout)

*The money moment. Grounded in the real rails: `initiate_ticket_purchase
(p_gathering_id, p_tier_id)` → `(ticket_id, ticket_ref, amount_ugx, tx_ref)`
→ Edge `initiate-flutterwave-payment` → **Flutterwave HOSTED checkout link**
(`mobilemoneyuganda,card`) → webhook → `confirm_ticket_payment` → the client
learns ISSUED by reading its own ticket (`ticket_select_own`). ZUKA never
touches card/MoMo credentials — the hosted page does (correct posture, keep).*

**1. THE AUTH MOMENT (decision).** Discovery is zero-login;
`initiate_ticket_purchase` is authenticated. **Decision: lazy account — the
soft-wall's write-moment, honoured exactly as §3 already promises.** Tapping
[Get ticket] without a session raises the **AccountSheet** (§5D's fields,
attendee copy) over the Detail screen — the gathering never leaves the
background, the tap is never lost. `register_person` (F003) provisions the
Person inline; sheet dismiss returns to a still-armed [Get ticket].
*Rejected:* sign-in-before-Detail (walls proof 2) and guest checkout (a
ticket must bind to a Person for check-in, transfer, DPPA rights — there is
no honest guest).
**Tap counts (stated, per the FDES-01 gate):**
- **Returning buyer (proof 3): 3 taps** — ① [Get ticket] on Detail →
  ② approve in Flutterwave checkout → ③ [See my ticket] on the confirmed
  screen. (Multi-tier adds the tier tap; single-tier is the pure proof.)
- **First-time buyer: 4 taps + one short form** — AccountSheet (form +
  ① [Create account]) → ② [Get ticket] re-tap is NOT required (the armed
  action fires on sheet success) → checkout approve → [See my ticket].
- **Free (once the backend path exists): 1 tap returning** — ① [Count me
  in] → issued → ticket.

**2. FLOW (paid)**
```
[Get ticket] → (no session? AccountSheet → register_person → resume)
→ initiate_ticket_purchase            ← PENDING ticket + tx_ref exists NOW
→ CheckoutHandoff screen              "You'll pay UGX 25,000 with Mobile
                                       Money or card, on Flutterwave."
→ [Continue to payment] opens the hosted link EXTERNALLY (system browser /
  custom tab — never an embedded ZUKA-skinned webview: the person must see
  Flutterwave's real URL; anti-phishing posture + smallest client)
→ person pays (MoMo push arrives from Flutterwave on this same phone —
  they may leave the browser to approve; both orders work)
→ return to app (redirect deep link AND simple foregrounding both land on:)
→ PendingMeter — poll own ticket every 4s (first 2 min) then 10s
→ status ISSUED → Confirmed moment (success green, NOT coral) →
  [See my ticket] → §8
```
The PENDING ticket is the anchor: if the app dies anywhere past initiate,
reopening finds it (§8 list) and resumes the PendingMeter — nothing is lost,
nothing double-fires (`initiate` is fresh-intent; resume never re-initiates).

**3. STATES & FAILURE SET (each with its copy — reuse the wrapper's
ZK-language, never parallel copy)**
- *ZK429 velocity:* wrapper copy (*"You're going a bit fast…"*), Detail
  stays; retry allowed after a beat.
- *Sold out between Detail and pay* (`check_violation` today): wrapper copy
  *"That's not something you can do right now."* — **honest but blunt; see
  Open Q: a distinct code would let us say "Sold out while you decided —
  join the waitlist."**
- *Offline / 10s timeout at initiate:* calm FormBanner (§5 grammar), tap
  preserved.
- *Checkout abandoned* (returned, still PENDING, no payment): PendingMeter
  offers [Try payment again] → re-opens the SAME hosted link (same tx_ref)
  and [Let it go] → honest release note (*"This hold expires on its own —
  you won't be charged."*).
- *TTL pressure:* PENDING holds expire at **30 min** (backend default). At
  T-5 min the PendingMeter says so, plainly: *"This hold expires in a few
  minutes. Paid already? We're still confirming — don't pay twice."* **No
  countdown clock.**
- *EXPIRED mid-payment (the R009-F2 case — money left the phone, sweep
  expired the hold):* the poll lands on EXPIRED. Screen says the truth:
  *"Your hold expired before we could confirm the payment. If money left
  your phone, it is NOT lost — we're reconciling it. Keep your MoMo SMS;
  we'll sort it from our side."* + a persistent SUPPORT ribbon on §8. Never
  "payment failed" (it may have succeeded), never silent. **Backend Open Q:
  TTL 30 min vs real MoMo confirm latency (~90 min worst) is a live founder
  ruling — design survives either, but longer TTL shrinks this state.**
- *Payment declined/failed at Flutterwave:* PendingMeter poll stays PENDING;
  the [I've paid — check now] poke + eventual TTL closes it; copy offers
  [Try payment again].

**4. WHAT §7 NEVER DOES** Render a price the server didn't return · retry
`initiate` automatically (fresh intent = fresh tap) · embed the checkout in
ZUKA chrome · show urgency theater · touch vendor tiers (S026 wrapper
rejects them; the client never even sees them, §6).

**5. COLOUR LOGIC** Gold for every action; **success green** for the
confirmed moment (a ticket is not a live state — coral stays reserved);
error red only on EXPIRED/declined.

**6. PAID-GATING POSTURE (until ADR-026's counsel + Vol 14 Ch 13 onboarding
clear):** paid tiers render with true prices, primary disabled, one honest
line: *"Paid tickets open soon — free entry works now."* Free path fully
live. **Founder ruling logged; recommended over hiding (§6.7).**

**7. OPEN QUESTIONS (backend/build dependencies — several BLOCK the build)**
- **FREE / RSVP PATH DOES NOT EXIST (blocker, launch-critical):**
  `initiate_ticket_purchase` hard-rejects zero-price tiers ("use comp/staff
  issuance") and `issue_ticket` is deprecated — yet the ADR-026-gated launch
  is free-first. Ask: `claim_free_ticket(p_gathering_id, p_tier_id)` —
  authenticated, rate-limited like initiate, capacity-checked, ISSUED
  immediately, emits the registered events. **Blocks M0.**
- **Opening the hosted link needs `url_launcher` — a NEW dependency → ADR
  required before the build session (pubspec is constitutionally bounded).**
- **Redirect return:** `FLW_CHECKOUT_REDIRECT_URL` must point at a ZUKA deep
  link (`zuka://payment-return?tx_ref=…`) + Android App Link config.
  Dependency; foreground-resume polling makes it non-fatal if late.
- **Ticket polling read:** today = a direct `ticket_select_own` table read —
  the second non-RPC read after `person_select_own`. Recommend a
  `my_tickets()` RPC (API law 10) serving both the poll and §8's list;
  sanction the direct read only as an interim.
- **Distinct sold-out error code** (ZK-class) so the wrapper can say
  waitlist-honest copy (API law 6).
- **TTL ruling:** founder decision, 30 → 60–90 min recommended (R009-F2).

**8. CHANGELOG** *2026-07-10 (FDES-01):* created — auth-moment decision
(lazy AccountSheet), hosted-checkout handoff grammar, full failure set incl.
EXPIRED-mid-payment honesty, paid-gating degrade, free-path gap surfaced.

---

### §8 — My Ticket · My Tickets (the QR is the product)

**1. PURPOSE** The thing they paid for: a QR that gets them through a gate on
a bad-network night, and the honest state of every ticket they hold.

**2. ENTRY POINTS** [See my ticket] after purchase · a "My tickets" affordance
in the City Pulse chrome (quiet, like "Hosting?"; badge only when a PENDING
or tonight-relevant ticket exists) · push (payment confirmed) · deep link.

**3. STRUCTURE** *List:* upcoming first (tonight pinned), each row = gathering
name, start, TicketStatusBanner state; PENDING rows resume the PendingMeter
on tap. *Ticket:* QRCard full-screen-ish, TicketStatusBanner, gathering
facts + the gathering's own live pill (coral iff live), [Directions] (map
seam), Share = the gift seam — **note only** (transfer engine unbuilt;
no give/refund/resell UI this pass).

**4. STATES**
- *ISSUED:* QRCard live token, brightness raised while visible.
- *PENDING:* no QR — PendingMeter resume (§7).
- *CHECKED_IN:* token is NULL (backend rotation) → success state, *"You're
  in. Enjoy the night."* — never a dead QR render.
- *EXPIRED:* error banner + the §7 reconcile copy + support ribbon.
- *OFFLINE (the state that matters — the gate has no signal):* QRCard renders
  the **cached** token + stale ribbon (*"Saved 3h ago"*). **Cache posture
  (ADR-021-consistent, stated explicitly):** the ticket display is cacheable
  — `check_in_ticket` (scanner side) is the NO-CACHE surface and the ONLY
  admission authority; a stale displayed token simply fails the live scan and
  the gate re-syncs. Residual risk (stale token shown after an off-device
  state change) → **logged for zuka-security review below.**
- *2GB/3G:* QR is locally generated from the token string — zero images, zero
  network to render.

**5. COPY** *"Show this at the gate."* · ticket_ref as the spoken fallback:
*"or give them this code: ZKA-…"* No screenshot scolding — token rotation is
the control, not user shame.

**6. COLOUR LOGIC** Banner per TicketStatusBanner. Coral only as the
gathering's live pill. QR always max-contrast on white — readability beats
brand (scanners at night).

**7. OPEN QUESTIONS** `my_tickets()` RPC (shared with §7) · offline-QR
stale-token window → zuka-security sign-off · QR local-generation package
(pure-Dart QR painter — likely a new dep → same ADR as `url_launcher`) ·
push on ISSUED (FCM wiring — M0 item, not this build).

**8. CHANGELOG** *2026-07-10 (FDES-01):* created.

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
| 2026-07-07 | ~~Person-id resolution after sign-in~~ **RESOLVED (F003)**: the client resolves its own `person.id` via a `person_select_own` lookup on session establish (`AuthRepository._resolvePersonId`), and `register_person` returns it directly at sign-up | §5 Create → Go Live | ~~backend~~ done |
| 2026-07-07 | ~~Person-record provisioning — 42501 if no `person` row~~ **RESOLVED (F003)**: self-serve `register_person` RPC provisions a linked Person at sign-up (§5D); the F002 dev seed is now a convenience, not a requirement | §5 whole flow | ~~founder + backend~~ done |
| 2026-07-07 | Venue list source for VenuePicker (no venue-creation UI in scope); behaviour when organiser's venue isn't listed | §5B Create form | backend |
| 2026-07-07 | Idempotency key (or reconcile/"my gatherings" view) for `create_gathering` — closes the submit-ambiguity gap on 3G timeouts | §5 create safety | backend |
