// F033 — the vendor Orders tab (C3): the VendorOrder model + row parsing, the
// per-row legal-transition gating, the reject-reason vocabulary + picker, the
// accept/ready/reject action controller (commit-once teeth), the manual-token
// collect controller, and the pure error classifiers for every documented
// SQLSTATE off fn_vendor_order.sql. No Supabase, no network.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/vendor/vendor_event_hub_screen.dart';
import 'package:zuka/features/vendor/vendor_models.dart';
import 'package:zuka/features/vendor/vendor_providers.dart';
import 'package:zuka/features/vendor/vendor_repository.dart';

const _gid = 'ZKA_GATH_1';
final _dummy = SupabaseClient('http://localhost', 'k');

ZukaRpcException _err(String code, {bool network = false}) => ZukaRpcException(
      userMessage: 'generic',
      rawCode: network ? null : code,
      isNetwork: network,
    );

VendorOrder _order({
  String id = 'o-1',
  String? buyer = 'Ada',
  VendorOrderStatus status = VendorOrderStatus.placed,
  int listed = 12000,
  String token = 'tok-1',
}) =>
    VendorOrder(
      id: id,
      buyerDisplay: buyer,
      status: status,
      items: const [
        VendorOrderLine(
          name: 'Rolex',
          unitPriceUgx: 6000,
          quantity: 2,
          lineValueUgx: 12000,
        ),
      ],
      listedValueUgx: listed,
      orderQrToken: token,
      placedAt: DateTime.parse('2026-07-22T10:00:00Z'),
    );

/// Fakes the read + four transition RPCs. Counts calls (commit-once teeth) and
/// can throw a chosen mapped [ZukaRpcException] per surface.
class FakeOrdersRepo extends VendorRepository {
  FakeOrdersRepo() : super(ZukaRpcClient(_dummy));

  List<VendorOrder> orders = const [];
  int listCalls = 0;

  int acceptCalls = 0;
  int readyCalls = 0;
  int rejectCalls = 0;
  int collectCalls = 0;
  String? lastRejectReason;
  String? lastCollectToken;
  ZukaRpcException? acceptError;
  ZukaRpcException? readyError;
  ZukaRpcException? rejectError;
  ZukaRpcException? collectError;

  @override
  Future<VendorConsoleContext?> resolveConsoleContext(String g) async => null;

  @override
  Future<List<VendorOrder>> listTeamOrders(String g, {String? status}) async {
    listCalls++;
    return orders;
  }

  @override
  Future<VendorOrderStatus> acceptOrder(String id) async {
    acceptCalls++;
    if (acceptError != null) throw acceptError!;
    return VendorOrderStatus.preparing;
  }

  @override
  Future<VendorOrderStatus> readyOrder(String id) async {
    readyCalls++;
    if (readyError != null) throw readyError!;
    return VendorOrderStatus.ready;
  }

  @override
  Future<VendorOrderStatus> rejectOrder(String id, {String? reasonCode}) async {
    rejectCalls++;
    lastRejectReason = reasonCode;
    if (rejectError != null) throw rejectError!;
    return VendorOrderStatus.rejected;
  }

  @override
  Future<void> collectOrder(String token) async {
    collectCalls++;
    lastCollectToken = token;
    if (collectError != null) throw collectError!;
  }
}

/// A repo whose accept/collect never complete — lets a test observe the
/// synchronous in-flight guard before the future settles.
class HangingOrdersRepo extends VendorRepository {
  HangingOrdersRepo() : super(ZukaRpcClient(_dummy));
  int acceptCalls = 0;
  int collectCalls = 0;

  @override
  Future<VendorConsoleContext?> resolveConsoleContext(String g) async => null;
  @override
  Future<List<VendorOrder>> listTeamOrders(String g, {String? status}) async =>
      const [];
  @override
  Future<VendorOrderStatus> acceptOrder(String id) {
    acceptCalls++;
    return Completer<VendorOrderStatus>().future;
  }

  @override
  Future<void> collectOrder(String token) {
    collectCalls++;
    return Completer<void>().future;
  }
}

