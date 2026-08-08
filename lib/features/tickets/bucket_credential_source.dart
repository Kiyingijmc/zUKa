/// The ONE seam between the Smart Bucket credential screen and whatever produces
/// the presented credential string. Everything above it — the rule-based state
/// machine, the QR widget, every render state — is built and tested today; the
/// thing below it is not.
///
/// **Why a seam and not a call:** `get_bucket_credential()` DOES NOT EXIST. Grep
/// `supabase/migrations/` — the only occurrence of the name is a comment in
/// `20260723120000_pgsodium_verify_foundation.sql:10` listing it as a *separate,
/// later* Phase-B session. `person_bucket` + `ensure_person_bucket()` are built
/// (`20260723110000_person_bucket.sql:73`), but the credential RPC needs the
/// device-key registration chain (S081, PLANNED) before it can exist at all: the
/// presented string is device-SIGNED (ADR-036 / design §3.2), so there is no
/// honest way to produce it client-side. Synthesising a plausible
/// `ZUKA:BKT:v1:…` here would be a fabricated credential — it would scan, and it
/// would return RED at the door. So the screen renders the truth instead, and
/// this file is the single place that changes when the RPC lands.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Raised when no credential can be produced. Carries a [reason] for logs, never
/// for the holder — the screen owns its own honest copy.
///
/// This is a first-class outcome, not an error path to be swallowed: a bucket
/// whose credential is unavailable is a real, renderable state (see
/// `ticket_detail_screen.dart`'s not-yet-available treatment).
///
/// **Contract: PERMANENT ONLY — no exceptions, including inside this file.** The
/// screen branches on this type to render the no-retry "isn't available yet"
/// copy (`ticket_detail_screen.dart`). Anything that MAY pass — a 3G timeout at
/// the door, a dropped connection, a transient RPC failure — must therefore
/// propagate as its own type (e.g. `ZukaRpcException`) and NOT be wrapped into
/// this one. Wrapping a network error here would render the permanent state to a
/// Person holding a valid ticket, with no way to try again (RF037-5). Whoever
/// implements the real [BucketCredentialSource] inherits this contract.
///
/// **A permanent cause that wants its own identity SUBCLASSES rather than
/// wraps.** [BucketCredentialMalformed] is the one such subtype today: it is a
/// genuinely permanent, server-side failure, so it belongs under this type — but
/// it is distinguishable in telemetry and at a call site that cares. Every
/// `is BucketCredentialUnavailable` dispatch keeps matching it unchanged. The
/// rule that stays absolute is the one that matters: nothing that MAY pass
/// enters this hierarchy at all (RF037-F).
class BucketCredentialUnavailable implements Exception {
  const BucketCredentialUnavailable(this.reason);

  final String reason;

  @override
  String toString() => 'BucketCredentialUnavailable: $reason';
}

/// A credential the server produced but [assertWellFormedBucketCredential]
/// refused on shape.
///
/// A subtype and not a wrap: the base type's contract is PERMANENT ONLY, and
/// this failure genuinely is — a string that fails the prefix/length gate can
/// only originate server-side (server bug, bad deploy, tampered response), and
/// retrying the same deploy produces the same refusal. Because it extends
/// [BucketCredentialUnavailable] it renders through exactly the same honest
/// not-available branch, while giving the shape case a name of its own in Sentry
/// and at any future call site that wants to tell "the RPC isn't built" apart
/// from "the RPC answered with garbage" (RF037-F).
class BucketCredentialMalformed extends BucketCredentialUnavailable {
  const BucketCredentialMalformed(super.reason);

  // Named literally rather than via `runtimeType`, so the log line survives an
  // obfuscated release build — the same reason the base type spells its own out.
  @override
  String toString() => 'BucketCredentialMalformed: $reason';
}

/// Produces the presented `ZUKA:BKT:v1:[bucket_ref]:[nonce]:[signature]` string
/// for the authenticated caller's own bucket.
///
/// One method, deliberately: the holder never picks a ticket and never picks a
/// bucket (design §3.4 — one bucket, one QR, the server disambiguates by the
/// scanner session's gathering), so this takes no arguments and can never be
/// asked for someone else's credential.
abstract class BucketCredentialSource {
  Future<String> fetch();
}

/// The only implementation that exists today: it refuses, honestly.
///
/// Swapping in the real one is a one-line provider override in
/// `bucket_credential_providers.dart` plus a repository that calls the RPC —
/// nothing above this seam changes, and the screen's five states are already
/// proven against both a fulfilled and an unfulfilled source.
class UnbuiltBucketCredentialSource implements BucketCredentialSource {
  const UnbuiltBucketCredentialSource();

