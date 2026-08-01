import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/rpc_providers.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/recovery_marker.dart';

/// F039 · RF038-1 / RF036 MED-1 — the cold-start recovery guard, made to fire.
///
/// The failure this suite exists to prevent: the app is process-killed inside
/// the seconds-long verify→set-password window of §5A-R. `verifyOTP` has already
/// minted a real, persisted session; `ForgotPasswordScreen.dispose()` — the
/// graceful abandon path — never runs. On the NEXT launch supabase_flutter
/// restores that session and `OrganiserSession.build()` turns it into a
/// signed-in organiser on a device whose owner never proved a password.
///
/// ## Why this suite had to be rewritten (RF038-1)
///
/// F038's guard tested the access token's `amr` claim for `AMRMethod.recovery`,
/// and F038's tests passed because they **authored that value into the fixture
/// and then asserted it was read**. The values these fixtures use instead are:
///
/// ```text
///   POST /verify {type: recovery}     amr = [{"method":"otp"}]   <- NOT "recovery"
///   POST /verify {type: signup}       amr = [{"method":"otp"}]
///   POST /verify {type: magiclink}    amr = [{"method":"otp"}]
///   POST /token?grant_type=password   amr = [{"method":"password"}]
/// ```
///
/// So the old guard could never fire, and "check for `otp` instead" would sign
/// out every newly-confirmed signup and magic-link user.
///
/// ## ⚠ PROVENANCE OF THAT TABLE — UNVERIFIED BY EXECUTION (RF039-1)
///
/// Those four lines come from a **source read** of gotrue-dart and the
/// supabase/auth Go handler (`verifyPost` stamps `models.OTP` for every OTP
/// type), *not* from an executed run against a live server. No session since
/// F039 has been able to run one: Docker is down and `flutter`/`dart` are
/// permission-gated headless. `tool/probe_gotrue_amr.sh` exists to settle it in
/// one command and is **still owed**.
///
/// This label is the point. RF038-1's whole lesson is that a claim about what a
/// SERVER stamps cannot be settled by a test that writes the claim itself — and
/// that is still true of this suite. What these tests genuinely prove is that
/// the detector discriminates recovery from signup-confirm/magic-link **using
/// only the marker**, for tokens that are byte-identical apart from the session
/// id. That property holds whatever `amr` really contains. What they do NOT
/// prove is that `_otpAmr` is the real value; if the probe ever contradicts it,
/// change [_otpAmr] here (one edit re-points every fixture) and re-run.
///
/// **The structural consequence for this suite:** every fixture below uses the
/// same [_otpAmr] for the recovery, signup-confirm AND magic-link sessions.
/// Their tokens are byte-identical apart from the session id. A test can
/// therefore no longer pass by authoring a convenient claim: the
/// discrimination has to come from somewhere the token cannot supply, which is
/// exactly what [RecoveryMarker] is.
///
/// **What is real here.** A real [SupabaseClient] restores real persisted-session
/// blobs through the same `GoTrueClient.recoverSession` supabase_flutter uses on
/// cold start; a real [RecoveryMarker] does real file I/O (only its *directory*
/// is redirected to a temp dir). The only stub is
/// [AuthRepository.resolvePersonId] — the single network leg — so
/// [AuthRepository.resolveCurrentPersonId] and
/// [AuthRepository.discardIncompleteRecoverySession] run for real, guard
/// included.

// ── the claim values (source-read, NOT yet re-measured — see the header) ────

/// What GoTrue stamps for EVERY `POST /verify` — recovery, signup-confirm and
/// magic-link alike. Named once so no fixture can quietly diverge from the
/// probe, and so the day GoTrue changes this, one edit re-points every test.
///
/// UNVERIFIED by execution: read out of the gotrue source, never observed on the
/// wire by any session so far. `tool/probe_gotrue_amr.sh` is owed.
const _otpAmr = ['otp'];

/// What GoTrue stamps for `POST /token?grant_type=password`. Same provenance,
/// same caveat.
const _passwordAmr = ['password'];

// ── crafting a persisted session ────────────────────────────────────────────

String _b64(Object json) =>
    base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');

/// An unsigned JWT carrying [claims]. Nothing client-side verifies the
/// signature (the server does), and the guard only ever reads claims.
String _token(Map<String, dynamic> claims) =>
    '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64(claims)}.sig';

