import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/rpc_providers.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';

/// F038 · RF036 MED-1 — the cold-start recovery guard.
///
/// The failure this suite exists to prevent: the app is process-killed inside
/// the seconds-long verify→set-password window of §5A-R. `verifyOTP` has already
/// minted a real, persisted session; `ForgotPasswordScreen.dispose()` — the
/// graceful abandon path — never runs. On the NEXT launch supabase_flutter
/// restores that session and, before this guard, `OrganiserSession.build()`
/// turned it into a signed-in organiser on a device whose owner never proved a
/// password.
///
/// **These tests drive real gotrue, not a fake of it.** A real [SupabaseClient]
/// restores a real persisted-session blob through the same
/// `GoTrueClient.recoverSession` call supabase_flutter uses on cold start, and
/// the guard reads the real `amr` claim off it. The ONLY thing stubbed is
/// [AuthRepository.resolvePersonId] — the single network leg — so
/// [AuthRepository.resolveCurrentPersonId] runs for real, guard included. A fake
/// that re-implemented the guard would only ever prove that the fake believes it
/// (the RF003B-F1 lesson).

// ── crafting a persisted session ────────────────────────────────────────────

String _b64(Object json) =>
    base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

/// An unsigned JWT carrying [claims]. Nothing client-side verifies the
/// signature (the server does), and the guard only ever reads claims.
String _token(Map<String, dynamic> claims) =>
    '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64(claims)}.sig';

/// An access token whose `amr` says the session was obtained by [methods].
/// `'recovery'` is what GoTrue stamps for a `verifyOTP(type: recovery)` — the
/// value gotrue models as [AMRMethod.recovery]; `'password'` is a real sign-in.
String _accessToken({List<String>? amr}) => _token({
      'sub': _uid,
      'aud': 'authenticated',
      'role': 'authenticated',
      'exp': _farFuture,
      'aal': 'aal1',
      if (amr != null)
        'amr': [
          for (final m in amr) {'method': m, 'timestamp': 1700000000},
        ],
    });

const _uid = '00000000-0000-0000-0000-000000000001';
final _farFuture =
    DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch ~/ 1000;

/// The blob supabase_flutter persists and replays on cold start. Deliberately
/// far from expiry so restoring it triggers no refresh (which would be network).
String _persistedSession(String accessToken) => jsonEncode({
      'access_token': accessToken,
      'token_type': 'bearer',
      'expires_in': const Duration(days: 1).inSeconds,
      'expires_at': _farFuture,
      'refresh_token': 'refresh-token',
      'user': {
        'id': _uid,
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': 'ann@example.com',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-07-01T00:00:00.000Z',
      },
    });

