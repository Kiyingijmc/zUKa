import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';

/// The organiser identity surface. Started as A-minimal sign-IN only (F002),
/// gained self-serve sign-UP (F003, §5D) and now the OTP-code password reset
/// (F036, §5A-R). The three Go-Live RPCs all resolve the caller via
/// `person.auth_user_id = auth.uid()`, so after sign-in we must also resolve the
/// caller's own `person.id` (returned by the `person_select_own` RLS policy).
///
/// Auth and the Person lookup are NOT RPC calls, so they do not go through
/// [ZukaRpcClient] (which wraps `supabase.rpc(...)` specifically). This is the
/// one identity-surface exception, kept in one place.
class AuthRepository {
  AuthRepository(this._supabase);

  final SupabaseClient _supabase;

  // The confirm-then-provision metadata carrier contract (§5D). [signUp] WRITES
  // these exact keys into the auth user's metadata; [readPendingRegistration]
  // READS them back on the first confirmed sign-in. They are shared constants so
  // the write side and the read side cannot silently diverge — a rename is a
  // compile error, not the RF003-F1 "every confirmed sign-in hits the dead-end"
  // failure (the typo half of RF003B-F1).
  static const metaDisplayName = 'display_name';
  static const metaConsentData = 'consent_data_processing';
  static const metaConsentMarketing = 'consent_marketing';
  static const metaConsentAt = 'consent_at';

  /// The signed-in auth user, or null.
  User? get currentUser => _supabase.auth.currentUser;

  /// Whether an auth session exists at all — the honest "signed out" signal.
  ///
  /// Deliberately distinct from *having a resolved Person*: [resolveCurrentPersonId]
  /// degrades to null on a timeout/offline/RLS failure (RF002-F1, so the host
  /// gate cannot hang), which means a null `person.id` alone can NOT tell
  /// "signed out" from "we failed to look you up". Any surface whose empty state
  /// would be a lie must branch on this instead of on the null person id.
  bool get hasAuthSession => currentUser != null;

  /// Sign in with email + password. On success, resolves and returns the
  /// caller's `person.id`, or **null** when the credentials are valid but no
  /// linked Person exists yet (the hosted confirm-then-provision posture — the
  /// first confirmed sign-in). The orchestrator ([OrganiserSession.signIn])
  /// handles that null by provisioning from the consent stashed at sign-up (see
  /// [readPendingRegistration]); this layer stays auth + resolve only. Throws
  /// [AuthFailure] with user-safe copy on any auth/network failure.
  Future<String?> signIn(String email, String password) async {
    try {
      final res = await _supabase.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final uid = res.user?.id;
      if (uid == null) {
        throw const AuthFailure('That email and password don’t match.');
      }
      // May be null (valid auth account, no Person yet). NOT an error here — the
      // session orchestrator decides whether it can provision one.
      return await resolvePersonId(uid);
    } on AuthException catch (e) {
      // Bad credentials / disabled / etc. — never echo the raw provider text.
      final msg = e.statusCode == '400' || e.statusCode == '401'
          ? 'That email and password don’t match.'
          : 'Couldn’t sign you in — try again.';
      throw AuthFailure(msg, isNetwork: false);
    } on PostgrestException {
      // Auth succeeded but resolving the linked Person failed (RLS / 5xx on the
      // person read) — map it, never let the raw provider text escape (RF002-F1).
      throw const AuthFailure('Couldn’t sign you in — try again.');
    } on SocketException {
      throw const AuthFailure(
        'You’re offline — reconnect to sign in.',
        isNetwork: true,
      );
    } on TimeoutException {
      throw const AuthFailure(
        'The network is slow right now — try again in a moment.',
        isNetwork: true,
      );
    }
  }

