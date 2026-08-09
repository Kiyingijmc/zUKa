// F046 · B2 — the ATTENDEE order loop: the `my_vendor_orders` /
// `place_vendor_order` row mapping, the pure [OrderDraft] basket arithmetic, the
// attendee-facing labels for all SEVEN statuses, the pure error classifiers for
// every documented SQLSTATE off `place_vendor_order` / `cancel_vendor_order`,
// the commit-once place + cancel controllers, and the three screens through the
// REAL router (the LIVE-only Order entry point, the composer + confirmation
// pickup QR, and My orders' per-status rendering / PLACED-only cancel).
// No Supabase, no network.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/core/widgets/zuka_qr.dart';
import 'package:zuka/features/templates/deep_link_qr.dart';
import 'package:zuka/features/vendor/attendee/my_vendor_orders_screen.dart';
import 'package:zuka/features/vendor/attendee/order_pickup_qr.dart';
import 'package:zuka/features/vendor/attendee/vendor_feed_models.dart';
import 'package:zuka/features/vendor/attendee/vendor_feed_providers.dart';
import 'package:zuka/features/vendor/attendee/vendor_feed_repository.dart';
import 'package:zuka/features/vendor/attendee/vendor_order_composer_screen.dart';
import 'package:zuka/features/vendor/attendee/vendor_order_models.dart';
import 'package:zuka/features/vendor/attendee/vendor_order_providers.dart';
import 'package:zuka/features/vendor/attendee/vendor_order_repository.dart';
import 'package:zuka/features/vendor/vendor_models.dart';

const _gid = 'g-1';
const _presence = 'p-1';
const _team = 't-p-1';

// autoRefreshToken OFF — the default GoTrueClient starts a periodic refresh
// timer that leaks past widget-tree disposal (same guard as vendor_feed_test).
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

ZukaRpcException _err(String code, {bool network = false}) => ZukaRpcException(
      userMessage: 'generic',
      rawCode: network ? null : code,
      isNetwork: network,
    );

Map<String, dynamic> _boothRow({
  String status = 'LIVE',
  List<Map<String, dynamic>>? menu,
  int? menuTotal,
  bool truncated = false,
}) =>
    <String, dynamic>{
      'vendor_company_id': 'c-1',
      'company_name': 'Rolex Kings',
      'logo_url': null,
      'vendor_team_id': _team,
      'team_label': null,
      'category_name': 'Food',
      'display_status': status,
      'location_text': 'Gate B',
      'vendor_presence_id': _presence,
      'menu_items': menu ??
          const [
            {'name': 'Rolex', 'price_ugx': 5000, 'available': true},
            {'name': 'Chai', 'price_ugx': 2000, 'available': true},
            {'name': 'Gone', 'price_ugx': 9000, 'available': false},
          ],
      'menu_item_total': menuTotal ?? 3,
      'menu_truncated': truncated,
    };

Map<String, dynamic> _orderRow({
  String id = 'o-1',
  String status = 'PLACED',
  String company = 'Rolex Kings',
  int listed = 12000,
  String token = 'tok-1',
}) =>
    <String, dynamic>{
      'id': id,
      'vendor_company_name': company,
      'status': status,
      'items': [
        {
          'name': 'Rolex',
          'unit_price_ugx': 5000,
          'quantity': 2,
          'line_value_ugx': 10000,
        },
        {
          'name': 'Chai',
          'unit_price_ugx': 2000,
          'quantity': 1,
          'line_value_ugx': 2000,
        },
      ],
      'listed_value_ugx': listed,
      'order_qr_token': token,
      'placed_at': '2026-08-09T10:00:00.000Z',
      'ready_at': status == 'READY' ? '2026-08-09T10:20:00.000Z' : null,
      'collected_at': null,
      'terminal_at': null,
    };

/// The booth feed the composer and the detail screen read from.
class FakeFeedRepo extends VendorFeedRepository {
  FakeFeedRepo({String status = 'LIVE', List<Map<String, dynamic>>? menu})
      : booths = [VendorBooth.fromRow(_boothRow(status: status, menu: menu))],
        super(ZukaRpcClient(_dummy));

  List<VendorBooth> booths;

  @override
  Future<List<VendorBooth>> listBooths(String gatheringId) async => booths;
}

