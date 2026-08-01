// well-known-assetlinks · shape tests (Deno). Run: deno test supabase/functions/well-known-assetlinks/
// Hard-fail asserts. The traps these pin, each of which fails SILENTLY in
// production (Android reports nothing — the link just opens the browser):
//   · top level must be an ARRAY, not an object;
//   · package_name must match android/app/build.gradle.kts;
//   · a malformed fingerprint in the array invalidates the WHOLE document;
//   · the placeholder must still be schema-valid, and must be labelled.
import { assert, assertEquals, assertNotEquals } from "jsr:@std/assert@1";
import {
  buildAssetLinks,
  HANDLE_ALL_URLS,
  PLACEHOLDER_FINGERPRINT,
  resolveFingerprints,
  ZUKA_ANDROID_PACKAGE,
} from "./assetlinks.ts";

const REAL = "AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:" +
  "AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89";
const REAL_2 = "11:22:33:44:55:66:77:88:99:00:AA:BB:CC:DD:EE:FF:" +
  "11:22:33:44:55:66:77:88:99:00:AA:BB:CC:DD:EE:FF";

// ── document shape (the Digital Asset Links v1 contract) ────────────────────
Deno.test("assetlinks is a top-level ARRAY of statements, not an object", () => {
  const doc = buildAssetLinks([REAL]);
  assert(Array.isArray(doc), "Android rejects an object at the top level");
  assertEquals(doc.length, 1);
});

Deno.test("the statement carries the handle_all_urls relation and the android_app target", () => {
  const [statement] = buildAssetLinks([REAL]);
  assertEquals(statement.relation, [HANDLE_ALL_URLS]);
  assertEquals(statement.relation[0], "delegate_permission/common.handle_all_urls");
  assertEquals(statement.target.namespace, "android_app");
});

Deno.test("package_name is the real applicationId (android/app/build.gradle.kts)", () => {
  const [statement] = buildAssetLinks([REAL]);
  assertEquals(statement.target.package_name, "africa.zuka.zuka");
  assertEquals(statement.target.package_name, ZUKA_ANDROID_PACKAGE);
});

Deno.test("serialising and re-parsing yields the same document (valid JSON, no cycles)", () => {
  const doc = buildAssetLinks([REAL, REAL_2]);
  assertEquals(JSON.parse(JSON.stringify(doc)), doc);
  assertEquals(doc[0].target.sha256_cert_fingerprints, [REAL, REAL_2]);
});

Deno.test("the document carries ONLY the spec's keys (no ZUKA marker fields)", () => {
  const [statement] = buildAssetLinks([REAL]);
  assertEquals(Object.keys(statement).sort(), ["relation", "target"]);
  assertEquals(
    Object.keys(statement.target).sort(),
    ["namespace", "package_name", "sha256_cert_fingerprints"],
  );
});

// ── fingerprint resolution (the secret boundary) ────────────────────────────
Deno.test("an unset secret falls back to the labelled placeholder, still schema-valid", () => {
  for (const raw of [undefined, null, "", "   "]) {
    const r = resolveFingerprints(raw);
    assertEquals(r.source, "placeholder");
    assertEquals(r.fingerprints, [PLACEHOLDER_FINGERPRINT]);
    // Schema-valid means the placeholder is a real 32-byte colon-hex string,
    // not a human note like "TODO" that would break the whole file.
    assertEquals(PLACEHOLDER_FINGERPRINT.split(":").length, 32);
  }
});

Deno.test("a configured fingerprint is used and reported as configured", () => {
  const r = resolveFingerprints(REAL);
  assertEquals(r.source, "configured");
  assertEquals(r.fingerprints, [REAL]);
  assertNotEquals(r.fingerprints[0], PLACEHOLDER_FINGERPRINT);
});

Deno.test("several fingerprints — comma or whitespace separated (debug + release + Play key)", () => {
  assertEquals(resolveFingerprints(`${REAL},${REAL_2}`).fingerprints, [REAL, REAL_2]);
  assertEquals(resolveFingerprints(`${REAL} ${REAL_2}`).fingerprints, [REAL, REAL_2]);
  assertEquals(resolveFingerprints(`${REAL}, \n ${REAL_2}`).fingerprints, [REAL, REAL_2]);
});

Deno.test("lowercase keytool output is upcased, not rejected", () => {
  const r = resolveFingerprints(REAL.toLowerCase());
  assertEquals(r.source, "configured");
  assertEquals(r.fingerprints, [REAL]);
});

Deno.test("a malformed value is DROPPED, never served — one bad entry invalidates the file", () => {
  for (
    const bad of [
      "not-a-fingerprint",
      "AB:CD", // too short
      REAL.replace(/:/g, ""), // colons stripped
      `${REAL}:00`, // 33 bytes
      "GG:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89:" +
      "AB:CD:EF:01:23:45:67:89:AB:CD:EF:01:23:45:67:89", // non-hex
    ]
  ) {
    const r = resolveFingerprints(bad);
    assertEquals(r.source, "placeholder", `expected ${bad} to be rejected`);
    assertEquals(r.rejected, [bad.toUpperCase()]);
  }
});

Deno.test("a good value alongside a bad one keeps the good one and reports PARTIAL", () => {
  // Not "configured": the dropped value may have been the RELEASE certificate,
  // and the handler must refuse to cache a file that might be half of one.
  const r = resolveFingerprints(`${REAL},nonsense`);
  assertEquals(r.source, "partial");
  assertEquals(r.fingerprints, [REAL]);
  assertEquals(r.rejected, ["NONSENSE"]);
});

Deno.test("only an entirely clean secret earns the 'configured' label", () => {
  assertEquals(resolveFingerprints(`${REAL},${REAL_2}`).source, "configured");
  assertEquals(resolveFingerprints(`${REAL},${REAL_2},junk`).source, "partial");
});
