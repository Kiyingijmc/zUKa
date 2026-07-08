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

  /// The signed-in auth user, or null.
  User? get currentUser => _supabase.auth.currentUser;

  /// Sign in with email + password. On success, resolves and returns the
  /// caller's `person.id`. Throws [AuthFailure] with user-safe copy otherwise.
  Future<String> signIn(String email, String password) async {
    try {
      final res = await _supabase.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final uid = res.user?.id;
      if (uid == null) {
        throw const AuthFailure('That email and password don’t match.');
      }
      final personId = await _resolvePersonId(uid);
      if (personId == null) {
        // A valid auth account with no linked Person can't organise (the RPCs
        // 42501). In F002 the dev seed guarantees the link; surface honestly.
        throw const AuthFailure(
          'This account isn’t set up to host yet.',
        );
      }
      return personId;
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

/// A user-safe auth failure (mirrors [ZukaRpcException]'s shape for the RPC
/// side, so screens handle both the same way).
class AuthFailure implements Exception {
  const AuthFailure(this.userMessage, {this.isNetwork = false});
  final String userMessage;
  final bool isNetwork;

  @override
  String toString() => 'AuthFailure(network: $isNetwork, "$userMessage")';
}
