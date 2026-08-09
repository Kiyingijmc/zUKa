// F045 — the vendor hub Menu tab (C2): the `vendor_event_menu` snapshot model +
// row parsing, the pure category grouping, the three honest view states (live
// menu · first-visit import · no booths at all), the commit-once import/push
// controller, and the pure error classifiers for every documented SQLSTATE off
// import_menu_template / push_menu_template_to_live. No Supabase, no network.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/vendor/vendor_booths_models.dart';
import 'package:zuka/features/vendor/vendor_event_hub_screen.dart';
import 'package:zuka/features/vendor/vendor_menu_models.dart';
import 'package:zuka/features/vendor/vendor_menu_providers.dart';
import 'package:zuka/features/vendor/vendor_menu_repository.dart';
import 'package:zuka/features/vendor/vendor_models.dart';
import 'package:zuka/features/vendor/vendor_providers.dart';
import 'package:zuka/features/vendor/vendor_repository.dart';

const _gid = 'ZKA_GATH_1';
const _team = 'team-1';
const _key = (gatheringId: _gid, vendorTeamId: _team);
final _dummy = SupabaseClient('http://localhost', 'k');

ZukaRpcException _err(String code, {bool network = false}) => ZukaRpcException(
      userMessage: 'generic',
      rawCode: network ? null : code,
      isNetwork: network,
    );

VendorEventMenu _menu(List<VendorEventMenuItem> items) => VendorEventMenu(
      id: 'vem-1',
      sourceTemplateId: 't-1',
      sourceTemplateVersion: 3,
      items: items,
    );

VendorEventMenuItem _item(
  String name, {
  int price = 6000,
  String? category = 'Food',
  bool available = true,
}) =>
    VendorEventMenuItem(
      name: name,
      priceUgx: price,
      category: category,
      available: available,
    );

VendorBooth _booth({String id = 't-1', String name = 'Rolex Corner'}) =>
    VendorBooth(
      templateId: id,
      vendorCompanyId: 'co-1',
      name: name,
      vendorCategoryId: 'cat-1',
      categoryName: 'Food',
      version: 3,
      usedAtCount: 0,
      categoryLocked: false,
      liveGatheringRefs: const [],
    );

/// Fakes the ONE read + the two write RPCs the Menu tab uses. Counts calls
/// (commit-once + refetch teeth) and can throw a chosen mapped exception per
/// surface. `view` is mutable so a test can prove the tab re-reads AFTER a push
/// rather than trusting a local guess.
class FakeMenuRepo extends VendorMenuRepository {
  FakeMenuRepo() : super(ZukaRpcClient(_dummy), _dummy);

  VendorEventMenuView view = const VendorEventMenuView();
  int loadCalls = 0;
  int importCalls = 0;
  int pushCalls = 0;
  String? lastTemplateId;
  String? lastTeamId;
  String? lastGatheringId;
  ZukaRpcException? loadError;
  ZukaRpcException? importError;
  ZukaRpcException? pushError;

  @override
  Future<VendorEventMenuView> loadEventMenu({
    required String gatheringId,
    required String vendorTeamId,
  }) async {
    loadCalls++;
    if (loadError != null) throw loadError!;
    return view;
  }

  @override
  Future<void> importMenu({
    required String templateId,
    required String gatheringId,
    required String vendorTeamId,
  }) async {
    importCalls++;
    lastTemplateId = templateId;
    lastGatheringId = gatheringId;
    lastTeamId = vendorTeamId;
    if (importError != null) throw importError!;
  }

  @override
  Future<void> pushToLive({
    required String vendorTeamId,
    required String gatheringId,
  }) async {
    pushCalls++;
    lastTeamId = vendorTeamId;
    lastGatheringId = gatheringId;
    if (pushError != null) throw pushError!;
  }
}

/// A repo whose writes never complete — lets a test observe the synchronous
/// in-flight guard before the future settles.
class HangingMenuRepo extends VendorMenuRepository {
  HangingMenuRepo() : super(ZukaRpcClient(_dummy), _dummy);

  int pushCalls = 0;
  int importCalls = 0;

  @override
  Future<VendorEventMenuView> loadEventMenu({
    required String gatheringId,
    required String vendorTeamId,
  }) async =>
      const VendorEventMenuView();

  @override
  Future<void> pushToLive({
    required String vendorTeamId,
    required String gatheringId,
  }) {
    pushCalls++;
    return Completer<void>().future;
  }

