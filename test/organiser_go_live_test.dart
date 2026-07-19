import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/go_live_screen.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';
import 'package:zuka/features/organiser/sign_in_screen.dart';
// MultiChoiceSelector — the 1..6 chip group under test below.
import 'package:zuka/features/organiser/widgets/form_fields.dart';
import 'package:zuka/features/organiser/widgets/live_confirmation.dart';

/// A throwaway client for fakes — never hits the network (same idiom as F001's
/// _CannedRpc in discovery_composition_test.dart).
final _dummy = SupabaseClient('http://localhost', 'k');

class FakeAuth extends AuthRepository {
  FakeAuth({this.personId = 'person-1', this.failure}) : super(_dummy);
  final String? personId;
  final AuthFailure? failure;

  @override
  Future<String?> resolveCurrentPersonId() async => personId;

  @override
  Future<String> signIn(String email, String password) async {
    if (failure != null) throw failure!;
    return personId ?? (throw const AuthFailure('no person'));
  }
}

class FakeOrgRepo extends OrganiserRepository {
  FakeOrgRepo() : super(ZukaRpcClient(_dummy), _dummy);

  final calls = <String>[];
  final createKeys = <String>[]; // the client_key each createGathering received
  final createTitles = <String>[]; // the title each createGathering received
  final createStarts = <DateTime>[]; // the starts_at each one received
  int createCount = 0, publishCount = 0, goLiveCount = 0;
  ZukaRpcException? createError, publishError, goLiveError;

  /// When set, createGathering waits on this before completing (for the
  /// disable-on-submit / in-flight guard test).
  Completer<void>? createGate;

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
  }) async {
    createCount++;
    calls.add('create');
    createKeys.add(clientKey);
    createTitles.add(title);
    createStarts.add(startsAt);
    if (createGate != null) await createGate!.future;
    if (createError != null) throw createError!;
    return 'gid-1';
  }

  @override
  Future<void> publishGathering(String gatheringId) async {
    publishCount++;
    calls.add('publish');
    if (publishError != null) throw publishError!;
  }

  @override
  Future<void> goLive(String gatheringId) async {
    goLiveCount++;
    calls.add('goLive');
    if (goLiveError != null) throw goLiveError!;
  }

  @override
  Future<List<VenueOption>> fetchVenues() async =>
      const [VenueOption(id: 'v1', name: 'Guvnor Kampala')];
}

GatheringDraft _validDraft() => GatheringDraft()
  ..title = 'Nyege Warmup'
  ..medium = GatheringMedium.physical
  ..venue = const VenueOption(id: 'v1', name: 'Guvnor Kampala')
  ..startsAt = DateTime(2026, 7, 8, 20)
  ..endsAt = DateTime(2026, 7, 8, 23)
  ..types.add(kGatheringTypes.first);

Future<ProviderContainer> _container(FakeOrgRepo repo, {FakeAuth? auth}) async {
  final c = ProviderContainer(overrides: [
    authRepositoryProvider.overrideWithValue(auth ?? FakeAuth()),
    organiserRepositoryProvider.overrideWithValue(repo),
  ]);
  addTearDown(c.dispose);
  // Resolve the session so the controller sees a non-null person.id.
  await c.read(organiserSessionProvider.future);
  return c;
}

