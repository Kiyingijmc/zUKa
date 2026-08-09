// F034 · B1 — the ATTENDEE vendor feed: the `vendor_feed` model mapping, the
// `/g/:id/booths` feed screen (render / empty / error / tap-into-detail), the
// booth detail (menu / truncation / sold-out labelling / NO order CTA), and the
// checked-in-only "See vendors" entry point on the ticket card. All through the
// REAL router. No Supabase, no network.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/tickets/my_tickets_providers.dart';
import 'package:zuka/features/tickets/my_tickets_repository.dart';
import 'package:zuka/features/vendor/attendee/vendor_booth_screen.dart';
import 'package:zuka/features/vendor/attendee/vendor_feed_models.dart';
import 'package:zuka/features/vendor/attendee/vendor_feed_providers.dart';
import 'package:zuka/features/vendor/attendee/vendor_feed_repository.dart';

// autoRefreshToken OFF — the default GoTrueClient starts a periodic refresh timer
// that leaks past widget-tree disposal (same guard as vendor_events_test). REQUIRED.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

Map<String, dynamic> _row({
  String presenceId = 'p-1',
  String company = 'Rolex Kings',
  String status = 'LIVE',
  String? logo,
  String? category = 'Food',
  String? location = 'Gate B',
  List<Map<String, dynamic>>? menu,
  int? menuTotal,
  bool truncated = false,
}) =>
    <String, dynamic>{
      'vendor_company_id': 'c-$presenceId',
      'company_name': company,
      'logo_url': logo,
      'vendor_team_id': 't-$presenceId',
      'team_label': null,
      'category_name': category,
      'display_status': status,
      'location_text': location,
      'vendor_presence_id': presenceId,
      'menu_items': menu ?? const <Map<String, dynamic>>[],
      'menu_item_total': menuTotal ?? (menu?.length ?? 0),
      'menu_truncated': truncated,
    };

class FakeFeedRepo extends VendorFeedRepository {
  FakeFeedRepo() : super(ZukaRpcClient(_dummy));
  List<VendorBooth> booths = const [];
  Object? error;

  @override
  Future<List<VendorBooth>> listBooths(String gatheringId) async {
    if (error != null) throw error!;
    return booths;
  }
}

Future<void> _pumpFeed(
  WidgetTester t,
  FakeFeedRepo repo, {
  String location = '/g/g-1/booths',
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [vendorFeedRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: buildRouter(initialLocation: location),
      ),
    ),
  );
  await t.pumpAndSettle();
}

HeldTicket _ticket({required String status, String gatheringId = 'g-1'}) =>
    HeldTicket(
      ticketId: 'tk-1',
      ticketRef: 'ZKA-1',
      status: status,
      gatheringId: gatheringId,
      gatheringTitle: 'Nyege Nyege',
      venueName: 'Itanda',
      startsAt: DateTime.now(),
      endsAt: DateTime.now().add(const Duration(hours: 4)),
      gatheringStatus: 'LIVE',
      isLive: true,
    );

