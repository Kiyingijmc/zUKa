// F008 — the free-claim controller + repo contract. Exercises the REAL
// TicketClaimController over every documented outcome the claim_free_ticket
// contract hands back (claimed · ZK409 soft-success · ZK429 · ZK410 ·
// status-not-claimable · offline), the commit-once invariant (mutation-teeth),
// and the effectiveClaimTier preselect rule. No Supabase, no network.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/discovery/gathering_detail.dart';
import 'package:zuka/features/discovery/gathering_detail_screen.dart';
import 'package:zuka/features/tickets/ticket_claim_providers.dart';
import 'package:zuka/features/tickets/ticket_claim_repository.dart';

const _gid = 'ZKA_GATH_1';
final _dummy = SupabaseClient('http://localhost', 'k');

/// Fakes the ONE real RPC. Counts calls (commit-once teeth) and can throw a
/// chosen mapped [ZukaRpcException] to model each failure code.
class FakeClaimRepo extends TicketClaimRepository {
  FakeClaimRepo() : super(ZukaRpcClient(_dummy));

  int calls = 0;
  String? lastGathering;
  String? lastTier;
  ZukaRpcException? error;
  ClaimedTicket result =
      const ClaimedTicket(ticketId: 'tk-1', ticketRef: 'ZKA-TCK-0007');

  @override
  Future<ClaimedTicket> claimFreeTicket({
    required String gatheringId,
    required String tierId,
  }) async {
    calls++;
    lastGathering = gatheringId;
    lastTier = tierId;
    if (error != null) throw error!;
    return result;
  }
}

/// A repo whose claim never completes — lets a test observe the synchronous
/// `claiming` guard state before the future settles.
class HangingClaimRepo extends TicketClaimRepository {
  HangingClaimRepo() : super(ZukaRpcClient(_dummy));
  int calls = 0;
  @override
  Future<ClaimedTicket> claimFreeTicket({
    required String gatheringId,
    required String tierId,
  }) {
    calls++;
    return Completer<ClaimedTicket>().future; // never completes
  }
}

TicketClaimController _controller(ProviderContainer c) =>
    c.read(ticketClaimControllerProvider(_gid).notifier);

ClaimState _state(ProviderContainer c) =>
    c.read(ticketClaimControllerProvider(_gid));

