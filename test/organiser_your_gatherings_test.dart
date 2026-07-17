import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/motion.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/go_live_screen.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';
import 'package:zuka/features/organiser/your_gatherings_screen.dart';

/// A throwaway client for fakes — never hits the network (same idiom as the
/// other organiser tests).
final _dummy = SupabaseClient('http://localhost', 'k');

class FakeAuth extends AuthRepository {
  FakeAuth({this.personId = 'person-1', this.resolveDelay = Duration.zero})
      : super(_dummy);
  final String? personId;

  /// Simulates a slow sign-in resolve — a real `resolveCurrentPersonId` is a
  /// network round-trip (person-table read), so on a slow link it can itself
  /// take seconds. Defaults to instant, so existing tests are unaffected.
  final Duration resolveDelay;

  @override
  Future<String?> resolveCurrentPersonId() async {
    if (resolveDelay > Duration.zero) await Future<void>.delayed(resolveDelay);
    return personId;
  }
}

class FakeOrgRepo extends OrganiserRepository {
  FakeOrgRepo() : super(ZukaRpcClient(_dummy), _dummy);
  int publishCount = 0, goLiveCount = 0;
  final goLiveIds = <String>[];

  @override
  Future<void> publishGathering(String gatheringId) async => publishCount++;
  @override
  Future<void> goLive(String gatheringId) async {
    goLiveCount++;
    goLiveIds.add(gatheringId);
  }

  @override
  Future<List<VenueOption>> fetchVenues() async =>
      const [VenueOption(id: 'v1', name: 'Guvnor Kampala')];
}

MyGathering _g({
  String id = 'g1',
  String title = 'Nyege Warmup',
  String status = 'DRAFT',
  String? venueName = 'Guvnor Kampala',
  int tierCount = 1,
  DateTime? starts,
  DateTime? ends,
}) =>
    MyGathering(
      id: id,
      title: title,
      status: status,
      startsAt: starts ?? DateTime(2026, 7, 20, 20),
      endsAt: ends ?? DateTime(2026, 7, 20, 23),
      venueName: venueName,
      tierCount: tierCount,
    );

