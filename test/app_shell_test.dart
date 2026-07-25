// F005 — §9 "Two Doors" app-shell tests. Drives the REAL shell + router over a
// ProviderScope with faked data providers (no Supabase, no network). Covers the
// §4 (session) test list: two branches + state preservation, §9.6 back-stack,
// the /tickets anon empty + branch-switch, the ⋯ sheet + §4.7 empties, and the
// §9.2 tab colour law. Proof #2 (no wall) is asserted here at the chrome level;
// its live-data half stays test/live_zero_login_test.dart.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/tickets/my_tickets_providers.dart';
import 'package:zuka/features/tickets/my_tickets_repository.dart';
import 'package:zuka/features/tickets/ticket_detail_screen.dart';

/// Feed with enough rows to scroll (for the state-preservation test).
CityPulseSnapshot _feed() => CityPulseSnapshot(
      bands: [
        Band(
          id: 'nearby',
          title: 'Nearby',
          layout: BandLayout.stack,
          items: [
            for (var i = 0; i < 20; i++)
              FeedItem(
                id: '$i',
                kind: FeedItemKind.gathering,
                provenance: FeedProvenance.organiserVerified,
                state: GatheringState.scheduled,
                title: 'Nearby $i',
                venueName: 'Venue $i',
              ),
          ],
        ),
      ],
      liveCount: 0,
      totalCount: 20,
    );

/// Fake controller: renders whatever snapshot we choose — no repo, no Supabase.
class _FakeController extends CityPulseController {
  _FakeController(this._snap);
  final CityPulseSnapshot _snap;
  @override
  Future<CityPulseSnapshot> build() async => _snap;
}

/// Fake session: `personId` == signed in, null == anon. Overrides build() so the
/// real AuthRepository / Supabase are never touched.
class _FakeSession extends OrganiserSession {
  _FakeSession(this._personId);
  final String? _personId;
  @override
  Future<String?> build() async => _personId;
}

/// Since F037 the credential screen (`/tickets/:id`) reads
/// `authRepositoryProvider.hasAuthSession` to split the two EMPTY causes
/// (signed-out vs genuinely-missing). Without an override the real repository
/// would touch an uninitialised Supabase and crash any deep-link route test;
/// `hasAuthSession` mirrors `personId` here (a resolved Person implies a session).
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

class _FakeAuth extends AuthRepository {
  _FakeAuth({required bool signedIn})
      : _signedIn = signedIn,
        super(_dummy);
  final bool _signedIn;
  @override
  bool get hasAuthSession => _signedIn;
}

Widget _app({String initialLocation = '/', String? personId}) {
  return ProviderScope(
    overrides: [
      cityPulseControllerProvider.overrideWith(() => _FakeController(_feed())),
      organiserSessionProvider.overrideWith(() => _FakeSession(personId)),
      authRepositoryProvider
          .overrideWithValue(_FakeAuth(signedIn: personId != null)),
      // Since F031 the Tickets tab renders a real `my_tickets()` read. These are
      // shell/route tests (chrome, branches, back-stack) — the list's own auth
      // branching is owned by my_tickets_list_test — so pin it to "no tickets"
      // and keep Supabase out of the shell graph.
      myTicketsListProvider.overrideWith((ref) async => const <HeldTicket>[]),
    ],
    child: MaterialApp.router(
      theme: ZukaTheme.dark,
      routerConfig: buildRouter(initialLocation: initialLocation),
    ),
  );
}

Color _labelColor(WidgetTester tester, String label) {
  final text = tester.widget<Text>(find.text(label));
  return text.style!.color!;
}

