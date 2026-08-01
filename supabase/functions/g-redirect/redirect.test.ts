// g-redirect · decision tests (Deno). Run: deno test supabase/functions/g-redirect/
// Hard-fail asserts. The traps these pin:
//   · a dead end for ANY user agent (the one rule this function has);
//   · the id lost by a path shape that differs between local and prod;
//   · Googlebot's Android-flavoured UA bouncing crawlers to the Play Store;
//   · an unescaped id reaching the HTML;
//   · the response differing for a real vs invented id (enumeration oracle).
import { assert, assertEquals, assertStringIncludes } from "jsr:@std/assert@1";
import {
  classifyAudience,
  extractGatheringId,
  PLAY_STORE_URL,
  renderLandingPage,
  resolveRedirect,
  ZUKA_ANDROID_PACKAGE,
} from "./redirect.ts";

const ID = "ZKA_GATH_abc-123";
const UA_ANDROID_CHROME =
  "Mozilla/5.0 (Linux; Android 13; SM-A125F) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36";
const UA_IPHONE =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1";
const UA_DESKTOP =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36";
const UA_GOOGLEBOT =
  "Mozilla/5.0 (Linux; Android 6.0.1; Nexus 5X Build/MMB29P) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)";

const prodUrl = (id: string) => new URL(`https://zukaapp.com/g/${id}`);

// ── id extraction across every path shape this is reachable under ───────────
Deno.test("id survives the prod path (/g/<id>) and the direct Supabase path", () => {
  assertEquals(extractGatheringId(prodUrl(ID)), ID);
  assertEquals(
    extractGatheringId(new URL(`https://ref.supabase.co/functions/v1/g-redirect/${ID}`)),
    ID,
  );
});

Deno.test("the ?g= override wins over the path", () => {
  assertEquals(
    extractGatheringId(new URL(`https://ref.supabase.co/functions/v1/g-redirect?g=${ID}`)),
    ID,
  );
  assertEquals(extractGatheringId(new URL(`https://zukaapp.com/g/other?g=${ID}`)), ID);
});

Deno.test("a percent-encoded id is decoded", () => {
  // Every character of a legal id is URL-unreserved, so encodeURIComponent(ID)
  // returns ID unchanged and would assert nothing. Encode a character by hand.
  assertEquals(extractGatheringId(prodUrl("ZK%41_GATH_abc-123")), "ZKA_GATH_abc-123");
});

Deno.test("a CHILD path is refused, not read as a gathering named 'vendors'", () => {
  // The Flutter mapper refuses /g/<id>/vendors outright (an authenticated
  // vendor mode). Taking the LAST segment here would have this page offer
  // `zuka://g/vendors` — the two halves of one contract disagreeing.
  assertEquals(extractGatheringId(new URL(`https://zukaapp.com/g/${ID}/vendors`)), null);
  assertEquals(extractGatheringId(new URL(`https://zukaapp.com/g/${ID}/booths/x`)), null);
  assertEquals(
    extractGatheringId(new URL(`https://ref.supabase.co/functions/v1/g-redirect/${ID}/vendors`)),
    null,
  );
});

Deno.test("a path with no route anchor is refused", () => {
  assertEquals(extractGatheringId(new URL(`https://zukaapp.com/${ID}`)), null);
  assertEquals(extractGatheringId(new URL("https://zukaapp.com/")), null);
  // Tighter than a keyword scan: `g` here is not a route prefix, it is a stray
  // segment, so this is refused exactly as the Flutter mapper refuses it.
  assertEquals(extractGatheringId(new URL(`https://zukaapp.com/foo/g/${ID}`)), null);
  assertEquals(extractGatheringId(new URL(`https://zukaapp.com/v1/${ID}`)), null);
});

Deno.test("an id that SPELLS a routing keyword still resolves (RF040-B)", () => {
  // The Flutter mapper does a fixed "two segments, first is g" check, so it
  // accepts /g/g. A scan for the last known keyword did not — it read the id
  // as a second anchor and 404'd. The two halves must agree on every id the
  // charset allows, not just the ones that look like GUIDs.
  for (const keyword of ["g", "v1", "functions", "g-redirect"]) {
    assertEquals(
      extractGatheringId(new URL(`https://zukaapp.com/g/${keyword}`)),
      keyword,
      `/g/${keyword} must resolve to the gathering "${keyword}"`,
    );
    assertEquals(
      extractGatheringId(new URL(`https://ref.supabase.co/functions/v1/g-redirect/${keyword}`)),
      keyword,
      `the direct Supabase path must resolve the gathering "${keyword}" too`,
    );
  }
});

Deno.test("a bare route with no id yields null (never a plumbing segment)", () => {
  assertEquals(extractGatheringId(new URL("https://zukaapp.com/g")), null);
  assertEquals(extractGatheringId(new URL("https://zukaapp.com/g/")), null);
  assertEquals(
    extractGatheringId(new URL("https://ref.supabase.co/functions/v1/g-redirect")),
    null,
  );
});