/// Fakes the three order RPCs. Counts calls (commit-once + re-read teeth) and
/// can throw a chosen mapped exception per surface. `orders` is mutable so a
/// test can prove a screen RE-READS after a write rather than flipping a status
/// locally.
class FakeOrderRepo extends VendorOrderRepository {
  FakeOrderRepo() : super(ZukaRpcClient(_dummy));

  List<MyVendorOrder> orders = const [];
  int listCalls = 0;
  int placeCalls = 0;
  int cancelCalls = 0;
  List<Map<String, dynamic>>? lastItems;
  String? lastTeamId;
  String? lastGatheringId;
  String? lastCancelledId;
  ZukaRpcException? listError;
  ZukaRpcException? placeError;
  ZukaRpcException? cancelError;

  PlacedVendorOrder placed = PlacedVendorOrder.fromRow(const {
    'order_id': 'o-new',
    'order_qr_token': 'tok-new',
    'listed_value_ugx': 12000,
    'status': 'PLACED',
  });

  @override
  Future<List<MyVendorOrder>> listMyOrders(String gatheringId) async {
    listCalls++;
    if (listError != null) throw listError!;
    return orders;
  }

  @override
  Future<PlacedVendorOrder> placeOrder({
    required String gatheringId,
    required String vendorTeamId,
    required List<Map<String, dynamic>> items,
  }) async {
    placeCalls++;
    lastGatheringId = gatheringId;
    lastTeamId = vendorTeamId;
    lastItems = items;
    if (placeError != null) throw placeError!;
    return placed;
  }

  @override
  Future<void> cancelOrder(String orderId) async {
    cancelCalls++;
    lastCancelledId = orderId;
    if (cancelError != null) throw cancelError!;
  }
}

/// A repo whose writes never complete — lets a test observe the synchronous
/// in-flight guard before the future settles.
class HangingOrderRepo extends VendorOrderRepository {
  HangingOrderRepo() : super(ZukaRpcClient(_dummy));

  int placeCalls = 0;
  int cancelCalls = 0;
  List<MyVendorOrder> orders = const [];

  @override
  Future<List<MyVendorOrder>> listMyOrders(String g) async => orders;

  @override
  Future<PlacedVendorOrder> placeOrder({
    required String gatheringId,
    required String vendorTeamId,
    required List<Map<String, dynamic>> items,
  }) {
    placeCalls++;
    return Completer<PlacedVendorOrder>().future;
  }

  @override
  Future<void> cancelOrder(String orderId) {
    cancelCalls++;
    return Completer<void>().future;
  }
}

/// A tall surface. `ListView.builder` only builds what fits, so a 7-row order
/// list on the default 800×600 would silently leave four statuses unbuilt and a
/// "renders every status" assertion would pass for the wrong reason.
const _tallSurface = Size(1000, 4000);