void main() {
  group('GatheringDraft.validate (§5B client validation)', () {
    test('a complete physical draft is valid', () {
      expect(_validDraft().validate().isEmpty, isTrue);
    });

    test('missing title is rejected', () {
      final d = _validDraft()..title = '   ';
      expect(d.validate().title, 'Give it a name.');
    });

    test('end must be after start', () {
      final d = _validDraft()..endsAt = DateTime(2026, 7, 8, 20);
      expect(d.validate().ends, 'End time must be after the start.');
    });

    test('venue required for physical, not for digital', () {
      final physical = _validDraft()..venue = null;
      expect(physical.validate().venue, isNotNull);

      final digital = _validDraft()
        ..medium = GatheringMedium.digital
        ..venue = null;
      expect(digital.validate().venue, isNull);
    });

    test('at least one type is required', () {
      final d = _validDraft()..types.clear();
      expect(d.validate().type, 'What kind of gathering?');
    });

    test('more than 6 types is rejected with its OWN copy', () {
      final d = _validDraft()..types.clear();
      d.types.addAll(kGatheringTypes.take(kMaxGatheringTypes + 1));
      expect(d.types.length, 7);
      expect(d.validate().type, 'Pick up to 6 types.');
      // Distinct from the min-1 message — the two mistakes never share copy.
      expect(d.validate().type, isNot('What kind of gathering?'));
    });

    test('1..6 types all validate clean', () {
      for (var n = kMinGatheringTypes; n <= kMaxGatheringTypes; n++) {
        final d = _validDraft()..types.clear();
        d.types.addAll(kGatheringTypes.take(n));
        expect(d.validate().type, isNull, reason: '$n types should be valid');
        expect(d.validate().isEmpty, isTrue, reason: '$n types');
      }
    });

    test('typeTokens are the server tokens, in selection order', () {
      final d = _validDraft()..types.clear();
      d.types.addAll([kGatheringTypes[2], kGatheringTypes[0]]); // comedy, music
      expect(d.typeTokens, ['comedy', 'music']);
    });
  });

  // ───────────────────────────────────────────────────────────────────────
  // S060/F018 — the multi-select chip group. The bounds live in the TAP
  // HANDLER, not just validate(), so an out-of-band selection is unreachable
  // from the UI rather than merely reported after the fact.
  // ───────────────────────────────────────────────────────────────────────
  group('MultiChoiceSelector (gathering types, 1–6)', () {
    Future<void> pumpChips(
      WidgetTester tester,
      List<GatheringTypeOption> selected,
      void Function(GatheringTypeOption) onToggle,
    ) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => MultiChoiceSelector<GatheringTypeOption>(
              label: 'Type',
              options: kGatheringTypes,
              labelOf: (t) => t.label,
              selected: selected,
              max: kMaxGatheringTypes,
              onToggle: (t) => setState(() => onToggle(t)),
            ),
          ),
        ),
      ));
    }

    testWidgets('one tap selects — and that alone satisfies submit', (t) async {
      final selected = <GatheringTypeOption>[];
      await pumpChips(t, selected, (o) {
        if (!selected.remove(o)) selected.add(o);
      });

      await t.tap(find.text('Live music'));
      await t.pump();

      expect(selected.map((e) => e.token), ['music']);
      // Sacred proof #1: ONE interaction on the type field is enough — the
      // draft validates with a single chip, zero extra taps vs. single-select.
      final d = _validDraft()..types.clear();
      d.types.addAll(selected);
      expect(d.validate().isEmpty, isTrue);
    });

    testWidgets('tapping a selected chip deselects it (when not the last)',
        (t) async {
      final selected = [kGatheringTypes[0], kGatheringTypes[1]];
      await pumpChips(t, selected, (o) {
        if (!selected.remove(o)) selected.add(o);
      });

      await t.tap(find.text('Live music'));
      await t.pump();

      expect(selected.map((e) => e.token), ['nightlife']);
    });

    testWidgets('min-1: deselecting the SOLE remaining chip is a no-op',
        (t) async {
      final selected = [kGatheringTypes[0]];
      var toggles = 0;
      await pumpChips(t, selected, (o) {
        toggles++;
        if (!selected.remove(o)) selected.add(o);
      });

      await t.tap(find.text('Live music'));
      await t.pump();

      // The handler never even fired — the tap is refused at the widget, not
      // undone afterwards.
      expect(toggles, 0);
      expect(selected.map((e) => e.token), ['music']);
    });

    testWidgets('max-6: a 7th selection is blocked at the tap handler',
        (t) async {
      final selected = kGatheringTypes.take(kMaxGatheringTypes).toList();
      var toggles = 0;
      await pumpChips(t, selected, (o) {
        toggles++;
        if (!selected.remove(o)) selected.add(o);
      });
      expect(selected.length, 6);

      // 'Sports screening' is the 7th option — unselected, and the band is full.
      await t.tap(find.text('Sports screening'));
      await t.pump();

      expect(toggles, 0);
      expect(selected.length, 6);
      expect(selected.map((e) => e.token), isNot(contains('sports')));
    });

    testWidgets('at max, deselecting a chosen chip frees a slot again',
        (t) async {
      final selected = kGatheringTypes.take(kMaxGatheringTypes).toList();
      await pumpChips(t, selected, (o) {
        if (!selected.remove(o)) selected.add(o);
      });

      // A SELECTED chip stays tappable at the ceiling (it is not the sole one).
      await t.tap(find.text('Live music'));
      await t.pump();
      expect(selected.length, 5);

      // …and the freed slot now accepts the previously-blocked option.
      await t.tap(find.text('Sports screening'));
      await t.pump();
      expect(selected.length, 6);
      expect(selected.map((e) => e.token), contains('sports'));
    });
  });

  group('GoLiveController flow (create → publish → go_live)', () {
    test('create moves form → ready with the gathering id', () async {
      final repo = FakeOrgRepo();
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());

      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.ready);
      expect(s.gatheringId, 'gid-1');
      expect(repo.calls, ['create']);
    });

    test('Go Live now chains publish then go_live → live', () async {
      final repo = FakeOrgRepo();
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());
      await ctrl.goLiveNow();

      expect(c.read(goLiveControllerProvider).phase, GoLivePhase.live);
      expect(repo.calls, ['create', 'publish', 'goLive']);
    });

    test('partial chain: publish ok but go_live fails → publishedNotLive, '
        'and the retry calls go_live ALONE (no double publish)', () async {
      final repo = FakeOrgRepo()
        ..goLiveError = const ZukaRpcException(
            userMessage: "That's not something you can do right now.",
            rawCode: '23514');
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());
      await ctrl.goLiveNow();

      var s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.publishedNotLive);
      expect(s.bannerError, isNotNull);
      expect(repo.publishCount, 1);
      expect(repo.goLiveCount, 1);

      // Retry succeeds and must NOT publish again (that would 23514).
      repo.goLiveError = null;
      await ctrl.goLiveNow();
      s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.live);
      expect(repo.publishCount, 1, reason: 'publish must not run twice');
      expect(repo.goLiveCount, 2);
    });

    test('Publish only → publishedNotLive with no error banner', () async {
      final repo = FakeOrgRepo();
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());
      await ctrl.publishOnly();

      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.publishedNotLive);
      expect(s.bannerError, isNull);
      expect(repo.calls, ['create', 'publish']);
    });

    test('a hard RPC error on create returns to form with mapped copy',
        () async {
      final repo = FakeOrgRepo()
        ..createError = const ZukaRpcException(
            userMessage: "That's not something you can do right now.",
            rawCode: '23514');
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());

      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.form);
      expect(s.bannerError, "That's not something you can do right now.");
      expect(s.isOfflineError, isFalse);
    });

    test('a surviving offline create shows the network banner; controller does '
        'not loop', () async {
      // The repo owns the bounded auto-retry (S048). At the controller boundary
      // a surviving network error lands back on the form with the network banner,
      // and the controller fires the repo call once (no retry loop of its own).
      final repo = FakeOrgRepo()
        ..createError = const ZukaRpcException(
            userMessage: 'net', isNetwork: true);
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());

      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.form);
      expect(s.isOfflineError, isTrue);
      expect(s.bannerError, contains('couldn’t confirm that saved'));
      expect(repo.createCount, 1, reason: 'controller does not loop the repo call');
    });

    test('the gathering client_key is stable across a retry and re-minted on '
        'reset (A1)', () async {
      // A network failure keeps the form; re-submitting reuses the SAME
      // client_key (a converged replay lands on the same gathering). reset()
      // starts a genuinely new gathering → a NEW key.
      final repo = FakeOrgRepo()
        ..createError = const ZukaRpcException(
            userMessage: 'net', isNetwork: true);
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft()); // fails, stays on form
      await ctrl.createGathering(_validDraft()); // retry, same form-fill
      expect(repo.createKeys.length, 2);
      expect(repo.createKeys[0], repo.createKeys[1],
          reason: 'a retry of the same form reuses the client_key');
      expect(repo.createKeys[0], hasLength(36), reason: 'a real v4 UUID');

      ctrl.reset();
      repo.createError = null;
      await ctrl.createGathering(_validDraft());
      expect(repo.createKeys.last, isNot(repo.createKeys[0]),
          reason: 'reset re-mints — a new gathering, not a converge target');
    });

    // ── RS048-F1: retry-only after an ambiguous failure ──────────────────────
    // The server converges on the client_key ALONE and ignores the replay's
    // payload. So once a network failure may have landed the write, the payload
    // must be frozen — otherwise an edited resubmit converges onto the OLD row
    // while the UI reports the NEW values, permanently (no edit RPC exists).

    test('an ambiguous (network) create goes retry-only; a hard rejection does '
        'NOT (it did not land, so it stays editable)', () async {
      final repo = FakeOrgRepo()
        ..createError = const ZukaRpcException(userMessage: 'net', isNetwork: true);
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());
      expect(c.read(goLiveControllerProvider).retryOnly, isTrue,
          reason: 'the write may have landed — freeze the payload');

      // A hard rejection is the opposite case: definitively did not land.
      ctrl.reset();
      repo.createError = const ZukaRpcException(
          userMessage: 'nope', rawCode: '23514');
      await ctrl.createGathering(_validDraft());
      expect(c.read(goLiveControllerProvider).retryOnly, isFalse,
          reason: '23514 did not land — nothing to diverge from, stay editable');
    });

    test('retry-only REPLAYS the payload that was sent, ignoring an edited '
        'draft — and Ready reports the sent values, not the edited ones',
        () async {
      final repo = FakeOrgRepo()
        ..createError = const ZukaRpcException(userMessage: 'net', isNetwork: true);
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft()); // may have landed at 20:00
      expect(c.read(goLiveControllerProvider).retryOnly, isTrue);

      // The organiser edits the form and re-taps. The UI locks the fields, but
      // the controller must hold the line on its own: this is the exact input
      // that produced the F1 divergence.
      repo.createError = null;
      final edited = _validDraft()
        ..title = 'Sipi trip (edited)'
        ..startsAt = DateTime(2026, 7, 8, 21);
      await ctrl.createGathering(edited);

      expect(repo.createKeys[1], repo.createKeys[0],
          reason: 'same key — the replay must converge, not double-create');
      expect(repo.createTitles[1], 'Nyege Warmup',
          reason: 'the edit must NOT reach the wire: the server would ignore it '
              'and return the original row anyway');
      expect(repo.createStarts[1], DateTime(2026, 7, 8, 20),
          reason: 'replay the 20:00 that was sent, never the edited 21:00');

      final s = c.read(goLiveControllerProvider);
      expect(s.phase, GoLivePhase.ready);
      expect(s.title, 'Nyege Warmup',
          reason: 'Ready must show what is in the DB, not the local edit — '
              'showing 21:00 over a 20:00 row is the whole F1 defect');
      expect(s.retryOnly, isFalse, reason: 'converged: the ambiguity is resolved');
    });

    test('reset() clears retry-only and re-mints — a new gathering is not a '
        'converge target', () async {
      final repo = FakeOrgRepo()
        ..createError = const ZukaRpcException(userMessage: 'net', isNetwork: true);
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      await ctrl.createGathering(_validDraft());
      expect(c.read(goLiveControllerProvider).retryOnly, isTrue);

      ctrl.reset();
      expect(c.read(goLiveControllerProvider).retryOnly, isFalse);

      repo.createError = null;
      final fresh = _validDraft()..title = 'A genuinely different gathering';
      await ctrl.createGathering(fresh);
      expect(repo.createTitles.last, 'A genuinely different gathering',
          reason: 'after reset the draft is authoritative again');
      expect(repo.createKeys.last, isNot(repo.createKeys[0]));
    });

    test('disable-on-submit: a second create while one is in flight is a no-op',
        () async {
      final repo = FakeOrgRepo()..createGate = Completer<void>();
      final c = await _container(repo);
      final ctrl = c.read(goLiveControllerProvider.notifier);

      final first = ctrl.createGathering(_validDraft()); // hangs on the gate
      await Future<void>.delayed(Duration.zero);
      expect(c.read(goLiveControllerProvider).phase, GoLivePhase.submitting);

      await ctrl.createGathering(_validDraft()); // should early-return
      expect(repo.createCount, 1, reason: 'no double-create');

      repo.createGate!.complete();
      await first;
      expect(c.read(goLiveControllerProvider).phase, GoLivePhase.ready);
    });
  });

  group('Go-Live widgets (states)', () {
    testWidgets('LiveConfirmation renders the coral moment and fires [See it '
        'live]', (tester) async {
      var tapped = false;
      await tester.pumpWidget(MaterialApp(
        home: LiveConfirmation(
          title: 'Nyege Warmup',
          onSeeItLive: () => tapped = true,
        ),
      ));
      expect(find.text('You’re live.'), findsOneWidget);
      await tester.tap(find.text('See it live'));
      expect(tapped, isTrue);
    });

    testWidgets('create form blocks submit and shows field errors when empty',
        (tester) async {
      final repo = FakeOrgRepo();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(FakeAuth()),
          organiserRepositoryProvider.overrideWithValue(repo),
        ],
        child: const MaterialApp(home: GoLiveScreen()),
      ));
      await tester.pump(); // let the initState reset microtask settle

      await tester.tap(find.text('Create gathering'));
      await tester.pump();

      // The title error is on-screen; the type error is below the ListView fold
      // (lazily built), so asserting the top error + the no-RPC guarantee is the
      // robust check that submit was blocked.
      expect(find.text('Give it a name.'), findsOneWidget);
      expect(repo.createCount, 0, reason: 'invalid form fires no RPC');
    });

    testWidgets('sign-in surfaces a mapped auth error in the banner',
        (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            FakeAuth(failure: const AuthFailure(
                'That email and password don’t match.')),
          ),
        ],
        child: const MaterialApp(home: SignInScreen()),
      ));

      await tester.enterText(
          find.byType(TextField).first, 'organiser.dev@zuka.local');
      await tester.enterText(find.byType(TextField).last, 'wrong');
      await tester.tap(find.text('Sign in'));
      await tester.pump();
      await tester.pump();

      expect(find.text('That email and password don’t match.'),
          findsOneWidget);
    });
  });
}