Deno.test("an id outside the allow-list is rejected (path/HTML injection)", () => {
  for (
    const bad of [
      "a b",
      "<script>",
      "../../etc/passwd",
      "id?x=1",
      "a".repeat(129),
      "",
    ]
  ) {
    assertEquals(
      extractGatheringId(new URL(`https://zukaapp.com/g/x?g=${encodeURIComponent(bad)}`)),
      null,
      `expected ${JSON.stringify(bad)} to be rejected`,
    );
  }
});

// ── audience classification ─────────────────────────────────────────────────
Deno.test("Android Chrome is android; iPhone and desktop are not", () => {
  assertEquals(classifyAudience(UA_ANDROID_CHROME), "android");
  assertEquals(classifyAudience(UA_IPHONE), "other");
  assertEquals(classifyAudience(UA_DESKTOP), "other");
});

Deno.test("Googlebot's Android UA classifies as bot, NOT android", () => {
  assertEquals(classifyAudience(UA_GOOGLEBOT), "bot");
});

Deno.test("chat-app unfurlers classify as bot", () => {
  assertEquals(classifyAudience("WhatsApp/2.23.20.0 A"), "bot");
  assertEquals(classifyAudience("facebookexternalhit/1.1"), "bot");
  assertEquals(classifyAudience("Twitterbot/1.0"), "bot");
});

Deno.test("a missing or empty user-agent classifies as other", () => {
  assertEquals(classifyAudience(null), "other");
  assertEquals(classifyAudience(undefined), "other");
  assertEquals(classifyAudience(""), "other");
});

// ── the decision (DoD (i) and (ii)) ─────────────────────────────────────────
Deno.test("(i) Android without the app → 302 to the Play Store listing", () => {
  const d = resolveRedirect(prodUrl(ID), UA_ANDROID_CHROME);
  assertEquals(d.status, 302);
  assertEquals(d.location, PLAY_STORE_URL);
  assertStringIncludes(d.location!, ZUKA_ANDROID_PACKAGE);
});

Deno.test("(ii) unknown / generic UA → 200 page with BOTH doors — never a dead end", () => {
  for (const ua of [UA_IPHONE, UA_DESKTOP, null, "", "Some Unknown Browser/1.0"]) {
    const d = resolveRedirect(prodUrl(ID), ua);
    assertEquals(d.status, 200, `dead end for UA ${JSON.stringify(ua)}`);
    assert(d.body !== undefined && d.body.length > 0);
    assertStringIncludes(d.body!, `zuka://g/${ID}`);
    assertStringIncludes(d.body!, PLAY_STORE_URL);
  }
});

Deno.test("a bot gets the page, not the store bounce (link previews render)", () => {
  const d = resolveRedirect(prodUrl(ID), UA_GOOGLEBOT);
  assertEquals(d.status, 200);
  assertEquals(d.reason, "bot-preview");
});

Deno.test("the app hand-off is labelled conditionally — no unqualified dead button", () => {
  // Served to iPhones and desktops too, where zuka:// opens nothing.
  const html = renderLandingPage(ID);
  assertStringIncludes(html, "Already have ZUKA?");
});

Deno.test("no valid id → 404 that STILL carries the install link", () => {
  const d = resolveRedirect(new URL("https://zukaapp.com/g/"), UA_DESKTOP);
  assertEquals(d.status, 404);
  assertEquals(d.reason, "invalid-or-missing-gathering-id");
  assertStringIncludes(d.body!, PLAY_STORE_URL);
  // …and no app hand-off, because there is no id to hand off.
  assert(!d.body!.includes("zuka://g/"));
});

Deno.test("a real-looking id and an invented one produce identical responses (no enumeration oracle)", () => {
  const real = resolveRedirect(prodUrl("ZKA_GATH_realish"), UA_DESKTOP);
  const fake = resolveRedirect(prodUrl("ZKA_GATH_invented"), UA_DESKTOP);
  assertEquals(real.status, fake.status);
  assertEquals(real.reason, fake.reason);
  assertEquals(
    real.body!.replace("ZKA_GATH_realish", "X"),
    fake.body!.replace("ZKA_GATH_invented", "X"),
  );
});

// ── the page itself ─────────────────────────────────────────────────────────
Deno.test("the page escapes the id it interpolates", () => {
  const html = renderLandingPage('a"><script>alert(1)</script>');
  assert(!html.includes("<script>alert(1)</script>"));
  assertStringIncludes(html, "&lt;script&gt;");
});

Deno.test("the page is self-contained — no external script, no webfont, no image", () => {
  const html = renderLandingPage(ID);
  assert(!html.includes("<script"), "no script: Africa-first, one round trip");
  assert(!html.includes("<img"));
  assert(!html.includes("fonts.googleapis"));
  assertStringIncludes(html, "<!DOCTYPE html>");
  assertStringIncludes(html, 'name="viewport"');
});

Deno.test("the page names the iOS gap rather than silently offering nothing", () => {
  assertStringIncludes(renderLandingPage(ID), "iOS app isn");
});
