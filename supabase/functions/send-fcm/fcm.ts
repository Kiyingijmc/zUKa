// send-fcm · FCM HTTP v1 client (network module, isolated from the pure pipeline)
// Session: S049 (outbox-fcm-notification-worker-pgmq-consumer).
//
// FCM HTTP v1 requires an OAuth2 access token minted from the Firebase service
// account (a signed RS256 JWT exchanged at Google's token endpoint) — there is no
// static API key for v1 (the legacy server-key API is deprecated). This module
// signs that JWT with SubtleCrypto, caches the access token for the invocation,
// and POSTs one message per device token to
//   https://fcm.googleapis.com/v1/projects/{PROJECT_ID}/messages:send
//
// SECRETS (Edge secrets ONLY — never the DB, never the repo; SOUL.md §7):
//   FCM_SA_PROJECT_ID   — Firebase project id.
//   FCM_SA_CLIENT_EMAIL — service-account client_email.
//   FCM_SA_PRIVATE_KEY  — service-account private_key (PEM PKCS8). In the Supabase
//                         secret, encode the newlines as \n; this module restores
//                         them.
// SECURITY: never log the token, the SA private key, or the FCM response body —
// only a numeric status / message-id correlator leaves this module.

const TOKEN_ENDPOINT = "https://oauth2.googleapis.com/token";
const FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging";

export interface FcmSendResult {
  ok: boolean;
  messageId?: string; // FCM message name (non-PII correlator), on success
  status: number; // HTTP status (scrubbed; no body)
}

function b64url(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function pemToPkcs8(pem: string): ArrayBuffer {
  const body = pem
    .replace("-----BEGIN PRIVATE KEY-----", "")
    .replace("-----END PRIVATE KEY-----", "")
    .replace(/\s+/g, "");
  const raw = atob(body);
  const buf = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) buf[i] = raw.charCodeAt(i);
  return buf.buffer;
}

// Build + sign the service-account JWT, exchange it for an OAuth2 access token.
export async function getAccessToken(
  clientEmail: string,
  privateKeyPem: string,
  nowSeconds: number,
): Promise<string> {
  const header = { alg: "RS256", typ: "JWT" };
  const claim = {
    iss: clientEmail,
    scope: FCM_SCOPE,
    aud: TOKEN_ENDPOINT,
    iat: nowSeconds,
    exp: nowSeconds + 3600,
  };
  const enc = new TextEncoder();
  const signingInput = `${b64url(enc.encode(JSON.stringify(header)))}.${
    b64url(enc.encode(JSON.stringify(claim)))
  }`;

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToPkcs8(privateKeyPem.replace(/\\n/g, "\n")),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = new Uint8Array(
    await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, enc.encode(signingInput)),
  );
  const jwt = `${signingInput}.${b64url(sig)}`;

  const res = await fetch(TOKEN_ENDPOINT, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: jwt,
    }),
  });
  if (!res.ok) throw new Error(`FCM token exchange failed status=${res.status}`);
  const json = await res.json();
  if (typeof json.access_token !== "string") {
    throw new Error("FCM token exchange returned no access_token");
  }
  return json.access_token;
}

// Send ONE notification to ONE device token. Returns a scrubbed result (status +
// optional message-id correlator) — never the FCM response body.
export async function fcmSend(
  accessToken: string,
  projectId: string,
  deviceToken: string,
  title: string,
  body: string,
): Promise<FcmSendResult> {
  const res = await fetch(
    `https://fcm.googleapis.com/v1/projects/${
      encodeURIComponent(projectId)
    }/messages:send`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${accessToken}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        message: { token: deviceToken, notification: { title, body } },
      }),
    },
  );
  if (!res.ok) return { ok: false, status: res.status };
  let json: unknown;
  try {
    json = await res.json();
  } catch {
    return { ok: false, status: res.status };
  }
  const name = (json as { name?: unknown })?.name;
  if (typeof name !== "string" || name.length === 0) {
    return { ok: false, status: res.status };
  }
  return { ok: true, messageId: name, status: res.status };
}
