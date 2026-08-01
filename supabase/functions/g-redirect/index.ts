// Edge Function: g-redirect
// Session: F040 (universal-link-domain-association-zukaapp).
//
// ROLE: the landing for a NON-APP scanner of the T3 magnet QR (ADR-037 §5).
// When ZUKA is installed and the App Link is verified, Android opens the app and
// this function is never reached — so every request here is, by definition, a
// visitor who cannot yet open the link natively. The rule is: no dead ends.
//
// ── DEPLOY CONTRACT (founder-side, NOT done by this session) ─────────────────
// Supabase serves this at
//   https://<project-ref>.supabase.co/functions/v1/g-redirect
// A Cloudflare rule on zukaapp.com must route /g/* here, preserving the path so
// the id survives (the handler also accepts ?g=<id>). The AndroidManifest's
// `pathPrefix="/g"` and this route are the same surface — change one, change both.
//
// ── SECURITY POSTURE ─────────────────────────────────────────────────────────
// PUBLIC BY DESIGN: verify_jwt = false in config.toml. A stranger's phone camera
//   presents no Supabase JWT; a gated endpoint would be a guaranteed dead end.
// NO DB READ, DELIBERATELY: the handler never checks whether the gathering
//   exists. That is not laziness — an existence check would turn this public,
//   unauthenticated URL into a gathering ENUMERATION oracle (differing responses
//   for real vs invented ids). Identical output either way; the app, behind its
//   own RLS-governed read, is what resolves the id.
// UNTRUSTED INPUT: the id comes from a URL a stranger controls. It is
//   allow-listed to [A-Za-z0-9_-]{1,128} (the same rule as lib/app/deep_links.dart)
//   and HTML-escaped before it reaches the page.
// ABUSE CEILING: no database, no secrets, no writes, constant-size response —
//   the only cost of a flood is bandwidth. No function-level rate limit is
//   warranted here, and a tight per-IP one would misfire badly: Kampala 3G sits
//   behind carrier-grade NAT, so a whole venue shares one address.
//   BUT NOTE, and this is founder-side ops, not code: Edge invocation
//   concurrency is a PROJECT-WIDE resource shared with initiate-flutterwave-
//   payment, send-sms and send-fcm. A flood on this unauthenticated endpoint
//   can starve the money and OTP paths. The Cloudflare rule below should carry
//   a GENEROUS rate limit — and the raw <project-ref>.supabase.co origin is
//   reachable WITHOUT passing through Cloudflare at all, so a project-level
//   invocation budget alert is the real backstop.

import { resolveRedirect } from "./redirect.ts";

Deno.serve((req: Request): Response => {
  if (req.method !== "GET" && req.method !== "HEAD") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { "Allow": "GET, HEAD" },
    });
  }

  const decision = resolveRedirect(
    new URL(req.url),
    req.headers.get("user-agent"),
  );

  const headers: Record<string, string> = {
    "Content-Type": decision.contentType,
    // The response VARIES BY USER-AGENT, and Cloudflare and Ugandan carrier
    // proxies both cache. Without this, one crafted request can pin the
    // Android-only 302 onto a poster's URL for every later scanner — the whole
    // funnel sabotaged for a TTL. The 302 branch is additionally never stored:
    // a cached redirect is the expensive half to get wrong.
    "Vary": "User-Agent",
    "Cache-Control": decision.location !== undefined
      ? "no-store"
      // Short even for the page: the store target and the copy will change well
      // before a long TTL expires on a carrier proxy.
      : "public, max-age=300",
    "X-ZUKA-Redirect-Reason": decision.reason,
    // The page is script-free and cookie-free, so these buy little today — but
    // zukaapp.com is the origin ZUKA will share with everything it later puts
    // on the web, and a framable, sniffable public page is a bad habit to set.
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "Content-Security-Policy":
      "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'",
  };
  if (decision.location !== undefined) headers["Location"] = decision.location;

  return new Response(
    req.method === "HEAD" ? null : (decision.body ?? null),
    { status: decision.status, headers },
  );
});