  /// Create an auth account (§5D). Auth-only — this does NOT create the Person
  /// (that is `register_person`, an RPC; [OrganiserSession.signUp] orchestrates the
  /// two). [displayName] AND the DPPA consent booleans are stashed in the auth
  /// user's metadata so the hosted confirm-then-provision posture provisions on
  /// the first confirmed sign-in: [AuthRepository.signIn] returns a null person,
  /// [OrganiserSession.signIn] reads [readPendingRegistration] and calls the
  /// idempotent `register_person`. The server still takes consent as TYPED args —
  /// metadata is only the carrier across the email-confirmation round-trip, and a
  /// user editing their own consent flag is self-defeating (they are the data
  /// subject). Returns whether a session was issued immediately
  /// ([SignUpResult.hasSession] — true on the local/no-confirm posture, false when
  /// email confirmation is pending). Throws [AuthFailure] with user-safe copy; the
  /// duplicate-email case is surfaced specifically so the user is nudged to sign in.
  Future<SignUpResult> signUp(
    String email,
    String password,
    String displayName, {
    required bool consentDataProcessing,
    required bool consentMarketing,
  }) async {
    try {
      final res = await _supabase.auth.signUp(
        email: email.trim(),
        password: password,
        data: {
          metaDisplayName: displayName.trim(),
          // Persist the just-given consent so a confirm-then-provision sign-in
          // has it (never re-defaulted to true; the sign-in path re-reads these).
          metaConsentData: consentDataProcessing,
          metaConsentMarketing: consentMarketing,
          metaConsentAt: DateTime.now().toUtc().toIso8601String(),
        },
      );
      return SignUpResult(hasSession: res.session != null);
    } on AuthException catch (e) {
      final raw = e.message.toLowerCase();
      if (raw.contains('already registered') ||
          raw.contains('already been registered') ||
          raw.contains('user already exists')) {
        throw const AuthFailure(
          'That email’s already registered — sign in instead.',
        );
      }
      if (raw.contains('password')) {
        // Weak/short password rejected by the auth policy.
        throw const AuthFailure('Pick a stronger password (8+ characters).');
      }
      throw const AuthFailure('Couldn’t create your account — try again.');
    } on SocketException {
      throw const AuthFailure(
        'You’re offline — reconnect to create your account.',
        isNetwork: true,
      );
    } on TimeoutException {
      throw const AuthFailure(
        'The network is slow right now — try again in a moment.',
        isNetwork: true,
      );
    }
  }

  /// Resolve the caller's own `person.id` for the current session (used on
  /// cold-start when supabase_flutter restored a persisted session). Any failure
  /// (timeout, offline, RLS/5xx) degrades to null so the host gate falls back to
  /// the sign-in screen rather than hanging its loader forever (RF002-F1).
  ///
  /// A restored RECOVERY session never resolves an organiser (RF036 MED-1) — see
  /// [isRecoverySession]. [bootstrap] already signs that session out before the
  /// app runs; this second check is what makes the invariant structural rather
  /// than dependent on that sign-out having finished in time.
  Future<String?> resolveCurrentPersonId() async {
    if (isRecoverySession) return null;
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return null;
    try {
      return await resolvePersonId(uid);
    } catch (_) {
      return null;
    }
  }

  /// The consent + display name stashed at sign-up ([signUp]), read back from the
  /// current auth user's metadata to provision a Person on the first confirmed
  /// sign-in. Returns null unless data-processing consent was explicitly stashed
  /// as `true` AND a non-blank display name is present — this NEVER fabricates
  /// consent (DPPA §12): a legacy account with no stashed consent yields null, and
  /// the caller surfaces an honest "not set up to host yet" rather than a
  /// default-true provision.
  PendingRegistration? readPendingRegistration() {
    // Read via the [currentUser] getter (identical to `_supabase.auth.currentUser`)
    // so the guard below is exercisable by a fake that injects a real metadata map
    // — the whole point of RF003B-F1 (the guard was untestable while it reached
    // straight into the sealed Supabase client).
    final meta = currentUser?.userMetadata;
    if (meta == null) return null;
    final name = (meta[metaDisplayName] as String?)?.trim() ?? '';
    // Only an explicit stashed `true` counts — never coerce a missing/other value.
    if (meta[metaConsentData] != true || name.isEmpty) return null;
    return PendingRegistration(
      displayName: name,
      consentMarketing: meta[metaConsentMarketing] == true,
    );
  }

