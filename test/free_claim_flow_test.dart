// F008 — the free-claim flow on the REAL Gathering Detail screen, end to end
// through the real router. Covers: tier-selection → CTA states (free / paid-gated
// / multi-select), the signed-in 1-tap claim → confirmation → [See my ticket]
// route, commit-once under a double-tap, ZK409 soft-success, an error render, the
// no-session AccountSheet arming (claim fires on sheet success, no re-tap), and
// zero-login left unregressed. No Supabase, no network.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/gathering_detail.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';
import 'package:zuka/features/tickets/my_tickets_providers.dart';
import 'package:zuka/features/tickets/my_tickets_repository.dart';
import 'package:zuka/features/tickets/ticket_claim_providers.dart';
import 'package:zuka/features/tickets/ticket_claim_repository.dart';

const _id = 'ZKA_GATH_1';
// autoRefreshToken OFF: the default GoTrueClient starts a periodic refresh
// timer on construction — inside a widget test it leaks past teardown and
// trips the `!timersPending` invariant. This dummy never has a session.
final _dummy = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

const _free = DetailTier(id: 't-free', name: 'Free entry', priceUgx: 0, isSoldOut: false);
const _vip = DetailTier(id: 't-vip', name: 'VIP', priceUgx: 50000, isSoldOut: false);

GatheringDetail _detail({
  List<DetailTier>? tiers,
  String status = 'PUBLISHED',
  bool isLive = false,
}) =>
    GatheringDetail(
      id: _id,
      title: 'Nyege Warmup Set',
      types: const ['concert'],
      medium: 'physical',
      status: status,
      isLive: isLive,
      description: 'Doors at eight.',
      venueName: 'Guvnor Kampala',
      venueAddress: 'Kampala Road',
      startsAt: DateTime(2026, 7, 16, 20, 0),
      endsAt: DateTime(2026, 7, 16, 23, 30),
      tiers: tiers ?? const [_free],
    );

class _FakeClaimRepo extends TicketClaimRepository {
  _FakeClaimRepo() : super(ZukaRpcClient(_dummy));
  int calls = 0;
  ZukaRpcException? error;
  ClaimedTicket result =
      const ClaimedTicket(ticketId: 'tk-1', ticketRef: 'ZKA-TCK-0077');
  @override
  Future<ClaimedTicket> claimFreeTicket({
    required String gatheringId,
    required String tierId,
  }) async {
    calls++;
    if (error != null) throw error!;
    return result;
  }
}

/// The Tickets-tab read. Since F031 wired `tickets_screen` to `my_tickets()`,
/// any test that routes to `/tickets` builds the REAL repository over
/// `Supabase.instance` unless this is overridden — which asserts-throws in a
/// widget test and lands the tab in its error state. Overriding it also lets the
/// [See my ticket] hop assert what a claimer must actually see: their ticket.
class _FakeMyTickets extends MyTicketsRepository {
  _FakeMyTickets() : super(ZukaRpcClient(_dummy));
  int listCalls = 0;
  List<HeldTicket> tickets = [
    HeldTicket(
      ticketId: 'tk-1',
      ticketRef: 'ZKA-TCK-0077',
      status: 'ISSUED',
      gatheringId: _id,
      gatheringTitle: 'Nyege Warmup Set',
      venueName: 'Guvnor Kampala',
      startsAt: DateTime(2026, 7, 16, 20, 0),
      endsAt: DateTime(2026, 7, 16, 23, 30),
      gatheringStatus: 'PUBLISHED',
      isLive: false,
    ),
  ];
  @override
  Future<List<HeldTicket>> list() async {
    listCalls++;
    return tickets;
  }
}

/// A resolved Person session (returning person = 1-tap claim).
class _FakeSession extends OrganiserSession {
  _FakeSession(this._pid);
  final String? _pid;
  @override
  Future<String?> build() async => _pid;
}

/// An empty feed — so the shell's Pulse branch never reaches Supabase when a
/// test follows [See my ticket] into the Tickets tab.
class _FakeFeed extends CityPulseController {
  @override
  Future<CityPulseSnapshot> build() async =>
      CityPulseSnapshot(bands: const [], liveCount: 0, totalCount: 0);
}