  @override
  Future<String> fetch() async => throw const BucketCredentialUnavailable(
        'get_bucket_credential() is not built (needs the S081 device-key chain)',
      );
}

/// The canonical prefix every presented credential carries (Bible Vol 14 Ch 5 /
/// design §3.1).
const String kBucketCredentialPrefix = 'ZUKA:BKT:v1:';

/// A generous ceiling. A real credential is the prefix plus a bucket ref, a
/// nonce and a base64 Ed25519 signature — comfortably under this — while an
/// over-capacity string would
/// otherwise throw inside the QR painter's `build()` and red-screen the
/// credential surface at a door.
const int kBucketCredentialMaxLength = 512;

/// Gate every credential on its shape before anything can paint it.
///
/// This turns reveal discipline from a convention into a structural check: the
/// renderer can only ever receive a well-formed, server-issued string, and a
/// malformed one (server bug, bad deploy, tampered response) degrades into the
/// same honest not-available state as no credential at all — never a red screen,
/// and never a symbol nobody can vouch for. It validates SHAPE only; the
/// signature is the server's business (verification is online-only, ADR-036).
///
/// **A failure here is reported.** The three causes the paragraph above names —
/// server bug, bad deploy, tampered response — are all door-wide: if the server
/// starts emitting a string this gate refuses, EVERY holder sees "isn't
/// available yet" at EVERY door. Without telemetry that outage is invisible and
/// the team learns about it from WhatsApp (RF037-3). Same precedent as
/// `ScreenBrightness._set`/`SecureWindow._set`, but louder: a refused shape is a
/// stronger signal than a refused window attribute, so it captures an event
/// rather than only dropping a breadcrumb.
///
/// **The credential itself NEVER reaches the sink** — only the reason and the
/// length. A credential in a log is a credential in someone's hands.
///
/// Returns a [ValidatedBucketCredential] rather than a bare `String`: that token
/// is the ONLY thing [BucketQr] paints, so the shape gate is enforced by the
/// compiler at every call site — present and future — not by a convention that
/// holds only while there is one honest caller (RF037-C).
///
/// **Throws [BucketCredentialMalformed]** — its own subtype of
/// [BucketCredentialUnavailable], not a wrap of the base type. The base type's
/// PERMANENT-ONLY contract stays absolute, and the screen's
/// `is BucketCredentialUnavailable` branch still catches this, so the refusal
/// renders as the same honest not-available state (RF037-F).
ValidatedBucketCredential assertWellFormedBucketCredential(String raw) {
  if (!raw.startsWith(kBucketCredentialPrefix) ||
      raw.length <= kBucketCredentialPrefix.length ||
      raw.length > kBucketCredentialMaxLength) {
    const failure = BucketCredentialMalformed(
      'credential failed the shape check (prefix/length)',
    );
    // Fire-and-forget: telemetry must never delay, and must never break, the
    // honest degradation this throw produces. An uninitialised Sentry hub
    // (widget tests, a DSN-less build) makes it a no-op by design.
    unawaited(Sentry.captureException(
      failure,
      hint: Hint.withMap(bucketShapeFailureHint(raw)),
    ));
    throw failure;
  }
  return ValidatedBucketCredential._(raw);
}

/// The telemetry payload for a refused shape, extracted so a test can pin the
/// one property that matters most: the credential string itself NEVER enters it
/// — only the reason and the length (a credential in a log is a credential in
/// someone's hands). A pure function precisely so that invariant holds without a
/// live Sentry hub (RF037-3/B).
@visibleForTesting
Map<String, dynamic> bucketShapeFailureHint(String raw) =>
    {'reason': 'prefix/length', 'length': raw.length};

/// A bucket credential that has PASSED [assertWellFormedBucketCredential].
///
/// The constructor is private to this library, so the ONLY way to obtain one is
/// through the shape gate above. [BucketQr] accepts nothing else — which is what
/// makes "only a well-formed, server-issued string is ever painted" a property
/// the compiler enforces rather than a convention with one honest caller. It
/// matters most for the declared fast-follow (SB-2): a lock-screen renderer will
/// paint from locally-cached material OUTSIDE the provider that runs the gate
/// today, and a rule that travels only as a docstring does not travel (RF037-C).
class ValidatedBucketCredential {
  const ValidatedBucketCredential._(this.value);

  /// The verbatim server-issued `ZUKA:BKT:v1:…` string, safe to paint.
  final String value;
}