  // ── §5A-R · password reset by emailed CODE (F036) ────────────────────────
  //
  // A typed 6-digit code, NOT a deep link. Kampala reality: the reset email is
  // routinely opened on a different device (a cybercafé desktop, a shared phone)
  // than the one signing in, and a deep link only works where it is tapped. A
  // code crosses devices by being read aloud or retyped.
  //
  // Three legs, one intent: [requestPasswordReset] → [verifyRecoveryCode] →
  // [setNewPassword]. The middle leg leaves a real (recovery) auth session
  // behind — see [setNewPassword] and [discardRecoverySession] for how that
  // session is disposed of on both the success and the abandon path.

  /// The client-side floor between two reset-code sends (§5A-R).
  ///
  /// Matches GoTrue's own default per-email send interval, deliberately: the
  /// resend button stays disabled for this long after **every** send attempt,
  /// registered email or not. That is what keeps the server's 429 off the
  /// screen in normal use — and with it the one place where GoTrue's behaviour
  /// *does* differ by existence (an unknown email is never mailed, so it never
  /// trips the per-email limit). The server's own [AuthFailure.retryAfter] wins
  /// whenever it asks for longer.
  static const resendCooldown = Duration(seconds: 60);

  /// The single message for every failed code check. One string, one const —
  /// so "wrong code", "expired code", "already used", and "wrong email" cannot
  /// drift apart into an oracle.
  static const badCodeMessage =
      'That code didn’t work — check it, or ask for a new one.';

  /// Step 1: ask Supabase to email a recovery code to [email].
  ///
  /// **Never reveals whether [email] is registered.** `resetPasswordForEmail`
  /// answers identically for a known and an unknown address, and this method
  /// preserves that — the only failures it raises (transport, rate limit,
  /// server error) are true regardless of whether an account exists. The caller
  /// shows one confirmation for both cases.
  Future<void> requestPasswordReset(String email) async {
    try {
      await _supabase.auth
          .resetPasswordForEmail(email.trim())
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
    } on AuthException catch (e) {
      throw resetSendFailure(e);
    } on SocketException {
      throw const AuthFailure(
        'You’re offline — reconnect to reset your password.',
        isNetwork: true,
      );
    } on TimeoutException {
      throw const AuthFailure(
        'The network is slow right now — try again in a moment.',
        isNetwork: true,
      );
    }
  }

  /// Step 2: exchange the typed [code] for a recovery session.
  ///
  /// Every rejection — wrong code, expired code, already-consumed code, code
  /// issued for a different email — surfaces the SAME [badCodeMessage]. The
  /// distinctions are exactly what an attacker would pay for and exactly what a
  /// legitimate user cannot act on differently: in both cases the answer is
  /// "retype it or ask for a new one".
  Future<void> verifyRecoveryCode(String email, String code) async {
    final AuthResponse res;
    try {
      res = await _supabase.auth
          .verifyOTP(
            type: OtpType.recovery,
            email: email.trim(),
            token: code.trim(),
          )
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
    } on AuthException catch (e) {
      throw verifyFailure(e);
    } on SocketException {
      throw const AuthFailure(
        'You’re offline — reconnect to check your code.',
        isNetwork: true,
      );
    } on TimeoutException {
      throw const AuthFailure(
        'The network is slow right now — try again in a moment.',
        isNetwork: true,
      );
    }
    // A 200 with no session is not a success we can build on — the next leg
    // would have nothing to authenticate with. Same generic copy.
    if (res.session == null) throw const AuthFailure(badCodeMessage);
  }