void main() {
  group('BoothStatus.fromWire — mutation teeth', () {
    test('maps the three visible statuses, unknown is the forward guard', () {
      expect(BoothStatus.fromWire('LIVE'), BoothStatus.live);
      expect(BoothStatus.fromWire('PAUSED'), BoothStatus.paused);
      expect(BoothStatus.fromWire('SOLD_OUT'), BoothStatus.soldOut);
      expect(BoothStatus.fromWire('WEIRD'), BoothStatus.unknown);
      expect(BoothStatus.fromWire(null), BoothStatus.unknown);
    });

    test('isOpen is true ONLY for LIVE', () {
      expect(BoothStatus.live.isOpen, isTrue);
      expect(BoothStatus.paused.isOpen, isFalse);
      expect(BoothStatus.soldOut.isOpen, isFalse);
    });

    test('labels are attendee-facing, never coral "Live"', () {
      expect(BoothStatus.live.label, 'Open');
      expect(BoothStatus.paused.label, 'Paused');
      expect(BoothStatus.soldOut.label, 'Sold out');
    });
  });

  group('VendorBooth.fromRow / VendorMenuItem.fromJson', () {
    test('maps the RPC row shape, menu + truncation flags', () {
      final b = VendorBooth.fromRow(_row(
        presenceId: 'p-9',
        company: 'Katogo Corner',
        status: 'PAUSED',
        menu: [
          {'name': 'Katogo', 'price_ugx': 8000, 'category': 'Mains', 'available': true},
          {'name': 'Chai', 'price_ugx': 0, 'category': null, 'available': false},
        ],
        menuTotal: 12,
        truncated: true,
      ));
      expect(b.vendorPresenceId, 'p-9');
      expect(b.companyName, 'Katogo Corner');
      expect(b.status, BoothStatus.paused);
      expect(b.menuItems, hasLength(2));
      expect(b.menuItems.first.name, 'Katogo');
      expect(b.menuItems.first.priceUgx, 8000);
      expect(b.menuItems[1].available, isFalse);
      expect(b.menuItems[1].category, isNull);
      expect(b.menuItemTotal, 12);
      expect(b.menuTruncated, isTrue);
    });

    test('missing menu → empty list, not a crash', () {
      final b = VendorBooth.fromRow(_row(menu: null));
      expect(b.menuItems, isEmpty);
      expect(b.menuTruncated, isFalse);
    });
  });

  group('/g/:id/booths feed screen', () {
    testWidgets('empty feed → honest "No vendors live yet", not an error',
        (t) async {
      await _pumpFeed(t, FakeFeedRepo());
      expect(find.textContaining('No vendors live yet'), findsOneWidget);
      // The feed itself never orders — ordering is a BOOTH action (F046 · B2).
      // The one order-adjacent affordance here is the app bar's "My orders",
      // which is deliberately present even on the empty state.
      expect(find.text('My orders'), findsOneWidget);
      expect(find.textContaining('Order from'), findsNothing);
    });

    testWidgets('RPC error → inline error + Retry', (t) async {
      final repo = FakeFeedRepo()
        ..error = const ZukaRpcException(
            userMessage: 'The network is slow right now — try again.');
      await _pumpFeed(t, repo);
      expect(find.text('The network is slow right now — try again.'),
          findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets(
        'renders booths, PAUSED/SOLD_OUT visible-but-labelled, no Order CTA',
        (t) async {
      final repo = FakeFeedRepo()
        ..booths = [
          VendorBooth.fromRow(_row(presenceId: 'p-live', company: 'Open Stall')),
          VendorBooth.fromRow(_row(
              presenceId: 'p-paused', company: 'Paused Stall', status: 'PAUSED')),
          VendorBooth.fromRow(_row(
              presenceId: 'p-sold', company: 'Sold Stall', status: 'SOLD_OUT')),
        ];
      await _pumpFeed(t, repo);

      expect(find.text('Open Stall'), findsOneWidget);
      expect(find.text('Paused Stall'), findsOneWidget);
      expect(find.text('Sold Stall'), findsOneWidget);
      // Paused / sold-out booths stay visible WITH their status labelled.
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Sold out'), findsOneWidget);
      expect(find.text('Open'), findsOneWidget);
      // The feed lists booths; it never orders from one (F046 · B2 put the
      // order action on the BOOTH detail, LIVE-only).
      expect(find.textContaining('Order from'), findsNothing);
    });

    testWidgets('tapping a booth opens its detail with the menu', (t) async {
      final repo = FakeFeedRepo()
        ..booths = [
          VendorBooth.fromRow(_row(
            presenceId: 'p-1',
            company: 'Tap Me Stall',
            menu: [
              {'name': 'Rolex', 'price_ugx': 5000, 'available': true},
            ],
          )),
        ];
      await _pumpFeed(t, repo);

      await t.tap(find.text('Tap Me Stall'));
      await t.pumpAndSettle();

      expect(find.byType(VendorBoothScreen), findsOneWidget);
      expect(find.text('Menu'), findsOneWidget);
      expect(find.text('Rolex'), findsOneWidget);
      expect(find.text('UGX 5,000'), findsOneWidget);
      // A LIVE booth with an available item DOES offer the order action since
      // F046 · B2 — the LIVE-only gate itself is pinned in vendor_order_test.
      expect(find.text('Order from this booth'), findsOneWidget);
    });
  });

  group('booth detail (deep-linked)', () {
    testWidgets('sold-out item labelled + truncation note surfaced', (t) async {
      final repo = FakeFeedRepo()
        ..booths = [
          VendorBooth.fromRow(_row(
            presenceId: 'p-7',
            company: 'Big Menu',
            menu: [
              {'name': 'Available Item', 'price_ugx': 3000, 'available': true},
              {'name': 'Gone Item', 'price_ugx': 4000, 'available': false},
            ],
            menuTotal: 40,
            truncated: true,
          )),
        ];
      await _pumpFeed(t, repo, location: '/g/g-1/booths/p-7');

      expect(find.byType(VendorBoothScreen), findsOneWidget);
      expect(find.text('Available Item'), findsOneWidget);
      expect(find.text('Gone Item'), findsOneWidget);
      // The unavailable item is labelled "Sold out", not hidden.
      expect(find.text('Sold out'), findsOneWidget);
      // The per-vendor cap is echoed honestly.
      expect(find.textContaining('Showing 2 of 40'), findsOneWidget);
    });

    testWidgets('a booth id not in the feed → honest "not listed" state',
        (t) async {
      final repo = FakeFeedRepo()
        ..booths = [VendorBooth.fromRow(_row(presenceId: 'p-1'))];
      await _pumpFeed(t, repo, location: '/g/g-1/booths/does-not-exist');
      expect(find.textContaining("isn't listed right now"), findsOneWidget);
    });
  });

  group('ticket-card entry point (checked-in only)', () {
    Future<void> pumpTickets(WidgetTester t, List<HeldTicket> tickets) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            myTicketsListProvider.overrideWith((ref) async => tickets),
          ],
          child: MaterialApp.router(
            theme: ZukaTheme.dark,
            routerConfig: buildRouter(initialLocation: '/tickets'),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('CHECKED_IN ticket shows "See vendors"', (t) async {
      await pumpTickets(t, [_ticket(status: 'CHECKED_IN')]);
      expect(find.text('See vendors'), findsOneWidget);
    });

    testWidgets('ISSUED / PENDING tickets do NOT show "See vendors"',
        (t) async {
      await pumpTickets(t, [
        _ticket(status: 'ISSUED'),
        _ticket(status: 'PAYMENT_PENDING'),
      ]);
      expect(find.text('See vendors'), findsNothing);
    });
  });
}
