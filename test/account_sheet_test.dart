// F008 — the shared attendee AccountSheet. Drives the REAL sheet through the REAL
// OrganiserSession (the Person session) over faked auth + register_person: a valid
// create provisions a Person and pops true (so the caller's armed claim can fire),
// declining consent is a clean dead-end (no provision), a mapped auth error stays
// in the banner, and the sign-in swap resolves an existing Person. No Supabase.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/account/account_sheet.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';

// autoRefreshToken OFF — same leak as free_claim_flow_test (fixed a9bf983):
// the default GoTrueClient starts a periodic 10s refresh timer on construction,
// which leaks past widget-test teardown and trips '!timersPending'.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

final _fakeUser = User.fromJson(<String, dynamic>{
  'id': 'u1',
  'app_metadata': <String, dynamic>{},
  'user_metadata': <String, dynamic>{},
  'aud': 'authenticated',
  'created_at': '2026-07-08T00:00:00Z',
})!;

class _FakeAuth extends AuthRepository {
  _FakeAuth({this.signUpFailure}) : super(_dummy);

  /// When set, [signUp] throws it (the duplicate-email / offline banner cases).
  final AuthFailure? signUpFailure;

  bool _signedIn = false;
  int signUpCount = 0;
  int signInCount = 0;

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
    if (signUpFailure != null) throw signUpFailure!;
    _signedIn = true; // local/no-confirm posture: a session exists immediately
    return const SignUpResult(hasSession: true);
  }

  @override
  Future<String?> signIn(String email, String password) async {
    signInCount++;
    _signedIn = true;
    return 'p-signin'; // an existing, linked Person
  }

  @override
  PendingRegistration? readPendingRegistration() => null;

  @override
  Future<String?> resolveCurrentPersonId() async => null;
}

class _FakeRepo extends OrganiserRepository {
  _FakeRepo() : super(ZukaRpcClient(_dummy), _dummy);

  int registerCount = 0;
  String personId = 'p-attendee';
  ZukaRpcException? error;
  bool? lastConsentData;

  @override
  Future<String> registerPerson({
    required String displayName,
    required bool consentDataProcessing,
    required bool consentMarketing,
  }) async {
    registerCount++;
    lastConsentData = consentDataProcessing;
    if (error != null) throw error!;
    return personId;
  }
}

/// Pumps a host with a button that opens the sheet, recording its result into
/// [box] (a single-slot list) so a test can assert whether it popped true.
Future<void> _pumpHost(
  WidgetTester tester,
  _FakeAuth auth,
  _FakeRepo repo,
  List<bool?> box,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        authRepositoryProvider.overrideWithValue(auth),
        organiserRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async => box.add(await showAccountSheet(ctx)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Future<void> _fillCreate(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).at(0), 'Ada Attendee');
  await tester.enterText(find.byType(TextField).at(1), 'ada@example.com');
  await tester.enterText(find.byType(TextField).at(2), 'password1');
}

void main() {
  testWidgets('opens with the attendee skin (not organiser copy)', (t) async {
    await _pumpHost(t, _FakeAuth(), _FakeRepo(), <bool?>[]);
    expect(find.text('One quick account.'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    // Attendee context, never organiser copy.
    expect(find.textContaining('hold my ticket'), findsOneWidget);
    expect(find.textContaining('run my events'), findsNothing);
  });

  testWidgets('valid create → provisions a Person and pops true', (t) async {
    final auth = _FakeAuth();
    final repo = _FakeRepo()..personId = 'p-9';
    final box = <bool?>[];
    await _pumpHost(t, auth, repo, box);

    await _fillCreate(t);
    await t.ensureVisible(find.byType(Checkbox).first);
    await t.tap(find.byType(Checkbox).first); // DPPA data-processing consent
    await t.pump();
    await t.ensureVisible(find.text('Create account'));
    await t.tap(find.text('Create account'));
    await t.pumpAndSettle();

    expect(auth.signUpCount, 1);
    expect(repo.registerCount, 1);
    expect(repo.lastConsentData, isTrue);
    expect(box, [true], reason: 'popped true so the armed claim can fire');
  });

  // The DPPA dead-end: declining consent blocks provisioning cleanly — no
  // network, no ticket, no dark pattern. Mutate the consent gate and this reddens.
  testWidgets('declining consent blocks provisioning (clean dead-end)',
      (t) async {
    final auth = _FakeAuth();
    final repo = _FakeRepo();
    final box = <bool?>[];
    await _pumpHost(t, auth, repo, box);

    await _fillCreate(t);
    // Do NOT tick consent.
    await t.ensureVisible(find.text('Create account'));
    await t.tap(find.text('Create account'));
    await t.pumpAndSettle();

    expect(find.text('Please agree so we can create your account.'),
        findsOneWidget);
    expect(auth.signUpCount, 0, reason: 'no consent → no account');
    expect(repo.registerCount, 0);
    expect(box, isEmpty, reason: 'sheet stays open — nothing provisioned');
  });

  testWidgets('a mapped auth error stays in the banner, no pop', (t) async {
    final auth = _FakeAuth(
      signUpFailure:
          const AuthFailure('That email’s already registered — sign in instead.'),
    );
    final repo = _FakeRepo();
    final box = <bool?>[];
    await _pumpHost(t, auth, repo, box);

    await _fillCreate(t);
    await t.ensureVisible(find.byType(Checkbox).first);
    await t.tap(find.byType(Checkbox).first);
    await t.pump();
    await t.ensureVisible(find.text('Create account'));
    await t.tap(find.text('Create account'));
    await t.pumpAndSettle();

    expect(find.textContaining('already registered'), findsOneWidget);
    expect(repo.registerCount, 0);
    expect(box, isEmpty);
  });

  testWidgets('sign-in swap resolves an existing Person and pops true', (t) async {
    final auth = _FakeAuth(); // signIn resolves an existing Person
    final repo = _FakeRepo();
    final box = <bool?>[];
    await _pumpHost(t, auth, repo, box);

    // Swap to sign-in — the name field disappears (email + password only).
    // The link sits below the 600px test viewport; scroll it into view first
    // (as every other tap in this file does) or the tap silently misses.
    await t.ensureVisible(find.text('Have an account? Sign in'));
    await t.tap(find.text('Have an account? Sign in'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNWidgets(2));

    await t.enterText(find.byType(TextField).at(0), 'ada@example.com');
    await t.enterText(find.byType(TextField).at(1), 'password1');
    await t.ensureVisible(find.text('Sign in'));
    await t.tap(find.text('Sign in'));
    await t.pumpAndSettle();

    expect(auth.signInCount, 1);
    expect(repo.registerCount, 0, reason: 'sign-in resolves, never provisions');
    expect(box, [true]);
  });
}