  /// Step 3: set the new password on the recovery session from
  /// [verifyRecoveryCode], then **sign the recovery session out**.
  ///
  /// The sign-out is the point, not a tidy-up. `verifyOTP` leaves a fully
  /// authenticated session behind; this flow exists precisely because the
  /// device in hand may be shared (the cybercafé case), so the reset must not
  /// silently hand that device a logged-in organiser. The user re-enters with
  /// the password they just chose — which also proves to them that it works.
  ///
  /// A failing sign-out is swallowed: the password IS changed by then, and
  /// reporting failure would push the user to re-run a reset they do not need.
  Future<void> setNewPassword(String password) async {
    // No recovery session → the code was never verified, or it aged out while
    // the user was typing. Honest, actionable, and not a password error.
    if (_supabase.auth.currentSession == null) {
      throw const AuthFailure('That code expired — start again.');
    }
    try {
      await _supabase.auth
          .updateUser(UserAttributes(password: password))
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
    } on AuthException catch (e) {
      throw newPasswordFailure(e);
    } on SocketException {
      throw const AuthFailure(
        'You’re offline — reconnect to set your new password.',
        isNetwork: true,
      );
    } on TimeoutException {
      throw const AuthFailure(
        'The network is slow right now — try again in a moment.',
        isNetwork: true,
      );
    }
    await discardRecoverySession();
  }

  /// Drop any session this flow created. Called on success by [setNewPassword]
  /// and on the ABANDON path by the screen (a verified code with no new
  /// password set must not leave a live session on a shared device). Quiet by
  /// design — see [setNewPassword].
  Future<void> discardRecoverySession() async {
    try {
      await _supabase.auth.signOut();
    } catch (_) {
      // Best-effort. gotrue clears local storage even on a failed remote call;
      // surfacing this would report a failure the user cannot act on.
    }
  }

  // ── §5A-R cold-start guard (F038) ─────────────────────────────────────────
  //
  // [discardRecoverySession] above closes the GRACEFUL abandon path — the screen
  // calls it from `dispose`. `dispose` does not run on an OS process-kill, so a
  // kill inside the seconds-long verify→set-password window leaves the recovery
  // session verifyOTP minted sitting in supabase_flutter's persisted storage.
  // Next launch restores it and, before this guard, [resolveCurrentPersonId]
  // turned it into a signed-in organiser (RF036 MED-1).

  /// How long the cold-start sign-out may hold the boot path.
  ///
  /// [discardRecoverySession] delegates to gotrue's `signOut()`, which clears
  /// local storage first and *then* best-effort revokes server-side. On a 3G tail
  /// or a dead uplink that second leg can hang for the HTTP client's own (long)
  /// default, and this runs before the first frame — Africa-first says a boot may
  /// not wait on the network. Bounded here; the local clear has already happened,
  /// and [resolveCurrentPersonId]'s own [isRecoverySession] check means
  /// correctness never depended on this completing anyway.
  static const coldStartSignOutTimeout = Duration(seconds: 4);

  /// Whether the CURRENT session was minted by a password-recovery verification
  /// rather than a real sign-in.
  ///
  /// **Why AMR and not an auth event.** The obvious candidate is
  /// `AuthChangeEvent.passwordRecovery` — but that event is emitted by
  /// [GoTrueClient.verifyOTP] at the moment the code is exchanged. A cold start
  /// does not re-verify anything: supabase_flutter calls
  /// `GoTrueClient.recoverSession(json)` on the persisted blob, which never
  /// re-emits it. The event is therefore unavailable to exactly the path that
  /// needs it, and a listener registered in [bootstrap] would see nothing.
  ///
  /// What DOES survive the restore is the session itself, and GoTrue stamps every
  /// access token with an `amr` (authentication-method-reference) claim recording
  /// how the session was obtained. A recovery verification stamps
  /// [AMRMethod.recovery]; a password sign-in or sign-up stamps
  /// [AMRMethod.password] / [AMRMethod.emailSignUp]. We read it through gotrue's
  /// own [GoTrueMFAApi.getAuthenticatorAssuranceLevel], which is a synchronous,
  /// purely local decode of the stored access token — no network, safe on boot —
  /// so the claim shape stays the library's problem, not ours.
  ///
  /// `any`, not "the last entry": a token refresh appends its own AMR entry, so a
  /// recovery session that lived long enough to refresh must still read as one.
  ///
  /// **Fails OPEN.** Anything unexpected — no session, a token we cannot decode, a
  /// method string this gotrue version does not model — answers `false`. A false
  /// negative costs the RF036 window (short, on the user's own phone); a false
  /// positive would sign every organiser out at every cold start. Given the app
  /// only ever mints sessions three ways (sign-in, sign-up, recovery), the
  /// blacklist is also the narrower and safer shape than whitelisting.
  bool get isRecoverySession {
    if (_supabase.auth.currentSession == null) return false;
    try {
      final aal = _supabase.auth.mfa.getAuthenticatorAssuranceLevel();
      return aal.currentAuthenticationMethods
          .any((m) => m.method == AMRMethod.recovery);
    } catch (_) {
      return false; // undecodable token → not our call to sign anyone out
    }
  }

