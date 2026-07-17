// send-fcm · caller-auth (pure, no I/O, no Deno.serve) — unit-testable.
// Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
//
// Identical contract to send-sms/auth.ts: decode ONLY the JWT payload's `role`
// claim (NOT verifying the signature — the Supabase gateway with verify_jwt = ON
// already did). This is the belt-and-suspenders check that the already-verified
// caller is specifically service_role (verify_jwt alone would also admit a plain
// authenticated user). Never rely on jwtRole for authenticity — only for role
// discrimination of an already-verified token.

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