void main() {
  testWidgets('shell shows exactly the two branches — Pulse · Tickets',
      (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // Both tab labels present; no third tab (§9.9 — no third tab).
    expect(find.text('Pulse'), findsOneWidget);
    expect(find.text('Tickets'), findsOneWidget);
    // Pulse (branch 0) is the front door on cold start — the feed renders with
    // NO account (proof #2, chrome level).
    expect(find.text('Nearby 0'), findsOneWidget);
  });

  testWidgets('§9.2 tab colour law: selected=ink5, dim=ink3, never brand colour',
      (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // Pulse selected on cold start; Tickets dim.
    expect(_labelColor(tester, 'Pulse'), ZukaColors.ink5);
    expect(_labelColor(tester, 'Tickets'), ZukaColors.ink3);

    // The load-bearing negative: information colours are NEVER tab decoration.
    for (final label in ['Pulse', 'Tickets']) {
      final c = _labelColor(tester, label);
      expect(c, isNot(ZukaColors.emberGold));
      expect(c, isNot(ZukaColors.liveCoral));
      expect(c, isNot(ZukaColors.kampalaForest));
    }

    // Switch to Tickets → the colour law flips (selected follows the tab).
    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();
    expect(_labelColor(tester, 'Tickets'), ZukaColors.ink5);
    expect(_labelColor(tester, 'Pulse'), ZukaColors.ink3);
  });

  testWidgets('branch switch preserves Pulse scroll state (indexedStack)',
      (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // Scroll Pulse down so a later item is on-screen; record its position.
    await tester.drag(find.text('Nearby 0'), const Offset(0, -400));
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(find.text('Nearby 8'));

    // Away to Tickets and back to Pulse.
    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pulse'));
    await tester.pumpAndSettle();

    // Same item at the same offset ⇒ the branch kept its scroll (no re-fetch,
    // no reset). §9.2.
    expect(tester.getTopLeft(find.text('Nearby 8')), before);
  });

  testWidgets('/tickets anon empty: honest copy, NO account, [Back to Pulse] '
      'switches branch', (tester) async {
    await tester.pumpWidget(_app(personId: null));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();

    // §9.4 empty copy verbatim; viewing is never walled (no sign-in gate).
    expect(
      find.text('No tickets yet — find something for tonight.'),
      findsOneWidget,
    );
    expect(find.text('Back to Pulse'), findsOneWidget);

    // [Back to Pulse] switches the shell back to branch 0 (proof #2 extended to
    // the new chrome).
    await tester.tap(find.text('Back to Pulse'));
    await tester.pumpAndSettle();
    expect(find.text('Nearby 0'), findsOneWidget);
    expect(_labelColor(tester, 'Pulse'), ZukaColors.ink5);
  });

  testWidgets('⋯ sheet renders all three rows; Saved/Following show §4.7 empties',
      (tester) async {
    await tester.pumpWidget(_app(personId: null));
    await tester.pumpAndSettle();

    // Open the ⋯ overflow (Pulse chrome).
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
    expect(find.text('Following'), findsOneWidget);
    expect(find.text('Account'), findsOneWidget);
    // A-11/A-12 (F020): the ⋯ Account row is a SINGLE door into AccountSheet in
    // both auth states — no inline "Sign in"/"Sign out" text on the row itself
    // (the sheet carries those). Its open-both-states behaviour is covered in
    // shelf_account_routes_test.
    expect(find.text('Sign in'), findsNothing);

    // Saved → the §4.7 empty, now on the real /shelf/saved route (anon: + the
    // soft-wall account line).
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    expect(
      find.text('Nothing saved yet. Tonight’s feed has plenty of ideas.'),
      findsOneWidget,
    );
    expect(
      find.text('Save and follow with an account — it takes a minute.'),
      findsOneWidget,
    );

    // Back to Pulse, then Following → its §4.7 empty.
    await tester.tap(find.text('Back to Pulse'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Following'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Follow a venue or an organiser'),
      findsOneWidget,
    );
  });

  testWidgets('§9.5 /tickets/:ticketId registered — deep link renders the detail',
      (tester) async {
    await tester.pumpWidget(_app(initialLocation: '/tickets/ZKA-abc'));
    await tester.pumpAndSettle();

    // The route resolves to the Smart Bucket credential screen (F037 — it was an
    // honest placeholder until then) and carries the id through. These are
    // shell/route tests, so they assert the ROUTE landed and the parameter
    // arrived; the screen's own five states are owned by
    // bucket_credential_screen_test.
    expect(find.byType(TicketDetailScreen), findsOneWidget);
    expect(
      tester.widget<TicketDetailScreen>(find.byType(TicketDetailScreen)).ticketId,
      'ZKA-abc',
    );
  });

  testWidgets('§9.6 back from a non-Pulse root goes to Pulse, never app-exit',
      (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // On the Tickets tab (branch root) …
    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();
    expect(_labelColor(tester, 'Tickets'), ZukaColors.ink5);

    // … a system back seeds Pulse beneath rather than exiting (PopScope).
    final popped = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(popped, isTrue, reason: 'back was handled, app did not exit');
    expect(_labelColor(tester, 'Pulse'), ZukaColors.ink5);
    expect(find.text('Nearby 0'), findsOneWidget);
  });

  testWidgets('zuka://host is unaffected — resolves OUTSIDE the shell, chrome-less',
      (tester) async {
    await tester.pumpWidget(_app(initialLocation: '/host', personId: null));
    await tester.pumpAndSettle();

    // /host (anon) lands on the existing §5A sign-in surface …
    expect(find.text('Sign in to host on ZUKA.'), findsOneWidget);
    // … with NO shell chrome: it is a mode, not a tab (§9.5).
    expect(find.text('Pulse'), findsNothing);
    expect(find.text('Tickets'), findsNothing);
  });

  testWidgets('§9.6 cold deep link to /tickets/:id → Back pops detail, then '
      'Back seeds Pulse beneath (never app-exit)', (tester) async {
    // The full named §4 flow, as ONE cold-launch sequence.
    await tester.pumpWidget(_app(initialLocation: '/tickets/ZKA-abc'));
    await tester.pumpAndSettle();
    expect(find.byType(TicketDetailScreen), findsOneWidget);

    // Back #1: the Tickets branch navigator pops the detail → /tickets root.
    var popped = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(popped, isTrue);
    expect(
      find.text('No tickets yet — find something for tonight.'),
      findsOneWidget,
    );

    // Back #2: at the branch root the shell PopScope seeds Pulse beneath — it
    // does NOT exit the app.
    popped = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(popped, isTrue, reason: 'seeds Pulse beneath, never app-exit');
    expect(find.text('Nearby 0'), findsOneWidget);
    expect(_labelColor(tester, 'Pulse'), ZukaColors.ink5);
  });

  testWidgets('signed in: the ⋯ shelf drops the anon soft-wall line',
      (tester) async {
    await tester.pumpWidget(_app(personId: 'person-1'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.more_horiz));
    await tester.pumpAndSettle();
    // A-11/A-12 (F020): the ⋯ Account row no longer carries inline sign-in/out
    // text — it opens AccountSheet, whose signed-in Sign out lives INSIDE the
    // sheet (covered in shelf_account_routes_test). The ⋯ sheet just routes.
    expect(find.text('Sign out'), findsNothing);
    expect(find.text('Sign in'), findsNothing);

    // §4.7: the soft-wall account line is anon-only — hidden when signed in.
    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();
    expect(
      find.text('Nothing saved yet. Tonight’s feed has plenty of ideas.'),
      findsOneWidget,
    );
    expect(
      find.text('Save and follow with an account — it takes a minute.'),
      findsNothing,
    );
  });

  testWidgets('RF005-F1 pin: re-tapping the ACTIVE Tickets tab pops the branch '
      'to its root (/tickets/:id → the list)', (tester) async {
    // Deliberate behaviour ruling (§9 is silent on re-tap): the conventional
    // pop-to-root escape hatch. TEETH: changing goBranch's initialLocation to
    // a constant false leaves the detail on screen and reddens this test.
    await tester.pumpWidget(_app(initialLocation: '/tickets/ZKA-abc'));
    await tester.pumpAndSettle();
    expect(find.byType(TicketDetailScreen), findsOneWidget);

    // Tickets is already the active tab (branch 1); re-tap it.
    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();

    expect(find.byType(TicketDetailScreen), findsNothing);
    expect(
      find.text('No tickets yet — find something for tonight.'),
      findsOneWidget,
    );
  });

  testWidgets('RF005-F2 pin: §9.6 other half — on the Pulse root, system back '
      'is NOT handled (the app exits)', (tester) async {
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(_labelColor(tester, 'Pulse'), ZukaColors.ink5);

    // Only Pulse itself app-exits: back at the Pulse root must NOT be captured
    // by the shell (a canPop:false regression would turn Back into a trap).
    final popped = await tester.binding.handlePopRoute();
    expect(popped, isFalse, reason: 'Pulse root lets the system handle back');
  });

  testWidgets('proof #2: anon Pulse and /tickets carry NO sign-in wall',
      (tester) async {
    await tester.pumpWidget(_app(personId: null));
    await tester.pumpAndSettle();

    // Pulse (anon) — the feed is present and there is no sign-in gate anywhere
    // in the chrome (the wall stays at the write moment, §9.4).
    expect(find.text('Nearby 0'), findsOneWidget);
    expect(find.textContaining('Sign in'), findsNothing);

    // /tickets (anon) — same: viewing is never walled.
    await tester.tap(find.text('Tickets'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sign in'), findsNothing);
  });
}
