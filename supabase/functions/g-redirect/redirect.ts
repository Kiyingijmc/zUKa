// g-redirect · pure decision layer (no Deno.env, no network, no Deno.serve).
// Session: F040 (universal-link-domain-association-zukaapp).
//
// This is the page a NON-APP scanner lands on. The T3 magnet QR (ADR-037 §5)
// encodes https://zukaapp.com/g/<id> precisely so that any camera resolves it;
// if ZUKA is installed and the App Link verified, Android intercepts and this
// function is never reached. Everyone else arrives here, and the ONE rule is:
// no dead ends. Whatever the browser, the visitor leaves with a next step.
//
// It grants nothing (ADR-037 §5): the magnet is a funnel, never a credential.
// This handler does not read the database, does not confirm the gathering
// exists, and returns the same page for a real id and an invented one — which
// also means it cannot be used to enumerate which gatherings exist.

export const ZUKA_ANDROID_PACKAGE = "africa.zuka.zuka";
export const PLAY_STORE_URL =
  `https://play.google.com/store/apps/details?id=${ZUKA_ANDROID_PACKAGE}`;

/** Same allow-list as the Flutter side (lib/app/deep_links.dart) — the two
 *  halves of one contract must agree on what an id may look like. */
const GATHERING_ID_PATTERN = /^[A-Za-z0-9_-]{1,128}$/;

/** The route prefixes this function is reachable under, as LITERAL segment
 *  lists. Matched from the left, longest first, and the id must be the one
 *  segment straight after the prefix.
 *
 *  These are matched exactly rather than scanned for, because a scan cannot
 *  tell a plumbing segment from an id that happens to spell one: the earlier
 *  "find the last known keyword" version read `/g/g` as anchor-then-anchor and
 *  refused a gathering literally named `g`, which the Flutter mapper
 *  (lib/app/deep_links.dart) accepts — the two halves of one contract
 *  disagreeing (RF040-B). An exact prefix match has no such blind spot, and is
 *  strictly tighter: `/foo/g/<id>` is now refused here as well as there. */
const ROUTE_PREFIXES: readonly (readonly string[])[] = [
  ["functions", "v1", "g-redirect"],
  ["g-redirect"],
  ["g"],
];

/** UA substrings for crawlers and chat-app link unfurlers. They must get the
 *  HTML page, not a store redirect: a WhatsApp or Twitter preview of a shared
 *  magnet should show what the link IS, and a bot bounced to Play Store
 *  produces a useless card. */
const BOT_MARKERS = [
  "bot",
  "crawler",
  "spider",
  "facebookexternalhit",
  "whatsapp",
  "telegram",
  "slackbot",
  "preview",
  "curl",
  "wget",
];

export type Audience = "android" | "bot" | "other";

/**
 * Pulls the gathering id out of the request URL, or `null` if there isn't a
 * valid one.
 *
 * Tolerates every path shape this function is reachable under, because they
 * differ by deploy stage and getting it wrong is invisible until someone scans
 * a poster:
 *   · `/functions/v1/g-redirect/<id>`  — direct Supabase URL (local + staging)
 *   · `/g-redirect/<id>`               — function-name root, if the platform
 *                                        prefix is stripped by the edge
 *   · `/g/<id>`                        — after the Cloudflare rewrite (prod)
 *   · `?g=<id>`                        — explicit override, wins over the path
 *
 * Anything else is refused. A gathering id is allowed to spell a plumbing word
 * (`/g/g` resolves to the gathering `g`) — see [ROUTE_PREFIXES].
 */
export function extractGatheringId(url: URL): string | null {
  const fromQuery = url.searchParams.get("g");
  if (fromQuery !== null) return validGatheringId(fromQuery);

  const segments = url.pathname.split("/").filter((s) => s.length > 0);

  // The id is the ONE segment straight after a known route prefix, and it must
  // be the last. Taking the last segment unconditionally would read
  // `/g/<id>/vendors` as the gathering "vendors" — a URL the Flutter side
  // refuses outright, so the two halves of the contract would disagree and this
  // page would offer a hand-off into a gathering that does not exist.
  for (const prefix of ROUTE_PREFIXES) {
    if (segments.length !== prefix.length + 1) continue;
    if (!prefix.every((segment, i) => segments[i] === segment)) continue;
    return validGatheringId(decodeSegment(segments[prefix.length]));
  }
  return null;
}

function decodeSegment(segment: string): string {
  try {
    return decodeURIComponent(segment);
  } catch (_) {
    return segment; // a malformed escape is just an invalid id
  }
}

function validGatheringId(candidate: string): string | null {
  const id = candidate.trim();
  return GATHERING_ID_PATTERN.test(id) ? id : null;
}