const _uid = '00000000-0000-0000-0000-000000000001';
const _sessionA = 'c5c720d7-7607-47d8-95cd-ed989d303ac1';
const _sessionB = '8afc46c8-7b94-4782-ae1d-657b04aeb273';
final _farFuture =
    DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch ~/ 1000;

/// An access token with the claim set a GoTrue token carries (aal, amr,
/// app_metadata, aud, email, exp, iat, is_anonymous, iss, phone, role,
/// session_id, sub, user_metadata — from the gotrue source, same unexecuted
/// provenance as [_otpAmr]).
String _accessToken({
  List<String> amr = _otpAmr,
  String sessionId = _sessionA,
  bool withAmr = true,
}) =>
    _token({
      'sub': _uid,
      'aud': 'authenticated',
      'role': 'authenticated',
      'exp': _farFuture,
      'aal': 'aal1',
      'session_id': sessionId,
      if (withAmr)
        'amr': [
          for (final m in amr) {'method': m, 'timestamp': 1785572360},
        ],
    });

/// A token carrying [amr] verbatim — for the shapes [_accessToken] cannot
/// express, because it always wraps methods in `{method, timestamp}` maps.
/// Used to pin that an UNREADABLE claim answers null rather than `false`
/// (RF039-3 · A1).
String _tokenWithRawAmr(Object amr) => _token({
      'sub': _uid,
      'aud': 'authenticated',
      'role': 'authenticated',
      'exp': _farFuture,
      'session_id': _sessionA,
      'amr': amr,
    });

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

/// A marker whose directory sits UNDER A REGULAR FILE, so every real file
/// operation on it fails for a real reason. Preferred over throwing a synthetic
/// exception from the resolver: the guard's fail-open promise is about what the
/// filesystem does to it, not about what a stub decides to raise.
Future<RecoveryMarker> _brokenMarker(Directory tmp) async {
  final blocker = File('${tmp.path}/blocker');
  await blocker.writeAsString('not a directory');
  return RecoveryMarker(
    directory: () async => Directory('${blocker.path}/nested'),
  );
}

/// The real repository with ONLY the person-row read stubbed. Everything the
/// guard touches — the restored session, the marker file, the sign-out — is the
/// real thing.
class _StubbedPersonRead extends AuthRepository {
  _StubbedPersonRead(super.client, {required super.recoveryMarker});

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
  late Directory tmp;
  late RecoveryMarker marker;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('f039_recovery_marker');
    // REAL marker, real files — only the directory is redirected. A fake store
    // here would be a fake of the one thing that has to survive a process kill.
    marker = RecoveryMarker(directory: () async => tmp);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  AuthRepository repo(SupabaseClient c) =>
      AuthRepository(c, recoveryMarker: marker);

  // ── the claim readers, against the shape the probe will confirm ───────────

  group('access-token claim reads (F039, pinned to _otpAmr)', () {
    test('a real recovery-verify token does NOT say password sign-in', () {
      // This is the finding that killed F038's guard, expressed as a test: the
      // token a recovery verify mints is stamped `otp`, indistinguishable from
      // signup-confirm and magic-link.
      expect(
        AuthRepository.tokenSaysPasswordSignIn(_accessToken(amr: _otpAmr)),
        isFalse,
      );
    });

    test('a real password sign-in token DOES', () {
      expect(
        AuthRepository.tokenSaysPasswordSignIn(_accessToken(amr: _passwordAmr)),
        isTrue,
      );
    });

    test('a refreshed password session still reads as a password sign-in', () {
      // A token refresh APPENDS its own amr entry, so `password` stops being
      // the last one. Matching on "any" is what keeps a long-lived signed-in
      // organiser protected from the sentinel branch.
      expect(
        AuthRepository.tokenSaysPasswordSignIn(
          _accessToken(amr: ['password', 'token_refresh']),
        ),
        isTrue,
      );
    });

    test('no amr claim → null, which is NOT false (fail open)', () {
      // The distinction is load-bearing: only a measured `false` may ever
      // contribute to signing somebody out.
      expect(
        AuthRepository.tokenSaysPasswordSignIn(_accessToken(withAmr: false)),
        isNull,
      );
    });

    test('an amr shape we cannot read → null, NEVER false (RF039-3 · A1)', () {
      // The teeth for the gate finding: `false` is the value that contributes
      // to a sign-out, so every unreadable shape must answer null instead.
      // `["password"]` is RFC 8176's own bare-string form — and since the shape
      // gotrue really stamps is still unverified (RF039-1), guessing wrong here
      // must cost a missed catch, not a real organiser's session.
      for (final amr in <Object>[
        ['password'], // bare strings, per the RFC
        <Object>[], // present but empty
        [
          {'amr': 'password'} // an entry with no `method` key at all
        ],
        [
          {'method': 'password'},
          'token_refresh', // one unreadable entry poisons the whole claim
        ],
      ]) {
        expect(
          AuthRepository.tokenSaysPasswordSignIn(_tokenWithRawAmr(amr)),
          isNull,
          reason: 'unreadable amr $amr must not read as "not a sign-in"',
        );
      }
    });

    test('an undecodable token → null on both readers', () {
      expect(AuthRepository.tokenSaysPasswordSignIn('not.a.jwt'), isNull);
      expect(AuthRepository.sessionIdFromToken('not.a.jwt'), isNull);
      expect(AuthRepository.sessionIdFromToken(''), isNull);
    });

    test('session_id is read off the token', () {
      expect(
        AuthRepository.sessionIdFromToken(_accessToken(sessionId: _sessionB)),
        _sessionB,
      );
    });
  });

