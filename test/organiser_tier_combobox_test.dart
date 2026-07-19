import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';
import 'package:zuka/features/organiser/widgets/tier_editor.dart';

/// F016 §5E — the tier-name combobox seeded by `my_tier_name_suggestions()`
/// (S058). Two layers of teeth:
///   * the repository maps the RPC's `TABLE(tier_name)` rows to `List<String>`
///     and treats an empty history as the honest zero state, NOT an exception;
///   * the tier row offers the organiser's past names as tap-to-fill suggestions
///     WITHOUT ever disabling free-typing, a zero-history organiser sees the
///     plain field, and a suggestions-fetch failure degrades silently to that
///     same plain field (never a banner, never a blocked field).
final _dummy = SupabaseClient('http://localhost', 'k');

// ── repository-boundary teeth (pure Dart, no widgets) ───────────────────────

/// A stub RPC client returning a canned payload for `my_tier_name_suggestions`
/// (same idiom as organiser_idempotency_repo_test's _StubRpc).
class _SuggestRpc extends ZukaRpcClient {
  _SuggestRpc(this.result) : super(_dummy);
  final Object result;

  @override
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async =>
      result;
}

// ── widget teeth: a fake repo that drives the flow to the tier step ──────────

class _FakeAuth extends AuthRepository {
  _FakeAuth() : super(_dummy);
  @override
  Future<String?> resolveCurrentPersonId() async => 'person-1';
}

class _FakeTierRepo extends OrganiserRepository {
  _FakeTierRepo({this.suggestions = const [], this.suggestError})
      : super(ZukaRpcClient(_dummy), _dummy);

  final List<String> suggestions;
  final ZukaRpcException? suggestError;
  int _idSeq = 0;

  @override
  Future<List<String>> fetchTierNameSuggestions() async {
    if (suggestError != null) throw suggestError!;
    return suggestions;
  }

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
  }) async =>
      'tier-${_idSeq++}';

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

/// Pump the TierEditor at the tier step (one empty editable row present), backed
/// by [repo] so the real `tierNameSuggestionsProvider` resolves against it.
Future<(ProviderContainer, GoLiveController)> _pumpTierStep(
    WidgetTester tester, _FakeTierRepo repo) async {
  final c = ProviderContainer(overrides: [
    authRepositoryProvider.overrideWithValue(_FakeAuth()),
    organiserRepositoryProvider.overrideWithValue(repo),
  ]);
  addTearDown(c.dispose);
  await c.read(organiserSessionProvider.future);
  final ctrl = c.read(goLiveControllerProvider.notifier);
  await ctrl.createGathering(_validDraft());
  ctrl.addTierRow();
  await tester.pumpWidget(UncontrolledProviderScope(
    container: c,
    child: const MaterialApp(home: Scaffold(body: TierEditor())),
  ));
  await tester.pumpAndSettle();
  return (c, ctrl);
}

Finder _nameField() => find.byType(TextField).first;
String? _rowName(ProviderContainer c) =>
    c.read(goLiveControllerProvider).tiers.single.name;

void main() {
  group('OrganiserRepository.fetchTierNameSuggestions', () {
    test('maps TABLE(tier_name) rows to a List<String>, order preserved',
        () async {
      final repo = OrganiserRepository(
        _SuggestRpc(const [
          {'tier_name': 'VIP'},
          {'tier_name': 'Early bird'},
          {'tier_name': 'General entry'},
        ]),
        _dummy,
      );
      expect(await repo.fetchTierNameSuggestions(),
          ['VIP', 'Early bird', 'General entry']);
    });

    test('empty history is the honest zero state (empty list, no throw)',
        () async {
      final repo = OrganiserRepository(_SuggestRpc(const []), _dummy);
      expect(await repo.fetchTierNameSuggestions(), isEmpty);
    });

    test('a network failure surfaces upward (the provider swallows it, not the '
        'repo)', () async {
      final repo = OrganiserRepository(_ThrowingRpc(), _dummy);
      expect(repo.fetchTierNameSuggestions(),
          throwsA(isA<ZukaRpcException>()));
    });
  });

  group('§5E tier-name combobox (widget)', () {
    testWidgets('has-history: a matching past name is offered and taps to fill',
        (tester) async {
      final repo = _FakeTierRepo(suggestions: const ['VIP', 'Early bird']);
      final (c, _) = await _pumpTierStep(tester, repo);

      // Typing surfaces only the matching suggestion (case-insensitive).
      await tester.enterText(_nameField(), 'vi');
      await tester.pumpAndSettle();
      expect(find.text('VIP'), findsOneWidget);
      expect(find.text('Early bird'), findsNothing);

      // Tapping it fills the field AND pushes into the tier model.
      await tester.tap(find.text('VIP'));
      await tester.pumpAndSettle();
      expect(_rowName(c), 'VIP');
    });

    testWidgets('free-typing an UNLISTED name is always accepted (never a '
        'constraint)', (tester) async {
      final repo = _FakeTierRepo(suggestions: const ['VIP', 'Early bird']);
      final (c, _) = await _pumpTierStep(tester, repo);

      await tester.enterText(_nameField(), 'Rooftop sundowner');
      await tester.pumpAndSettle();
      expect(_rowName(c), 'Rooftop sundowner',
          reason: 'the suggestions never limit what create_tier will accept');
    });

    testWidgets('zero-history: plain field, no suggestion overlay', (tester) async {
      final repo = _FakeTierRepo(suggestions: const []);
      final (c, _) = await _pumpTierStep(tester, repo);

      // Type a prefix that WOULD match a real suggestion — with no history there
      // is nothing to offer, so no overlay item is ever built. (We assert on the
      // suggestion string, not the typed text, since a field's EditableText also
      // matches find.text.)
      await tester.enterText(_nameField(), 'vi');
      await tester.pumpAndSettle();
      expect(find.text('VIP'), findsNothing,
          reason: 'no dropdown affordance for a zero-history organiser');
      expect(_rowName(c), 'vi', reason: 'the plain field still types');
    });

    testWidgets('a suggestions-fetch failure degrades silently to the plain '
        'typable field', (tester) async {
      final repo = _FakeTierRepo(
        suggestError: const ZukaRpcException(userMessage: 'net', isNetwork: true),
      );
      final (c, _) = await _pumpTierStep(tester, repo);

      // No error banner, and the field still accepts input.
      expect(find.textContaining('couldn’t'), findsNothing);
      await tester.enterText(_nameField(), 'VIP');
      await tester.pumpAndSettle();
      expect(_rowName(c), 'VIP');
    });
  });
}

/// A stub whose only job is to fail the suggestions read like the network would.
class _ThrowingRpc extends ZukaRpcClient {
  _ThrowingRpc() : super(_dummy);
  @override
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async =>
      throw const ZukaRpcException(userMessage: 'net', isNetwork: true);
}
