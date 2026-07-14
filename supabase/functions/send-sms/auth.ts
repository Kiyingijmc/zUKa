// send-sms · caller-auth (pure, no I/O, no Deno.serve) — unit-testable.
// Session: S033 (refund-queued-buyer-sms-notification).
//
// Extracted from index.ts so the caller-auth gate can be tested with zero
// network and no side-effect of starting an HTTP server (the pipeline.ts
// precedent: test the module, not index.ts). index.ts imports jwtRole from here.
//
// SECURITY CONTRACT: jwtRole decodes ONLY the JWT payload's `role` claim; it does
// NOT verify the signature. That is intentional — the Supabase gateway
// (verify_jwt = ON) has already cryptographically verified the bearer before the
// request reaches the function. jwtRole is the belt-and-suspenders check that the
// (already-verified) caller is specifically service_role, since verify_jwt alone
// would also admit a plain authenticated user. Never rely on jwtRole for
// authenticity — only for role discrimination of an already-verified token.

// Decode a JWT payload without verifying signature (the gateway already did) —
// used only to assert the role claim is service_role. Returns null for any
// malformed / missing / non-Bearer input so the caller fails closed (403).
export function jwtRole(bearer: string | null): string | null {
  if (!bearer || !bearer.startsWith("Bearer ")) return null;
  const token = bearer.slice("Bearer ".length);
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  try {
    const payload = JSON.parse(
      atob(parts[1].replace(/-/g, "+").replace(/_/g, "/")),
    );
    return typeof payload.role === "string" ? payload.role : null;
  } catch {
    return null;
  }
}