  /// Cold-start guard: if the session supabase_flutter just restored is an
  /// abandoned recovery session, sign it out. Returns whether it fired.
  ///
  /// Called once from [bootstrap], between `Supabase.initialize` and `runApp`, so
  /// no widget — and no [OrganiserSession] build — ever observes the session.
  /// A normal persisted session is left completely alone: the signed-in organiser
  /// still skips the sign-in screen on cold start.
  Future<bool> discardIncompleteRecoverySession() async {
    if (!isRecoverySession) return false;
    await discardRecoverySession().timeout(
      coldStartSignOutTimeout,
      onTimeout: () {},
    );
    // Fire-and-forget by nature (a breadcrumb is buffered locally, not sent):
    // telemetry must never delay the boot path or fail it. An uninitialised
    // Sentry hub — widget tests, a DSN-less local build — makes it a no-op.
    Sentry.addBreadcrumb(coldStartRecoveryDiscardBreadcrumb());
    return true;
  }

  /// The breadcrumb left when the cold-start guard above actually fires
  /// (RF038-2). Both RF036's and F038's severity reasoning — "the window is
  /// short, it is the user's own phone, incidence is low" — is an assumption
  /// nobody has measured. Without this the guard is invisible: it can fire for
  /// months and no one learns whether the low-severity framing holds or
  /// undercounts a real pattern worth hardening further.
  ///
  /// A pure factory, `@visibleForTesting`, for the same reason
  /// `bucketShapeFailureHint` is one (RF037-3/B): the property that matters is
  /// what it does NOT carry — no email, no uid, no access token, no `data` map
  /// at all — and that must be pinnable by a test without a live Sentry hub. It
  /// carries one fixed sentence and nothing else, so it is low-cardinality and
  /// PII-free by construction rather than by review.
  @visibleForTesting
  static Breadcrumb coldStartRecoveryDiscardBreadcrumb() => Breadcrumb(
        level: SentryLevel.info,
        category: 'auth',
        message: 'cold-start: discarded incomplete recovery session',
      );

  /// How long GoTrue says to wait, or null when [e] is not a rate limit.
  ///
  /// Split out (with the two mappers below) so the load-bearing logic is
  /// reachable by a test without a network — the RF003B-F1 lesson: a guard that
  /// only exists inside a method every fake overrides ships untested.
  @visibleForTesting
  static Duration? rateLimitWait(AuthException e) {
    final raw = e.message.toLowerCase();
    final isLimit = e.statusCode == '429' ||
        (e.code?.contains('rate_limit') ?? false) ||
        raw.contains('rate limit') ||
        raw.contains('only request this after');
    if (!isLimit) return null;
    // "For security purposes, you can only request this after 47 seconds."
    final m = RegExp(r'(\d+)\s*second').firstMatch(raw);
    final secs = m == null ? null : int.tryParse(m.group(1)!);
    return Duration(seconds: secs ?? resendCooldown.inSeconds);
  }

  /// Map a send-the-code failure. Rate limits become a friendly wait — never
  /// the raw provider sentence — and carry [AuthFailure.retryAfter] so the
  /// screen's countdown can adopt the server's number instead of guessing.
  @visibleForTesting
  static AuthFailure resetSendFailure(AuthException e) {
    final wait = rateLimitWait(e);
    if (wait != null) {
      return AuthFailure(
        'Too many requests — wait ${wait.inSeconds}s and try again.',
        retryAfter: wait,
      );
    }
    return const AuthFailure('Couldn’t send the code — try again.');
  }

