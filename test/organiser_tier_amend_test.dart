import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';

/// F017 — the client consumption of `amend_tier` (S059). These tests are the
/// enforcement teeth for the three S059 guards the client owns as honest copy
/// (capacity floor · no free↔paid crossing · no clear-to-unlimited), the
/// partial-update discipline (only changed fields sent; an all-NULL call is NEVER
/// fired), and render-from-returned-row (no re-read).
final _dummy = SupabaseClient('http://localhost', 'k');

AmendableTier _tier({
  String id = 't1',
  String name = 'VIP',
  int price = 50000,
  int? capacity = 100,
  int sold = 0,
}) =>
    AmendableTier(
        id: id, name: name, priceUgx: price, capacity: capacity, ticketsSold: sold);

// ─────────────────────────────────────────────────────────────────────────────
// 1 · validateTierAmend — the pure guard + diff logic (no widget/container).
// ─────────────────────────────────────────────────────────────────────────────
void main() {
  group('validateTierAmend — guards', () {
    test('capacity below tickets_sold is rejected with honest copy (floor)', () {
      final r = validateTierAmend(
        tier: _tier(capacity: 100, sold: 30),
        nameText: 'VIP',
        priceText: '50000',
        capacityText: '20', // below the 30 already sold
      );
      expect(r.hasErrors, isTrue);
      expect(r.capacityError, contains('already sold 30'));
      expect(r.priceError, isNull);
      expect(r.nameError, isNull);
    });

    test('capacity == tickets_sold is allowed (freezes further sales)', () {
      final r = validateTierAmend(
        tier: _tier(capacity: 100, sold: 30),
        nameText: 'VIP',
        priceText: '50000',
        capacityText: '30',
      );
      expect(r.hasErrors, isFalse);
      expect(r.diff.capacity, 30);
    });

    test('a finite capacity CANNOT be cleared back to unlimited (S059 gap)', () {
      final r = validateTierAmend(
        tier: _tier(capacity: 100, sold: 0),
        nameText: 'VIP',
        priceText: '50000',
        capacityText: '', // blank = "make unlimited" — not allowed once finite
      );
      expect(r.hasErrors, isTrue);
      expect(r.capacityError, contains('cleared back to unlimited'));
    });

    test('an unlimited tier left blank is unchanged (no capacity in the diff)',
        () {
      final r = validateTierAmend(
        tier: _tier(capacity: null, sold: 0),
        nameText: 'VIP',
        priceText: '50000',
        capacityText: '', // unlimited stays unlimited
      );
      expect(r.hasErrors, isFalse);
      expect(r.diff.capacity, isNull, reason: 'unchanged, not sent');
    });

    test('an unlimited tier MAY be given a finite capacity (allowed direction)',
        () {
      final r = validateTierAmend(
        tier: _tier(capacity: null, sold: 0),
        nameText: 'VIP',
        priceText: '50000',
        capacityText: '200',
      );
      expect(r.hasErrors, isFalse);
      expect(r.diff.capacity, 200);
    });

    test('free→paid is rejected (boundary crossing)', () {
      final r = validateTierAmend(
        tier: _tier(price: 0, capacity: null),
        nameText: 'General entry',
        priceText: '5000', // free → paid
        capacityText: '',
      );
      expect(r.priceError, contains('between free and paid'));
    });

    test('paid→free is rejected (boundary crossing)', () {
      final r = validateTierAmend(
        tier: _tier(price: 50000, capacity: 100),
        nameText: 'VIP',
        priceText: '0', // paid → free
        capacityText: '100',
      );
      expect(r.priceError, contains('between free and paid'));
    });

    test('a same-side paid→paid change is allowed', () {
      final r = validateTierAmend(
        tier: _tier(price: 50000, capacity: 100),
        nameText: 'VIP',
        priceText: '60000',
        capacityText: '100',
      );
      expect(r.hasErrors, isFalse);
      expect(r.diff.priceUgx, 60000);
    });

    test('a non-integer price / capacity is rejected', () {
      final r = validateTierAmend(
        tier: _tier(),
        nameText: 'VIP',
        priceText: '50.5',
        capacityText: '1,000',
      );
      expect(r.priceError, isNotNull);
      expect(r.capacityError, isNotNull);
    });

    test('a blank / over-long name is rejected', () {
      expect(
          validateTierAmend(
                  tier: _tier(),
                  nameText: '   ',
                  priceText: '50000',
                  capacityText: '100')
              .nameError,
          isNotNull);
      expect(
          validateTierAmend(
                  tier: _tier(),
                  nameText: 'x' * (kMaxTierNameLength + 1),
                  priceText: '50000',
                  capacityText: '100')
              .nameError,
          isNotNull);
    });

    test('capacity 0 is rejected (sells nothing)', () {
      final r = validateTierAmend(
        tier: _tier(capacity: 100, sold: 0),
        nameText: 'VIP',
        priceText: '50000',
        capacityText: '0',
      );
      expect(r.capacityError, contains('sells nothing'));
    });
  });

  group('validateTierAmend — partial-update diff', () {
    test('no change at all → an EMPTY diff (never fire amend_tier)', () {
      final r = validateTierAmend(
        tier: _tier(name: 'VIP', price: 50000, capacity: 100),
        nameText: 'VIP',
        priceText: '50000',
        capacityText: '100',
      );
      expect(r.hasErrors, isFalse);
      expect(r.diff.isEmpty, isTrue);
    });

    test('only the name changed → only name in the diff', () {
      final r = validateTierAmend(
        tier: _tier(name: 'VIP', price: 50000, capacity: 100),
        nameText: 'VVIP',
        priceText: '50000',
        capacityText: '100',
      );
      expect(r.diff.name, 'VVIP');
      expect(r.diff.priceUgx, isNull);
      expect(r.diff.capacity, isNull);
    });

    test('only the price changed → only price in the diff', () {
      final r = validateTierAmend(
        tier: _tier(name: 'VIP', price: 50000, capacity: 100),
        nameText: 'VIP',
        priceText: '45000',
        capacityText: '100',
      );
      expect(r.diff.priceUgx, 45000);
      expect(r.diff.name, isNull);
      expect(r.diff.capacity, isNull);
    });
  });

  // ───────────────────────────────────────────────────────────────────────────
  // 2 · OrganiserRepository.amendTier — the RPC param-building boundary.
  // ───────────────────────────────────────────────────────────────────────────
  group('amendTier — partial params + no auto-retry', () {
    OrganiserRepository repoOf(ZukaRpcClient rpc) =>
        OrganiserRepository(rpc, _dummy, retryBackoff: Duration.zero);

    test('sends ONLY the non-null fields (partial update)', () async {
      final rpc = _StubRpc(result: [
        {
          'tier_id': 't1',
          'tier_name': 'VIP',
          'price_ugx': 45000,
          'capacity': 100,
          'tickets_sold': 3,
        }
      ]);
      final repo = repoOf(rpc);
      final out = await repo.amendTier(tierId: 't1', priceUgx: 45000);
      expect(rpc.lastParams, {'p_tier_id': 't1', 'p_price_ugx': 45000});
      expect(rpc.lastParams!.containsKey('p_tier_name'), isFalse);
      expect(rpc.lastParams!.containsKey('p_capacity'), isFalse);
      // Rendered from the returned row (no re-read).
      expect(out.id, 't1');
      expect(out.priceUgx, 45000);
      expect(out.ticketsSold, 3);
    });

    test('a network failure is NOT auto-retried (amend_tier is not idempotent)',
        () async {
      final rpc = _StubRpc(netFailures: 99);
      final repo = repoOf(rpc);
      await expectLater(repo.amendTier(tierId: 't1', priceUgx: 45000),
          throwsA(isA<ZukaRpcException>()));
      expect(rpc.attempts, 1, reason: 'no idempotent retry loop on amend_tier');
    });
  });

  // ───────────────────────────────────────────────────────────────────────────
  // 3 · TierAmendController — the load + inline-edit lifecycle.
  // ───────────────────────────────────────────────────────────────────────────
  group('TierAmendController', () {
    Future<(ProviderContainer, TierAmendController, _FakeAmendRepo)> boot(
        _FakeAmendRepo repo, String gid) async {
      final c = ProviderContainer(overrides: [
        organiserRepositoryProvider.overrideWithValue(repo),
      ]);
      addTearDown(c.dispose);
      // `tierAmendControllerProvider` is autoDispose: a bare `read` with no live
      // subscription lets Riverpod dispose it between reads. `_load()` guards
      // `if (_disposed) return` AFTER its await, so a disposed-mid-load notifier
      // never clears `loading` — and the poll below then spins until the 30s test
      // timeout (surfacing as "read from a ProviderContainer that was already
      // disposed" once tearDown fires). Holding a listener keeps it alive for the
      // test; the subscription dies with the container in tearDown.
      c.listen(tierAmendControllerProvider(gid), (_, __) {});
      final ctrl = c.read(tierAmendControllerProvider(gid).notifier);
      while (c.read(tierAmendControllerProvider(gid)).loading) {
        await Future<void>.delayed(Duration.zero);
      }
      return (c, ctrl, repo);
    }

    test('load populates one row per tier', () async {
      final repo = _FakeAmendRepo()
        ..tiers = [_tier(id: 'a', name: 'Early'), _tier(id: 'b', name: 'VIP')];
      final (c, _, _) = await boot(repo, 'g1');
      final s = c.read(tierAmendControllerProvider('g1'));
      expect(s.loading, isFalse);
      expect(s.rows.map((r) => r.tier.name), ['Early', 'VIP']);
    });

    test('a network load failure surfaces the offline state', () async {
      final repo = _FakeAmendRepo()
        ..listError = const ZukaRpcException(userMessage: 'net', isNetwork: true);
      final (c, _, _) = await boot(repo, 'g1');
      final s = c.read(tierAmendControllerProvider('g1'));
      expect(s.hasLoadError, isTrue);
      expect(s.loadErrorOffline, isTrue);
    });

    test('editing then saving a price change fires amend_tier ONCE with only '
        'the changed field, and re-seeds the row from the response', () async {
      final repo = _FakeAmendRepo()..tiers = [_tier(id: 'a', price: 50000)];
      final (c, ctrl, _) = await boot(repo, 'g1');

      ctrl.startEdit('a');
      ctrl.editField('a', priceText: '45000');
      await ctrl.submitAmend('a');

      expect(repo.amendCount, 1);
      expect(repo.amendArgs.single,
          {'tierId': 'a', 'tierName': null, 'priceUgx': 45000, 'capacity': null});
      final row = c.read(tierAmendControllerProvider('g1')).rows.single;
      expect(row.status, AmendRowStatus.view);
      expect(row.tier.priceUgx, 45000, reason: 'rendered from the returned row');
    });

    test('saving with NOTHING changed fires NO RPC and closes the editor', () async {
      final repo = _FakeAmendRepo()..tiers = [_tier(id: 'a', name: 'VIP', price: 50000, capacity: 100)];
      final (c, ctrl, _) = await boot(repo, 'g1');

      ctrl.startEdit('a'); // seeds the form from the current values
      await ctrl.submitAmend('a'); // no edits → empty diff

      expect(repo.amendCount, 0, reason: 'an all-NULL amend is never fired');
      expect(c.read(tierAmendControllerProvider('g1')).rows.single.status,
          AmendRowStatus.view);
    });

    test('a validation failure fires NO RPC and keeps the row in edit', () async {
      final repo = _FakeAmendRepo()..tiers = [_tier(id: 'a', capacity: 100, sold: 30)];
      final (c, ctrl, _) = await boot(repo, 'g1');

      ctrl.startEdit('a');
      ctrl.editField('a', capacityText: '5'); // below sold
      await ctrl.submitAmend('a');

      expect(repo.amendCount, 0);
      final row = c.read(tierAmendControllerProvider('g1')).rows.single;
      expect(row.status, AmendRowStatus.editing);
      expect(row.capacityError, isNotNull);
    });

    test('a hard RPC rejection stays in edit with mapped copy; fired once',
        () async {
      final repo = _FakeAmendRepo()
        ..tiers = [_tier(id: 'a', price: 50000)]
        ..nextAmendError = const ZukaRpcException(
            userMessage: "That's not something you can do right now.",
            rawCode: '23514');
      final (c, ctrl, _) = await boot(repo, 'g1');

      ctrl.startEdit('a');
      ctrl.editField('a', priceText: '45000');
      await ctrl.submitAmend('a');

      final row = c.read(tierAmendControllerProvider('g1')).rows.single;
      expect(row.status, AmendRowStatus.editing);
      expect(row.rowError, contains('not something you can do'));
      expect(row.rowErrorOffline, isFalse);
      expect(repo.amendCount, 1, reason: 'controller does not loop the call');
    });

    test('a network failure stays in edit with offline copy; fired once',
        () async {
      final repo = _FakeAmendRepo()
        ..tiers = [_tier(id: 'a', price: 50000)]
        ..nextAmendError =
            const ZukaRpcException(userMessage: 'net', isNetwork: true);
      final (c, ctrl, _) = await boot(repo, 'g1');

      ctrl.startEdit('a');
      ctrl.editField('a', priceText: '45000');
      await ctrl.submitAmend('a');

      final row = c.read(tierAmendControllerProvider('g1')).rows.single;
      expect(row.status, AmendRowStatus.editing);
      expect(row.rowErrorOffline, isTrue);
      expect(repo.amendCount, 1);
    });

    test('a double-tap while saving fires amend_tier ONCE', () async {
      final repo = _FakeAmendRepo()
        ..tiers = [_tier(id: 'a', price: 50000)]
        ..gate = Completer<void>();
      final (c, ctrl, _) = await boot(repo, 'g1');

      ctrl.startEdit('a');
      ctrl.editField('a', priceText: '45000');
      final first = ctrl.submitAmend('a'); // hangs on the gate
      await Future<void>.delayed(Duration.zero);
      expect(c.read(tierAmendControllerProvider('g1')).rows.single.isSaving,
          isTrue);

      await ctrl.submitAmend('a'); // must early-return (not editing → saving)
      expect(repo.amendCount, 1, reason: 'in-flight amend not resubmitted');

      repo.gate!.complete();
      await first;
      expect(c.read(tierAmendControllerProvider('g1')).rows.single.status,
          AmendRowStatus.view);
    });

    test('cancelEdit drops the draft and returns to view', () async {
      final repo = _FakeAmendRepo()..tiers = [_tier(id: 'a', name: 'VIP')];
      final (c, ctrl, _) = await boot(repo, 'g1');
      ctrl.startEdit('a');
      ctrl.editField('a', name: 'CHANGED');
      ctrl.cancelEdit('a');
      final row = c.read(tierAmendControllerProvider('g1')).rows.single;
      expect(row.status, AmendRowStatus.view);
      expect(row.tier.name, 'VIP', reason: 'the draft edit was dropped');
    });
  });

  group('MyGathering.canManageTiers — the entry-point gate', () {
    MyGathering g(String status, int tiers) => MyGathering(
          id: 'g',
          title: 't',
          status: status,
          startsAt: DateTime(2026, 7, 20),
          endsAt: DateTime(2026, 7, 21),
          venueName: null,
          tierCount: tiers,
        );

    test('offered for a live/published gathering with tiers', () {
      expect(g('LIVE', 2).canManageTiers, isTrue);
      expect(g('PUBLISHED', 1).canManageTiers, isTrue);
      expect(g('DRAFT', 1).canManageTiers, isTrue);
    });

    test('withheld with zero tiers or a terminal status', () {
      expect(g('LIVE', 0).canManageTiers, isFalse);
      expect(g('ENDED', 3).canManageTiers, isFalse);
      expect(g('CANCELLED', 3).canManageTiers, isFalse);
      expect(g('CLOSED', 3).canManageTiers, isFalse);
    });
  });
}

