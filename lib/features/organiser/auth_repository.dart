import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import 'recovery_marker.dart';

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
  /// [recoveryMarker] is injectable ONLY so a test can point the marker's real
  /// read/write at a temp directory (F039). Production always gets the default.
  AuthRepository(this._supabase, {RecoveryMarker? recoveryMarker})
      : _marker = recoveryMarker ?? RecoveryMarker();

  final SupabaseClient _supabase;

  /// The durable "a recovery verify is in flight" note — see [RecoveryMarker]
  /// for why the access token cannot answer this and the app must.
  final RecoveryMarker _marker;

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
  /// [isIncompleteRecoverySession]. [bootstrap] already signs that session out
  /// before the app runs; this second check is what makes the invariant
  /// structural rather than dependent on that sign-out having finished in time.
  Future<String?> resolveCurrentPersonId() async {
    if (await isIncompleteRecoverySession()) return null;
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
    // ARM BEFORE THE CALL GOES OUT (F039). From this line until a password is
    // set, a process-kill must still be recoverable at the next cold start —
    // and the dangerous instant is the one where `verifyOTP` has minted and
    // persisted a session but this method has not returned. Arming afterwards
    // would leave exactly that instant unguarded. The pre-call value is a
    // sentinel because the session id is not knowable yet.
    await _marker.write(RecoveryMarker.inFlightSentinel);
    final AuthResponse res;
    try {
      res = await _supabase.auth
          .verifyOTP(
            type: OtpType.recovery,
            email: email.trim(),
            token: code.trim(),
          )
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
    } catch (e) {
      // DISARM ON EVERY FAILURE, whatever its type. A refusal (AuthException)
      // minted nothing; a transport failure means no response reached us, so
      // gotrue persisted nothing either. In both cases the only thing a
      // surviving marker could do is cause a false positive on the next cold
      // start. Caught broadly on purpose: an unmapped transport exception from
      // some future http client must not be the one path that leaks an armed
      // marker. The mapping below is unchanged — unknown types still rethrow.
      await _marker.clear();
      if (e is AuthException) throw verifyFailure(e);
      if (e is SocketException) {
        throw const AuthFailure(
          'You’re offline — reconnect to check your code.',
          isNetwork: true,
        );
      }
      if (e is TimeoutException) {
        throw const AuthFailure(
          'The network is slow right now — try again in a moment.',
          isNetwork: true,
        );
      }
      rethrow;
    }
    // A 200 with no session is not a success we can build on — the next leg
    // would have nothing to authenticate with. Same generic copy.
    if (res.session == null) {
      await _marker.clear();
      throw const AuthFailure(badCodeMessage);
    }
    await markRecoverySessionMinted(res.session!);
  }

  /// Upgrade the sentinel to the id of the session the verify actually minted.
  /// That is what makes the cold-start guard EXACT rather than a heuristic: it
  /// fires for this session and provably no other.
  ///
  /// `@visibleForTesting` + separate ON PURPOSE, for the same reason
  /// [resolvePersonId] is: [verifyRecoveryCode]'s success path is unreachable
  /// without a network, so folding this into it would leave the load-bearing
  /// write provable only by a fake of itself (the RF003B-F1 lesson). Split out,
  /// a test drives the REAL write with a REAL restored session and then proves
  /// the REAL guard fires on it.
  @visibleForTesting
  Future<void> markRecoverySessionMinted(Session session) async {
    final id = sessionIdFromToken(session.accessToken);
    // No id → leave the sentinel standing rather than disarming: the
    // sentinel branch still catches it, one notch less precisely.
    if (id != null) await _marker.write(id);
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
    await _signOutQuietly();
    // The flow is over either way, so the cold-start guard has nothing left to
    // catch. Disarming here is what keeps the GRACEFUL paths from leaving a
    // marker that would sign the user out on their next launch.
    await _marker.clear();
  }

  /// gotrue clears local storage even on a failed remote call, so a thrown
  /// sign-out still leaves the device signed out; surfacing it would report a
  /// failure the user cannot act on.
  ///
  /// **Bounded, not just quiet (F039 fix).** `signOut()` clears local storage
  /// first and *then* best-effort revokes server-side; on a 3G tail or a dead
  /// uplink that second leg can hang for the HTTP client's own (long) default.
  /// [discardIncompleteRecoverySession] originally bounded only ITS OWN call to
  /// this method — [discardRecoverySession] (the graceful abandon path, called
  /// from a screen's `dispose()`) called it unbounded, so the same dead-network
  /// case that the boot guard was written to survive could instead hang a
  /// widget's dispose indefinitely. The bound belongs on the shared primitive,
  /// not duplicated — and re-duplicating it at a future call site is exactly
  /// how this gap reopens.
  Future<void> _signOutQuietly() async {
    try {
      await _supabase.auth.signOut().timeout(signOutTimeout, onTimeout: () {});
    } catch (_) {}
  }

  // ── §5A-R cold-start guard (F038) ─────────────────────────────────────────
  //
  // [discardRecoverySession] above closes the GRACEFUL abandon path — the screen
  // calls it from `dispose`. `dispose` does not run on an OS process-kill, so a
  // kill inside the seconds-long verify→set-password window leaves the recovery
  // session verifyOTP minted sitting in supabase_flutter's persisted storage.
  // Next launch restores it and, before this guard, [resolveCurrentPersonId]
  // turned it into a signed-in organiser (RF036 MED-1).
  //
  // ⚠ STILL OPEN on this surface — RF038 residue F039 did NOT scope (RF039-4),
  // written here next to the code it belongs to so it survives without anyone
  // re-reading a review document. The RF039-3 gates re-ran against this branch
  // (zuka-security + zuka-tester, both PASS-WITH-CONCERNS) and the first item
  // came back MORE serious than RF038 left it:
  //
  //   RF038-3 / SEC-1 — HIGH, and MERGE-BLOCKING per zuka-security.
  //            organiser_providers.dart:~84 branches the sign-up path on
  //            `auth.currentUser == null` and never consults
  //            [isIncompleteRecoverySession]. Under F038 the guard was inert,
  //            so the precondition never arose; MAKING THE GUARD FIRE IS WHAT
  //            ARMS THIS. Path: guard fires → bounded sign-out does not
  //            complete → marker deliberately stays armed (see below) →
  //            resolveCurrentPersonId returns null → the account sheet's
  //            Sign-out is gated on a non-null person id, so the only forward
  //            door is Sign up → line 84 sees a live session, skips
  //            `auth.signUp`, and calls `register_person` on the ABANDONED
  //            session's JWT, which idempotently returns the original person's
  //            id. That is an organiser takeover, not a friction bug.
  //            Fix shape: one predicate — "may this session act as an
  //            identity" = hasAuthSession && !isIncompleteRecoverySession —
  //            used by line 84 and the two `hasAuthSession` reads in
  //            features/tickets/.
  //   RF038-4 / SEC-4 — this is SEC-1's precondition. [_signOutQuietly] has no
  //            `SignOutScope.local` fallback, so a device that stays offline
  //            re-attempts and re-fails the bounded remote sign-out on every
  //            launch and never escapes the state above.
  //   RF038-5  the breadcrumb below fires on the "sign-out attempted" path
  //            without distinguishing confirmed-cleared from timed-out, so it
  //            reports a success it did not observe.
  //
  // Also raised by the RF039-3 gates, against F039's own code (NOT fixed here —
  // this session is scoped to the RF039 findings, and nothing on this branch
  // has been compiled or run yet):
  //   SEC-2   a failed marker ARM write is swallowed silently, so the guard can
  //           be absent with nothing anywhere recording it — F038's failure
  //           mode in a new place. Fail closed on the arm, or breadcrumb it.
  //   SEC-3   [isIncompleteRecoverySession] collapses "does not apply" and
  //           "cannot tell" into false, and the early-return below then ERASES
  //           the marker — so one ambiguous cold start disarms the guard
  //           permanently. Prefer expiry by armed-at over erase-on-ambiguity.
  //   B1      no test covers arm-before-the-call: deleting the
  //           `_marker.write(inFlightSentinel)` line in [verifyRecoveryCode] —
  //           the one line F039 exists to add — leaves the suite fully green.
  //
  // None of the RF038 items are regressions of F039, but SEC-1 is activated by
  // it. They need their own scoped session, before or with the merge.

  /// How long [_signOutQuietly] may hold ANY of its callers — the boot path
  /// AND the graceful-abandon path both call it, and neither may wait on a
  /// dead network. `signOut()` clears local storage first and *then*
  /// best-effort revokes server-side; on a 3G tail or a dead uplink that
  /// second leg can hang for the HTTP client's own (long) default. Africa-first
  /// says a boot may not wait on the network, and a screen's `dispose()` is not
  /// the place to discover a 3G tail either. The local clear has already
  /// happened by the time this fires, and [resolveCurrentPersonId]'s own
  /// [isIncompleteRecoverySession] check means correctness never depended on
  /// the remote revoke completing anyway.
  static const signOutTimeout = Duration(seconds: 4);

  /// Whether the CURRENT session is one a password-recovery verification minted
  /// and nobody ever finished — i.e. exactly the session RF036 MED-1 is about.
  ///
  /// **Why not the access token (the F038 mistake).** F038 read the token's `amr`
  /// claim and tested for [AMRMethod.recovery]. That value is never stamped:
  ///
  /// ```text
  ///   POST /verify {type: recovery}     amr = [{"method":"otp"}]
  ///   POST /verify {type: signup}       amr = [{"method":"otp"}]
  ///   POST /verify {type: magiclink}    amr = [{"method":"otp"}]
  ///   POST /token?grant_type=password   amr = [{"method":"password"}]
  /// ```
  ///
  /// Source-read from gotrue, **not yet executed** against a live server
  /// (RF039-1) — `tool/probe_gotrue_amr.sh` is written and owed. See
  /// [RecoveryMarker] for why a surprise there would only move the sentinel
  /// branch below, not the mechanism.
  ///
  /// So the F038 guard could not fire, and "test for `otp` instead" would sign
  /// out every newly-confirmed signup and every magic-link session — the three
  /// are indistinguishable in the token. The signal does not exist server-side;
  /// it exists only in the app, which is why [RecoveryMarker] does.
  ///
  /// **Two shapes, because the marker has two states.**
  /// * The marker holds a session id → we know precisely which session the
  ///   verify minted, so this is an exact identity test. No false positives.
  /// * The marker still holds the sentinel → the app died inside the verify
  ///   round-trip and never learned the id. We fall back to the ONE thing the
  ///   token does make distinguishable (measured above): a session stamped
  ///   `password` came from a real sign-in and is never touched.
  ///
  /// **Fails OPEN throughout.** No session, no marker, an unreadable marker, an
  /// undecodable token — every one of them answers `false`. A false negative
  /// costs the RF036 window (short, on the user's own phone); a false positive
  /// signs a real organiser out of their own app.
  Future<bool> isIncompleteRecoverySession() async {
    final session = _supabase.auth.currentSession;
    if (session == null) return false;
    final marked = await _marker.read();
    // Nothing was ever armed → no recovery verify happened on this device.
    // This is what keeps signup-confirm and magic-link sessions untouched.
    if (marked == null) return false;
    if (marked != RecoveryMarker.inFlightSentinel) {
      return sessionIdFromToken(session.accessToken) == marked;
    }
    // Undecodable token → `null` → not false → fails open, nobody signed out.
    return tokenSaysPasswordSignIn(session.accessToken) == false;
  }

  /// Cold-start guard: if the session supabase_flutter just restored is an
  /// abandoned recovery session, sign it out. Returns whether it fired.
  ///
  /// Called once from [bootstrap], between `Supabase.initialize` and `runApp`, so
  /// no widget — and no [OrganiserSession] build — ever observes the session.
  /// A normal persisted session is left completely alone: the signed-in organiser
  /// still skips the sign-in screen on cold start.
  Future<bool> discardIncompleteRecoverySession() async {
    if (!await isIncompleteRecoverySession()) {
      // A marker that did not match anything here never will: any verify it
      // referred to is over. Clearing it is the invariant that a marker NEVER
      // survives a cold start, so a stale one cannot accumulate into a
      // surprise sign-out weeks later.
      await _marker.clear();
      return false;
    }
    // The bound now lives inside [_signOutQuietly] itself (F039 fix) — every
    // caller gets it, not just this one.
    await _signOutQuietly();
    // Disarm ONLY once the session is provably gone. If the sign-out somehow
    // left it behind, the marker must survive so [resolveCurrentPersonId]'s own
    // check still refuses to resolve an organiser from it — that belt is what
    // makes the invariant structural rather than dependent on this sign-out.
    if (_supabase.auth.currentSession == null) await _marker.clear();
    // Fire-and-forget by nature (a breadcrumb is buffered locally, not sent):
    // telemetry must never delay the boot path or fail it. An uninitialised
    // Sentry hub — widget tests, a DSN-less local build — makes it a no-op.
    Sentry.addBreadcrumb(coldStartRecoveryDiscardBreadcrumb());
    return true;
  }

  // ── access-token claim reads (F039) ───────────────────────────────────────
  //
  // Read RAW claim strings rather than gotrue's `AMRMethod` modelling. F038's
  // guard looked correct *because* it went through the enum: the value it named
  // exists in the enum and never in a token. These helpers compare against the
  // exact strings the probe above observed, so what the code asserts and what
  // was measured are the same text. No signature check — the server verifies
  // that; these only ever read claims of a token gotrue already accepted.

  /// The JWT payload of [accessToken], or null if it cannot be read.
  @visibleForTesting
  static Map<String, dynamic>? accessTokenClaims(String accessToken) {
    try {
      final parts = accessToken.split('.');
      if (parts.length != 3) return null;
      // `normalize` handles both the base64url alphabet and the missing padding
      // GoTrue's tokens ship without.
      final json = jsonDecode(
        utf8.decode(base64.decode(base64.normalize(parts[1]))),
      );
      return json is Map<String, dynamic> ? json : null;
    } catch (_) {
      return null;
    }
  }

  /// GoTrue's `session_id` claim — the identity of the session itself, which
  /// the marker stores rather than the access token because a token is replaced
  /// on every refresh. Null when unreadable.
  ///
  /// **Unverified premise (RF039-2):** that `session_id` itself survives a
  /// refresh unchanged. It is not source-read and not measured — unlike the
  /// `amr` claim, which at least has a source read behind it. If it does NOT
  /// survive, the exact-match branch of [isIncompleteRecoverySession] quietly
  /// stops firing for a recovery session that refreshed before the process-kill:
  /// a MISSED CATCH (the fail-open direction — never a wrongful sign-out), which
  /// is precisely why it would go unnoticed. `tool/probe_gotrue_amr.sh` now
  /// measures it (`session_id` before vs after a real refresh) and prints what
  /// to change if the answer is CHANGED.
  @visibleForTesting
  static String? sessionIdFromToken(String accessToken) =>
      accessTokenClaims(accessToken)?['session_id'] as String?;

  /// Whether `amr` says this session came from a real password sign-in.
  /// **Null means "cannot tell"** and is deliberately distinct from `false` —
  /// only a measured `false` is ever allowed to contribute to a sign-out.
  ///
  /// `any`, not "the last entry": a token refresh appends its own `amr` entry,
  /// so the original method must still be found after one.
  ///
  /// An `amr` we cannot fully parse is `null` too, NOT `false` (the RF039-3
  /// zuka-tester gate, A1). gotrue stamps `[{method: …, timestamp: …}]`, but
  /// RFC 8176 itself specifies an array of bare strings — and since the stamped
  /// shape is still unverified by execution (RF039-1), "an entry I cannot read"
  /// has to mean "cannot tell". Reading `["password"]` as `false` would sign a
  /// real organiser out of their own app on the sentinel branch, which is the
  /// one outcome this whole design ranks worst.
  @visibleForTesting
  static bool? tokenSaysPasswordSignIn(String accessToken) {
    final amr = accessTokenClaims(accessToken)?['amr'];
    if (amr is! List || amr.isEmpty) return null;
    if (amr.any((e) => e is! Map || e['method'] is! String)) return null;
    return amr.any((e) => e is Map && e['method'] == 'password');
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
