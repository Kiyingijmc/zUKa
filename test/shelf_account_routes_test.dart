// F020 — the ⋯ sheet's third door made routable. Proves, through the REAL
// router (buildRouter), that the founder-approved A-11/A-12 routing asks landed:
// `/shelf/saved`, `/shelf/following`, and the `/account/rights` DPPA stub resolve
// to their screens; and that the ⋯ Account row opens the shared AccountSheet in
// BOTH auth states, with the signed-in skin showing identity + Sign out + rights.
// No Supabase, no network — the session is faked, feed overridden.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/account/data_rights_screen.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/shelves/shelf_screen.dart';
import 'package:zuka/features/vendor/vendor_events_screen.dart';
import 'package:zuka/features/vendor/vendor_providers.dart';

// autoRefreshToken OFF — the default GoTrueClient starts a periodic refresh timer
// on construction that leaks past widget-test teardown and trips '!timersPending'
// (same fix as account_sheet_test).
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

User _user({String email = 'danny@example.com', Map<String, dynamic>? meta}) =>
    User.fromJson(<String, dynamic>{
      'id': 'u1',
      'app_metadata': <String, dynamic>{},
      'user_metadata': meta ?? <String, dynamic>{},
      'aud': 'authenticated',
      'email': email,
      'created_at': '2026-07-08T00:00:00Z',
    })!;

/// An auth fake with a fixed current user + pending registration, so the
/// signed-in skin can read a display name / email / joined date.
class _FakeAuth extends AuthRepository {
  _FakeAuth({this.user, this.pending}) : super(_dummy);
  final User? user;
  final PendingRegistration? pending;

  @override
  User? get currentUser => user;
  @override
  PendingRegistration? readPendingRegistration() => pending;
  @override
  Future<String?> resolveCurrentPersonId() async => null; // unused (session faked)
}

class _FakeSession extends OrganiserSession {
  _FakeSession(this._personId);
  final String? _personId;
  @override
  Future<String?> build() async => _personId;
}