/// A stub RPC client that records the last params and can fail on demand — reused
/// shape from organiser_idempotency_repo_test.dart.
class _StubRpc extends ZukaRpcClient {
  _StubRpc({this.netFailures = 0, this.result = const <dynamic>[]})
      : super(_dummy);

  int netFailures;
  final Object result;
  int attempts = 0;
  Map<String, dynamic>? lastParams;

  @override
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async {
    attempts++;
    lastParams = params;
    if (netFailures > 0) {
      netFailures--;
      throw const ZukaRpcException(userMessage: 'net', isNetwork: true);
    }
    return result;
  }
}

/// A fake repo overriding only the two amend-path methods — the controller reads
/// nothing else from it.
class _FakeAmendRepo extends OrganiserRepository {
  _FakeAmendRepo() : super(ZukaRpcClient(_dummy), _dummy);

  List<AmendableTier> tiers = [];
  ZukaRpcException? listError;

  int amendCount = 0;
  final List<Map<String, Object?>> amendArgs = [];
  ZukaRpcException? nextAmendError;
  Completer<void>? gate;

  @override
  Future<List<AmendableTier>> listMyTiers(String gatheringId) async {
    if (listError != null) throw listError!;
    return List.of(tiers);
  }

  @override
  Future<AmendableTier> amendTier({
    required String tierId,
    String? tierName,
    int? priceUgx,
    int? capacity,
  }) async {
    amendCount++;
    amendArgs.add({
      'tierId': tierId,
      'tierName': tierName,
      'priceUgx': priceUgx,
      'capacity': capacity,
    });
    if (gate != null) await gate!.future;
    final err = nextAmendError;
    if (err != null) {
      nextAmendError = null;
      throw err;
    }
    final base = tiers.firstWhere((t) => t.id == tierId);
    return AmendableTier(
      id: tierId,
      name: tierName ?? base.name,
      priceUgx: priceUgx ?? base.priceUgx,
      capacity: capacity ?? base.capacity,
      ticketsSold: base.ticketsSold,
    );
  }
}
