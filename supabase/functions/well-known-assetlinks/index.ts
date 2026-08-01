// Edge Function: well-known-assetlinks
// Session: F040 (universal-link-domain-association-zukaapp).
//
// ROLE: serves the Android Digital Asset Links file that makes the T3 magnet QR
// (https://zukaapp.com/g/<id>, ADR-037 §5) open ZUKA directly instead of the
// browser. Android fetches it at app-install time because the
// `autoVerify="true"` intent-filter in AndroidManifest.xml asks it to.
//
// ── DEPLOY CONTRACT (founder-side, NOT done by this session) ─────────────────
// Android fetches this at EXACTLY https://zukaapp.com/.well-known/assetlinks.json
// over https, following no redirects. Supabase serves it at
//   https://<project-ref>.supabase.co/functions/v1/well-known-assetlinks
// so a Cloudflare rule on zukaapp.com must REWRITE (not 301) that well-known
// path onto this function. A redirect fails verification silently.
//
// ── SECURITY POSTURE ─────────────────────────────────────────────────────────
// PUBLIC BY DESIGN: verify_jwt = false in config.toml. Android's verifier sends
//   no Authorization header, so a gated endpoint simply never verifies. The
//   document is public information by specification — it is the app's package
//   name and its certificate FINGERPRINT (a hash, not a key). Publishing it
//   grants nothing: an attacker cannot sign an APK from a fingerprint, and the
//   fingerprint is already readable from any installed copy of the app.
// NO DB, NO PII, NO WRITES: this handler reads one env secret and returns a
//   constant-shaped document. There is no query, no user input, and nothing to
//   inject — so the abuse ceiling is bandwidth, which the platform bounds. That
//   is the whole threat model; it needs no rate limit of its own.
// SECRET: ANDROID_CERT_SHA256_FINGERPRINTS is an EDGE SECRET, never the repo
//   and never the DB (SOUL.md §7). Absent → a labelled placeholder is served.

import {
  buildAssetLinks,
  resolveFingerprints,
  ZUKA_ANDROID_PACKAGE,
} from "./assetlinks.ts";

/** Comma/whitespace-separated SHA-256 cert fingerprints (debug, release, and
 *  the Play App Signing key — all three differ). Founder-supplied. */
const FINGERPRINT_SECRET = "ANDROID_CERT_SHA256_FINGERPRINTS";

Deno.serve((req: Request): Response => {
  if (req.method !== "GET" && req.method !== "HEAD") {
    return new Response("Method Not Allowed", {
      status: 405,
      headers: { "Allow": "GET, HEAD" },
    });
  }

  const { fingerprints, source, rejected } = resolveFingerprints(
    Deno.env.get(FINGERPRINT_SECRET),
  );

  if (rejected.length > 0) {
    // Count only — a fingerprint is not a secret, but there is no reason to
    // echo operator input into logs verbatim either.
    console.warn(
      `assetlinks: dropped ${rejected.length} malformed fingerprint value(s) from ${FINGERPRINT_SECRET}. ` +
        `If one of them was the RELEASE certificate, verification for ${ZUKA_ANDROID_PACKAGE} will fail.`,
    );
  }
  if (source === "placeholder") {
    console.warn(
      `assetlinks: serving PLACEHOLDER fingerprint — ${FINGERPRINT_SECRET} is unset or invalid. ` +
        `App Link verification for ${ZUKA_ANDROID_PACKAGE} WILL FAIL until the real value is set.`,
    );
  }

  const body = JSON.stringify(buildAssetLinks(fingerprints));

  return new Response(req.method === "HEAD" ? null : body, {
    status: 200,
    headers: {
      "Content-Type": "application/json",
      // The label the deploy engineer greps for. Never inside the JSON — the
      // document must stay strictly spec-shaped.
      "X-ZUKA-Assetlinks-Source": source,
      // ONLY a fully-valid file earns a cache. A placeholder must not be cached
      // (the moment the real fingerprint lands, a cached zero-fingerprint file
      // would keep verification failing for the whole TTL) and neither must a
      // PARTIAL one, where the dropped value may have been the release cert.
      "Cache-Control": source === "configured"
        ? "public, max-age=3600"
        : "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  });
});
