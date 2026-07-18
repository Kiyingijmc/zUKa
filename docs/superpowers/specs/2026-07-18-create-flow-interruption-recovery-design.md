# Create-Flow Interruption Recovery — Design Spec

**Date:** 2026-07-18
**Status:** APPROVED (founder, 2026-07-18) — spec + backlog rows; build rides the
orchestrator queue.
**Owner:** Founder (Ying) · brainstormed with Claude
**Authority:** subordinate to SOUL.md, ZukaBibleV4, `ZUKA_DESIGN_LIVING_DOC.md`
(§5/§5E/§7/§8), ADR-015/ADR-016/ADR-028. New dependency requires an ADR
(locked-stack rule).

---

## 1. Problem

If ZUKA is killed (crash, OS reclaim, accidental swipe-away) mid
gathering-creation, everything typed into the Go-Live form dies with the
process: `GoLiveController` is an in-memory Riverpod Notifier and no local
persistence exists in the app (pubspec has no storage package). Post-submit
state is safer — a created gathering survives server-side as DRAFT and F014's
"Your gatherings" can list it; `create_tier` is idempotent; §7's
PENDING-ticket anchor covers the attendee purchase path — but the resume
paths are not all wired, and the typed-form loss is total.

## 2. Ruling (founder, 2026-07-18)

**Keystroke-level protection for the create flow only; everything else stays
server-anchored.** Resume is **silent restore** (no prompt) with a visible
clear-form affordance. The draft covers **both** typing surfaces: §5B basics
(title, medium, venue, starts, ends, type) **and** unsubmitted §5E tier rows
(name · price · capacity).

## 3. The coherence rule

> Submitted state lives on the server and is found through its own surface
> (Your gatherings / Tickets). Unsubmitted keystrokes live in exactly one
> local draft slot. Every flow has one obvious resume door and zero recovery
> prompts.

## 4. Part A — the local draft (new build)

- **Storage:** one JSON blob in `shared_preferences` under key
  `golive_draft_v1`: every §5B field value + unsubmitted §5E tier rows +
  `saved_at` (ISO-8601). Single slot — one gathering is created at a time;
  a second creation path is reached only via create-success (slot cleared)
  or Start fresh (slot cleared). Expected size < 2 KB.
- **Write path:** `GoLiveController` serializes on every state change,
  debounced ~500 ms; fire-and-forget (a failed write never blocks typing or
  surfaces an error — the draft is best-effort insurance, not a ledger).
- **Restore path:** on Host open with an authenticated session, hydrate the
  controller from the blob before first paint — the form renders exactly as
  left. No prompt, no banner (founder ruling a).
- **Clear paths:** (1) `create_gathering` success ⇒ delete the blob (tiers
  from then on are server-side; idempotent `create_tier` makes re-submits
  safe); (2) a quiet **"Start fresh"** text affordance, visible only when a
  restored draft is present, wipes blob + resets the form with a one-beat
  inline **Undo** (§4's removal grammar: "Removed." + [Undo]).
- **Staleness:** handled by validation, not expiry — a restored draft with a
  past `starts` value fails the existing "starts" field validation and is
  corrected in place. No timers, no expiry rules.
- **Scope boundaries (explicit):** device-local and per-device by design
  (stated in UX copy if ever surfaced, never apologized for). Draft is NOT
  synced, NOT backed up, NOT multi-slot. Sign-in state doesn't gate the
  *write* (typing before auth is preserved through the §5A gate), but
  restore renders only where the form renders.
- **Dependency:** `shared_preferences` is a NEW dependency ⇒ ADR required
  before build (locked-stack rule). It is the boring standard; candidate to
  fold into the existing ADR-030 client-dependency pile ruling.
- **DPPA note:** the blob holds gathering facts the organiser typed (no
  Person data beyond that). Named here so counsel review sees it; cleared on
  create; `pm clear`/uninstall removes it.

## 5. Part B — server-anchored resume wiring (mostly built; wire the gaps)

| Interruption | Anchor (exists?) | Resume door | Gap to build |
|---|---|---|---|
| Killed while typing (pre-create) | local draft (Part A) | Host tab — form restored silently | Part A build |
| Killed after create, before go-live | DRAFT gathering (server) ✅ | Your gatherings (F014, BUILT) lists the DRAFT row | **Wire DRAFT row tap → §5C Ready** (Go Live now / Publish only), tiers editable via idempotent `create_tier` |
| Killed after go-live | LIVE gathering (server) ✅ | Your gatherings LIVE row = control surface (F014 behavior) | none |
| Attendee killed mid-purchase | PENDING ticket (§7 anchor, spec REVIEWED) ✅ | Tickets list → PendingMeter resume | none here (rides the §7/§8 build) |
| Killed mid sign-up | `register_person` idempotent (F003) ✅ | re-submit is safe | none |
| Enrichment (description/poster) offline | A-08 designed save-on-phone/post-later | A-08 build | none here |

## 6. Design-system integration

Living-doc amendments (zuka-designer path, spec-only):
- **§5.8 states:** add `RESTORED` — the create form rendering from a local
  draft; visually identical to normal editing except the Start fresh
  affordance is present.
- **§5E:** note that unsubmitted tier rows participate in the draft and
  restore with the form.
- **§5C:** note the Your-gatherings DRAFT-row resume entry point.

## 7. Non-goals (YAGNI, explicit)

- No multi-draft management, no draft list UI, no cross-device sync.
- No recovery prompts/dialogs anywhere.
- No server-side eager drafts (chatty on 3G, junk DRAFT rows, fails
  offline — rejected in brainstorm).
- No local persistence for any other form (vendor console, sign-in, search)
  — server anchors + idempotent RPCs cover them.

## 8. Backlog rows (added with this spec)

- `shared-preferences-draft-adr` (? · founder) — ADR ruling for
  `shared_preferences` (standalone or folded into ADR-030 pile).
- `golive-draft-persistence` (F · needs the ADR) — Part A build.
- `draft-resume-wiring-5c` (F) — Your-gatherings DRAFT row → §5C Ready
  resume (small, no new dep, independent of Part A).

## 9. Success criteria

- Kill the app mid-typing (basics or tier rows) → reopen → Host shows the
  form exactly as left; Start fresh + Undo work; create clears the slot.
- Kill after create → Your gatherings shows the DRAFT → tap resumes §5C →
  Go Live works; no duplicate gathering, no duplicate tiers.
- 60-second proof untouched: zero new prompts, zero new taps on the happy
  path (draft machinery is invisible when nothing was interrupted).
