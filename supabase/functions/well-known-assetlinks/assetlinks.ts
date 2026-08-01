// well-known-assetlinks · pure builder (no Deno.env, no network, no Response).
// Session: F040 (universal-link-domain-association-zukaapp).
//
// Digital Asset Links v1 — the file Android fetches from
// https://zukaapp.com/.well-known/assetlinks.json when it verifies the
// `autoVerify="true"` intent-filter in AndroidManifest.xml. On a match, the T3
// magnet QR (https://zukaapp.com/g/<id>, ADR-037 §5) opens ZUKA directly
// instead of the browser.
//
// Spec: https://developers.google.com/digital-asset-links/v1/getting-started
//
// Everything here is a pure function so the JSON SHAPE is testable without a
// running edge runtime — the same split the send-sms/send-fcm functions use
// (render.ts + index.ts).

/// The Android applicationId, verified against android/app/build.gradle.kts.
/// A mismatch here is silent: Android just fails verification and falls back to
/// the browser, with no error anywhere. Hence the test that pins it.
export const ZUKA_ANDROID_PACKAGE = "africa.zuka.zuka";

/// The one relation Android checks for App Link verification.
export const HANDLE_ALL_URLS = "delegate_permission/common.handle_all_urls";

/// A schema-valid, obviously-not-real fingerprint. Serving THIS rather than
/// omitting the file is deliberate: the founder can wire DNS and confirm the
/// path resolves BEFORE the release keystore exists, and Android's only
/// reaction to a non-matching fingerprint is to fall back to the browser — the
/// same behaviour as a 404, minus the ops guesswork.
export const PLACEHOLDER_FINGERPRINT =
  "00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00:00";

/// SHA-256, uppercase hex, colon-separated — 32 bytes, exactly as `keytool`
/// prints it.
const FINGERPRINT_PATTERN = /^[0-9A-F]{2}(:[0-9A-F]{2}){31}$/;

export type FingerprintSource = "configured" | "partial" | "placeholder";

export interface FingerprintResolution {
  fingerprints: string[];
  source: FingerprintSource;
  /** Values that were present but rejected as malformed — logged, never served. */
  rejected: string[];
}

/**
 * Reads the founder-supplied secret into a fingerprint list.
 *
 * ── WHAT GOES IN THIS SECRET, AND WHAT MUST NOT ──────────────────────────────
 * A fingerprint here is not merely published, it is **granted**: the statement
 * uses `delegate_permission/common.handle_all_urls`, which is DOMAIN-WIDE.
 * Every listed certificate becomes an authorised handler for every present and
 * future `zukaapp.com` URL — any password-reset, magic-link, or payment-return
 * path ZUKA ever puts on that host.
 *
 * So: the production value carries the **Play App Signing certificate** (plus
 * the upload certificate while it differs) and **NOTHING ELSE**. A DEBUG
 * keystore fingerprint must never appear — debug keystores are shared across
 * machines and routinely committed, and anyone holding one could then build an
 * APK with `applicationId africa.zuka.zuka` that Android treats as a legitimate
 * handler for the whole domain. Treat this Edge secret as integrity-critical
 * config with change review, not as routine config.
 *
 * Format: comma or whitespace separated. Lowercase hex is accepted and upcased;
 * a value that is not a 32-byte colon-hex string is dropped rather than served,
 * because one malformed entry in the array makes Android reject the whole file.
 *
 * Three outcomes, deliberately distinct:
 * * `configured` — everything supplied was valid;
 * * `partial`    — something was supplied AND something was dropped. The
 *                  survivors are served but NOT cached long: the dropped one may
 *                  have been the release cert, and an hour of cached
 *                  half-a-file fails verification with nothing obviously wrong;
 * * `placeholder` — nothing valid; [PLACEHOLDER_FINGERPRINT] is served, never cached.
 */
export function resolveFingerprints(raw: string | undefined | null): FingerprintResolution {
  const candidates = (raw ?? "")
    .split(/[,\s]+/)
    .map((v) => v.trim().toUpperCase())
    .filter((v) => v.length > 0);

  const fingerprints = candidates.filter((v) => FINGERPRINT_PATTERN.test(v));
  const rejected = candidates.filter((v) => !FINGERPRINT_PATTERN.test(v));

  if (fingerprints.length === 0) {
    return { fingerprints: [PLACEHOLDER_FINGERPRINT], source: "placeholder", rejected };
  }
  return {
    fingerprints,
    source: rejected.length > 0 ? "partial" : "configured",
    rejected,
  };
}

export interface AssetLinkStatement {
  relation: string[];
  target: {
    namespace: "android_app";
    package_name: string;
    sha256_cert_fingerprints: string[];
  };
}

/**
 * Builds the statement list Android expects: a top-level ARRAY (not an object),
 * one statement per app.
 *
 * Kept strictly to the spec's keys — no ZUKA marker fields. Google's verifier
 * is not required to tolerate unknown keys, and a placeholder that breaks the
 * file's validity would defeat the point of serving one. The placeholder is
 * labelled on the RESPONSE (header + cache policy), not inside the document.
 */
export function buildAssetLinks(fingerprints: string[]): AssetLinkStatement[] {
  return [
    {
      relation: [HANDLE_ALL_URLS],
      target: {
        namespace: "android_app",
        package_name: ZUKA_ANDROID_PACKAGE,
        sha256_cert_fingerprints: fingerprints,
      },
    },
  ];
}