  /// Map a check-the-code failure. Every non-rate-limit shape collapses to
  /// [badCodeMessage]; a rate limit is surfaced as a wait because it is a
  /// different, actionable thing and is not existence-dependent.
  @visibleForTesting
  static AuthFailure verifyFailure(AuthException e) {
    final wait = rateLimitWait(e);
    if (wait != null) {
      return AuthFailure(
        'Too many tries — wait ${wait.inSeconds}s and try again.',
        retryAfter: wait,
      );
    }
    return const AuthFailure(badCodeMessage);
  }

  /// Map a set-the-password failure. "Same as your old one" is checked BEFORE
  /// the weak-password branch — GoTrue's `same_password` message also contains
  /// the word "password", and telling someone to pick a *stronger* one when the
  /// real complaint is *different* sends them round in circles.
  @visibleForTesting
  static AuthFailure newPasswordFailure(AuthException e) {
    final raw = e.message.toLowerCase();
    if (e.code == 'same_password' || raw.contains('should be different')) {
      return const AuthFailure('Pick a password you haven’t used here before.');
    }
    if (raw.contains('password')) {
      return const AuthFailure('Pick a stronger password (8+ characters).');
    }
    final wait = rateLimitWait(e);
    if (wait != null) {
      return AuthFailure(
        'Too many requests — wait ${wait.inSeconds}s and try again.',
        retryAfter: wait,
      );
    }
    return const AuthFailure('Couldn’t set your new password — try again.');
  }

  Future<void> signOut() => _supabase.auth.signOut();

  /// `person_select_own` RLS returns exactly the caller's own row. Bounded by the
  /// same 10s ceiling as the RPC wrapper (RF002-F1) so a reachable-but-wedged
  /// gateway can never hang sign-in or cold-start on this identity-path read — the
  /// timeout throws `TimeoutException`, which `signIn` maps to an offline failure.
  ///
  /// `@visibleForTesting` + overridable ON PURPOSE (F038): it is the ONLY network
  /// leg of [resolveCurrentPersonId], so stubbing just this one lets a test run
  /// the REAL cold-start method — including the RF036 MED-1 recovery guard — end
  /// to end against real gotrue, instead of a fake that re-implements the guard
  /// and then believes itself (the RF003B-F1 lesson).
  @visibleForTesting
  Future<String?> resolvePersonId(String uid) async {
    final row = await _supabase
        .from('person')
        .select('id')
        .eq('auth_user_id', uid)
        .maybeSingle()
        .timeout(ZukaRpcClient.kDefaultRpcTimeout);
    return row?['id'] as String?;
  }
}

/// The outcome of the Supabase Auth sign-up leg (§5D). [hasSession] is true when
/// the account is immediately usable (local/no-confirm posture) → the caller
/// provisions the Person now; false means email confirmation is pending →
/// provisioning defers to the first confirmed sign-in, where
/// [OrganiserSession.signIn] reads [AuthRepository.readPendingRegistration] and
/// calls the same idempotent `register_person`.
class SignUpResult {
  const SignUpResult({required this.hasSession});
  final bool hasSession;
}

/// The consent + display name stashed at sign-up, read back on the first
/// confirmed sign-in to provision a Person ([AuthRepository.readPendingRegistration]).
/// Only ever constructed when data-processing consent was explicitly stashed as
/// `true`, so the caller can pass `consentDataProcessing: true` to `register_person`
/// without re-defaulting consent.
class PendingRegistration {
  const PendingRegistration({
    required this.displayName,
    required this.consentMarketing,
  });
  final String displayName;
  final bool consentMarketing;
}

/// A user-safe auth failure (mirrors [ZukaRpcException]'s shape for the RPC
/// side, so screens handle both the same way).
class AuthFailure implements Exception {
  const AuthFailure(this.userMessage, {this.isNetwork = false, this.retryAfter});
  final String userMessage;
  final bool isNetwork;

  /// How long the caller must wait before retrying — set ONLY on a rate-limit
  /// failure (§5A-R), null on every other. Lets the reset screen's cooldown
  /// adopt the server's own number rather than guessing a second one.
  final Duration? retryAfter;

  @override
  String toString() => 'AuthFailure(network: $isNetwork, "$userMessage")';
}
