// F029 — the paid-purchase controller + repo contract, and the counsel-gate seam
// on the Detail footer. Exercises the REAL PaidPurchaseController over every phase
// the design requires (handoff · fail-closed · resume · async-gap poll ·
// network-ambiguous), the two load-bearing invariants with mutation-teeth
// (commit-once · idempotency-key reuse), and the flag OFF/ON branches on the real
// screen. No Supabase, no network — every leg is faked at the repository seam.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/gathering_detail.dart';
import 'package:zuka/features/discovery/gathering_detail_screen.dart';
import 'package:zuka/features/tickets/paid_purchase_providers.dart';
import 'package:zuka/features/tickets/paid_purchase_repository.dart';

const _gid = 'ZKA_GATH_1';

/// `autoRefreshToken: false` is REQUIRED (not cosmetic): a bare SupabaseClient
/// otherwise starts GoTrue's refresh Timer, which outlives the test and trips
/// `!timersPending`. Every repo method is overridden, so the client is never used.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

/// Fakes every leg of the paid repo at the seam — the three RPC/edge/launch calls
/// and the my_tickets read — counting calls and recording the idempotency keys so
/// the mutation-teeth can pin reuse and commit-once.
class FakePaidRepo extends PaidPurchaseRepository {
  FakePaidRepo() : super(ZukaRpcClient(_dummy), _dummy);

  int initiateCalls = 0;
  final List<String> keys = [];
  bool hangInitiate = false;
  ZukaRpcException? initError;
  PurchaseInitiation initResult = const PurchaseInitiation(
      ticketId: 'tk-1', ticketRef: 'ZKA-TCK-1', amountUgx: 50000, txRef: 'tx-1');

  int checkoutCalls = 0;
  String? lastCheckoutTicket;
  ZukaRpcException? checkoutError;
  String checkoutLink = 'https://checkout.example/abc';

  int openCalls = 0;
  bool launchResult = true;

  int myTicketsCalls = 0;
  ZukaRpcException? myTicketsError;
  List<MyTicketSummary> myTicketsResult = const [];

  @override
  Future<PurchaseInitiation> initiatePurchase({
    required String gatheringId,
    required String tierId,
    required String idempotencyKey,
  }) async {
    initiateCalls++;
    keys.add(idempotencyKey);
    if (hangInitiate) return Completer<PurchaseInitiation>().future;
    if (initError != null) throw initError!;
    return initResult;
  }

  @override
  Future<String> fetchCheckoutLink({required String ticketId}) async {
    checkoutCalls++;
    lastCheckoutTicket = ticketId;
    if (checkoutError != null) throw checkoutError!;
    return checkoutLink;
  }

  @override
  Future<bool> openCheckout(String link) async {
    openCalls++;
    return launchResult;
  }

  @override
  Future<List<MyTicketSummary>> myTickets() async {
    myTicketsCalls++;
    if (myTicketsError != null) throw myTicketsError!;
    return myTicketsResult;
  }
}

PaidPurchaseController _controller(ProviderContainer c) =>
    c.read(paidPurchaseControllerProvider(_gid).notifier);
PurchaseState _state(ProviderContainer c) =>
    c.read(paidPurchaseControllerProvider(_gid));