  @override
  Future<void> importMenu({
    required String templateId,
    required String gatheringId,
    required String vendorTeamId,
  }) {
    importCalls++;
    return Completer<void>().future;
  }
}

/// Resolves the hub's acting team (the same resolver the Status tab uses) so the
/// Menu tab has a `(gathering, team)` key. `null` reproduces the no-acting-team
/// calm state.
class FakeContextRepo extends VendorRepository {
  FakeContextRepo({this.context = const VendorConsoleContext(vendorTeamId: _team)})
      : super(ZukaRpcClient(_dummy));

  final VendorConsoleContext? context;

  @override
  Future<VendorConsoleContext?> resolveConsoleContext(String g) async => context;

  @override
  Future<List<VendorOrder>> listTeamOrders(String g, {String? status}) async =>
      const [];
}

ProviderContainer _container(VendorMenuRepository repo) {
  final c = ProviderContainer(
    overrides: [vendorMenuRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  return c;
}

/// Holds a listener so the autoDispose family notifier survives between reads
/// (the bare-`read`-disposes-it trap).
VendorMenuActionController _action(ProviderContainer c) {
  final sub = c.listen(vendorMenuActionControllerProvider(_key), (_, _) {});
  addTearDown(sub.close);
  return c.read(vendorMenuActionControllerProvider(_key).notifier);
}

VendorMenuActionState _actionState(ProviderContainer c) =>
    c.read(vendorMenuActionControllerProvider(_key));

/// Pumps the hub on a REAL router (two routes) so the `/vendor/booths` deep-link
/// is exercised for real, then opens the Menu tab.
Future<void> _pumpMenu(
  WidgetTester t, {
  required FakeMenuRepo menuRepo,
  VendorConsoleContext? context =
      const VendorConsoleContext(vendorTeamId: _team),
}) async {
  final router = GoRouter(
    initialLocation: '/vendor/g/$_gid',
    routes: [
      GoRoute(
        path: '/vendor/g/:id',
        builder: (_, _) => const VendorEventHubScreen(gatheringId: _gid),
      ),
      GoRoute(
        path: '/vendor/booths',
        builder: (_, _) => const Scaffold(body: Text('BOOTHS MANAGER')),
      ),
    ],
  );
  addTearDown(router.dispose);

  await t.pumpWidget(
    ProviderScope(
      overrides: [
        vendorRepositoryProvider
            .overrideWithValue(FakeContextRepo(context: context)),
        vendorMenuRepositoryProvider.overrideWithValue(menuRepo),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.text('Menu'));
  await t.pumpAndSettle();
}

void main() {
  // -------------------------------------------------------------------------
  group('VendorEventMenu row parsing — the frozen items JSONB, 1:1', () {
    test('fromRow reads the snapshot shape, with per-item defaults', () {
      final m = VendorEventMenu.fromRow({
        'id': 'vem-9',
        'source_template_id': 't-9',
        'source_template_version': 4,
        'imported_at': '2026-08-09T10:00:00Z',
        'items': [
          {
            'name': 'Rolex',
            'price_ugx': 6000,
            'category': 'Food',
            'sort_order': 1,
            'available': true,
          },
          // A minimal item: null category, no sort_order/available keys.
          {'name': 'Chai', 'price_ugx': 2000, 'category': null},
        ],
      });
      expect(m.id, 'vem-9');
      expect(m.sourceTemplateId, 't-9');
      expect(m.sourceTemplateVersion, 4);
      expect(m.importedAt, isNotNull);
      expect(m.items, hasLength(2));
      expect(m.items.first.name, 'Rolex');
      expect(m.items.first.priceUgx, 6000);
      expect(m.items.last.category, isNull);
      expect(m.items.last.sortOrder, 0);
      expect(m.items.last.available, isTrue);
    });

    test('an empty snapshot parses to zero items, never a fabricated one', () {
      final m = VendorEventMenu.fromRow({
        'id': 'vem-0',
        'source_template_id': 't-0',
        'source_template_version': 1,
        'imported_at': null,
        'items': <dynamic>[],
      });
      expect(m.items, isEmpty);
      expect(m.importedAt, isNull);
    });
  });

  // -------------------------------------------------------------------------
  group('groupMenuSections — first-appearance grouping, order preserved', () {
    test('interleaved categories group without re-sorting within a group', () {
      final sections = groupMenuSections([
        _item('Rolex'),
        _item('Soda', category: 'Drinks'),
        _item('Chapati'),
        _item('Water', category: 'Drinks'),
      ]);
      expect(sections.map((s) => s.category).toList(), ['Food', 'Drinks']);
      expect(sections.first.items.map((i) => i.name).toList(),
          ['Rolex', 'Chapati']);
      expect(sections.last.items.map((i) => i.name).toList(),
          ['Soda', 'Water']);
    });

    test('null and blank categories fall into ONE unsectioned group', () {
      final sections = groupMenuSections([
        _item('Rolex', category: null),
        _item('Chai', category: '  '),
      ]);
      expect(sections, hasLength(1));
      expect(sections.single.category, isNull);
      expect(sections.single.items, hasLength(2));
    });
  });

  // -------------------------------------------------------------------------
  group('VendorEventMenuView — exactly one honest state at a time', () {
    test('a live snapshot wins; import is never offered alongside it', () {
      final v = VendorEventMenuView(live: _menu([_item('Rolex')]));
      expect(v.hasLiveMenu, isTrue);
      expect(v.canImport, isFalse);
      expect(v.hasNoBooths, isFalse);
    });
    test('no snapshot + booths → import', () {
      final v = VendorEventMenuView(importable: [_booth()]);
      expect(v.hasLiveMenu, isFalse);
      expect(v.canImport, isTrue);
      expect(v.hasNoBooths, isFalse);
    });
    test('no snapshot + no booths → the honest first-time state', () {
      const v = VendorEventMenuView();
      expect(v.canImport, isFalse);
      expect(v.hasNoBooths, isTrue);
    });
  });

  // -------------------------------------------------------------------------
  group('VendorMenuActionController — commit-once import/push', () {
    test('push → done + the read is invalidated (the tab re-reads)', () async {
      final repo = FakeMenuRepo()..view = VendorEventMenuView(live: _menu([]));
      final c = _container(repo);
      final sub = c.listen(vendorEventMenuProvider(_key), (_, _) {});
      addTearDown(sub.close);
      await c.read(vendorEventMenuProvider(_key).future);
      expect(repo.loadCalls, 1);

      await _action(c).push();
      expect(repo.pushCalls, 1);
      expect(repo.lastTeamId, _team);
      expect(repo.lastGatheringId, _gid);
      expect(_actionState(c).phase, MenuActionPhase.done);
      await c.read(vendorEventMenuProvider(_key).future);
      expect(repo.loadCalls, 2); // invalidated → re-read
    });

    test('import passes template + gathering + team, in that contract', () async {
      final repo = FakeMenuRepo();
      final c = _container(repo);
      await _action(c).importBooth('t-7');
      expect(repo.importCalls, 1);
      expect(repo.lastTemplateId, 't-7');
      expect(repo.lastGatheringId, _gid);
      expect(repo.lastTeamId, _team);
      expect(_actionState(c).phase, MenuActionPhase.done);
    });

    test('in-flight guard: a second push while one runs never re-fires',
        () async {
      final repo = HangingMenuRepo();
      final c = _container(repo);
      final ctrl = _action(c);
      unawaited(ctrl.push());
      expect(_actionState(c).phase, MenuActionPhase.working);
      unawaited(ctrl.push());
      expect(repo.pushCalls, 1);
    });

    test('in-flight guard also blocks a SECOND booth import mid-flight',
        () async {
      final repo = HangingMenuRepo();
      final c = _container(repo);
      final ctrl = _action(c);
      unawaited(ctrl.importBooth('t-1'));
      expect(_actionState(c).actingTemplateId, 't-1');
      unawaited(ctrl.importBooth('t-2'));
      expect(repo.importCalls, 1);
    });

    test('push error maps the code, keeps the network flag, no re-read',
        () async {
      final repo = FakeMenuRepo()..pushError = _err('x', network: true);
      final c = _container(repo);
      final sub = c.listen(vendorEventMenuProvider(_key), (_, _) {});
      addTearDown(sub.close);
      await c.read(vendorEventMenuProvider(_key).future);
      await _action(c).push();
      final s = _actionState(c);
      expect(s.phase, MenuActionPhase.error);
      expect(s.errorIsNetwork, isTrue);
      expect(s.error, contains('refresh'));
      expect(repo.loadCalls, 1); // a failed push never invalidates
    });

    test('import error maps 23514 AND keeps the acting booth for the banner',
        () async {
      final repo = FakeMenuRepo()..importError = _err('23514');
      final c = _container(repo);
      await _action(c).importBooth('t-1');
      final s = _actionState(c);
      expect(s.phase, MenuActionPhase.error);
      expect(s.error, contains('no items'));
      // Carried through the settle, else the error lands on no card at all.
      expect(s.actingTemplateId, 't-1');
    });
  });

  // -------------------------------------------------------------------------
  group('classifyMenuPushError — every documented SQLSTATE', () {
    test('network → refresh-and-look copy, never "try again"/retry', () {
      final m = classifyMenuPushError(_err('x', network: true));
      expect(m.toLowerCase(), contains('refresh'));
      expect(m.toLowerCase(), isNot(contains('retry')));
    });
    test('no_data_found → import before pushing (the :550-553 guard)', () {
      for (final code in ['P0002', '02000']) {
        expect(classifyMenuPushError(_err(code)),
            contains('Add a menu to this event'));
      }
    });
    test('42501 → not allowed to change this event\'s menu', () {
      expect(classifyMenuPushError(_err('42501')), contains("isn't set up"));
    });
    test('an unmapped code falls back to the generic wrapper copy', () {
      expect(classifyMenuPushError(_err('ZK999')), 'generic');
    });
  });

  group('classifyMenuImportError — every documented SQLSTATE', () {
    test('network → refresh-and-look copy, no retry implication', () {
      final m = classifyMenuImportError(_err('x', network: true));
      expect(m.toLowerCase(), contains('refresh'));
      expect(m.toLowerCase(), isNot(contains('retry')));
    });
    test('23514 → the booth has no items to import', () {
      expect(classifyMenuImportError(_err('23514')), contains('no items'));
    });
    test('no_data_found → the booth is gone', () {
      for (final code in ['P0002', '02000']) {
        expect(classifyMenuImportError(_err(code)),
            contains("isn't available anymore"));
      }
    });
    test('42501 → another company\'s booth is never importable here', () {
      expect(classifyMenuImportError(_err('42501')),
          contains("isn't yours to list"));
    });
    test('an unmapped code falls back to the generic wrapper copy', () {
      expect(classifyMenuImportError(_err('ZK999')), 'generic');
    });
  });

  // -------------------------------------------------------------------------
  group('Menu tab widget — the three states, push, import, money-blindness', () {
    testWidgets('live menu renders the frozen items, grouped, money-blind',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(
          live: _menu([
            _item('Rolex', price: 6000),
            _item('Soda', price: 2000, category: 'Drinks'),
          ]),
        );
      await _pumpMenu(t, menuRepo: repo);

      expect(find.text('Your live menu'), findsOneWidget);
      expect(find.text('Rolex'), findsOneWidget);
      expect(find.text('Soda'), findsOneWidget);
      // Category sections, from the items' own category values.
      expect(find.textContaining('Food'), findsOneWidget);
      expect(find.textContaining('Drinks'), findsOneWidget);
      // Money-blind: prices only, through PriceText — no payment language.
      expect(find.text('UGX 6,000'), findsOneWidget);
      expect(find.text('UGX 2,000'), findsOneWidget);
      expect(find.textContaining('Paid'), findsNothing);
      expect(find.textContaining('Total'), findsNothing);
      expect(find.textContaining('Collect at pickup'), findsNothing);
    });

    testWidgets('an unavailable item shows "Sold out" and NO toggle control',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(
          live: _menu([_item('Rolex', available: false)]),
        );
      await _pumpMenu(t, menuRepo: repo);
      expect(find.text('Sold out'), findsOneWidget);
      // Availability is DISPLAY-ONLY here: no client write path to the snapshot
      // exists, so the tab must never offer a per-item toggle.
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
    });

    testWidgets('push calls the RPC once and the tab shows the REFRESHED menu',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(live: _menu([_item('Rolex')]));
      await _pumpMenu(t, menuRepo: repo);
      expect(find.text('Rolex'), findsOneWidget);
      expect(repo.loadCalls, 1);

      // The server-side refresh the push will produce.
      repo.view = VendorEventMenuView(
        live: _menu([_item('Rolex'), _item('Chapati', price: 1500)]),
      );
      await t.tap(find.text('Push updates to this event'));
      await t.pumpAndSettle();

      expect(repo.pushCalls, 1);
      expect(repo.loadCalls, 2); // re-read, not a local guess
      expect(find.text('Chapati'), findsOneWidget);
      expect(find.textContaining('Your latest menu is live'), findsOneWidget);
    });

    testWidgets('a failed push shows mapped copy, never a raw server string',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(live: _menu([_item('Rolex')]))
        ..pushError = _err('42501');
      await _pumpMenu(t, menuRepo: repo);
      await t.tap(find.text('Push updates to this event'));
      await t.pumpAndSettle();
      expect(find.textContaining("isn't set up"), findsOneWidget);
    });

    testWidgets(
        'first visit: Import per lineage, and NEVER a push (server would raise)',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(
          importable: [_booth(), _booth(id: 't-2', name: 'Chai Cart')],
        );
      await _pumpMenu(t, menuRepo: repo);

      expect(find.text('Push updates to this event'), findsNothing);
      expect(find.text('Import your menu'), findsNWidgets(2));
      expect(find.text('Rolex Corner'), findsOneWidget);
      expect(find.text('Chai Cart'), findsOneWidget);
    });

    testWidgets('importing a lineage sends its template id, then shows the menu',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(
          importable: [_booth(id: 't-1'), _booth(id: 't-2', name: 'Chai Cart')],
        );
      await _pumpMenu(t, menuRepo: repo);

      // What the import will produce server-side.
      repo.view = VendorEventMenuView(live: _menu([_item('Rolex')]));
      await t.tap(find.text('Import your menu').last);
      await t.pumpAndSettle();

      expect(repo.importCalls, 1);
      expect(repo.lastTemplateId, 't-2');
      expect(repo.lastGatheringId, _gid);
      expect(repo.lastTeamId, _team);
      expect(find.text('Your live menu'), findsOneWidget);
      expect(find.text('Rolex'), findsOneWidget);
    });

    testWidgets('a failed import surfaces on the card the vendor tapped',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(
          importable: [_booth(id: 't-1'), _booth(id: 't-2', name: 'Chai Cart')],
        )
        ..importError = _err('23514');
      await _pumpMenu(t, menuRepo: repo);

      await t.tap(find.text('Import your menu').last);
      await t.pumpAndSettle();
      expect(repo.importCalls, 1);
      // Exactly one banner — on the tapped lineage, not on every card.
      expect(find.textContaining('no items'), findsOneWidget);
      // Still the import state; a failed import never fabricates a live menu.
      expect(find.text('Your live menu'), findsNothing);
    });

    testWidgets('zero booths: honest empty note + a real /vendor/booths link',
        (t) async {
      final repo = FakeMenuRepo()..view = const VendorEventMenuView();
      await _pumpMenu(t, menuRepo: repo);

      expect(find.textContaining("You haven't built a menu yet"), findsOneWidget);
      expect(find.text('Import your menu'), findsNothing);
      expect(find.text('Push updates to this event'), findsNothing);

      await t.tap(find.text('Build your menu'));
      await t.pumpAndSettle();
      expect(find.text('BOOTHS MANAGER'), findsOneWidget);
    });

    testWidgets('"Edit your menu" deep-links to the F035 booth manager',
        (t) async {
      final repo = FakeMenuRepo()
        ..view = VendorEventMenuView(live: _menu([_item('Rolex')]));
      await _pumpMenu(t, menuRepo: repo);
      await t.tap(find.text('Edit your menu'));
      await t.pumpAndSettle();
      expect(find.text('BOOTHS MANAGER'), findsOneWidget);
    });

    testWidgets('a load failure shows the inline error + Retry, which re-reads',
        (t) async {
      final repo = FakeMenuRepo()..loadError = _err('x', network: true);
      await _pumpMenu(t, menuRepo: repo);
      expect(find.text('Retry'), findsOneWidget);
      expect(repo.loadCalls, 1);

      repo
        ..loadError = null
        ..view = VendorEventMenuView(live: _menu([_item('Rolex')]));
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(repo.loadCalls, 2);
      expect(find.text('Rolex'), findsOneWidget);
    });

    testWidgets('no acting team → a calm note, never an error or a blank menu',
        (t) async {
      final repo = FakeMenuRepo();
      await _pumpMenu(t, menuRepo: repo, context: null);
      expect(find.textContaining("couldn't find your stall"), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      // Nothing is read for a team we could not resolve.
      expect(repo.loadCalls, 0);
    });
  });
}
