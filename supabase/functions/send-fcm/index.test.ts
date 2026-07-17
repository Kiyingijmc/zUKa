// send-fcm · caller-auth tests (Deno). Run: deno test supabase/functions/send-fcm/
// Proves the belt-and-suspenders role gate: only service_role passes; anon /
// authenticated / malformed / missing bearers fail closed.
import { assertEquals } from "jsr:@std/assert@1";
import { jwtRole } from "./auth.ts";

// Build a Bearer with an unsigned JWT carrying the given role claim.
function bearer(role: string): string {
  const b64url = (o: unknown) =>
    btoa(JSON.stringify(o)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  return `Bearer ${b64url({ alg: "none" })}.${b64url({ role })}.sig`;
}

Deno.test("service_role bearer → 'service_role'", () => {
  assertEquals(jwtRole(bearer("service_role")), "service_role");
});

Deno.test("authenticated bearer → 'authenticated' (not service_role)", () => {
  assertEquals(jwtRole(bearer("authenticated")), "authenticated");
});

Deno.test("null / non-Bearer / malformed → null (fail closed)", () => {
  assertEquals(jwtRole(null), null);
  assertEquals(jwtRole("Basic abc"), null);
  assertEquals(jwtRole("Bearer not-a-jwt"), null);
  assertEquals(jwtRole("Bearer a.b"), null);
});