Future<void> _pump(
  WidgetTester t, {
  required String location,
  VendorFeedRepository? feed,
  VendorOrderRepository? order,
  Size? surface,
}) async {
  if (surface != null) {
    await t.binding.setSurfaceSize(surface);
    addTearDown(() => t.binding.setSurfaceSize(null));
  }
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        if (feed != null) vendorFeedRepositoryProvider.overrideWithValue(feed),
        if (order != null)
          vendorOrderRepositoryProvider.overrideWithValue(order),
      ],
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: buildRouter(initialLocation: location),
      ),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  // =========================================================================
  // Pure: the basket.
  // =========================================================================
  group('OrderDraft — mutation teeth', () {
    final menu = [
      const VendorMenuItem(name: 'Rolex', priceUgx: 5000),
      const VendorMenuItem(name: 'Chai', priceUgx: 2000),
    ];

    test('a quantity of 0 or less REMOVES the line (server rejects qty < 1)',
        () {
      final d = const OrderDraft().withQuantity('Rolex', 2);
      expect(d.quantityOf('Rolex'), 2);
      expect(d.lineCount, 1);

      final zeroed = d.withQuantity('Rolex', 0);
      expect(zeroed.quantities.containsKey('Rolex'), isFalse);
      expect(zeroed.lineCount, 0);
      expect(zeroed.isEmpty, isTrue);

      expect(d.withQuantity('Rolex', -3).lineCount, 0);
    });

    test('total is EXACTLY Σ(unit_price × quantity) off the snapshot', () {
      final d = const OrderDraft()
          .withQuantity('Rolex', 3)
          .withQuantity('Chai', 2);
      expect(d.totalUgx(menu), 5000 * 3 + 2000 * 2);
    });

    test('an item no longer on the snapshot contributes nothing, never throws',
        () {
      final d = const OrderDraft().withQuantity('Vanished', 4);
      expect(d.totalUgx(menu), 0);
      // …and it is not sent either — toRpcItems walks the MENU, not the draft.
      expect(d.toRpcItems(menu), isEmpty);
    });

    test('toRpcItems is menu-ordered and carries only name + quantity', () {
      final d = const OrderDraft()
          .withQuantity('Chai', 1)
          .withQuantity('Rolex', 2);
      expect(d.toRpcItems(menu), [
        {'name': 'Rolex', 'quantity': 2},
        {'name': 'Chai', 'quantity': 1},
      ]);
    });

    test('the draft is immutable — withQuantity never mutates the receiver', () {
      const base = OrderDraft();
      base.withQuantity('Rolex', 9);
      expect(base.isEmpty, isTrue);
    });
  });

  // =========================================================================
  // Pure: row mapping + labels.
  // =========================================================================
  group('MyVendorOrder / PlacedVendorOrder row mapping', () {
    test('maps the my_vendor_orders row shape 1:1', () {
      final o = MyVendorOrder.fromRow(_orderRow(status: 'READY'));
      expect(o.id, 'o-1');
      expect(o.vendorCompanyName, 'Rolex Kings');
      expect(o.status, VendorOrderStatus.ready);
      expect(o.items, hasLength(2));
      expect(o.items.first.quantity, 2);
      expect(o.items.first.lineValueUgx, 10000);
      expect(o.listedValueUgx, 12000);
      expect(o.orderQrToken, 'tok-1');
      expect(o.readyAt, isNotNull);
      expect(o.collectedAt, isNull);
      expect(o.isActive, isTrue);
    });

    test('canCancel is true for PLACED ONLY — the server guard, mirrored', () {
      for (final s in VendorOrderStatus.values) {
        final o = MyVendorOrder.fromRow(_orderRow(status: s.wire));
        expect(o.canCancel, s == VendorOrderStatus.placed,
            reason: 'canCancel wrong for ${s.wire}');
      }
    });

    test('place_vendor_order return maps, token and listed value included', () {
      final p = PlacedVendorOrder.fromRow(const {
        'order_id': 'o-9',
        'order_qr_token': 'tok-9',
        'listed_value_ugx': 7500,
        'status': 'PLACED',
      });
      expect(p.orderId, 'o-9');
      expect(p.orderQrToken, 'tok-9');
      expect(p.listedValueUgx, 7500);
      expect(p.status, VendorOrderStatus.placed);
    });
  });

  group('attendee status vocabulary', () {
    test('all seven statuses have a distinct attendee label', () {
      final labels = {
        for (final s in VendorOrderStatus.values) attendeeOrderStatus(s).label,
      };
      expect(labels, hasLength(VendorOrderStatus.values.length));
    });

    test('no label or note ever asserts payment (SOUL red line 4)', () {
      for (final s in VendorOrderStatus.values) {
        final text =
            '${attendeeOrderStatus(s).label} ${attendeeOrderNote(s) ?? ''}'
                .toLowerCase();
        expect(text.contains('paid'), isFalse, reason: 'PAID leaked on ${s.wire}');
        expect(text.contains('receipt'), isFalse, reason: 'receipt on ${s.wire}');
        expect(text.contains('refund'), isFalse, reason: 'refund on ${s.wire}');
      }
    });
  });

  // =========================================================================
  // Pure: error classifiers — one case per DOCUMENTED backend ERRCODE.
  // =========================================================================
  group('classifyPlaceOrderError', () {
    test('42501 → the attendance gate, in words the attendee can act on', () {
      expect(classifyPlaceOrderError(_err('42501')),
          contains('checked in'));
    });

    test('no_data_found (P0002 AND 02000) → the booth is not taking orders', () {
      for (final code in ['P0002', '02000']) {
        expect(classifyPlaceOrderError(_err(code)),
            contains("isn't taking orders"),
            reason: code);
      }
    });

    test('23514 → the menu changed, refresh and order again', () {
      expect(classifyPlaceOrderError(_err('23514')), contains('menu'));
    });

    test('network → check My orders, and NEVER "try again" (no idempotency key)',
        () {
      final copy = classifyPlaceOrderError(_err('', network: true));
      expect(copy, contains('My orders'));
      expect(copy.toLowerCase(), isNot(contains('try again')));
    });

    test('an unmapped code falls through to the wrapper copy, never a raw code',
        () {
      expect(classifyPlaceOrderError(_err('42P01')), 'generic');
    });
  });

  group('classifyCancelOrderError', () {
    test('23514 → too late, the booth already started (the accept race)', () {
      expect(classifyCancelOrderError(_err('23514')), contains('Too late'));
    });

    test('no_data_found (P0002 AND 02000) → the order is gone', () {
      for (final code in ['P0002', '02000']) {
        expect(classifyCancelOrderError(_err(code)), contains("isn't there"),
            reason: code);
      }
    });

    test('42501 → not yours to cancel', () {
      expect(classifyCancelOrderError(_err('42501')), contains('yours'));
    });

    test('network → refresh and look, never a blind retry', () {
      final copy = classifyCancelOrderError(_err('', network: true));
      expect(copy, contains('refresh'));
      expect(copy.toLowerCase(), isNot(contains('try again')));
    });
  });

  // =========================================================================
  // The LIVE-only Order entry point on the B1 booth detail.
  // =========================================================================
  group('booth detail — the Order entry point', () {
    testWidgets('a LIVE booth offers "Order from this booth"', (t) async {
      await _pump(t,
          location: '/g/$_gid/booths/$_presence', feed: FakeFeedRepo());
      expect(find.text('Order from this booth'), findsOneWidget);
    });

    testWidgets('PAUSED / SOLD_OUT / unknown stay read-only, exactly as B1',
        (t) async {
      for (final status in ['PAUSED', 'SOLD_OUT', 'WEIRD_FUTURE_STATUS']) {
        await _pump(t,
            location: '/g/$_gid/booths/$_presence',
            feed: FakeFeedRepo(status: status));
        expect(find.text('Order from this booth'), findsNothing,
            reason: 'order CTA leaked on $status');
        // The menu is still readable — visible-but-labelled, not hidden.
        expect(find.text('Menu'), findsOneWidget, reason: status);
      }
    });

    testWidgets('a LIVE booth with NOTHING available offers no order CTA',
        (t) async {
      await _pump(
        t,
        location: '/g/$_gid/booths/$_presence',
        feed: FakeFeedRepo(menu: const [
          {'name': 'Gone', 'price_ugx': 9000, 'available': false},
        ]),
      );
      expect(find.text('Order from this booth'), findsNothing);
    });
  });

  // =========================================================================
  // The composer.
  // =========================================================================
  group('order composer', () {
    testWidgets('offers steppers for AVAILABLE items only', (t) async {
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(),
          order: FakeOrderRepo());
      expect(find.byType(VendorOrderComposerScreen), findsOneWidget);
      expect(find.text('Rolex'), findsOneWidget);
      expect(find.text('Chai'), findsOneWidget);
      // The sold-out line is not orderable at all — no stepper, no row.
      expect(find.text('Gone'), findsNothing);
    });

    testWidgets(
        'the running total and the commit copy track the basket exactly',
        (t) async {
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(),
          order: FakeOrderRepo());

      // Empty basket → the action is dead, and a 0 total is never rendered as
      // "UGX 0" (the PriceText law).
      expect(_placeEnabled(t), isFalse,
          reason: 'an empty basket must not be placeable');
      expect(find.text('Place order — nothing to pay at the booth'),
          findsOneWidget);
      expect(find.textContaining('UGX 0'), findsNothing);

      // 2 × Rolex (5,000) = 10,000.
      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).first);
      await t.pump();
      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).first);
      await t.pump();
      expect(
        find.text('Place order — pay UGX 10,000 at the booth'),
        findsOneWidget,
      );

      // + 1 × Chai (2,000) = 12,000.
      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).at(1));
      await t.pump();
      expect(
        find.text('Place order — pay UGX 12,000 at the booth'),
        findsOneWidget,
      );

      // Stepping back down is exact too.
      await t.tap(find.widgetWithIcon(IconButton, Icons.remove_rounded).first);
      await t.pump();
      expect(
        find.text('Place order — pay UGX 7,000 at the booth'),
        findsOneWidget,
      );
    });

    testWidgets('placing sends name+quantity for the booth TEAM, menu-ordered',
        (t) async {
      final repo = FakeOrderRepo();
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(),
          order: repo);

      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).at(1));
      await t.pump();
      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).first);
      await t.pump();
      await t.tap(find.textContaining('Place order'));
      await t.pumpAndSettle();

      expect(repo.placeCalls, 1);
      expect(repo.lastGatheringId, _gid);
      expect(repo.lastTeamId, _team);
      expect(repo.lastItems, [
        {'name': 'Rolex', 'quantity': 1},
        {'name': 'Chai', 'quantity': 1},
      ]);
    });

    testWidgets('COMMIT-ONCE — a second tap while in flight never re-fires',
        (t) async {
      final repo = HangingOrderRepo();
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(),
          order: repo);

      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).first);
      await t.pump();
      await t.tap(find.textContaining('Place order'));
      await t.pump();
      expect(repo.placeCalls, 1);

      // The button is now a spinner — tap where it was anyway.
      await t.tap(find.byType(FilledButton).last, warnIfMissed: false);
      await t.pump();
      expect(repo.placeCalls, 1,
          reason: 'place_vendor_order has no idempotency key — a double-fire '
              'is a real second order');
    });

    testWidgets(
        'on success the pickup QR renders from the RPC return — no extra read',
        (t) async {
      final repo = FakeOrderRepo();
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(),
          order: repo);

      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).first);
      await t.pump();
      await t.tap(find.textContaining('Place order'));
      await t.pumpAndSettle();

      expect(find.byType(OrderPickupQr), findsOneWidget);
      final qr = t.widget<OrderPickupQr>(find.byType(OrderPickupQr));
      expect(qr.orderQrToken, 'tok-new',
          reason: 'the token must come from place_vendor_order itself');
      // The SERVER's listed value, not the composer's preview.
      expect(find.textContaining('Pay UGX 12,000 to the vendor at the booth'),
          findsOneWidget);
      // The confirmation is not a second `my_vendor_orders` read.
      expect(repo.listCalls, 0);
      // The action is gone — there is no way to place the same basket twice.
      expect(find.textContaining('Place order'), findsNothing);
    });

    testWidgets('a mapped place failure shows its copy over the kept basket',
        (t) async {
      final repo = FakeOrderRepo()..placeError = _err('42501');
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(),
          order: repo);

      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).first);
      await t.pump();
      await t.tap(find.textContaining('Place order'));
      await t.pumpAndSettle();

      expect(find.textContaining('checked in'), findsOneWidget);
      // The basket survived, so a re-place costs one tap, not five.
      expect(find.text('Place order — pay UGX 5,000 at the booth'),
          findsOneWidget);
      // The dismissal is "OK", never "Try again" — an ambiguous write must not
      // grow a retry affordance.
      expect(find.text('Try again'), findsNothing);
      expect(find.text('OK'), findsOneWidget);
    });

    testWidgets(
        'a draft line that has left the live menu cannot leave the button live',
        (t) async {
      // RF046-2: the commit gate must be what a tap would ACTUALLY send
      // (`toRpcItems` against the live orderable menu), not the raw draft key
      // count — otherwise a draft holding a name the menu no longer carries
      // reads as an enabled button whose tap silently no-ops in `place()`'s
      // `items.isEmpty` guard.
      final repo = FakeOrderRepo();
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(),
          order: repo);

      // Seed the draft with a line the menu does not carry — the state a
      // mid-composition menu refresh would leave behind.
      const key = (gatheringId: _gid, presenceId: _presence);
      final container = ProviderScope.containerOf(
        t.element(find.byType(VendorOrderComposerScreen)),
        listen: false,
      );
      container
          .read(orderComposerControllerProvider(key).notifier)
          .setQuantity('Vanished', 3);
      await t.pumpAndSettle();

      expect(find.text('Vanished'), findsNothing,
          reason: 'the stale line is not orderable, so it is not offered');
      expect(_placeEnabled(t), isFalse,
          reason: 'nothing in the draft resolves against the live menu, so the '
              'button must be dead rather than a silent no-op');

      // …and even forcing the tap sends nothing.
      await t.tap(find.byType(FilledButton).first, warnIfMissed: false);
      await t.pumpAndSettle();
      expect(repo.placeCalls, 0);

      // A line that IS on the menu brings the button back — the gate tracks the
      // sendable basket, it does not just stay dead.
      await t.tap(find.widgetWithIcon(IconButton, Icons.add_rounded).first);
      await t.pump();
      expect(_placeEnabled(t), isTrue);
      expect(find.text('Place order — pay UGX 5,000 at the booth'),
          findsOneWidget,
          reason: 'the stale line contributes nothing to the total either');
    });

    testWidgets('a deep link into the composer of a PAUSED booth is refused',
        (t) async {
      await _pump(t,
          location: '/g/$_gid/booths/$_presence/order',
          feed: FakeFeedRepo(status: 'PAUSED'),
          order: FakeOrderRepo());
      expect(find.textContaining("can't order from it"), findsOneWidget);
      expect(find.textContaining('Place order'), findsNothing);
    });
  });

  // =========================================================================
  // My orders.
  // =========================================================================
  group('my orders', () {
    testWidgets('no orders → the honest empty state, never an error', (t) async {
      await _pump(t, location: '/g/$_gid/orders', order: FakeOrderRepo());
      expect(find.byType(MyVendorOrdersScreen), findsOneWidget);
      expect(find.textContaining("haven't ordered"), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('a read failure → inline error + Retry', (t) async {
      final repo = FakeOrderRepo()
        ..listError = const ZukaRpcException(userMessage: 'Offline right now.');
      await _pump(t, location: '/g/$_gid/orders', order: repo);
      expect(find.text('Offline right now.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('renders ALL SEVEN statuses — terminals included', (t) async {
      final repo = FakeOrderRepo()
        ..orders = [
          for (final s in VendorOrderStatus.values)
            MyVendorOrder.fromRow(_orderRow(id: 'o-${s.wire}', status: s.wire)),
        ];
      await _pump(t,
          location: '/g/$_gid/orders', order: repo, surface: _tallSurface);

      for (final s in VendorOrderStatus.values) {
        expect(find.text(attendeeOrderStatus(s).label), findsOneWidget,
            reason: '${s.wire} did not render');
      }
    });

    testWidgets('the pickup QR renders on READY, and ONLY on READY', (t) async {
      final repo = FakeOrderRepo()
        ..orders = [
          for (final s in VendorOrderStatus.values)
            MyVendorOrder.fromRow(_orderRow(
              id: 'o-${s.wire}',
              status: s.wire,
              token: 'tok-${s.wire}',
            )),
        ];
      await _pump(t,
          location: '/g/$_gid/orders', order: repo, surface: _tallSurface);

      expect(find.byType(OrderPickupQr), findsOneWidget);
      final qr = t.widget<OrderPickupQr>(find.byType(OrderPickupQr));
      expect(qr.orderQrToken, 'tok-READY',
          reason: 'the QR must come from the READY row itself');
    });

    testWidgets('Cancel is offered ONLY on a PLACED order', (t) async {
      final repo = FakeOrderRepo()
        ..orders = [
          for (final s in VendorOrderStatus.values)
            MyVendorOrder.fromRow(_orderRow(id: 'o-${s.wire}', status: s.wire)),
        ];
      await _pump(t,
          location: '/g/$_gid/orders', order: repo, surface: _tallSurface);
      expect(find.text('Cancel order'), findsOneWidget,
          reason: 'exactly one of the seven rows is PLACED');
    });

    testWidgets('cancel calls the RPC and RE-READS rather than flipping locally',
        (t) async {
      final repo = FakeOrderRepo()
        ..orders = [MyVendorOrder.fromRow(_orderRow(id: 'o-7'))];
      await _pump(t, location: '/g/$_gid/orders', order: repo);
      final readsBefore = repo.listCalls;

      // The server is now the one that says CANCELLED — the screen must show
      // what it re-reads, not what it guessed.
      repo.orders = [
        MyVendorOrder.fromRow(_orderRow(id: 'o-7', status: 'CANCELLED')),
      ];
      await t.tap(find.text('Cancel order'));
      await t.pumpAndSettle();

      expect(repo.cancelCalls, 1);
      expect(repo.lastCancelledId, 'o-7');
      expect(repo.listCalls, greaterThan(readsBefore),
          reason: 'a settled cancel must re-read my_vendor_orders');
      expect(find.text(attendeeOrderStatus(VendorOrderStatus.cancelled).label),
          findsOneWidget);
      expect(find.text('Cancel order'), findsNothing);
    });

    testWidgets('COMMIT-ONCE — a second cancel tap while in flight never fires',
        (t) async {
      final repo = HangingOrderRepo()
        ..orders = [MyVendorOrder.fromRow(_orderRow(id: 'o-7'))];
      await _pump(t, location: '/g/$_gid/orders', order: repo);

      await t.tap(find.text('Cancel order'));
      await t.pump();
      expect(repo.cancelCalls, 1);

      await t.tap(find.byType(OutlinedButton).last, warnIfMissed: false);
      await t.pump();
      expect(repo.cancelCalls, 1);
    });

    testWidgets('a mapped cancel failure shows its copy on that row', (t) async {
      final repo = FakeOrderRepo()
        ..orders = [MyVendorOrder.fromRow(_orderRow(id: 'o-7'))]
        ..cancelError = _err('23514');
      await _pump(t, location: '/g/$_gid/orders', order: repo);

      await t.tap(find.text('Cancel order'));
      await t.pumpAndSettle();

      expect(find.textContaining('Too late'), findsOneWidget);
    });
  });

  // =========================================================================
  // The ADR-034 painter seam (Amendment 2) — the pickup QR is the third policy
  // widget on ZukaQrCode, and its settings live at ITS call site.
  // =========================================================================
  group('OrderPickupQr on the ZukaQrCode seam', () {
    testWidgets('paints the token verbatim with SQUARE modules', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(body: Center(child: OrderPickupQr(orderQrToken: 'tok-x'))),
      ));
      await t.pumpAndSettle();

      final seam = t.widget<ZukaQrCode>(find.byType(ZukaQrCode));
      expect(seam.data, 'tok-x',
          reason: 'the widget must never reformat or derive the token');
      expect(seam.modules, ZukaQrModules.square,
          reason: 'module rounding costs the most on a cheap vendor camera — a '
              'painter swap must not silently restore it (ADR-034 Am. 2)');
      // Still exactly one pretty_qr_code render, through the seam.
      expect(find.byType(PrettyQrView), findsOneWidget);
    });

    testWidgets('the magnet QR keeps SMOOTH modules — the seam did not flatten '
        'the two policies into one', (t) async {
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Center(child: DeepLinkQr(url: 'https://zukaapp.com/g/x')),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.widget<ZukaQrCode>(find.byType(ZukaQrCode)).modules,
          ZukaQrModules.smooth);
    });
  });

  // =========================================================================
  // Entry point: the feed's persistent My-orders affordance.
  // =========================================================================
  group('feed → My orders entry point', () {
    testWidgets('shown even when the booth list is EMPTY, and it navigates',
        (t) async {
      final feed = FakeFeedRepo()..booths = const [];
      await _pump(t,
          location: '/g/$_gid/booths', feed: feed, order: FakeOrderRepo());

      expect(find.text('My orders'), findsOneWidget);
      await t.tap(find.text('My orders'));
      await t.pumpAndSettle();
      expect(find.byType(MyVendorOrdersScreen), findsOneWidget);
    });
  });
}

/// Whether the composer's commit button is live. Reads the button's `onPressed`
/// rather than its look, so a styling change can't quietly turn a dead control
/// into a live one — the commit-once guard is a behaviour, not a colour.
bool _placeEnabled(WidgetTester t) {
  final f = find.byType(FilledButton);
  if (f.evaluate().isEmpty) return false;
  return t.widget<FilledButton>(f.first).onPressed != null;
}
