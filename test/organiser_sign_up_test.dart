import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';
import 'package:zuka/features/organiser/sign_up_screen.dart';

/// Throwaway client for the fakes — never hits the network (F001/F002 idiom).
final _dummy = SupabaseClient('http://localhost', 'k');

final _fakeUser = User.fromJson(<String, dynamic>{
  'id': 'u1',
  'app_metadata': <String, dynamic>{},
  'user_metadata': <String, dynamic>{},
  'aud': 'authenticated',
  'created_at': '2026-07-08T00:00:00Z',
})!;

/// Fakes the §5D auth leg: [signUp] (with a settable result/failure), the
/// [currentUser] gate the provision-ambiguity retry depends on, and the
/// confirm-then-provision [signIn] path ([signInPersonId] / [pending]).
class FakeAuthSU extends AuthRepository {
  FakeAuthSU({
    this.signUpResult,
    this.signUpFailure,
    this.signInPersonId,
    this.signInFailure,
    this.pending,
  }) : super(_dummy);

  final SignUpResult? signUpResult;
  final AuthFailure? signUpFailure;

  /// What [signIn] resolves: null models an authed account with no linked Person
  /// (the first confirmed sign-in) → the orchestrator provisions from [pending].
  final String? signInPersonId;
  final AuthFailure? signInFailure;
  final PendingRegistration? pending;

  bool _signedIn = false;
  int signUpCount = 0;
  int signInCount = 0;
  bool? lastStashedConsentData;
  bool? lastStashedConsentMarketing;

  @override
  User? get currentUser => _signedIn ? _fakeUser : null;

  @override
  Future<SignUpResult> signUp(
    String email,
    String password,
    String displayName, {
    required bool consentDataProcessing,
    required bool consentMarketing,
  }) async {
    signUpCount++;
    lastStashedConsentData = consentDataProcessing;
    lastStashedConsentMarketing = consentMarketing;
    if (signUpFailure != null) throw signUpFailure!;
    final r = signUpResult ?? const SignUpResult(hasSession: true);
    if (r.hasSession) _signedIn = true; // an auth session now exists
    return r;
  }

  @override
  Future<String?> signIn(String email, String password) async {
    signInCount++;
    if (signInFailure != null) throw signInFailure!;
    _signedIn = true;
    return signInPersonId; // null → authed but no Person yet
  }

  @override
  PendingRegistration? readPendingRegistration() => pending;

  @override
  Future<String?> resolveCurrentPersonId() async => null; // signed out at build
}

/// Fakes the `register_person` RPC leg.
class FakeOrgRepoSU extends OrganiserRepository {
  FakeOrgRepoSU() : super(ZukaRpcClient(_dummy), _dummy);

  int registerCount = 0;
  ZukaRpcException? registerError;
  String registerPersonId = 'person-su-1';
  String? lastDisplayName;
  bool? lastConsentData;
  bool? lastConsentMarketing;

  @override
  Future<String> registerPerson({
    required String displayName,
    required bool consentDataProcessing,
    required bool consentMarketing,
  }) async {
    registerCount++;
    lastDisplayName = displayName;
    lastConsentData = consentDataProcessing;
    lastConsentMarketing = consentMarketing;
    if (registerError != null) throw registerError!;
    return registerPersonId;
  }
}

/// A [ZukaRpcClient] that throws [failCode] on the first [failTimes] calls, then
/// returns [result] — exercises [OrganiserRepository]'s real 40001 retry-once
/// (the fake sits at the RPC boundary, so the retry logic under test runs).
class _FlakyRpc extends ZukaRpcClient {
  _FlakyRpc({
    required this.failCode,
    required this.failTimes,
    required this.result,
  }) : super(_dummy);

  final String failCode;
  final int failTimes;
  final String result;
  int calls = 0;

  @override
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async {
    calls++;
    if (calls <= failTimes) {
      throw ZukaRpcException(userMessage: 'contended', rawCode: failCode);
    }
    return result;
  }
}

Future<ProviderContainer> _container(
    FakeAuthSU auth, FakeOrgRepoSU repo) async {
  final c = ProviderContainer(overrides: [
    authRepositoryProvider.overrideWithValue(auth),
    organiserRepositoryProvider.overrideWithValue(repo),
  ]);
  addTearDown(c.dispose);
  await c.read(organiserSessionProvider.future); // initial (null) resolve
  return c;
}

Future<void> _pumpSignUp(
    WidgetTester tester, FakeAuthSU auth, FakeOrgRepoSU repo) {
  return tester.pumpWidget(ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(auth),
      organiserRepositoryProvider.overrideWithValue(repo),
    ],
    child: const MaterialApp(home: SignUpScreen()),
  ));
}