ProviderContainer _container(TicketClaimRepository repo) {
  final c = ProviderContainer(
    overrides: [ticketClaimRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  // Pin the autoDispose family alive across reads within the test.
  final sub = c.listen(ticketClaimControllerProvider(_gid), (_, _) {});
  addTearDown(sub.close);
  return c;
}

void main() {
  group('TicketClaimController.claim outcomes', () {
    test('success → claimed with the ticket_ref, calling the RPC once', () async {
      final repo = FakeClaimRepo();
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');

      final s = _state(c);
      expect(s.phase, ClaimPhase.claimed);
      expect(s.ticketRef, 'ZKA-TCK-0007');
      expect(s.alreadyHeld, isFalse);
      expect(repo.calls, 1);
      expect(repo.lastGathering, _gid);
      expect(repo.lastTier, 't-free');
    });

    test('ZK409 is a SOFT SUCCESS — claimed + alreadyHeld, never an error',
        () async {
      final repo = FakeClaimRepo()
        ..error = const ZukaRpcException(
          userMessage: 'You already have a free ticket for this gathering.',
          rawCode: 'ZK409',
        );
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');

      final s = _state(c);
      expect(s.phase, ClaimPhase.claimed,
          reason: 'ZK409 lands on the confirmation, not a red banner');
      expect(s.alreadyHeld, isTrue);
      expect(s.ticketRef, isNull, reason: 'ZK409 carries no ref');
      expect(s.error, isNull);
    });

    test('ZK429 velocity → error with the wrapper copy', () async {
      final repo = FakeClaimRepo()
        ..error = const ZukaRpcException(
          userMessage: "You're going a bit fast — try again in a moment.",
          rawCode: 'ZK429',
        );
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');

      final s = _state(c);
      expect(s.phase, ClaimPhase.error);
      expect(s.error, "You're going a bit fast — try again in a moment.");
      expect(s.errorIsNetwork, isFalse);
    });

    test('ZK410 sold out → error with the sold-out copy', () async {
      final repo = FakeClaimRepo()
        ..error = const ZukaRpcException(
          userMessage: 'That ticket type just sold out.',
          rawCode: 'ZK410',
        );
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');

      expect(_state(c).phase, ClaimPhase.error);
      expect(_state(c).error, 'That ticket type just sold out.');
    });

    test('status-not-claimable (23514) → the honest business-rule copy',
        () async {
      final repo = FakeClaimRepo()
        ..error = const ZukaRpcException(
          userMessage: "That's not something you can do right now.",
          rawCode: '23514',
        );
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');

      expect(_state(c).phase, ClaimPhase.error);
      expect(_state(c).error, "That's not something you can do right now.");
    });

    test('offline/timeout → distinct "check Tickets" copy, network flag, NO retry',
        () async {
      final repo = FakeClaimRepo()
        ..error = const ZukaRpcException(
          userMessage: 'The network is slow right now — try again in a moment.',
          isNetwork: true,
        );
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');

      final s = _state(c);
      expect(s.phase, ClaimPhase.error);
      expect(s.errorIsNetwork, isTrue);
      expect(s.error, contains('check Tickets'),
          reason: 'a claim is not blind-retried — the person checks/decides');
      expect(repo.calls, 1, reason: 'exactly one call — never an auto-retry loop');
    });
  });

  group('commit-once (the no-double-claim invariant)', () {
    // MUTATION-TOOTH — two overlapping taps fire the RPC EXACTLY once. Remove the
    // `claiming || claimed` guard at the top of claim() and calls becomes 2 → red.
    test('two overlapping claims call the RPC once', () async {
      final repo = HangingClaimRepo();
      final c = _container(repo);

      // Fire two without awaiting — the first flips phase→claiming synchronously,
      // so the second must no-op.
      final ctrl = _controller(c);
      // ignore: unawaited_futures
      ctrl.claim(tierId: 't-free');
      // ignore: unawaited_futures
      ctrl.claim(tierId: 't-free');
      await Future<void>.delayed(Duration.zero);

      expect(repo.calls, 1);
      expect(_state(c).phase, ClaimPhase.claiming);
    });

    // MUTATION-TOOTH — a claim after success is never resent (idempotent UI).
    test('a claim after a successful claim does not re-fire', () async {
      final repo = FakeClaimRepo();
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');
      await _controller(c).claim(tierId: 't-free'); // second attempt

      expect(repo.calls, 1);
      expect(_state(c).phase, ClaimPhase.claimed);
    });

    test('after an error the person CAN retry (human-gated), and it fires again',
        () async {
      final repo = FakeClaimRepo()
        ..error = const ZukaRpcException(
            userMessage: 'That ticket type just sold out.', rawCode: 'ZK410');
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-free');
      expect(_state(c).phase, ClaimPhase.error);

      repo.error = null; // the condition cleared
      await _controller(c).claim(tierId: 't-free');

      expect(repo.calls, 2, reason: 'error is not a terminal lock — retry allowed');
      expect(_state(c).phase, ClaimPhase.claimed);
    });
  });

  group('selectTier', () {
    test('sets the selected tier and clears a prior error', () async {
      final repo = FakeClaimRepo()
        ..error = const ZukaRpcException(
            userMessage: 'That ticket type just sold out.', rawCode: 'ZK410');
      final c = _container(repo);

      await _controller(c).claim(tierId: 't-a'); // → error
      expect(_state(c).phase, ClaimPhase.error);

      _controller(c).selectTier('t-b');
      expect(_state(c).selectedTierId, 't-b');
      expect(_state(c).phase, ClaimPhase.idle);
      expect(_state(c).error, isNull);
    });

    test('selection is locked once a claim is in flight', () async {
      final repo = HangingClaimRepo();
      final c = _container(repo);

      // ignore: unawaited_futures
      _controller(c).claim(tierId: 't-a');
      await Future<void>.delayed(Duration.zero);
      _controller(c).selectTier('t-b'); // must be ignored (claiming)

      expect(_state(c).selectedTierId, 't-a');
    });
  });

  group('effectiveClaimTier (preselect rule)', () {
    const free = DetailTier(id: 't-free', name: 'Free', priceUgx: 0, isSoldOut: false);
    const vip = DetailTier(id: 't-vip', name: 'VIP', priceUgx: 50000, isSoldOut: false);

    test('single tier preselects (the primary IS the tier)', () {
      expect(effectiveClaimTier(const [free], const ClaimState())?.id, 't-free');
    });

    test('multi-tier with no selection → null (a tap is required)', () {
      expect(effectiveClaimTier(const [free, vip], const ClaimState()), isNull);
    });

    test('an explicit selection wins', () {
      final t = effectiveClaimTier(
          const [free, vip], const ClaimState(selectedTierId: 't-vip'));
      expect(t?.id, 't-vip');
    });
  });
}