  // ── the detector ──────────────────────────────────────────────────────────

  group('AuthRepository.isIncompleteRecoverySession', () {
    test('a recovery-minted session IS recognised', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(sessionId: _sessionA));
      // What verifyRecoveryCode does on success — via the REAL method.
      await repo(c).markRecoverySessionMinted(c.auth.currentSession!);

      expect(c.auth.currentSession, isNotNull,
          reason: 'the fixture must actually restore, or nothing is tested');
      expect(await repo(c).isIncompleteRecoverySession(), isTrue);
    });

    test('a SIGNUP-CONFIRM session is not — despite an identical token',
        () async {
      // The token here is byte-identical to the recovery one above (amr=otp).
      // Only the absence of a marker separates them, which is the whole point:
      // this is the case "check for AMRMethod.otp" would have broken.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _otpAmr));

      expect(await repo(c).isIncompleteRecoverySession(), isFalse,
          reason: 'a newly-confirmed organiser must never be signed out');
    });

    test('a MAGIC-LINK session is not — also an identical token', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _otpAmr));

      expect(await repo(c).isIncompleteRecoverySession(), isFalse);
    });

    test('a PASSWORD sign-in session is not', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _passwordAmr));

      expect(await repo(c).isIncompleteRecoverySession(), isFalse);
    });

    test('a marker for a DIFFERENT session does not fire', () async {
      // The organiser abandoned a reset, then signed in properly. The stale
      // marker names a session that is no longer the current one.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(
          c, _accessToken(amr: _passwordAmr, sessionId: _sessionB));
      await marker.write(_sessionA);

      expect(await repo(c).isIncompleteRecoverySession(), isFalse);
    });

    test('a recovery session that has since REFRESHED still reads as one',
        () async {
      // This proves the CODE handles a stable session_id correctly. It does NOT
      // prove GoTrue supplies one — that premise (RF039-2) is unmeasured, and
      // `tool/probe_gotrue_amr.sh` now measures it (before/after a real
      // refresh). If the probe says CHANGED, this test keeps passing while the
      // real refreshed-then-killed case stops being caught — so read the probe,
      // not this test, for that claim.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(
        c,
        _accessToken(amr: ['otp', 'token_refresh'], sessionId: _sessionA),
      );
      await marker.write(_sessionA);

      expect(await repo(c).isIncompleteRecoverySession(), isTrue);
    });

    group('killed INSIDE the verify round-trip (the sentinel branch)', () {
      test('an otp-minted session is caught', () async {
        // The app died before it learned the session id, so the marker still
        // holds the sentinel. The session is stamped `otp` → not a sign-in.
        final c = _client();
        addTearDown(c.dispose);
        await _coldStartWith(c, _accessToken(amr: _otpAmr));
        await marker.write(RecoveryMarker.inFlightSentinel);

        expect(await repo(c).isIncompleteRecoverySession(), isTrue);
      });

      test('a real password sign-in is NEVER signed out', () async {
        // The one value the token does distinguish, used as the safety floor.
        final c = _client();
        addTearDown(c.dispose);
        await _coldStartWith(c, _accessToken(amr: _passwordAmr));
        await marker.write(RecoveryMarker.inFlightSentinel);

        expect(await repo(c).isIncompleteRecoverySession(), isFalse,
            reason: 'a false positive signs an organiser out of their own app');
      });

      test('fails OPEN: a token with no amr claim signs nobody out', () async {
        final c = _client();
        addTearDown(c.dispose);
        await _coldStartWith(c, _accessToken(withAmr: false));
        await marker.write(RecoveryMarker.inFlightSentinel);

        expect(await repo(c).isIncompleteRecoverySession(), isFalse);
      });
    });

    test('no marker → false even for an otp session (the common cold start)',
        () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _otpAmr));

      expect(await repo(c).isIncompleteRecoverySession(), isFalse);
    });

    test('armed marker but no session → false (nothing to guard)', () async {
      final c = _client();
      addTearDown(c.dispose);
      await marker.write(RecoveryMarker.inFlightSentinel);

      expect(await repo(c).isIncompleteRecoverySession(), isFalse);
    });

    test('signed out → false', () async {
      final c = _client();
      addTearDown(c.dispose);

      expect(await repo(c).isIncompleteRecoverySession(), isFalse);
    });

    test('fails OPEN when the marker directory is unusable', () async {
      // An I/O failure must read as "nothing in flight", never as "sign out".
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _otpAmr));
      final broken = AuthRepository(c, recoveryMarker: await _brokenMarker(tmp));

      expect(await broken.isIncompleteRecoverySession(), isFalse);
    });
  });

  // ── the marker itself (real files) ────────────────────────────────────────

  group('RecoveryMarker (real file I/O)', () {
    test('write → read → clear round-trips and survives a new instance',
        () async {
      // "Survives a new instance" is the process-kill property in miniature:
      // nothing is held in memory.
      await marker.write(_sessionA);
      expect(await RecoveryMarker(directory: () async => tmp).read(), _sessionA);

      await marker.clear();
      expect(await RecoveryMarker(directory: () async => tmp).read(), isNull);
    });

    test('an unset marker reads null, and clearing one is a no-op', () async {
      expect(await marker.read(), isNull);
      await marker.clear();
      expect(await marker.read(), isNull);
    });

    test('an unusable directory never throws — reads null, writes swallow',
        () async {
      final broken = await _brokenMarker(tmp);
      await broken.write(_sessionA); // must not throw: a reset must still work
      await broken.clear();
      expect(await broken.read(), isNull);
    });

    test('the marker carries no PII', () async {
      // It holds a sentinel or a GoTrue session id — never an email, uid or
      // token. Pinned because "just log the email to debug it once" is exactly
      // how an auth breadcrumb grows an identifier.
      await marker.write(RecoveryMarker.inFlightSentinel);
      final onDisk = await File('${tmp.path}/${RecoveryMarker.fileName}')
          .readAsString();
      expect(onDisk, RecoveryMarker.inFlightSentinel);
      expect(onDisk, isNot(contains('@')));
      expect(onDisk, isNot(contains(_uid)));
    });
  });

  // ── the boot guard ───────────────────────────────────────────────────────

  group('AuthRepository.discardIncompleteRecoverySession (the boot guard)', () {
    test('an abandoned recovery session is signed out at cold start', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(sessionId: _sessionA));
      final auth = repo(c);
      await auth.markRecoverySessionMinted(c.auth.currentSession!);

      expect(await auth.discardIncompleteRecoverySession(), isTrue);
      expect(c.auth.currentSession, isNull);
      expect(auth.hasAuthSession, isFalse,
          reason: 'a process-kill mid-reset must not hand back a live session');
      expect(await marker.read(), isNull,
          reason: 'the marker is spent once the session is provably gone');
    });

    test('a normal persisted session is left completely alone', () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _passwordAmr));
      final auth = repo(c);

      expect(await auth.discardIncompleteRecoverySession(), isFalse);
      expect(auth.hasAuthSession, isTrue,
          reason: 'the signed-in organiser still skips the sign-in screen');
    });

    test('a newly-confirmed signup session is left alone too', () async {
      // The regression "check AMRMethod.otp instead" would have caused.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _otpAmr));
      final auth = repo(c);

      expect(await auth.discardIncompleteRecoverySession(), isFalse);
      expect(auth.hasAuthSession, isTrue);
    });

    test('a stale marker NEVER survives a cold start', () async {
      // Otherwise a marker left by a verify that went nowhere could ambush a
      // sign-in weeks later.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _passwordAmr));
      await marker.write(_sessionB);

      expect(await repo(c).discardIncompleteRecoverySession(), isFalse);
      expect(await marker.read(), isNull);
    });

    test('signed out cold start is a no-op', () async {
      final c = _client();
      addTearDown(c.dispose);

      expect(await repo(c).discardIncompleteRecoverySession(), isFalse);
    });

    test('the fired-guard breadcrumb carries nothing identifying (RF038-2)',
        () {
      // The guard is silent by design, so field incidence is unmeasurable
      // without this breadcrumb — and a breadcrumb on an auth path is exactly
      // where an email or a uid would get added "just to debug it once".
      final b = AuthRepository.coldStartRecoveryDiscardBreadcrumb();

      expect(b.category, 'auth');
      expect(b.level, SentryLevel.info);
      expect(b.message, 'cold-start: discarded incomplete recovery session');
      // The teeth: an identifier in a log is an identifier in someone's hands.
      expect(b.data, anyOf(isNull, isEmpty));
    });
  });

  // ── arming and disarming, through the real reset methods ─────────────────

  group('arming (real verifyRecoveryCode / discardRecoverySession)', () {
    test('a FAILED verify leaves no marker behind', () async {
      // Arm-before-the-call is only safe if every failure disarms: the server
      // minted nothing, so a lingering marker could only be a false positive.
      final c = _client();
      addTearDown(c.dispose);

      // A real verifyOTP against an unreachable host. `throwsA(anything)`
      // deliberately: which transport exception the http client raises is not
      // this test's claim — the claim is the line after it, that no armed
      // marker survives a verify that minted nothing.
      await expectLater(
        repo(c).verifyRecoveryCode('ann@example.com', '123456'),
        throwsA(anything),
      );
      expect(await marker.read(), isNull);
    });

    test('the graceful abandon path disarms', () async {
      // ForgotPasswordScreen.dispose() → discardRecoverySession(). If this left
      // the marker armed, walking away from a reset would sign the user out on
      // their next launch.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(sessionId: _sessionA));
      final auth = repo(c);
      await auth.markRecoverySessionMinted(c.auth.currentSession!);

      await auth.discardRecoverySession();
      expect(await marker.read(), isNull);
      expect(c.auth.currentSession, isNull);
    });

    test('markRecoverySessionMinted stores the session id, not the token',
        () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(sessionId: _sessionB));

      await repo(c).markRecoverySessionMinted(c.auth.currentSession!);
      expect(await marker.read(), _sessionB);
    });
  });

  // ── cold start → organiser identity ──────────────────────────────────────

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
      await _coldStartWith(c, _accessToken(sessionId: _sessionA));
      final auth = _StubbedPersonRead(c, recoveryMarker: marker);
      await auth.markRecoverySessionMinted(c.auth.currentSession!);

      final container = await coldStart(c, auth);
      expect(await container.read(organiserSessionProvider.future), isNull);
      expect(auth.personReads, 0,
          reason: 'an abandoned recovery session must never resolve a Person');
    });

    test('(b) normal persisted session → organiser identity still resolves',
        () async {
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _passwordAmr));
      final auth = _StubbedPersonRead(c, recoveryMarker: marker);

      final container = await coldStart(c, auth);
      expect(await container.read(organiserSessionProvider.future), 'person-1');
      expect(auth.personReads, 1);
    });

    test('(c) newly-confirmed signup session → still resolves', () async {
      // The no-sign-out-regression case for the token the recovery session
      // also carries.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(amr: _otpAmr));
      final auth = _StubbedPersonRead(c, recoveryMarker: marker);

      final container = await coldStart(c, auth);
      expect(await container.read(organiserSessionProvider.future), 'person-1');
    });

    test('the guard short-circuits resolveCurrentPersonId directly too',
        () async {
      // Belt to the bootstrap braces: even if the boot sign-out were slow or
      // failed, the cold-start resolve itself refuses a recovery session. This
      // is what makes the invariant structural rather than timing-dependent.
      final c = _client();
      addTearDown(c.dispose);
      await _coldStartWith(c, _accessToken(sessionId: _sessionA));
      final auth = _StubbedPersonRead(c, recoveryMarker: marker);
      await auth.markRecoverySessionMinted(c.auth.currentSession!);

      expect(await auth.resolveCurrentPersonId(), isNull);
      expect(auth.personReads, 0);
    });
  });
}
