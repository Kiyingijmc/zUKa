import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';

/// F006 commit-once teeth + S048 idempotency-key wiring. `create_tier` is now
/// idempotent (each tier row carries a stable `client_key` the backend converges
/// a replay onto), but the controller STILL enforces commit-once as a first line
/// of defence — these tests hard-fail if a committed row is ever resubmitted,
/// INCLUDING on the Skip path. They also pin that each row mints exactly one
/// client_key and keeps it across retries (the A1 contract).
final _dummy = SupabaseClient('http://localhost', 'k');

class _FakeAuth extends AuthRepository {
  _FakeAuth() : super(_dummy);
  @override
  Future<String?> resolveCurrentPersonId() async => 'person-1';
}

class FakeTierRepo extends OrganiserRepository {
  FakeTierRepo() : super(ZukaRpcClient(_dummy), _dummy);

  int createTierCount = 0;
  final createdNames = <String>[];
  final createdArgs = <(int price, int? cap)>[];
  final createdTierKeys = <String>[]; // the client_key each create_tier received
  int _idSeq = 0;

  /// When set, createTier waits on this before completing (double-tap race).
  Completer<void>? gate;

  /// When set, the NEXT createTier throws this (then clears).
  ZukaRpcException? nextError;

  @override
  Future<String> createGathering({
    required String organiserPersonId,
    required String? venueId,
    required String title,
    required DateTime startsAt,
    required DateTime endsAt,
    required List<String> gatheringTypes,
    required String gatheringMedium,
    required String clientKey,
  }) async =>
      'gid-1';

  @override
  Future<String> createTier({
    required String gatheringId,
    required String tierName,
    required int priceUgx,
    required int? capacity,
    required String clientKey,
  }) async {
    createTierCount++;
    createdNames.add(tierName);
    createdArgs.add((priceUgx, capacity));
    createdTierKeys.add(clientKey);
    if (gate != null) await gate!.future;
    final err = nextError;
    if (err != null) {
      nextError = null;
      throw err;
    }
    return 'tier-${_idSeq++}';
  }

  // Publish/go-live succeed silently (the R1 post-live path drives them).
  @override
  Future<void> publishGathering(String gatheringId) async {}
  @override
  Future<void> goLive(String gatheringId) async {}
}

GatheringDraft _validDraft() => GatheringDraft()
  ..title = 'Nyege Warmup'
  ..medium = GatheringMedium.physical
  ..venue = const VenueOption(id: 'v1', name: 'Guvnor Kampala')
  ..startsAt = DateTime(2026, 7, 8, 20)
  ..endsAt = DateTime(2026, 7, 8, 23)
  ..types.add(kGatheringTypes.first);

/// A container advanced through the real `createGathering` to the ready phase,
/// so tests start exactly at the tier step — no protected-state poking.
Future<(ProviderContainer, GoLiveController, FakeTierRepo)> _atTierStep() async {
  final repo = FakeTierRepo();
  final c = ProviderContainer(overrides: [
    authRepositoryProvider.overrideWithValue(_FakeAuth()),
    organiserRepositoryProvider.overrideWithValue(repo),
  ]);
  addTearDown(c.dispose);
  await c.read(organiserSessionProvider.future);
  final ctrl = c.read(goLiveControllerProvider.notifier);
  await ctrl.createGathering(_validDraft());
  assert(c.read(goLiveControllerProvider).phase == GoLivePhase.ready);
  return (c, ctrl, repo);
}

