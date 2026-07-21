import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';

/// The minimal organiser identity surface (A-minimal, founder-confirmed F002):
/// native Supabase Auth **sign-IN only**. No sign-up, no password reset, no
/// Person provisioning — those need a migration + zuka-security and are the
/// logged F003 candidate. The three Go-Live RPCs all resolve the caller via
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
      return await _resolvePersonId(uid);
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
  Future<String?> resolveCurrentPersonId() async {
    final uid = _supabase.auth.currentUser?.id;
    if (uid == null) return null;
    try {
      return await _resolvePersonId(uid);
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

  Future<void> signOut() => _supabase.auth.signOut();

  /// `person_select_own` RLS returns exactly the caller's own row. Bounded by the
  /// same 10s ceiling as the RPC wrapper (RF002-F1) so a reachable-but-wedged
  /// gateway can never hang sign-in or cold-start on this identity-path read — the
  /// timeout throws `TimeoutException`, which `signIn` maps to an offline failure.
  Future<String?> _resolvePersonId(String uid) async {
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
  const AuthFailure(this.userMessage, {this.isNetwork = false});
  final String userMessage;
  final bool isNetwork;

  @override
  String toString() => 'AuthFailure(network: $isNetwork, "$userMessage")';
}