/// Faked auth + register_person for the no-session sheet test — the REAL
/// OrganiserSession runs on top, so a valid create flips the session for real.
class _FakeAuth extends AuthRepository {
  _FakeAuth() : super(_dummy);
  bool _signedIn = false;
  @override
  User? get currentUser => _signedIn
      ? User.fromJson(<String, dynamic>{
          'id': 'u1',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'aud': 'authenticated',
          'created_at': '2026-07-08T00:00:00Z',
        })!
      : null;
  @override
  Future<SignUpResult> signUp(
    String email,
    String password,
    String displayName, {
    required bool consentDataProcessing,
    required bool consentMarketing,
  }) async {
    _signedIn = true;
    return const SignUpResult(hasSession: true);
  }

  @override
  Future<String?> resolveCurrentPersonId() async => null; // signed out at build
}

class _FakeAuthRepo extends OrganiserRepository {
  _FakeAuthRepo() : super(ZukaRpcClient(_dummy), _dummy);
  int registerCount = 0;
  @override
  Future<String> registerPerson({
    required String displayName,
    required bool consentDataProcessing,
    required bool consentMarketing,
  }) async {
    registerCount++;
    return 'p-new';
  }
}

Future<void> _pump(WidgetTester t, List<Override> overrides) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(
        theme: ZukaTheme.dark,
        routerConfig: buildRouter(initialLocation: '/g/$_id'),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Override _detailOverride([GatheringDetail? d]) =>
    gatheringDetailProvider(_id).overrideWith((ref) async => d ?? _detail());

void main() {
  group('CTA states (tier selection → primary)', () {
    testWidgets('single free tier preselects → [Count me in — Free]', (t) async {
      await _pump(t, [_detailOverride()]);
      expect(find.text('Count me in — Free'), findsOneWidget);
    });

    testWidgets('single paid tier → gated disabled with the honest line',
        (t) async {
      await _pump(t, [_detailOverride(_detail(tiers: const [_vip]))]);
      expect(find.text('Get ticket — UGX 50,000'), findsOneWidget);
      expect(find.text('Paid tickets open soon — free entry works now.'),
          findsOneWidget);
      expect(find.text('Count me in — Free'), findsNothing);
    });

    testWidgets('multi-tier: "Select a ticket" until a tap picks a tier',
        (t) async {
      await _pump(t, [_detailOverride(_detail(tiers: const [_free, _vip]))]);
      expect(find.text('Select a ticket'), findsOneWidget);
      expect(find.text('Count me in — Free'), findsNothing);

      await t.tap(find.text('Free entry')); // select the free tier row
      await t.pumpAndSettle();
      expect(find.text('Count me in — Free'), findsOneWidget);

      await t.tap(find.text('VIP')); // switch to the paid tier
      await t.pumpAndSettle();
      expect(find.text('Get ticket — UGX 50,000'), findsOneWidget);
    });

    testWidgets('ended gathering → banner, no claim CTA', (t) async {
      await _pump(t, [_detailOverride(_detail(status: 'ENDED'))]);
      expect(find.textContaining('has ended'), findsOneWidget);
      expect(find.text('Count me in — Free'), findsNothing);
    });
  });

  group('signed-in claim (1 tap)', () {
    List<Override> overrides(_FakeClaimRepo repo, [_FakeMyTickets? tix]) => [
          _detailOverride(),
          ticketClaimRepositoryProvider.overrideWithValue(repo),
          organiserSessionProvider.overrideWith(() => _FakeSession('p-1')),
          // Guards the [See my ticket] → /tickets hop: if the shell ever builds
          // its Pulse branch, it must not reach Supabase.
          cityPulseControllerProvider.overrideWith(() => _FakeFeed()),
          // Same guard for the Tickets branch: since F031 that tab performs a
          // real `my_tickets()` read, so the hop would otherwise construct the
          // live repository over an uninitialised Supabase.
          myTicketsRepositoryProvider
              .overrideWithValue(tix ?? _FakeMyTickets()),
        ];

    testWidgets('tap → claim once → confirmation + ref + [See my ticket] → /tickets',
        (t) async {
      final repo = _FakeClaimRepo();
      final tix = _FakeMyTickets();
      await _pump(t, overrides(repo, tix));

      await t.tap(find.text('Count me in — Free'));
      await t.pumpAndSettle();

      expect(repo.calls, 1);
      expect(find.text("You're going."), findsOneWidget);
      expect(find.text('ZKA-TCK-0077'), findsOneWidget); // ref in SpaceMono
      expect(find.text('See my ticket'), findsOneWidget);

      await t.tap(find.text('See my ticket'));
      await t.pumpAndSettle();

      // REGRESSION (RF031 HIGH-3). Landing on Tickets after a claim must show
      // the ticket. This previously asserted the EMPTY state — pinning the very
      // "I claimed it and Tickets says I have nothing" misreading as expected
      // behaviour. The claim now invalidates the list, so it reads truthfully.
      expect(find.textContaining('No tickets yet'), findsNothing);
      expect(find.text('Ticket ready'), findsOneWidget);
      expect(tix.listCalls, greaterThan(0));
    });

    // MUTATION-TOOTH — a double-tap fires claim EXACTLY once (commit-once). Remove
    // the controller guard and calls becomes 2 → red.
    testWidgets('double-tap fires the claim only once', (t) async {
      final repo = _FakeClaimRepo();
      await _pump(t, overrides(repo));

      await t.tap(find.text('Count me in — Free'));
      await t.tap(find.text('Count me in — Free'));
      await t.pumpAndSettle();

      expect(repo.calls, 1);
    });

    testWidgets('ZK409 → soft success (already have one), never a red error',
        (t) async {
      final repo = _FakeClaimRepo()
        ..error = const ZukaRpcException(
          userMessage: 'You already have a free ticket for this gathering.',
          rawCode: 'ZK409',
        );
      await _pump(t, overrides(repo));

      await t.tap(find.text('Count me in — Free'));
      await t.pumpAndSettle();

      expect(find.text('You already have a free ticket for this gathering.'),
          findsOneWidget);
      expect(find.text('See my ticket'), findsOneWidget);
      expect(find.text("You're going."), findsNothing);
    });

    testWidgets('ZK410 sold out → honest banner, no confirmation', (t) async {
      final repo = _FakeClaimRepo()
        ..error = const ZukaRpcException(
          userMessage: 'That ticket type just sold out.',
          rawCode: 'ZK410',
        );
      await _pump(t, overrides(repo));

      await t.tap(find.text('Count me in — Free'));
      await t.pumpAndSettle();

      expect(find.text('That ticket type just sold out.'), findsOneWidget);
      expect(find.text('See my ticket'), findsNothing);
    });
  });

  group('no session → AccountSheet arms the claim', () {
    testWidgets('tap → sheet → create → armed claim fires (no re-tap)',
        (t) async {
      final repo = _FakeClaimRepo();
      await _pump(t, [
        _detailOverride(),
        ticketClaimRepositoryProvider.overrideWithValue(repo),
        authRepositoryProvider.overrideWithValue(_FakeAuth()),
        organiserRepositoryProvider.overrideWithValue(_FakeAuthRepo()),
      ]);

      // Signed out → tapping the primary raises the sheet (Detail still behind).
      await t.tap(find.text('Count me in — Free'));
      await t.pumpAndSettle();
      expect(find.text('One quick account.'), findsOneWidget);
      expect(repo.calls, 0, reason: 'no claim until a Person exists');

      // Fill the attendee form + consent, then create.
      await t.enterText(find.byType(TextField).at(0), 'Ada Attendee');
      await t.enterText(find.byType(TextField).at(1), 'ada@example.com');
      await t.enterText(find.byType(TextField).at(2), 'password1');
      await t.ensureVisible(find.byType(Checkbox).first);
      await t.tap(find.byType(Checkbox).first);
      await t.pump();
      await t.ensureVisible(find.text('Create account'));
      await t.tap(find.text('Create account'));
      await t.pumpAndSettle();

      // The sheet closed and the armed claim fired with NO second tap.
      expect(find.text('One quick account.'), findsNothing);
      expect(repo.calls, 1);
      expect(find.text("You're going."), findsOneWidget);
    });
  });

  group('zero-login unregressed (Proof #2)', () {
    testWidgets('renders fully signed-out with NO auth in the graph; CTA shown',
        (t) async {
      // ONLY the detail is overridden — no session, no auth, no claim repo. The
      // footer builds the CTA without reading identity (identity enters only at
      // the tap). If the build read auth, this would throw (no Supabase).
      await _pump(t, [_detailOverride()]);
      expect(find.text('Nyege Warmup Set'), findsOneWidget);
      expect(find.text('Count me in — Free'), findsOneWidget);
    });
  });
}