ProviderContainer _container(VendorRepository repo) {
  final c = ProviderContainer(
    overrides: [vendorRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  return c;
}

VendorOrderActionController _action(ProviderContainer c, [String id = 'o-1']) {
  final sub =
      c.listen(vendorOrderActionControllerProvider(id), (_, _) {});
  addTearDown(sub.close);
  return c.read(vendorOrderActionControllerProvider(id).notifier);
}

VendorOrderActionState _actionState(ProviderContainer c, [String id = 'o-1']) =>
    c.read(vendorOrderActionControllerProvider(id));

VendorCollectController _collect(ProviderContainer c) {
  final sub = c.listen(vendorCollectControllerProvider(_gid), (_, _) {});
  addTearDown(sub.close);
  return c.read(vendorCollectControllerProvider(_gid).notifier);
}

VendorCollectState _collectState(ProviderContainer c) =>
    c.read(vendorCollectControllerProvider(_gid));

Future<void> _pumpHub(
  WidgetTester t,
  VendorRepository repo,
) async {
  // Pump the hub screen directly (not through the router) so the `/vendor`
  // parent list never fires a real network read through the dummy client. The
  // Status tab still resolves its context via the overridden repo (→ null).
  await t.pumpWidget(
    ProviderScope(
      overrides: [vendorRepositoryProvider.overrideWithValue(repo)],
      child: const MaterialApp(
        home: VendorEventHubScreen(gatheringId: _gid),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.text('Orders'));
  await t.pumpAndSettle();
}

void main() {
  // -------------------------------------------------------------------------
  group('VendorOrderStatus + row parsing', () {
    test('the three live states are active, terminal states are not', () {
      expect(VendorOrderStatus.placed.isActive, isTrue);
      expect(VendorOrderStatus.preparing.isActive, isTrue);
      expect(VendorOrderStatus.ready.isActive, isTrue);
      for (final s in [
        VendorOrderStatus.collected,
        VendorOrderStatus.rejected,
        VendorOrderStatus.cancelled,
        VendorOrderStatus.expired,
      ]) {
        expect(s.isActive, isFalse, reason: '$s must be terminal');
      }
    });

    test('fromRow mirrors the RPC row 1:1, nullable timestamps + buyer', () {
      final o = VendorOrder.fromRow({
        'id': 'o-9',
        'buyer_display': null,
        'status': 'READY',
        'items': [
          {
            'name': 'Chai',
            'unit_price_ugx': 2000,
            'quantity': 3,
            'line_value_ugx': 6000,
          },
        ],
        'listed_value_ugx': 6000,
        'order_qr_token': 'qr-9',
        'placed_at': '2026-07-22T09:00:00Z',
        'ready_at': '2026-07-22T09:05:00Z',
        'collected_at': null,
        'terminal_at': null,
      });
      expect(o.id, 'o-9');
      expect(o.buyerDisplay, isNull);
      expect(o.status, VendorOrderStatus.ready);
      expect(o.items.single.name, 'Chai');
      expect(o.items.single.quantity, 3);
      expect(o.listedValueUgx, 6000);
      expect(o.orderQrToken, 'qr-9');
      expect(o.readyAt, isNotNull);
      expect(o.collectedAt, isNull);
      expect(o.terminalAt, isNull);
    });

    test('fromWire throws on an unknown status (contract violation, loud)', () {
      expect(() => VendorOrderStatus.fromWire('PAID'), throwsFormatException);
    });
  });

  // -------------------------------------------------------------------------
  group('per-row legal-transition gating (mirrors fn_vendor_order guards)', () {
    test('PLACED offers only accept + reject', () {
      expect(VendorOrder.legalActionsFor(VendorOrderStatus.placed),
          [VendorOrderAction.accept, VendorOrderAction.reject]);
    });
    test('PREPARING offers only ready + reject', () {
      expect(VendorOrder.legalActionsFor(VendorOrderStatus.preparing),
          [VendorOrderAction.ready, VendorOrderAction.reject]);
    });
    test('READY + every terminal state offer NO per-row action', () {
      for (final s in [
        VendorOrderStatus.ready,
        VendorOrderStatus.collected,
        VendorOrderStatus.rejected,
        VendorOrderStatus.cancelled,
        VendorOrderStatus.expired,
      ]) {
        expect(VendorOrder.legalActionsFor(s), isEmpty, reason: '$s');
      }
    });
  });

  // -------------------------------------------------------------------------
  group('reject reason vocabulary — exactly the four backend-legal codes', () {
    test('the enum IS the backend set (fn_vendor_order p_reason check)', () {
      expect(
        VendorRejectReason.values.map((r) => r.code).toSet(),
        {'sold_out', 'closing', 'cannot_fulfil', 'other'},
      );
      expect(VendorRejectReason.values, hasLength(4));
    });
  });

  // -------------------------------------------------------------------------
  group('VendorOrderActionController — accept/ready/reject', () {
    test('accept → currentStatus PREPARING, phase idle, RPC once', () async {
      final repo = FakeOrdersRepo();
      final c = _container(repo);
      await _action(c).accept();
      final s = _actionState(c);
      expect(s.currentStatus, VendorOrderStatus.preparing);
      expect(s.phase, OrderActionPhase.idle);
      expect(repo.acceptCalls, 1);
    });

    test('accept THEN ready is allowed on the one controller (not locked)',
        () async {
      final repo = FakeOrdersRepo();
      final c = _container(repo);
      final ctrl = _action(c);
      await ctrl.accept();
      await ctrl.ready();
      final s = _actionState(c);
      expect(s.currentStatus, VendorOrderStatus.ready);
      expect(repo.acceptCalls, 1);
      expect(repo.readyCalls, 1);
    });

    test('reject → REJECTED is terminal, a further action is a no-op', () async {
      final repo = FakeOrdersRepo();
      final c = _container(repo);
      final ctrl = _action(c);
      await ctrl.reject(reasonCode: 'sold_out');
      expect(_actionState(c).currentStatus, VendorOrderStatus.rejected);
      expect(repo.lastRejectReason, 'sold_out');
      // Terminal guard: accept after a terminal reject never fires.
      await ctrl.accept();
      expect(repo.acceptCalls, 0);
    });

    test('in-flight guard: a second accept while one runs never re-fires',
        () async {
      final repo = HangingOrdersRepo();
      final c = _container(repo);
      final ctrl = _action(c);
      unawaited(ctrl.accept());
      expect(_actionState(c).phase, OrderActionPhase.working);
      unawaited(ctrl.accept());
      expect(repo.acceptCalls, 1);
    });

    test('error path maps the code and preserves network flag', () async {
      final repo = FakeOrdersRepo()..acceptError = _err('x', network: true);
      final c = _container(repo);
      await _action(c).accept();
      final s = _actionState(c);
      expect(s.phase, OrderActionPhase.error);
      expect(s.errorIsNetwork, isTrue);
      expect(s.error, contains('refresh'));
    });
  });

  // -------------------------------------------------------------------------
  group('VendorCollectController — manual pickup token', () {
    test('a blank token never reaches the RPC', () async {
      final repo = FakeOrdersRepo();
      final c = _container(repo);
      await _collect(c).collect('   ');
      expect(repo.collectCalls, 0);
      expect(_collectState(c).phase, CollectPhase.idle);
    });

    test('success → collected AND the queue is invalidated (refetched)',
        () async {
      final repo = FakeOrdersRepo()..orders = [_order()];
      final c = _container(repo);
      // Activate the queue so an invalidate triggers a refetch.
      final sub = c.listen(teamVendorOrdersProvider(_gid), (_, _) {});
      addTearDown(sub.close);
      await c.read(teamVendorOrdersProvider(_gid).future);
      expect(repo.listCalls, 1);

      await _collect(c).collect('  tok-1 ');
      expect(repo.collectCalls, 1);
      expect(repo.lastCollectToken, 'tok-1'); // trimmed
      expect(_collectState(c).phase, CollectPhase.collected);
      await c.read(teamVendorOrdersProvider(_gid).future);
      expect(repo.listCalls, 2); // invalidated → re-read
    });

    test('in-flight guard: a second collect while one runs never re-fires',
        () async {
      final repo = HangingOrdersRepo();
      final c = _container(repo);
      final ctrl = _collect(c);
      unawaited(ctrl.collect('tok-1'));
      expect(_collectState(c).phase, CollectPhase.collecting);
      unawaited(ctrl.collect('tok-1'));
      expect(repo.collectCalls, 1);
    });

    test('error path maps the code and preserves network flag', () async {
      final repo = FakeOrdersRepo()..collectError = _err('x', network: true);
      final c = _container(repo);
      await _collect(c).collect('tok-1');
      final s = _collectState(c);
      expect(s.phase, CollectPhase.error);
      expect(s.errorIsNetwork, isTrue);
    });
  });

  // -------------------------------------------------------------------------
  group('classifyOrderActionError — every documented SQLSTATE', () {
    test('network → re-check copy, never implies a safe retry', () {
      final m = classifyOrderActionError(
          VendorOrderAction.accept, _err('x', network: true));
      expect(m.toLowerCase(), contains('refresh'));
      expect(m.toLowerCase(), isNot(contains('retry')));
    });
    test('42501 → not-your-team', () {
      expect(
        classifyOrderActionError(VendorOrderAction.ready, _err('42501')),
        contains("team's"),
      );
    });
    test('no_data_found (P0002/02000) → order gone', () {
      for (final code in ['P0002', '02000']) {
        expect(
          classifyOrderActionError(VendorOrderAction.accept, _err(code)),
          contains('no longer in the queue'),
        );
      }
    });
    test('23514 → wrong-status copy differs per action', () {
      final a = classifyOrderActionError(
          VendorOrderAction.accept, _err('23514'));
      final r = classifyOrderActionError(
          VendorOrderAction.ready, _err('23514'));
      final j = classifyOrderActionError(
          VendorOrderAction.reject, _err('23514'));
      expect(a, contains('accepted'));
      expect(r, contains('preparing'));
      expect(j, contains('rejected'));
    });
    test('an unmapped code falls back to the generic wrapper copy', () {
      expect(
        classifyOrderActionError(VendorOrderAction.accept, _err('ZK999')),
        'generic',
      );
    });
  });

  // -------------------------------------------------------------------------
  group('classifyCollectOrderError — every documented SQLSTATE', () {
    test('network → re-check copy, no retry implication', () {
      final m = classifyCollectOrderError(_err('x', network: true));
      expect(m.toLowerCase(), contains('refresh'));
      expect(m.toLowerCase(), isNot(contains('retry')));
    });
    test('23505 → already-collected (double-scan)', () {
      expect(classifyCollectOrderError(_err('23505')),
          contains('already collected'));
    });
    test('no_data_found → no order matches the code', () {
      for (final code in ['P0002', '02000']) {
        expect(classifyCollectOrderError(_err(code)),
            contains('No order matches'));
      }
    });
    test('42501 → foreign token', () {
      expect(classifyCollectOrderError(_err('42501')),
          contains("your team's orders"));
    });
    test('23514 → cancelled/rejected/expired window', () {
      expect(classifyCollectOrderError(_err('23514')),
          contains('pickup window'));
    });
    test('an unmapped code falls back to the generic wrapper copy', () {
      expect(classifyCollectOrderError(_err('ZK999')), 'generic');
    });
  });

  // -------------------------------------------------------------------------
  group('Orders tab widget — gating, bucketing, money-blind, reject picker', () {
    testWidgets('PLACED shows Accept + Reject, never a Ready button',
        (t) async {
      final repo = FakeOrdersRepo()..orders = [_order()];
      await _pumpHub(t, repo);
      expect(find.widgetWithText(FilledButton, 'Accept'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Reject'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Ready'), findsNothing);
    });

    testWidgets('PREPARING shows Ready + Reject, never an Accept button',
        (t) async {
      final repo = FakeOrdersRepo()
        ..orders = [_order(status: VendorOrderStatus.preparing)];
      await _pumpHub(t, repo);
      expect(find.widgetWithText(FilledButton, 'Ready'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Reject'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Accept'), findsNothing);
    });

    testWidgets('READY has NO per-row action (collection is token-bound)',
        (t) async {
      final repo = FakeOrdersRepo()
        ..orders = [_order(status: VendorOrderStatus.ready)];
      await _pumpHub(t, repo);
      expect(find.widgetWithText(FilledButton, 'Ready'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Accept'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Reject'), findsNothing);
    });

    testWidgets('terminal orders sit in a separate "Past orders" section',
        (t) async {
      final repo = FakeOrdersRepo()
        ..orders = [_order(status: VendorOrderStatus.collected)];
      await _pumpHub(t, repo);
      expect(find.textContaining('Past orders'), findsOneWidget);
      // No live-queue actions on a terminal order.
      expect(find.widgetWithText(FilledButton, 'Accept'), findsNothing);
    });

    testWidgets('money-blind: "Collect at pickup" + UGX, never paid/total',
        (t) async {
      final repo = FakeOrdersRepo()..orders = [_order(listed: 12000)];
      await _pumpHub(t, repo);
      expect(find.text('Collect at pickup'), findsOneWidget);
      expect(find.textContaining('UGX'), findsWidgets);
      expect(find.textContaining('paid', findRichText: true), findsNothing);
      expect(find.textContaining('Paid'), findsNothing);
      expect(find.textContaining('Total'), findsNothing);
    });

    testWidgets('Reject opens the four-reason picker; selecting sends the code',
        (t) async {
      final repo = FakeOrdersRepo()..orders = [_order()];
      await _pumpHub(t, repo);
      await t.tap(find.widgetWithText(OutlinedButton, 'Reject'));
      await t.pumpAndSettle();
      // Exactly the four backend-legal reasons appear.
      expect(find.text('Sold out'), findsOneWidget);
      expect(find.text('Closing up'), findsOneWidget);
      expect(find.text("Can't fulfil it"), findsOneWidget);
      expect(find.text('Other'), findsOneWidget);
      await t.tap(find.text('Sold out'));
      await t.pumpAndSettle();
      expect(repo.rejectCalls, 1);
      expect(repo.lastRejectReason, 'sold_out');
    });

    testWidgets('empty queue shows the honest "no orders yet" state',
        (t) async {
      final repo = FakeOrdersRepo()..orders = const [];
      await _pumpHub(t, repo);
      expect(find.textContaining('No orders yet'), findsOneWidget);
    });
  });
}