export function classifyAudience(userAgent: string | null | undefined): Audience {
  const ua = (userAgent ?? "").toLowerCase();
  if (ua.length === 0) return "other";
  if (BOT_MARKERS.some((marker) => ua.includes(marker))) return "bot";
  // Checked AFTER the bot markers on purpose: Googlebot's mobile UA contains
  // "Android", and bouncing a crawler to the Play Store is the wrong answer.
  if (ua.includes("android")) return "android";
  return "other";
}

export interface RedirectDecision {
  status: number;
  /** Set only for a 3xx. */
  location?: string;
  /** Set only for a 2xx/4xx HTML response. */
  body?: string;
  contentType: string;
  /** Short machine-readable note for logs and tests. */
  reason: string;
}

/**
 * The whole routing decision, as a pure function of (url, user-agent).
 *
 * · **Android** → 302 to the Play Store listing. Reaching this handler at all
 *   means the App Link did not resolve to an installed, verified ZUKA, so the
 *   honest next step is the install.
 * · **Bot / unfurler** → 200 HTML, so a shared link previews as itself.
 * · **Anything else** (desktop, iOS, an unknown browser) → 200 HTML offering
 *   both doors. iOS gets no store link because there is no iOS build yet
 *   (out of scope this session) — it is told so rather than sent nowhere.
 * · **No valid id** → 404 HTML that still carries the install link. A 404 with
 *   an exit is not a dead end; a bare 404 is.
 */
export function resolveRedirect(
  url: URL,
  userAgent: string | null | undefined,
): RedirectDecision {
  const gatheringId = extractGatheringId(url);
  const audience = classifyAudience(userAgent);

  if (gatheringId === null) {
    return {
      status: 404,
      body: renderLandingPage(null),
      contentType: "text/html; charset=utf-8",
      reason: "invalid-or-missing-gathering-id",
    };
  }

  if (audience === "android") {
    return {
      status: 302,
      location: PLAY_STORE_URL,
      contentType: "text/html; charset=utf-8",
      reason: "android-no-app-installed",
    };
  }

  return {
    status: 200,
    body: renderLandingPage(gatheringId),
    contentType: "text/html; charset=utf-8",
    reason: audience === "bot" ? "bot-preview" : "generic-fallback",
  };
}

/** Belt-and-braces: ids are already charset-restricted, but the page is HTML
 *  and an unescaped interpolation is how that stops being true one refactor
 *  from now. */
export function escapeHtml(value: string): string {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

/**
 * The fallback page. Single file, inline CSS, no webfont, no image, no script —
 * Africa-first: this renders on a 2GB Android over 3G in one round trip, and it
 * is the first thing many people will ever see of ZUKA.
 */
export function renderLandingPage(gatheringId: string | null): string {
  // Labelled conditionally on purpose. This page is served to iPhones and
  // desktops too, where `zuka://` opens nothing; an unqualified "Open in ZUKA"
  // would be the dead end this file exists to prevent. Saying "already have
  // ZUKA?" makes a no-op tap an answered question rather than a broken button.
  const openInApp = gatheringId === null ? "" : `
      <a class="primary" href="zuka://g/${escapeHtml(gatheringId)}">Already have ZUKA? Open it</a>`;
  const headline = gatheringId === null
    ? "This link isn&rsquo;t one we recognise."
    : "Someone pointed you at a gathering.";

  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ZUKA — the city just came alive</title>
<meta name="description" content="ZUKA — the city just came alive. Discover and join what is happening in Kampala.">
<style>
  :root { color-scheme: dark; }
  body { margin: 0; min-height: 100vh; display: flex; align-items: center;
         justify-content: center; background: #0B0B0F; color: #F5F5F7;
         font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
         line-height: 1.5; padding: 24px; box-sizing: border-box; }
  main { max-width: 26rem; text-align: center; }
  h1 { font-size: 1.5rem; margin: 0 0 0.5rem; letter-spacing: -0.02em; }
  p { margin: 0 0 1.5rem; color: #A1A1AA; }
  a { display: block; padding: 0.9rem 1.25rem; margin: 0.5rem 0;
      border-radius: 999px; text-decoration: none; font-weight: 600; }
  a.primary { background: #F5F5F7; color: #0B0B0F; }
  a.secondary { border: 1px solid #2A2A32; color: #F5F5F7; }
  small { display: block; margin-top: 1.5rem; color: #6B6B76; font-size: 0.8125rem; }
</style>
</head>
<body>
<main>
  <h1>${headline}</h1>
  <p>ZUKA is where Kampala&rsquo;s live energy becomes visible and joinable.</p>${openInApp}
  <a class="secondary" href="${PLAY_STORE_URL}">Get ZUKA on Google Play</a>
  <small>On iPhone? The ZUKA iOS app isn&rsquo;t out yet &mdash; open this link on Android for now.</small>
</main>
</body>
</html>
`;
}