/// A client that never reaches a network. `autoRefreshToken: false` because the
/// default GoTrueClient starts a periodic refresh timer that outlives the test
/// and trips the pending-timer invariant (the GoTrue-timer-leak class — same
/// idiom as organiser_password_reset_test).
SupabaseClient _client() => SupabaseClient(
      'http://localhost:1',
      'anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

/// Replays [accessToken] through the exact call supabase_flutter makes on cold
/// start, so the session under test is restored the way a real one is.
Future<void> _coldStartWith(SupabaseClient c, String accessToken) async {
  await c.auth.recoverSession(_persistedSession(accessToken));
}

/// The real repository with ONLY the person-row read stubbed. Everything the
/// guard touches — the restored session, the `amr` decode, the sign-out — is the
/// real thing.
class _StubbedPersonRead extends AuthRepository {
  _StubbedPersonRead(super.client);

  /// How many times the identity read actually went out. A recovery session must
  /// leave this at 0: the point is that no organiser is ever resolved from it.
  int personReads = 0;

  @override
  Future<String?> resolvePersonId(String uid) async {
    personReads++;
    return 'person-1';
  }
}

void main() {
  group('AuthRepository.isRecoverySession (the `amr` signal)', () {
    test('a restored RECOVERY session is recognised', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['recovery']));

      expect(c.auth.currentSession, isNotNull,
          reason: 'the fixture must actually restore, or nothing is tested');
      expect(AuthRepository(c).isRecoverySession, isTrue);
    });

    test('a restored PASSWORD session is NOT — no cold-start regression',
        () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['password']));

      expect(AuthRepository(c).isRecoverySession, isFalse);
    });

    test('a sign-UP session is not mistaken for a recovery one', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['email/signup']));

      expect(AuthRepository(c).isRecoverySession, isFalse);
    });

    test('a recovery session that has since REFRESHED still reads as one',
        () async {
      // A token refresh appends its own amr entry, so the recovery entry stops
      // being the last one. Matching on "any", not "the latest", is what keeps a
      // long-lived abandoned session caught.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(
          c, _accessToken(amr: ['recovery', 'token_refresh']));

      expect(AuthRepository(c).isRecoverySession, isTrue);
    });

    test('fails OPEN: a token with no amr claim signs nobody out', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken());

      expect(AuthRepository(c).isRecoverySession, isFalse,
          reason: 'a false positive would sign every organiser out on boot');
    });

    test('fails OPEN: an undecodable access token signs nobody out', () async {
      final c = _client();
      addTearDown(c.dispose);
      try {
        await _coldStartWith(c, 'not.a.jwt');
      } catch (_) {
        // gotrue may refuse to restore it at all — also an acceptable outcome;
        // what must NOT happen either way is us deciding it is a recovery
        // session and signing a real organiser out over an unreadable token.
      }

      expect(AuthRepository(c).isRecoverySession, isFalse);
    });

    test('signed out → false (nothing to guard)', () async {
      final c = _client();
      addTearDown(c.dispose);

      expect(AuthRepository(c).isRecoverySession, isFalse);
    });
  });

  group('AuthRepository.discardIncompleteRecoverySession (the boot guard)', () {
    test('an abandoned recovery session is signed out at cold start', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['recovery']));
      final auth = AuthRepository(c);

      expect(await auth.discardIncompleteRecoverySession(), isTrue);
      expect(c.auth.currentSession, isNull);
      expect(auth.hasAuthSession, isFalse,
          reason: 'a process-kill mid-reset must not hand back a live session');
    });

    test('a normal persisted session is left completely alone', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['password']));
      final auth = AuthRepository(c);

      expect(await auth.discardIncompleteRecoverySession(), isFalse);
      expect(auth.hasAuthSession, isTrue,
          reason: 'the signed-in organiser still skips the sign-in screen');
    });

    test('signed out cold start is a no-op', () async {
      final c = _client();
      addTearDown(c.dispose);

      expect(await AuthRepository(c).discardIncompleteRecoverySession(),
          isFalse);
    });

    test('the fired-guard breadcrumb carries nothing identifying (RF038-2)',
        () {
      // The guard is silent by design, so field incidence is unmeasurable
      // without this breadcrumb — and a breadcrumb on an auth path is exactly
      // where an email or a uid would get added "just to debug it once".
      // Pinned as a pure factory (not by reading a live hub, whose widget-test
      // wiring is unreliable — the RF037-3/B precedent).
      final b = AuthRepository.coldStartRecoveryDiscardBreadcrumb();

      expect(b.category, 'auth');
      expect(b.level, SentryLevel.info);
      expect(b.message, 'cold-start: discarded incomplete recovery session');
      // The teeth: an identifier in a log is an identifier in someone's hands.
      // No `data` map AT ALL is the strongest form of that guarantee — adding
      // one fails here rather than shipping quietly.
      expect(b.data, anyOf(isNull, isEmpty));
    });
  });

  group('cold start → organiser identity', () {
    /// The bootstrap ordering, reproduced: restore the session, run the guard,
    /// THEN let the provider graph resolve.
    Future<ProviderContainer> coldStart(
      SupabaseClient c,
      _StubbedPersonRead auth,
    ) async {
      await auth.discardIncompleteRecoverySession();
      final container = ProviderContainer(overrides: [
        supabaseClientProvider.overrideWithValue(c),
        authRepositoryProvider.overrideWithValue(auth),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    test('(a) incomplete recovery session → signed out, no organiser resolved',
        () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['recovery']));
      final auth = _StubbedPersonRead(c);

      final container = await coldStart(c, auth);
      expect(await container.read(organiserSessionProvider.future), isNull);
      expect(auth.personReads, 0,
          reason: 'an abandoned recovery session must never resolve a Person');
    });

    test('(b) normal persisted session → organiser identity still resolves',
        () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['password']));
      final auth = _StubbedPersonRead(c);

      final container = await coldStart(c, auth);
      expect(await container.read(organiserSessionProvider.future), 'person-1');
      expect(auth.personReads, 1);
    });

    test('the guard short-circuits resolveCurrentPersonId directly too',
        () async {
      // Belt to the bootstrap braces: even if the boot sign-out were slow or
      // failed, the cold-start resolve itself refuses a recovery session. This
      // is what makes the invariant structural rather than timing-dependent.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: ['recovery']));
      final auth = _StubbedPersonRead(c);

      expect(await auth.resolveCurrentPersonId(), isNull);
      expect(auth.personReads, 0);
    });
  });
}