/// Pumps the REAL router. [personId] null = signed out. Feed is overridden to an
/// empty snapshot so the Pulse shell builds without Supabase and nothing
/// animates forever (pumpAndSettle is safe).
Future<void> _pumpApp(
  WidgetTester tester, {
  String initialLocation = '/',
  String? personId,
  _FakeAuth? auth,
  List<Override> extraOverrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        organiserSessionProvider.overrideWith(() => _FakeSession(personId)),
        cityPulseControllerProvider.overrideWith(() => _EmptyFeed()),
        if (auth != null) authRepositoryProvider.overrideWithValue(auth),
        ...extraOverrides,
      ],
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: buildRouter(initialLocation: initialLocation),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('shelf + rights routes resolve (real router)', () {
    testWidgets('/shelf/saved → ShelfScreen(saved)', (t) async {
      await _pumpApp(t, initialLocation: '/shelf/saved');
      expect(find.byType(ShelfScreen), findsOneWidget);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.textContaining('Nothing saved yet'), findsOneWidget);
    });

    testWidgets('/shelf/following → ShelfScreen(following)', (t) async {
      await _pumpApp(t, initialLocation: '/shelf/following');
      expect(find.byType(ShelfScreen), findsOneWidget);
      expect(find.text('Following'), findsOneWidget);
    });

    testWidgets('/account/rights → the DPPA stub screen', (t) async {
      await _pumpApp(t, initialLocation: '/account/rights');
      expect(find.byType(DataRightsScreen), findsOneWidget);
      expect(find.textContaining('Data Protection and Privacy Act'),
          findsOneWidget);
      // The three named rights + the interim marker.
      expect(find.text('See it'), findsOneWidget);
      expect(find.text('Fix it'), findsOneWidget);
      expect(find.text('Remove it'), findsOneWidget);
      expect(find.textContaining('interim wording'), findsOneWidget);
      expect(find.textContaining(DataRightsScreen.supportEmail), findsOneWidget);
    });
  });

  group('⋯ Account row → AccountSheet (both auth states)', () {
    testWidgets('signed OUT: Account row opens the §5D create/sign-in sheet',
        (t) async {
      await _pumpApp(t); // signed out
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();
      // The signed-out auth moment, not the identity skin.
      expect(find.text('One quick account.'), findsOneWidget);
      expect(find.text('Create account'), findsOneWidget);
    });

    testWidgets('signed IN: Account row opens the identity skin', (t) async {
      final auth = _FakeAuth(
        user: _user(),
        pending: const PendingRegistration(
          displayName: 'Ssentongo Danny',
          consentMarketing: false,
        ),
      );
      await _pumpApp(t, personId: 'p-1', auth: auth);
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();

      // Identity row (name + email · joined) + Sign out + DPPA rights row.
      expect(find.text('Ssentongo Danny'), findsOneWidget);
      expect(find.textContaining('danny@example.com'), findsOneWidget);
      expect(find.textContaining('joined July 2026'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      expect(find.text('Your data (DPPA rights)'), findsOneWidget);
      // Not the create/sign-in form.
      expect(find.text('Create account'), findsNothing);
    });

    testWidgets(
        'signed IN with no stashed name → honest fallback, never a blank',
        (t) async {
      final auth = _FakeAuth(user: _user(), pending: null);
      await _pumpApp(t, personId: 'p-1', auth: auth);
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();
      expect(find.text('Your account'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
    });

    testWidgets('signed IN: the DPPA-rights row routes to the stub', (t) async {
      final auth = _FakeAuth(
        user: _user(),
        pending: const PendingRegistration(
          displayName: 'Ssentongo Danny',
          consentMarketing: false,
        ),
      );
      await _pumpApp(t, personId: 'p-1', auth: auth);
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();

      await t.tap(find.text('Your data (DPPA rights)'));
      await t.pumpAndSettle();
      expect(find.byType(DataRightsScreen), findsOneWidget);
      expect(find.text('See it'), findsOneWidget);
    });

    testWidgets('signed IN: the vendor-events row routes to /vendor (F032)',
        (t) async {
      final auth = _FakeAuth(
        user: _user(),
        pending: const PendingRegistration(
          displayName: 'Ssentongo Danny',
          consentMarketing: false,
        ),
      );
      // Override the events read so /vendor renders without a network call.
      await _pumpApp(t, personId: 'p-1', auth: auth, extraOverrides: [
        myVendorEventsProvider.overrideWith((ref) async => const []),
      ]);
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.text('Account'));
      await t.pumpAndSettle();

      expect(find.text('My vendor events'), findsOneWidget);
      await t.tap(find.text('My vendor events'));
      await t.pumpAndSettle();
      expect(find.byType(VendorEventsScreen), findsOneWidget);
      expect(find.text('My events'), findsOneWidget);
    });
  });

  group('⋯ shelf rows navigate to the shelf routes', () {
    testWidgets('Saved row → /shelf/saved', (t) async {
      await _pumpApp(t);
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.text('Saved'));
      await t.pumpAndSettle();
      expect(find.byType(ShelfScreen), findsOneWidget);
      // The shelf title 'Saved' shows; the ⋯ sheet is gone.
      expect(find.textContaining('Nothing saved yet'), findsOneWidget);
    });

    testWidgets('Following row → /shelf/following', (t) async {
      await _pumpApp(t);
      await t.tap(find.byIcon(Icons.more_horiz));
      await t.pumpAndSettle();
      await t.tap(find.text('Following'));
      await t.pumpAndSettle();
      expect(find.byType(ShelfScreen), findsOneWidget);
      expect(find.text('Following'), findsOneWidget);
    });
  });
}

/// An empty City Pulse snapshot so the shell builds offline with no live energy.
class _EmptyFeed extends CityPulseController {
  @override
  Future<CityPulseSnapshot> build() async => const CityPulseSnapshot(
        bands: [],
        liveCount: 0,
        totalCount: 0,
      );
}
