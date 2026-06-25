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
| City Pulse — Home Feed | DRAFTED | seed | §1 |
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

---

## Screens & Flows

### §1 — City Pulse (Home Feed)
*Seed example written by hand to show the format. The agent appends real
sections in this style as each backend capability lands.*

**1. PURPOSE**
Answer one question the instant the app opens: *what is alive in my city right
now that I'd enjoy?* This is the zero-friction-discovery proof made visible.

**2. ENTRY POINTS**
App launch (default screen) · tab bar "Home" · push notification ("a venue you
follow just went live") · deep link from a shared event.

**3. FLOW**
App opens → feed renders immediately with NO login prompt → person scrolls three
time-layers (Live Now / Starting Soon / Tonight) → taps a card → event detail.
Browsing requires zero account. Sign-up only triggers on first *action*
(RSVP/buy/save/follow/tune-in/check-in).

**4. SCREEN INVENTORY**
Home feed (scroll) · the heat-map toggle view (one tap from feed) · event detail
(separate section, future pass).

**5. COMPONENTS**
CityPulseStrip (top) · time-layer section headers (Live Now / Starting Soon /
Tonight) · EventCard (repeated) · StatusPill (within cards) · feed↔map toggle
control. All reference the Shared Component Library — do not redefine.

**6. STATES**
- *Default:* three populated time-layers.
- *Loading:* skeleton cards (never a spinner on blank) — target < 1.5s on 4G,
  < 3s on 3G.
- *Empty (filter too tight / quiet area):* never blank. Relax the tightest
  filter and show nearest activity → *"Nothing live in Ntinda right now.
  Kabalagala is 2km away and has 8 active spots."*
- *Offline:* render last-cached feed from storage with a quiet "showing your
  last view — reconnecting" ribbon. No blank screen, ever.
- *Low-data mode:* suppress heavy imagery, keep cards text-first.
- *First-time vs returning:* first-time feed is location/popularity-led;
  returning feed personalises after 3–5 check-ins (intelligence stays invisible).

**7. CONTENT / COPY**
Strip: *"47 events live in Kampala."* Section headers: *Live Now · Starting Soon
· Tonight.* Empty-state line as above. Card CTA implicit (tap card); no "Buy" on
the feed itself — keep the feed about discovery, not selling.

**8. COLOUR LOGIC**
Live cards carry the coral StatusPill (may pulse). Starting-soon → gold.
Tonight/scheduled → forest. Free entry → neutral pill. Background Midnight.
The strip's rising activity bars use gold→coral as energy climbs.

**9. UX RULES**
- The feed MUST render and be scrollable with no account (proof 2).
- The feed MUST render *something* offline from cache.
- No promoted/sponsored card may exceed 1 per 10 organic, and none may
  out-rank the organic top 3 by more than 2 positions (anti-drain).
- Colour-as-information is literal here — a coral card means live, nothing else.

**10. OPEN QUESTIONS**
- Backend dependency: does the live-status signal arrive via Supabase Realtime
  push, or poll? (Affects how "Live Now" updates without a manual refresh.)
- Heat-map view: full design deferred to its own pass once venue geo + crowd
  signals exist in the backend.

**11. CHANGELOG**
- *(seed)* Initial hand-written example to establish the section format.

---

## Bible Deviations Register
| Date | Bible rule | What we did instead | UX reason | Ying's call |
|------|-----------|---------------------|-----------|-------------|
| (none yet) | | | | |

---

## Open Questions & Backend Dependencies
| Date | Question / dependency | Blocks | Owner |
|------|----------------------|--------|-------|
| seed | Live-status: Realtime push vs poll | Live Now auto-update | backend |
| seed | Venue geo + crowd signals | Heat-map view design | backend |