void main() {
  group('submitTier — commit-once', () {
    test('a valid tier commits with its server id', () async {
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'VIP', priceText: '50000', capacityText: '20');

      await ctrl.submitTier(key);

      final row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.isCommitted, isTrue);
      expect(row.tierId, isNotNull);
      expect(repo.createTierCount, 1);
      expect(repo.createdArgs.single, (50000, 20));
    });

    test('a committed row is NEVER resubmitted (re-tap after success)',
        () async {
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'VIP', priceText: '50000');
      await ctrl.submitTier(key);
      expect(repo.createTierCount, 1);

      // Re-tap the same row.
      await ctrl.submitTier(key);
      await ctrl.submitTier(key);
      expect(repo.createTierCount, 1, reason: 'no duplicate tier on re-tap');
    });

    test('a double-tap while in flight fires create_tier ONCE', () async {
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'VIP', priceText: '50000');
      repo.gate = Completer<void>();

      final first = ctrl.submitTier(key); // hangs on the gate
      await Future<void>.delayed(Duration.zero);
      expect(c.read(goLiveControllerProvider).tiers.single.isBusy, isTrue);

      await ctrl.submitTier(key); // must early-return
      expect(repo.createTierCount, 1, reason: 'in-flight row not resubmitted');

      repo.gate!.complete();
      await first;
      expect(c.read(goLiveControllerProvider).tiers.single.isCommitted, isTrue);
    });

    test('a hard rejection leaves the row failed and safely resubmittable',
        () async {
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'VIP', priceText: '50000');
      repo.nextError = const ZukaRpcException(
          userMessage: "That's not something you can do right now.",
          rawCode: '23514');

      await ctrl.submitTier(key);
      var row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.status, TierStatus.failed);
      expect(row.errorIsNetwork, isFalse);
      expect(repo.createTierCount, 1);

      // The write did NOT land — resubmitting is safe and does commit.
      await ctrl.submitTier(key);
      row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.isCommitted, isTrue);
      expect(repo.createTierCount, 2);
    });

    test('a surviving network failure surfaces the banner; controller does not loop',
        () async {
      // The repo owns the bounded auto-retry (tested at the repo level). At the
      // controller boundary, a ZukaRpcException that survives it lands the row
      // in failed with the network banner — and the controller fires the repo
      // call exactly once (it does not add its own retry loop on top).
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'VIP', priceText: '50000');
      repo.nextError =
          const ZukaRpcException(userMessage: 'net', isNetwork: true);

      await ctrl.submitTier(key);
      final row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.status, TierStatus.failed);
      expect(row.errorIsNetwork, isTrue);
      expect(row.error, contains('couldn’t confirm that saved'));
      expect(repo.createTierCount, 1, reason: 'controller does not loop the repo call');
    });

    // ── RS048-F1: a network-failed tier row is retry-only ────────────────────
    // create_tier converges on the client_key and ignores the replay's payload,
    // so a row whose write may have landed must not be editable or removable:
    // an edited re-tap would converge onto the OLD tier and then render the NEW
    // price on a locked, immutable card — the buyer charged the DB's price.

    test('a network-failed row is retry-only: frozen against edit and Remove, '
        'while a hard-failed row stays editable and removable', () async {
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'Early bird', priceText: '3000');
      repo.nextError =
          const ZukaRpcException(userMessage: 'net', isNetwork: true);
      await ctrl.submitTier(key);

      var row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.isRetryOnly, isTrue);

      // The F1 input: edit 3,000 → 5,000 and re-tap.
      ctrl.editTier(key, priceText: '5000');
      row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.priceText, '3000',
          reason: 'the edit must not take — the tier may already exist at 3000');

      ctrl.discardTier(key);
      expect(c.read(goLiveControllerProvider).tiers, hasLength(1),
          reason: 'Remove would hide a maybe-landed tier and let the next row '
              'duplicate it under a new key');

      // Retry converges: same key, the values that were sent.
      repo.nextError = null;
      await ctrl.submitTier(key);
      row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.isCommitted, isTrue);
      expect(repo.createdTierKeys[1], repo.createdTierKeys[0]);
      expect(repo.createdArgs[1].$1, 3000, reason: 'replayed the sent price');

      // A HARD failure is the opposite case — it did not land, so it is freely
      // editable and removable.
      ctrl.addTierRow();
      final key2 = c
          .read(goLiveControllerProvider)
          .tiers
          .firstWhere((t) => !t.isCommitted)
          .key;
      ctrl.editTier(key2, name: 'VIP', priceText: '50000');
      repo.nextError = const ZukaRpcException(userMessage: 'nope', rawCode: '23514');
      await ctrl.submitTier(key2);
      final hard =
          c.read(goLiveControllerProvider).tiers.firstWhere((t) => t.key == key2);
      expect(hard.isRetryOnly, isFalse);
      ctrl.editTier(key2, priceText: '60000');
      expect(
          c
              .read(goLiveControllerProvider)
              .tiers
              .firstWhere((t) => t.key == key2)
              .priceText,
          '60000',
          reason: '23514 did not land — the row is safe to fix');
      ctrl.discardTier(key2);
      expect(c.read(goLiveControllerProvider).tiers.any((t) => t.key == key2),
          isFalse, reason: 'a hard-failed row is removable');
    });

    test('a tier row keeps ONE client_key across a failed-then-retried submit',
        () async {
      // A1: the row mints its client_key once and preserves it across retries,
      // so a converged replay lands on the same tier. A distinct row → a distinct
      // key.
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'VIP', priceText: '50000');
      repo.nextError =
          const ZukaRpcException(userMessage: 'net', isNetwork: true);
      await ctrl.submitTier(key); // fails
      await ctrl.submitTier(key); // retries the SAME row
      expect(repo.createdTierKeys.length, 2);
      expect(repo.createdTierKeys[0], repo.createdTierKeys[1],
          reason: 'retry reuses the row\'s client_key (converges, no duplicate)');
      expect(repo.createdTierKeys[0], hasLength(36),
          reason: 'a real v4 UUID client_key');

      // A second, distinct row must mint a DIFFERENT key.
      ctrl.addTierRow();
      final key2 = c
          .read(goLiveControllerProvider)
          .tiers
          .firstWhere((t) => t.key != key && !t.isCommitted)
          .key;
      ctrl.editTier(key2, name: 'Ordinary', priceText: '10000');
      await ctrl.submitTier(key2);
      expect(repo.createdTierKeys.last, isNot(repo.createdTierKeys[0]),
          reason: 'a distinct tier row → a distinct client_key');
    });

    test('an invalid row fires NO RPC and shows field errors', () async {
      final (c, ctrl, repo) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: '', priceText: '50.5');

      await ctrl.submitTier(key);
      final row = c.read(goLiveControllerProvider).tiers.single;
      expect(row.hasFieldErrors, isTrue);
      expect(row.isCommitted, isFalse);
      expect(repo.createTierCount, 0, reason: 'invalid row fires no RPC');
    });
  });

  group('skipTierStep — ruling (A): exactly one free unlimited tier', () {
    test('Skip creates one General entry tier (0, NULL) and finishes the step',
        () async {
      final (c, ctrl, repo) = await _atTierStep();

      await ctrl.skipTierStep();

      expect(repo.createTierCount, 1);
      expect(repo.createdNames.single, kDefaultTierName);
      expect(repo.createdArgs.single, (0, null),
          reason: 'free (price 0), unlimited (capacity null)');
      final s = c.read(goLiveControllerProvider);
      expect(s.committedTierCount, 1);
      expect(s.tierStepDone, isTrue);
    });

    test('a re-tapped Skip does NOT mint two General entry tiers (in flight)',
        () async {
      final (c, ctrl, repo) = await _atTierStep();
      repo.gate = Completer<void>();

      final first = ctrl.skipTierStep(); // hangs on the gate
      await Future<void>.delayed(Duration.zero);
      // Second tap while the first default-free row is committing.
      await ctrl.skipTierStep();
      expect(repo.createTierCount, 1, reason: 'one General entry, not two');

      repo.gate!.complete();
      await first;
      expect(c.read(goLiveControllerProvider).committedTierCount, 1);
    });

    test('Skip after a successful Skip is a no-op (already ticketable)',
        () async {
      final (c, ctrl, repo) = await _atTierStep();
      await ctrl.skipTierStep();
      await ctrl.skipTierStep();
      await ctrl.skipTierStep();
      expect(repo.createTierCount, 1, reason: 'still exactly one tier');
      expect(c.read(goLiveControllerProvider).committedTierCount, 1);
    });

    test('a failed Skip retries the SAME row, not a second one', () async {
      final (c, ctrl, repo) = await _atTierStep();
      repo.nextError =
          const ZukaRpcException(userMessage: 'net', isNetwork: true);

      await ctrl.skipTierStep(); // fails
      expect(c.read(goLiveControllerProvider).hasCommittedTier, isFalse);
      expect(c.read(goLiveControllerProvider).tiers.length, 1);

      await ctrl.skipTierStep(); // retries the same default-free row
      expect(repo.createTierCount, 2);
      expect(c.read(goLiveControllerProvider).tiers.length, 1,
          reason: 'retry reused the row; no second General entry');
      expect(c.read(goLiveControllerProvider).committedTierCount, 1);
    });
  });

  group('finishTierStep — leaving the step', () {
    test('zero committed tiers may proceed (R1 does not block)', () async {
      final (c, ctrl, _) = await _atTierStep();
      expect(ctrl.finishTierStep(), isTrue);
      expect(c.read(goLiveControllerProvider).tierStepDone, isTrue);
      expect(c.read(goLiveControllerProvider).hasCommittedTier, isFalse);
    });

    test('an empty draft row is dropped on finish', () async {
      final (c, ctrl, _) = await _atTierStep();
      ctrl.addTierRow();
      expect(ctrl.finishTierStep(), isTrue);
      expect(c.read(goLiveControllerProvider).tiers, isEmpty);
    });

    test('a dirty uncommitted row blocks finish (no silent loss)', () async {
      final (c, ctrl, _) = await _atTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'VIP', priceText: '50000');

      expect(ctrl.finishTierStep(), isFalse);
      expect(c.read(goLiveControllerProvider).tierStepDone, isFalse);
      expect(c.read(goLiveControllerProvider).tiers.single.name, 'VIP');
    });
  });

  group('the 8-tier cap (Vol 14 Ch2) is mirrored client-side', () {
    test('addTierRow stops at kMaxTiersPerGathering', () async {
      final (c, ctrl, _) = await _atTierStep();
      for (var i = 0; i < 12; i++) {
        ctrl.addTierRow();
      }
      expect(c.read(goLiveControllerProvider).tiers.length,
          kMaxTiersPerGathering);
    });
  });

  // R1 recovery: a gathering that went LIVE with no committed tier can still be
  // made claimable — reopenTierStep must re-open the editor and a post-live
  // create_tier must commit. (RF006 post-build coverage gap: reopenTierStep had
  // no test; the DoD claim rested on code-exists.)
  group('reopenTierStep — post-live tier recovery (R1)', () {
    /// Drive the controller to LIVE with ZERO committed tiers (Skip failed / was
    /// never taken): finish the tier step with nothing, then go live.
    Future<(ProviderContainer, GoLiveController, FakeTierRepo)> liveNoTier()
        async {
      final t = await _atTierStep();
      final (c, ctrl, repo) = t;
      expect(ctrl.finishTierStep(), isTrue); // zero committed is allowed (R1)
      await ctrl.goLiveNow();
      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.live);
      expect(s.hasCommittedTier, isFalse,
          reason: 'live but un-ticketable — the R1 truth state');
      expect(s.tierStepDone, isTrue);
      return t;
    }

    test('reopen re-opens the tier step after go-live', () async {
      final (c, ctrl, _) = await liveNoTier();
      ctrl.reopenTierStep();
      final s = c.read(goLiveControllerProvider);
      expect(s.tierStepDone, isFalse,
          reason: 'the editor pane renders again (gatheringId != null && '
              '!tierStepDone), even though phase is still live');
      expect(s.phase, GoLivePhase.live, reason: 'go-live is not undone');
    });

    test('a tier added post-live commits and makes it claimable', () async {
      final (c, ctrl, repo) = await liveNoTier();
      ctrl.reopenTierStep();
      ctrl.addTierRow();
      final key = c.read(goLiveControllerProvider).tiers.single.key;
      ctrl.editTier(key, name: 'General entry', priceText: '0');
      await ctrl.submitTier(key);

      final s = c.read(goLiveControllerProvider);
      expect(s.hasCommittedTier, isTrue,
          reason: 'the live gathering is now ticketable (create_tier accepts '
              'LIVE server-side)');
      expect(repo.createTierCount, 1);
    });

    test('reopen is a no-op with no gathering', () async {
      final repo = FakeTierRepo();
      final c = ProviderContainer(overrides: [
        authRepositoryProvider.overrideWithValue(_FakeAuth()),
        organiserRepositoryProvider.overrideWithValue(repo),
      ]);
      addTearDown(c.dispose);
      await c.read(organiserSessionProvider.future);
      final ctrl = c.read(goLiveControllerProvider.notifier);
      ctrl.reopenTierStep(); // gatheringId is null
      expect(c.read(goLiveControllerProvider).tierStepDone, isFalse);
      expect(c.read(goLiveControllerProvider).gatheringId, isNull);
    });
  });
}