void main() {
  // Collapse the looping LIVE-pulse animation to a static frame so pumpAndSettle
  // terminates (the coral StatusPill otherwise leaves a repeating controller).
  setUp(() => zukaReduceMotion = true);
  tearDown(() => zukaReduceMotion = false);

  group('MyGathering.fromRow (list_my_gatherings decode)', () {
    test('parses a full row', () {
      final g = MyGathering.fromRow({
        'id': 'abc',
        'title': 'Sipi Trip',
        'status': 'PUBLISHED',
        'starts_at': '2026-07-20T20:00:00Z',
        'ends_at': '2026-07-20T23:00:00Z',
        'venue_name': 'Departure Point',
        'tier_count': 4,
      });
      expect(g.id, 'abc');
      expect(g.title, 'Sipi Trip');
      expect(g.status, 'PUBLISHED');
      expect(g.venueName, 'Departure Point');
      expect(g.tierCount, 4);
      expect(g.startsAt.toUtc().hour, 20);
    });

    test('null venue_name and missing tier_count are honest, not errors', () {
      final g = MyGathering.fromRow({
        'id': 'abc',
        'title': 'Digital set',
        'status': 'LIVE',
        'starts_at': '2026-07-20T20:00:00Z',
        'ends_at': '2026-07-20T23:00:00Z',
        'venue_name': null,
        // tier_count absent
      });
      expect(g.venueName, isNull);
      expect(g.tierCount, 0);
    });
  });

  group('MyGathering.sectionFor (buckets mirror the server order)', () {
    final now = DateTime(2026, 7, 20, 12);
    final future = DateTime(2026, 7, 25);
    final past = DateTime(2026, 7, 1);

    test('LIVE → live', () {
      expect(MyGathering.sectionFor('LIVE', future, now),
          MyGatheringSection.live);
    });
    test('DRAFT → draft even when its date has passed (orphan recovery)', () {
      expect(MyGathering.sectionFor('DRAFT', past, now),
          MyGatheringSection.draft);
    });
    test('PUBLISHED still ahead → upcoming', () {
      expect(MyGathering.sectionFor('PUBLISHED', future, now),
          MyGatheringSection.upcoming);
    });
    test('ACTIVE still ahead → upcoming', () {
      expect(MyGathering.sectionFor('ACTIVE', future, now),
          MyGatheringSection.upcoming);
    });
    test('PUBLISHED elapsed → past', () {
      expect(MyGathering.sectionFor('PUBLISHED', past, now),
          MyGatheringSection.past);
    });
    test('CANCELLED / ENDED / CLOSED → past', () {
      for (final s in ['CANCELLED', 'ENDED', 'CLOSED']) {
        expect(MyGathering.sectionFor(s, future, now), MyGatheringSection.past,
            reason: '$s is terminal');
      }
    });
  });

  group('MyGathering.isRecoverable (which states resume §5C Ready)', () {
    test('DRAFT/PUBLISHED/ACTIVE are recoverable', () {
      for (final s in ['DRAFT', 'PUBLISHED', 'ACTIVE']) {
        expect(_g(status: s).isRecoverable, isTrue, reason: s);
      }
    });
    test('LIVE and terminal states are not (they route to the reader)', () {
      for (final s in ['LIVE', 'ENDED', 'CLOSED', 'CANCELLED']) {
        expect(_g(status: s).isRecoverable, isFalse, reason: s);
      }
    });
  });

  group('GoLiveController.resume (recovery seeding)', () {
    ProviderContainer container() {
      final c = ProviderContainer(overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuth()),
        organiserRepositoryProvider.overrideWithValue(FakeOrgRepo()),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    test('a DRAFT resumes into §5C Ready (Go Live + Publish only)', () {
      final c = container();
      final ctrl = c.read(goLiveControllerProvider.notifier);
      ctrl.resume(_g(id: 'gid-draft', status: 'DRAFT'));
      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.ready);
      expect(s.gatheringId, 'gid-draft');
      expect(s.title, 'Nyege Warmup');
      expect(s.resumed, isTrue);
      expect(s.tierStepDone, isTrue, reason: 'recovery skips the tier editor');
    });

    test('a PUBLISHED resumes into publishedNotLive → Go Live ALONE', () {
      final c = container();
      final ctrl = c.read(goLiveControllerProvider.notifier);
      ctrl.resume(_g(id: 'gid-pub', status: 'PUBLISHED'));
      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.publishedNotLive);
      expect(s.gatheringId, 'gid-pub');
      expect(s.resumed, isTrue);
    });

    test('goLiveNow from a resumed PUBLISHED calls go_live alone (no republish)',
        () async {
      final repo = FakeOrgRepo();
      final c = ProviderContainer(overrides: [
        authRepositoryProvider.overrideWithValue(FakeAuth()),
        organiserRepositoryProvider.overrideWithValue(repo),
      ]);
      addTearDown(c.dispose);
      final ctrl = c.read(goLiveControllerProvider.notifier);
      ctrl.resume(_g(id: 'gid-pub', status: 'PUBLISHED'));
      await ctrl.goLiveNow();
      expect(repo.publishCount, 0, reason: 'already published — must not republish');
      expect(repo.goLiveCount, 1);
      expect(repo.goLiveIds, ['gid-pub']);
      expect(c.read(goLiveControllerProvider).phase, GoLivePhase.live);
    });
  });

  // ── HostScreen routing fork (the ≥1 vs 0 predicate) ────────────────────────
  // MUTATION-TEETH: both directions are asserted, so inverting the fork
  // predicate (`list.isEmpty ? Create : List` → `list.isNotEmpty ? Create : List`)
  // fails at least one of these two tests.
  group('HostScreen fork: ≥1 gathering → list, 0 → Create', () {
    Future<void> pumpHost(WidgetTester tester,
        {required List<MyGathering> list}) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuth()),
          organiserRepositoryProvider.overrideWithValue(FakeOrgRepo()),
          myGatheringsProvider.overrideWith((ref) async => list),
        ],
        child: const MaterialApp(home: HostScreen()),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('0 gatherings → the Create form, no list', (tester) async {
      await pumpHost(tester, list: const []);
      expect(find.text('Create gathering'), findsOneWidget);
      expect(find.text('Your gatherings'), findsNothing);
    });

    testWidgets('≥1 gathering → the list, not Create', (tester) async {
      await pumpHost(tester, list: [_g(title: 'Rooftop Session')]);
      expect(find.text('Your gatherings'), findsOneWidget);
      expect(find.text('Rooftop Session'), findsOneWidget);
      expect(find.text('Create gathering'), findsNothing);
    });

    // RF014 F014-2 (MEDIUM): the entry read is gated behind a loader, so a slow
    // list read must not hold a first-time organiser off Create (the sacred 60s
    // proof). After the entry budget lapses the fork falls through to Create.
    testWidgets('entry budget: a slow list read falls through to Create rather '
        'than holding the loader (60s proof)', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuth()),
          organiserRepositoryProvider.overrideWithValue(FakeOrgRepo()),
          // A read that never resolves — the pathological slow-link case.
          myGatheringsProvider
              .overrideWith((ref) => Completer<List<MyGathering>>().future),
        ],
        child: const MaterialApp(home: HostScreen()),
      ));
      await tester.pump(); // session resolves; list still loading → the loader
      expect(find.text('Create gathering'), findsNothing,
          reason: 'before the budget, a signed-in organiser waits on the read');

      // Advance past the entry budget → the fork commits to Create.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(); // build GoLiveScreen + settle its reset microtask
      expect(find.text('Create gathering'), findsOneWidget);
    });

    // RF014 F014-1 (MEDIUM): the entry budget must bound the LIST read's own
    // wait, anchored to the moment loading is observed — NOT to widget mount.
    // The session resolve that precedes the list read is itself a network
    // round-trip that can, on a slow link, exceed the budget. A mount-anchored
    // one-shot timer would fire while sign-in was still resolving, no-op, and
    // never fire again — leaving the list read unbounded (the exact regression
    // the F014-2 guard exists to close, via the session leg). This test would
    // FAIL under the old mount-anchored timer (the loader would never yield),
    // and PASSES only because the budget arms on the observed loading state.
    testWidgets('entry budget is anchored to the list read, not widget mount: a '
        'slow session resolve does not burn the budget (60s proof)',
        (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          // Sign-in resolve alone takes 3s — LONGER than the 2s budget.
          authRepositoryProvider.overrideWithValue(
              FakeAuth(resolveDelay: const Duration(seconds: 3))),
          organiserRepositoryProvider.overrideWithValue(FakeOrgRepo()),
          // A list read that never resolves → only the budget can end the wait.
          myGatheringsProvider
              .overrideWith((ref) => Completer<List<MyGathering>>().future),
        ],
        child: const MaterialApp(home: HostScreen()),
      ));

      // t=2s: past where a MOUNT-anchored budget would have fired, but sign-in
      // is still resolving → nothing has committed to Create.
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Create gathering'), findsNothing,
          reason: 'session still resolving — the budget has not started');

      // t≈3s: sign-in resolves → the list read begins → the budget arms now.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(); // flush the post-resolve rebuild that arms the budget
      expect(find.text('Create gathering'), findsNothing,
          reason: 'budget only just armed; the list read is still within it');

      // Advance past the freshly-armed budget → the fork falls through to
      // Create, proving the budget bounded the list read rather than being
      // consumed by the preceding session resolve.
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(); // build GoLiveScreen + settle its reset microtask
      expect(find.text('Create gathering'), findsOneWidget);
    });
  });

  group('YourGatheringsScreen states + rendering', () {
    Future<void> pump(WidgetTester tester, Override override) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [override],
        child: const MaterialApp(home: YourGatheringsScreen()),
      ));
    }

    testWidgets('rows render status in words; LIVE is the coral pill (LIVE), a '
        'DRAFT is neutral (Draft); section headers appear', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          myGatheringsProvider.overrideWith((ref) async => [
                _g(id: 'l', title: 'Live One', status: 'LIVE'),
                _g(id: 'd', title: 'Draft One', status: 'DRAFT'),
              ]),
        ],
        child: const MaterialApp(home: YourGatheringsScreen()),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Live One'), findsOneWidget);
      expect(find.text('Draft One'), findsOneWidget);
      expect(find.text('LIVE'), findsOneWidget); // coral pill, in words
      expect(find.text('Draft'), findsOneWidget); // neutral pill, in words
      expect(find.text('Live now'), findsOneWidget); // section header
      expect(find.text('Drafts'), findsOneWidget);
    });

    testWidgets('empty → an honest zero state with a Create path',
        (tester) async {
      await pump(tester, myGatheringsProvider.overrideWith((ref) async => []));
      await tester.pumpAndSettle();
      expect(find.text('New gathering'), findsOneWidget);
      expect(find.textContaining("haven't hosted"), findsOneWidget);
    });

    testWidgets('offline error → offline copy + Retry', (tester) async {
      await pump(
        tester,
        myGatheringsProvider.overrideWith((ref) async =>
            throw const ZukaRpcException(userMessage: 'x', isNetwork: true)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining("Can't reach Kampala"), findsOneWidget);
    });

    testWidgets('loading → the skeleton (no rows, no error)', (tester) async {
      await pump(
        tester,
        myGatheringsProvider
            .overrideWith((ref) => Completer<List<MyGathering>>().future),
      );
      await tester.pump();
      expect(find.text('Retry'), findsNothing);
      expect(find.byType(TextButton), findsWidgets); // the AppBar "New" action
    });
  });

  group('Row tap → the existing §5C Ready screen (recovery)', () {
    GoRouter router() => GoRouter(
          initialLocation: '/host',
          routes: [
            GoRoute(
                path: '/host',
                builder: (_, _) => const YourGatheringsScreen()),
            GoRoute(
                path: '/host/resume',
                builder: (_, s) =>
                    GoLiveScreen(resume: s.extra as MyGathering?)),
            GoRoute(
                path: '/host/create',
                builder: (_, _) => const GoLiveScreen()),
            GoRoute(
                path: '/g/:id',
                builder: (_, _) =>
                    const Scaffold(body: Text('public reader'))),
          ],
        );

    testWidgets('a PUBLISHED row lands on Ready with [Go Live] ALONE for that '
        'gathering', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuth()),
          organiserRepositoryProvider.overrideWithValue(FakeOrgRepo()),
          myGatheringsProvider.overrideWith((ref) async =>
              [_g(id: 'pub-1', title: 'Publish Me', status: 'PUBLISHED')]),
        ],
        child: MaterialApp.router(routerConfig: router()),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Publish Me'));
      await tester.pumpAndSettle();

      // The resumed Ready view shows the right gathering + Go Live ALONE.
      expect(find.text('Publish Me'), findsOneWidget);
      expect(find.text('Go Live now'), findsOneWidget);
      expect(find.text('Publish only — go live later'), findsNothing,
          reason: 'a PUBLISHED gathering must not offer publish again (23514)');
    });

    testWidgets('a DRAFT row lands on Ready with BOTH Go Live and Publish only',
        (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuth()),
          organiserRepositoryProvider.overrideWithValue(FakeOrgRepo()),
          myGatheringsProvider.overrideWith((ref) async =>
              [_g(id: 'dr-1', title: 'Draft Me', status: 'DRAFT')]),
        ],
        child: MaterialApp.router(routerConfig: router()),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Draft Me'));
      await tester.pumpAndSettle();

      expect(find.text('Draft Me'), findsOneWidget);
      expect(find.text('Go Live now'), findsOneWidget);
      expect(find.text('Publish only — go live later'), findsOneWidget);
    });
  });

  // ── RF014 F014-2: the zero-tier dead-end ───────────────────────────────────
  // A gathering resumed with 0 tiers — the "crashed right after create, before
  // adding a tier" case this screen recovers — must offer a path to add a ticket
  // tier before being forced live with nothing to sell. ADR-027 fences the list
  // from becoming a dashboard; it does NOT fence pre-live tier creation on your
  // own gathering. MUTATION-TEETH: the ≥1-tier case asserts the control is
  // absent, so making the button always show (or never show) fails a test.
  group('RF014 F014-2: zero-tier resume can add a tier', () {
    Widget resumeApp(MyGathering g) => ProviderScope(
          overrides: [
            authRepositoryProvider.overrideWithValue(FakeAuth()),
            organiserRepositoryProvider.overrideWithValue(FakeOrgRepo()),
          ],
          child: MaterialApp(home: GoLiveScreen(resume: g)),
        );

    testWidgets('a zero-tier DRAFT resume offers Add a ticket tier → the tier '
        'editor (no dead-end)', (tester) async {
      await tester.pumpWidget(resumeApp(
          _g(id: 'z1', title: 'No Tier Yet', status: 'DRAFT', tierCount: 0)));
      await tester.pumpAndSettle(); // let the resume microtask seed §5C Ready

      // The gap is named honestly, and the escape is present.
      expect(find.textContaining('No ticket tier yet'), findsOneWidget);
      expect(find.text('Add a ticket tier'), findsOneWidget);

      // Routable: it reopens the SAME tier editor the create flow uses (verbatim
      // reuse via reopenTierStep — the editor heading proves we landed there).
      await tester.tap(find.text('Add a ticket tier'));
      await tester.pumpAndSettle();
      expect(find.text('Ticket tiers'), findsOneWidget);
    });

    testWidgets('a zero-tier PUBLISHED resume also offers Add a ticket tier',
        (tester) async {
      await tester.pumpWidget(resumeApp(_g(
          id: 'z2', title: 'Published No Tier', status: 'PUBLISHED',
          tierCount: 0)));
      await tester.pumpAndSettle();
      expect(find.text('Add a ticket tier'), findsOneWidget);
    });

    testWidgets('a resume that ALREADY has tiers shows the count, NO add-tier '
        'control (recovery is not a tier manager)', (tester) async {
      await tester.pumpWidget(resumeApp(
          _g(id: 't1', title: 'Has Tiers', status: 'DRAFT', tierCount: 2)));
      await tester.pumpAndSettle();
      expect(find.text('2 ticket tiers'), findsOneWidget);
      expect(find.text('Add a ticket tier'), findsNothing);
    });
  });
}