void main() {
  group('OrganiserSession.signUp (§5D provisioning flow)', () {
    Future<void> call(ProviderContainer c) =>
        c.read(organiserSessionProvider.notifier).signUp(
              email: 'ann@example.com',
              password: 'password1',
              displayName: 'Ann Organiser',
              consentData: true,
              consentMarketing: false,
            );

    test('auth session + register_person → session flips to the person id',
        () async {
      final auth = FakeAuthSU(signUpResult: const SignUpResult(hasSession: true));
      final repo = FakeOrgRepoSU()..registerPersonId = 'p-9';
      final c = await _container(auth, repo);

      await call(c);

      expect(c.read(organiserSessionProvider).valueOrNull, 'p-9');
      expect(auth.signUpCount, 1);
      expect(repo.registerCount, 1);
      expect(repo.lastConsentMarketing, isFalse);
      // Consent is stashed at sign-up so a confirm-then-provision sign-in has it.
      expect(auth.lastStashedConsentData, isTrue);
      expect(repo.lastConsentData, isTrue);
    });

    test('email confirmation pending (no session) → AuthFailure, no provision',
        () async {
      final auth =
          FakeAuthSU(signUpResult: const SignUpResult(hasSession: false));
      final repo = FakeOrgRepoSU();
      final c = await _container(auth, repo);

      await expectLater(call(c), throwsA(isA<AuthFailure>()));
      expect(repo.registerCount, 0, reason: 'no session → do not provision yet');
      expect(c.read(organiserSessionProvider).valueOrNull, isNull);
    });

    test('duplicate email surfaces AuthFailure, no provision', () async {
      final auth = FakeAuthSU(
          signUpFailure: const AuthFailure(
              'That email’s already registered — sign in instead.'));
      final repo = FakeOrgRepoSU();
      final c = await _container(auth, repo);

      await expectLater(call(c), throwsA(isA<AuthFailure>()));
      expect(repo.registerCount, 0);
      expect(c.read(organiserSessionProvider).valueOrNull, isNull);
    });

    test(
        'provision-ambiguity: a retry SKIPS signUp and re-provisions idempotently',
        () async {
      final auth = FakeAuthSU(signUpResult: const SignUpResult(hasSession: true));
      final repo = FakeOrgRepoSU()
        ..registerPersonId = 'p-5'
        ..registerError =
            const ZukaRpcException(userMessage: 'net', isNetwork: true);
      final c = await _container(auth, repo);

      // First attempt: auth session created, register_person drops.
      await expectLater(call(c), throwsA(isA<ZukaRpcException>()));
      expect(auth.signUpCount, 1);
      expect(repo.registerCount, 1);
      expect(c.read(organiserSessionProvider).valueOrNull, isNull);

      // Retry: currentUser is now non-null → signUp must NOT run again; the
      // idempotent register_person succeeds and flips the session.
      repo.registerError = null;
      await call(c);
      expect(auth.signUpCount, 1, reason: 'must not create a second account');
      expect(repo.registerCount, 2);
      expect(c.read(organiserSessionProvider).valueOrNull, 'p-5');
    });
  });

  group('OrganiserSession.signIn (§5D confirm-then-provision)', () {
    Future<void> doSignIn(ProviderContainer c) =>
        c.read(organiserSessionProvider.notifier).signIn('ann@example.com', 'pw');

    test('linked Person → flips to it, never provisions', () async {
      final auth = FakeAuthSU(signInPersonId: 'p-existing');
      final repo = FakeOrgRepoSU();
      final c = await _container(auth, repo);

      await doSignIn(c);

      expect(c.read(organiserSessionProvider).valueOrNull, 'p-existing');
      expect(repo.registerCount, 0, reason: 'already linked → no provision');
    });

    test('first confirmed sign-in: no Person + stashed consent → provisions once',
        () async {
      final auth = FakeAuthSU(
        signInPersonId: null, // authed, no Person yet
        pending: const PendingRegistration(
            displayName: 'Ann Organiser', consentMarketing: true),
      );
      final repo = FakeOrgRepoSU()..registerPersonId = 'p-new';
      final c = await _container(auth, repo);

      await doSignIn(c);

      expect(c.read(organiserSessionProvider).valueOrNull, 'p-new');
      expect(repo.registerCount, 1, reason: 'provisioned exactly once');
      expect(repo.lastDisplayName, 'Ann Organiser');
      expect(repo.lastConsentData, isTrue);
      expect(repo.lastConsentMarketing, isTrue,
          reason: 'stashed marketing consent flows through');
    });

    test('no Person + NO stashed consent → honest dead-end, never fabricates',
        () async {
      final auth = FakeAuthSU(signInPersonId: null, pending: null);
      final repo = FakeOrgRepoSU();
      final c = await _container(auth, repo);

      await expectLater(doSignIn(c), throwsA(isA<AuthFailure>()));
      expect(repo.registerCount, 0, reason: 'DPPA: never default consent true');
      expect(c.read(organiserSessionProvider).valueOrNull, isNull);
    });
  });

  group('OrganiserRepository.registerPerson (40001 retry-once)', () {
    test('retries a 40001 once (idempotent), then succeeds', () async {
      final rpc = _FlakyRpc(failCode: '40001', failTimes: 1, result: 'p-retry');
      final repo = OrganiserRepository(rpc, _dummy);

      final id = await repo.registerPerson(
          displayName: 'A', consentDataProcessing: true, consentMarketing: false);

      expect(id, 'p-retry');
      expect(rpc.calls, 2, reason: 'one retry after the retriable 40001');
    });

    test('a second 40001 is surfaced, not retried again', () async {
      final rpc = _FlakyRpc(failCode: '40001', failTimes: 2, result: 'p');
      final repo = OrganiserRepository(rpc, _dummy);

      await expectLater(
        repo.registerPerson(
            displayName: 'A', consentDataProcessing: true, consentMarketing: false),
        throwsA(isA<ZukaRpcException>()),
      );
      expect(rpc.calls, 2, reason: 'exactly one retry, never a blanket loop');
    });

    test('a non-40001 error is NOT retried', () async {
      final rpc = _FlakyRpc(failCode: '23514', failTimes: 1, result: 'p');
      final repo = OrganiserRepository(rpc, _dummy);

      await expectLater(
        repo.registerPerson(
            displayName: 'A', consentDataProcessing: true, consentMarketing: false),
        throwsA(isA<ZukaRpcException>()),
      );
      expect(rpc.calls, 1, reason: 'only 40001 is retriable');
    });
  });

  group('SignUpScreen (§5D states)', () {
    testWidgets('empty form blocks submit, shows a field error, fires no network',
        (tester) async {
      final auth = FakeAuthSU();
      final repo = FakeOrgRepoSU();
      await _pumpSignUp(tester, auth, repo);

      // The primary sits below the fold in a SingleChildScrollView.
      await tester.ensureVisible(find.text('Create account'));
      await tester.pump();
      await tester.tap(find.text('Create account'));
      await tester.pump();

      expect(find.text('Tell us who’s hosting.'), findsOneWidget);
      expect(auth.signUpCount, 0, reason: 'invalid form fires no auth call');
      expect(repo.registerCount, 0);
    });

    testWidgets('data-processing consent is required before any network',
        (tester) async {
      final auth = FakeAuthSU();
      final repo = FakeOrgRepoSU();
      await _pumpSignUp(tester, auth, repo);

      await tester.enterText(find.byType(TextField).at(0), 'Ann Organiser');
      await tester.enterText(find.byType(TextField).at(1), 'ann@example.com');
      await tester.enterText(find.byType(TextField).at(2), 'password1');
      await tester.ensureVisible(find.text('Create account'));
      await tester.pump();
      await tester.tap(find.text('Create account'));
      await tester.pump();

      expect(find.text('Please agree so we can create your account.'),
          findsOneWidget);
      expect(auth.signUpCount, 0, reason: 'no consent → no account');
    });

    testWidgets('a mapped auth error surfaces in the banner', (tester) async {
      final auth = FakeAuthSU(
          signUpFailure: const AuthFailure(
              'That email’s already registered — sign in instead.'));
      final repo = FakeOrgRepoSU();
      await _pumpSignUp(tester, auth, repo);

      await tester.enterText(find.byType(TextField).at(0), 'Ann Organiser');
      await tester.enterText(find.byType(TextField).at(1), 'ann@example.com');
      await tester.enterText(find.byType(TextField).at(2), 'password1');
      await tester.ensureVisible(find.byType(Checkbox).first);
      await tester.pump();
      await tester.tap(find.byType(Checkbox).first); // tick data-processing consent
      await tester.pump();
      await tester.ensureVisible(find.text('Create account'));
      await tester.pump();
      await tester.tap(find.text('Create account'));
      await tester.pump();
      await tester.pump();

      expect(find.text('That email’s already registered — sign in instead.'),
          findsOneWidget);
      expect(repo.registerCount, 0);
    });
  });
}
