// F019 — the §9.5 `/inbox` route assembled from the A-13 canonical row grammar.
// Proves, through the REAL router (buildRouter) and the REAL provider seam
// (inboxItemsProvider / inboxSeedProvider), that:
//   • `/inbox` resolves to InboxScreen and renders the honest empty state when
//     the seam is empty (the production default);
//   • seeded rows render the A-13 grammar — title (line 1), context line + at
//     most one chip (line 2), and a quiet gold unread dot (never a count);
//   • a row tap replays the item's own deep link AND flips it to read;
//   • the quiet Pulse app-bar affordance reaches `/inbox`.
// No Supabase, no network — the feed is overridden and the seam is seeded.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/inbox/inbox_models.dart';
import 'package:zuka/features/inbox/inbox_providers.dart';
import 'package:zuka/features/inbox/inbox_screen.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/tickets/ticket_detail_screen.dart';

// autoRefreshToken OFF — the default GoTrueClient starts a periodic refresh timer
// that leaks past widget-test teardown and trips '!timersPending' (same fix as
// shelf_account_routes_test / account_sheet_test).
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

class _FakeSession extends OrganiserSession {
  @override
  Future<String?> build() async => null; // signed out — irrelevant to inbox
}

/// An empty City Pulse snapshot so the shell builds offline with no live energy
/// (pumpAndSettle stays safe).
class _EmptyFeed extends CityPulseController {
  @override
  Future<CityPulseSnapshot> build() async =>
      const CityPulseSnapshot(bands: [], liveCount: 0, totalCount: 0);
}

InboxItem _live(String id, {bool isRead = false}) => InboxItem(
      id: id,
      title: 'Sky Lounge just went live',
      contextLine: 'Bell Lager Rooftop — you follow this venue',
      stateChip: const InboxChip(label: 'LIVE', tone: InboxTone.live),
      targetRoute: '/g/$id',
      receivedAt: DateTime(2026, 7, 19, 20, 0),
      isRead: isRead,
    );

InboxItem _ticket(String id, {bool isRead = false}) => InboxItem(
      id: id,
      title: 'Ticket secured',
      contextLine: 'Poetry & Chill · ZKA_TCK_2C81',
      stateChip: const InboxChip(label: 'Secured', tone: InboxTone.secured),
      targetRoute: '/tickets/$id',
      receivedAt: DateTime(2026, 7, 19, 17, 2),
      isRead: isRead,
    );

Future<void> _pumpApp(
  WidgetTester tester, {
  String initialLocation = '/',
  List<InboxItem> seed = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        organiserSessionProvider.overrideWith(_FakeSession.new),
        cityPulseControllerProvider.overrideWith(_EmptyFeed.new),
        inboxSeedProvider.overrideWithValue(seed),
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
  group('/inbox route + empty state', () {
    testWidgets('resolves to InboxScreen and shows the honest empty state',
        (t) async {
      await _pumpApp(t, initialLocation: '/inbox'); // seam empty by default
      expect(find.byType(InboxScreen), findsOneWidget);
      expect(find.text('Inbox'), findsOneWidget);
      expect(find.textContaining('Nothing here yet'), findsOneWidget);
      expect(find.text('Back to Pulse'), findsOneWidget);
    });
  });

  group('A-13 row grammar (seeded)', () {
    testWidgets('renders title, context line, and one chip per row', (t) async {
      await _pumpApp(t, initialLocation: '/inbox', seed: [_live('g1')]);
      // Line 1 = title only.
      expect(find.text('Sky Lounge just went live'), findsOneWidget);
      // Line 2 = context line + exactly one chip.
      expect(find.text('Bell Lager Rooftop — you follow this venue'),
          findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget);
      // The empty state is gone.
      expect(find.textContaining('Nothing here yet'), findsNothing);
    });

    testWidgets('unread = a quiet gold dot; read rows carry none', (t) async {
      await _pumpApp(
        t,
        initialLocation: '/inbox',
        seed: [_live('g1'), _ticket('t1', isRead: true)],
      );
      // The unread row wears its dot; the read row does not — and there is NO
      // count badge anywhere (Vol 16: direction, not lure).
      expect(find.byKey(const Key('inbox-unread-g1')), findsOneWidget);
      expect(find.byKey(const Key('inbox-unread-t1')), findsNothing);
    });
  });

  group('row tap → deep link + mark read', () {
    testWidgets('tapping a row opens its target route and flips it to read',
        (t) async {
      await _pumpApp(t, initialLocation: '/inbox', seed: [_ticket('t1')]);
      expect(find.byKey(const Key('inbox-unread-t1')), findsOneWidget);

      await t.tap(find.text('Ticket secured'));
      await t.pumpAndSettle();

      // Replayed the item's own deep link (/tickets/t1).
      expect(find.byType(TicketDetailScreen), findsOneWidget);

      // Back to the inbox — the row is now read (no unread dot).
      await t.tap(find.byIcon(Icons.arrow_back));
      await t.pumpAndSettle();
      expect(find.byType(InboxScreen), findsOneWidget);
      expect(find.byKey(const Key('inbox-unread-t1')), findsNothing);
    });
  });

  group('Pulse app-bar affordance reaches /inbox', () {
    testWidgets('tapping the inbox glyph opens the list', (t) async {
      await _pumpApp(t); // start at Pulse
      await t.tap(find.byTooltip('Inbox'));
      await t.pumpAndSettle();
      expect(find.byType(InboxScreen), findsOneWidget);
    });
  });

  group('the seam itself', () {
    test('inboxItemsProvider is empty by default (production seam)', () {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(inboxItemsProvider), isEmpty);
    });

    test('markRead flips exactly one item and is idempotent', () {
      final c = ProviderContainer(
        overrides: [
          inboxSeedProvider.overrideWithValue([_live('g1'), _ticket('t1')]),
        ],
      );
      addTearDown(c.dispose);
      c.read(inboxItemsProvider.notifier).markRead('g1');
      final items = c.read(inboxItemsProvider);
      expect(items.firstWhere((i) => i.id == 'g1').isRead, isTrue);
      expect(items.firstWhere((i) => i.id == 't1').isRead, isFalse);
      // Idempotent: a re-tap on an already-read row changes nothing.
      c.read(inboxItemsProvider.notifier).markRead('g1');
      expect(c.read(inboxItemsProvider).firstWhere((i) => i.id == 'g1').isRead,
          isTrue);
    });

    test('location composes targetRoute with query params', () {
      const item = _LocFixture();
      expect(item.plain.location, '/g/abc');
      expect(item.withParams.location, '/tickets/x?tx_ref=T%201');
    });
  });
}

/// Tiny fixtures for the pure `location` getter (no widget pump needed).
class _LocFixture {
  const _LocFixture();
  InboxItem get plain => InboxItem(
        id: 'a',
        title: 't',
        contextLine: 'c',
        targetRoute: '/g/abc',
        receivedAt: DateTime(2026, 7, 19),
      );
  InboxItem get withParams => InboxItem(
        id: 'b',
        title: 't',
        contextLine: 'c',
        targetRoute: '/tickets/x',
        targetParams: const {'tx_ref': 'T 1'},
        receivedAt: DateTime(2026, 7, 19),
      );
}