ProviderContainer _container(PaidPurchaseRepository repo) {
  final c = ProviderContainer(
    overrides: [paidPurchaseRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(c.dispose);
  // Pin the autoDispose family alive across reads within the test.
  final sub = c.listen(paidPurchaseControllerProvider(_gid), (_, _) {});
  addTearDown(sub.close);
  return c;
}

const _kUnavailable =
    ZukaRpcException(userMessage: "This organiser isn't set up to take payments "
        "yet — free entry still works.", rawCode: kPaymentUnavailableCode);

void main() {
  group('startPurchase → browser handoff', () {
    test('success → handedOff; initiate once WITH a key; checkout the ticket; launch',
        () async {
      final repo = FakePaidRepo();
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-vip');

      final s = _state(c);
      expect(s.phase, PurchasePhase.handedOff);
      expect(s.ticketId, 'tk-1');
      expect(repo.initiateCalls, 1);
      expect(repo.keys.single, isNotEmpty, reason: 'a fresh idempotency key is minted and sent');
      expect(repo.lastCheckoutTicket, 'tk-1');
      expect(repo.openCalls, 1);
    });

    test('a fresh controller holds NO idempotency key (not persisted across app-kill)',
        () {
      final c = _container(FakePaidRepo());
      expect(_state(c).idempotencyKey, isNull);
    });

    test('the browser refusing to open → failed with actionable copy', () async {
      final repo = FakePaidRepo()..launchResult = false;
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-vip');

      expect(_state(c).phase, PurchasePhase.failed);
      expect(_state(c).error, contains('payment page'));
    });

    test('a mapped init failure (sold out) → failed with the copy, no handoff',
        () async {
      final repo = FakePaidRepo()
        ..initError = const ZukaRpcException(
            userMessage: 'That ticket type just sold out.', rawCode: 'ZK410');
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-vip');

      expect(_state(c).phase, PurchasePhase.failed);
      expect(_state(c).error, 'That ticket type just sold out.');
      expect(repo.checkoutCalls, 0, reason: 'no ticket ⇒ no checkout');
    });
  });

  group('commit-once + idempotency key (the load-bearing invariants)', () {
    // MUTATION-TOOTH — two overlapping taps initiate EXACTLY once. Remove the
    // `_isCommitted` guard at the top of startPurchase and initiateCalls → 2 → red.
    test('two overlapping purchases initiate the RPC once', () async {
      final repo = FakePaidRepo()..hangInitiate = true;
      final c = _container(repo);
      final ctrl = _controller(c);

      // ignore: unawaited_futures
      ctrl.startPurchase(tierId: 't-vip');
      // ignore: unawaited_futures
      ctrl.startPurchase(tierId: 't-vip');
      await Future<void>.delayed(Duration.zero);

      expect(repo.initiateCalls, 1);
      expect(_state(c).phase, PurchasePhase.initiating);
    });

    // MUTATION-TOOTH — a same-attempt re-tap (after a timeout) REUSES the same
    // idempotency key so the server converges to the one PENDING ticket. Change
    // `state.idempotencyKey ?? mintClientKey()` to always `mintClientKey()` and
    // the two keys differ → red (a double-mint, a double-charge).
    test('same-attempt re-tap reuses the idempotency key (converge, not double-mint)',
        () async {
      final repo = FakePaidRepo()
        ..initError = const ZukaRpcException(
            userMessage: 'slow', isNetwork: true);
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-vip');
      expect(_state(c).phase, PurchasePhase.networkAmbiguous);

      await _controller(c).startPurchase(tierId: 't-vip'); // the re-tap

      expect(repo.initiateCalls, 2);
      expect(repo.keys[0], repo.keys[1],
          reason: 'same attempt ⇒ same key so the server converges');
    });

    // MUTATION-TOOTH (RF029-F1) — a re-tap AFTER SWITCHING TIERS must RE-MINT the
    // key, never reuse it. The server converge matches on (owner_id, key) only and
    // ignores p_tier_id, so a reused key would buy the ORIGINAL tier at the ORIGINAL
    // price. Revert the key line to `state.idempotencyKey ?? mintClientKey()` and the
    // two keys become equal → red (wrong-tier, wrong-amount purchase).
    test('re-tap after a tier switch re-mints the key (no wrong-tier converge)',
        () async {
      final repo = FakePaidRepo()
        ..initError = const ZukaRpcException(
            userMessage: 'slow', isNetwork: true);
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-A');
      expect(_state(c).phase, PurchasePhase.networkAmbiguous);

      await _controller(c).startPurchase(tierId: 't-B'); // switched tier, re-tap

      expect(repo.initiateCalls, 2);
      expect(repo.keys[0], isNot(repo.keys[1]),
          reason: 'tier switch ⇒ fresh key so the server mints the tier-B ticket');
      expect(_state(c).selectedTierId, 't-B');
    });

    test('a purchase after a live handoff is never re-initiated', () async {
      final repo = FakePaidRepo();
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-vip'); // → handedOff
      await _controller(c).startPurchase(tierId: 't-vip'); // must no-op

      expect(repo.initiateCalls, 1);
      expect(_state(c).phase, PurchasePhase.handedOff);
    });
  });

  group('fail-closed + network-ambiguous (post-tap, calm)', () {
    test('payment-unavailable → CALM unavailable, never a red failure', () async {
      final repo = FakePaidRepo()..checkoutError = _kUnavailable;
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-vip');

      final s = _state(c);
      expect(s.phase, PurchasePhase.unavailable);
      expect(s.phase, isNot(PurchasePhase.failed));
      expect(s.error, contains('free entry still works'));
    });

    test('offline at checkout → network-ambiguous, PENDING ticket kept, no retry',
        () async {
      final repo = FakePaidRepo()
        ..checkoutError =
            const ZukaRpcException(userMessage: 'slow', isNetwork: true);
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-vip');

      final s = _state(c);
      expect(s.phase, PurchasePhase.networkAmbiguous);
      expect(s.ticketId, 'tk-1');
      expect(s.errorIsNetwork, isTrue);
      expect(repo.checkoutCalls, 1, reason: 'exactly one — never an auto-retry loop');
    });
  });

  group('resume an existing PENDING (no re-mint)', () {
    test('cold return with a PENDING ticket → resumeReady; resume re-opens it WITHOUT initiate',
        () async {
      final repo = FakePaidRepo()
        ..myTicketsResult = const [
          MyTicketSummary(
              ticketId: 'tk-existing',
              status: 'PAYMENT_PENDING',
              gatheringId: _gid),
        ];
      final c = _container(repo);

      await _controller(c).resolveOnReturn(interval: Duration.zero);
      expect(_state(c).phase, PurchasePhase.resumeReady);
      expect(_state(c).ticketId, 'tk-existing');

      await _controller(c).resume();

      expect(repo.initiateCalls, 0, reason: 'resume must NOT mint a new purchase');
      expect(repo.lastCheckoutTicket, 'tk-existing');
      expect(_state(c).phase, PurchasePhase.handedOff);
    });
  });

  group('async gap — resolveOnReturn (notify, don\'t spin)', () {
    test('an ACTIVE ticket flips the UI to active (server truth)', () async {
      final repo = FakePaidRepo()
        ..myTicketsResult = const [
          MyTicketSummary(ticketId: 'tk-1', status: 'ISSUED', gatheringId: _gid),
        ];
      final c = _container(repo);

      await _controller(c).resolveOnReturn(interval: Duration.zero);

      expect(_state(c).phase, PurchasePhase.active);
    });

    test('still-PENDING mid-flow polls BOUNDED, then rests on processing — never success',
        () async {
      final repo = FakePaidRepo();
      final c = _container(repo);
      await _controller(c).startPurchase(tierId: 't-vip'); // → handedOff
      expect(_state(c).phase, PurchasePhase.handedOff);

      repo.myTicketsResult = const [
        MyTicketSummary(
            ticketId: 'tk-1', status: 'PAYMENT_PENDING', gatheringId: _gid),
      ];
      repo.myTicketsCalls = 0;

      await _controller(c)
          .resolveOnReturn(maxPolls: 3, interval: Duration.zero);

      final s = _state(c);
      expect(s.phase, PurchasePhase.processing);
      expect(s.pollExhausted, isTrue);
      expect(s.phase, isNot(PurchasePhase.active),
          reason: 'the client NEVER claims a payment it cannot know landed');
      expect(repo.myTicketsCalls, 4, reason: 'bounded: maxPolls+1 reads then rest');
    });

    test('no ticket for this gathering leaves the state idle', () async {
      final repo = FakePaidRepo()
        ..myTicketsResult = const [
          MyTicketSummary(
              ticketId: 'other', status: 'ISSUED', gatheringId: 'ZKA_OTHER'),
        ];
      final c = _container(repo);

      await _controller(c).resolveOnReturn(interval: Duration.zero);

      expect(_state(c).phase, PurchasePhase.idle);
    });

    test('a my_tickets read failure is swallowed — never a false success', () async {
      final repo = FakePaidRepo()
        ..myTicketsError =
            const ZukaRpcException(userMessage: 'offline', isNetwork: true);
      final c = _container(repo);
      await _controller(c).startPurchase(tierId: 't-vip'); // → handedOff

      await _controller(c).resolveOnReturn(interval: Duration.zero);

      expect(_state(c).phase, PurchasePhase.handedOff,
          reason: 'a read failure leaves the current state, never claims success');
    });
  });

  group('selectTier', () {
    test('sets the selected tier and clears a prior error', () async {
      final repo = FakePaidRepo()
        ..initError = const ZukaRpcException(
            userMessage: 'That ticket type just sold out.', rawCode: 'ZK410');
      final c = _container(repo);

      await _controller(c).startPurchase(tierId: 't-a'); // → failed
      expect(_state(c).phase, PurchasePhase.failed);

      _controller(c).selectTier('t-b');
      expect(_state(c).selectedTierId, 't-b');
      expect(_state(c).phase, PurchasePhase.idle);
      expect(_state(c).error, isNull);
    });
  });

  group('the counsel-gate seam on the real Detail footer', () {
    GatheringDetail detail() => const GatheringDetail(
          id: _gid,
          title: 'Nyege Warmup Set',
          types: ['concert'],
          medium: 'physical',
          status: 'PUBLISHED',
          isLive: false,
          tiers: [
            DetailTier(id: 'p', name: 'VIP', priceUgx: 50000, isSoldOut: false),
          ],
        );

    Future<void> pump(
      WidgetTester t, {
      required FakePaidRepo repo,
      bool paidEnabled = false,
    }) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            gatheringDetailProvider(_gid).overrideWith((ref) async => detail()),
            paidPurchaseRepositoryProvider.overrideWithValue(repo),
            if (paidEnabled)
              paidTicketingEnabledProvider.overrideWithValue(true),
          ],
          child: MaterialApp(
            theme: ZukaTheme.dark,
            home: const GatheringDetailScreen(gatheringId: _gid),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 50));
    }

    // The DoD's flag-OFF proof: today's stub renders and the purchase RPC is
    // NEVER reached. Flip FeatureFlags.paidTicketingEnabled ON at the const and
    // this reds (the stub disappears) — the guard is real, not decorative.
    testWidgets('flag OFF → the disabled stub, and initiate is never reached',
        (t) async {
      final repo = FakePaidRepo();
      await pump(t, repo: repo);

      expect(find.textContaining('Paid tickets open soon'), findsOneWidget);
      expect(find.textContaining('Get ticket — UGX 50,000'), findsOneWidget);
      expect(repo.initiateCalls, 0);
    });

    testWidgets('flag ON → the armed purchase CTA, not the stub', (t) async {
      final repo = FakePaidRepo(); // my_tickets [] ⇒ resolveOnReturn stays idle
      await pump(t, repo: repo, paidEnabled: true);

      expect(find.textContaining('Paid tickets open soon'), findsNothing);
      expect(find.textContaining('Get ticket — UGX 50,000'), findsOneWidget);
    });
  });
}
