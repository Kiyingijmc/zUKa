// send-sms · caller-auth (jwtRole) unit tests
// Session: S033 (refund-queued-buyer-sms-notification).
//
// GO-LIVE GATE — NOT run in this environment (Deno is not installed here). Run at
// deploy time:  deno test supabase/functions/send-sms/
//
// WHAT THIS PROVES: the belt-and-suspenders caller-auth check (index.ts:
// `jwtRole(req.headers.get("Authorization")) !== "service_role"` → 403). Only a
// service_role bearer may drive the drain; a missing/garbage bearer, an anon-role
// JWT, and an authenticated-role JWT are all rejected.
//
// FIXTURE NOTE: jwtRole only base64url-decodes the payload segment; it does NOT
// verify the signature (the Supabase gateway did that upstream). So UNSIGNED test
// tokens with a fixed dummy signature segment are sufficient to exercise the role
// discrimination — we are NOT testing crypto here, only the role gate.

import {
  assertEquals,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import { jwtRole } from "./auth.ts";

// base64url-encode a JSON payload into the middle segment of a fake JWT.
function b64url(obj: unknown): string {
  const json = JSON.stringify(obj);
  // btoa → standard base64; convert to base64url (jwtRole reverses this).
  return btoa(json).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// Build an UNSIGNED (dummy-signature) bearer with the given payload claims.
function bearer(claims: Record<string, unknown>): string {
  const header = b64url({ alg: "HS256", typ: "JWT" });
  const payload = b64url(claims);
  return `Bearer ${header}.${payload}.sig-not-verified`;
}

Deno.test("jwtRole: missing Authorization header → null (reject)", () => {
  assertEquals(jwtRole(null), null);
});

Deno.test("jwtRole: garbage / non-Bearer string → null (reject)", () => {
  assertEquals(jwtRole("garbage"), null);
  assertEquals(jwtRole("Basic abc"), null);
  assertEquals(jwtRole("Bearer not-a-jwt"), null); // not three dot-segments
  assertEquals(jwtRole("Bearer a.b"), null); // two segments
});

Deno.test("jwtRole: malformed base64 payload → null (reject, fails closed)", () => {
  // A three-segment token whose payload is not valid base64/JSON.
  assertEquals(jwtRole("Bearer aaa.!!!not-base64!!!.bbb"), null);
});

Deno.test("jwtRole: anon-role JWT → 'anon' (caller gate rejects: !== service_role)", () => {
  const role = jwtRole(bearer({ role: "anon", iss: "supabase" }));
  assertEquals(role, "anon");
  // The index.ts gate is `role !== "service_role"` → 403 for this value.
});

Deno.test("jwtRole: authenticated-role JWT → 'authenticated' (caller gate rejects)", () => {
  const role = jwtRole(bearer({ role: "authenticated", sub: "some-user" }));
  assertEquals(role, "authenticated");
  // verify_jwt alone would admit this; the jwtRole gate is what rejects it (403).
});

Deno.test("jwtRole: payload without a role claim → null (reject)", () => {
  assertEquals(jwtRole(bearer({ sub: "some-user" })), null);
});

Deno.test("jwtRole: service_role JWT → 'service_role' (caller gate ACCEPTS)", () => {
  const role = jwtRole(bearer({ role: "service_role", iss: "supabase" }));
  assertEquals(role, "service_role");
  // The only value for which the index.ts gate proceeds to drain the queue.
});
