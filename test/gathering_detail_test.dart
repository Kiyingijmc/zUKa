// F007 — attendee gathering-detail screen. Drives the REAL screen + provider
// over each state the `gathering_detail` contract can hand back (loaded ·
// not-found · error · ENDED/CANCELLED), plus the three mutation-teeth the DoD
// requires (Free · NULL-remaining · empty→not-found), the DTO parse, and the
// feed-tap → /g/:id wiring through the real router. No Supabase, no network.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/rpc/rpc_providers.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/gathering_detail.dart';
import 'package:zuka/features/discovery/gathering_detail_screen.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/discovery/widgets/feed_time.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/templates/template_fill.dart';
import 'package:zuka/features/templates/template_renderer.dart';
import 'package:zuka/features/templates/template_spec.dart';

const _id = 'ZKA_GATH_1'; // fixed test gathering id

/// A dummy client for the poster-hero test: `posterPublicUrl` is a pure URL
/// builder (no network), so no `Supabase.instance` init is needed — the same
/// pattern poster_repo_test uses to exercise the serve-URL convention.
///
/// `autoRefreshToken: false` is REQUIRED, not cosmetic: constructing a
/// SupabaseClient otherwise starts GoTrue's periodic token-refresh Timer, which
/// stays pending past widget disposal and trips the test framework's
/// `!timersPending` assertion ("A Timer is still pending…"). The pure URL build
/// needs no auth, so the refresher is pure leak here.
final _dummySupabase = SupabaseClient(
  'http://localhost',
  'k',
  authOptions: const AuthClientOptions(autoRefreshToken: false),
);

/// A minimal well-formed poster spec for the template-hero tests.
TemplateSpec _posterSpec() => TemplateSpec.fromJson(const {
      'layout': 'poster.4x5',
      'palette': 'midnight',
      'slots': [
        {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title'},
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
      ],
      'brandLaw': {'noCoralOnPosters': true},
    });

GatheringDetail _detail({
  String status = 'PUBLISHED',
  bool isLive = false,
  String? description = 'Two rooms, one late night. Doors at eight.',
  String? venueName = 'Guvnor Kampala',
  String? venueAddress = 'Kampala Road',
  String medium = 'physical',
  List<String> types = const ['concert'],
  String? posterObjectPath,
  String? templateName,
  TemplateSpec? templateSpec,
  TemplateFill? templateFill,
  List<DetailTier>? tiers,
}) =>
    GatheringDetail(
      id: _id,
      title: 'Nyege Warmup Set',
      types: types,
      medium: medium,
      status: status,
      isLive: isLive,
      description: description,
      venueName: venueName,
      venueAddress: venueAddress,
      startsAt: DateTime(2026, 7, 16, 20, 0),
      endsAt: DateTime(2026, 7, 16, 23, 30),
      posterObjectPath: posterObjectPath,
      posterTemplateName: templateName,
      posterTemplateSpec: templateSpec,
      posterFill: templateFill,
      tiers: tiers ??
          const [
            DetailTier(id: 't1', name: 'Free entry', priceUgx: 0, isSoldOut: false),
            DetailTier(id: 't2', name: 'VIP', priceUgx: 50000, isSoldOut: false, remaining: 3),
          ],
    );

/// Pumps the real screen with the family provider overridden to [create].
Future<void> _pumpScreen(
  WidgetTester tester,
  FutureOr<GatheringDetail?> Function(Ref ref) create, {
  List<Override> extraOverrides = const [],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        gatheringDetailProvider(_id).overrideWith(create),
        ...extraOverrides,
      ],
      child: MaterialApp(
        theme: ZukaTheme.dark,
        home: const GatheringDetailScreen(gatheringId: _id),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {

  group('gathering-detail screen states', () {
    testWidgets('loaded → title · venue · when · description · tiers', (t) async {
      await _pumpScreen(t, (ref) async => _detail());
      expect(find.text('Nyege Warmup Set'), findsOneWidget);
      expect(find.text('Guvnor Kampala'), findsOneWidget);
      expect(find.text('Kampala Road'), findsOneWidget);
      expect(find.textContaining('Two rooms'), findsOneWidget);
      expect(find.text('Tickets'), findsOneWidget);
      expect(find.text('VIP'), findsOneWidget);
    });

    // S060/F018 — a gathering now carries 1..6 types. The kind line must join
    // them all; mutate _kindLine back to `d.types.first` and this turns red.
    testWidgets('multiple types render joined, in order', (t) async {
      await _pumpScreen(t, (ref) async => _detail(types: ['music', 'comedy']));
      expect(find.text('Music, Comedy  ·  In person'), findsOneWidget);
    });

    testWidgets('a single type still renders exactly as before', (t) async {
      await _pumpScreen(t, (ref) async => _detail(types: ['music']));
      expect(find.text('Music  ·  In person'), findsOneWidget);
    });

    testWidgets('no types ⇒ medium alone, never a dangling separator',
        (t) async {
      await _pumpScreen(t, (ref) async => _detail(types: const []));
      expect(find.text('In person'), findsOneWidget);
    });

    // MUTATION-TOOTH #1 — a 0-price tier renders "Free", never "UGX 0".
    // Mutate PriceText / the tier row to print "UGX 0" and this turns red.
    testWidgets('MUTATION Free: a 0-price tier shows "Free", never "UGX 0"',
        (t) async {
      await _pumpScreen(t, (ref) async => _detail());
      expect(find.text('Free'), findsOneWidget);
      expect(find.textContaining('UGX 0'), findsNothing);
    });

    // MUTATION-TOOTH #2 — "N left" appears ONLY for a non-null 1..10 remaining;
    // a NULL remaining shows no number. Mutate the row to render a count from a
    // NULL remaining and the negative assertion turns red.
    testWidgets('MUTATION remaining: 1..10 shows "N left"; NULL shows none',
        (t) async {
      await _pumpScreen(
        t,
        (ref) async => _detail(tiers: const [
          DetailTier(id: 'a', name: 'Bulk', priceUgx: 10000, isSoldOut: false),
          DetailTier(id: 'b', name: 'Last few', priceUgx: 20000, isSoldOut: false, remaining: 3),
        ]),
      );
      expect(find.text('3 left'), findsOneWidget); // the real 1..10 count
      // The NULL-remaining tier ('Bulk') contributes NO "left" text. Only the
      // one true count exists → exactly one "left" anywhere on the screen.
      expect(find.textContaining('left'), findsOneWidget);
    });

    // MUTATION-TOOTH #3 — a zero-row result renders the not-found state, never a
    // crash or an endless spinner. Mutate the screen to spin/throw on null and
    // this turns red.
    testWidgets('MUTATION empty: null detail → not-found, no spinner', (t) async {
      await _pumpScreen(t, (ref) async => null);
      expect(find.textContaining("isn't available"), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('loading → skeleton, never a bare spinner', (t) async {
      final never = Completer<GatheringDetail?>();
      await _pumpScreen(t, (ref) => never.future);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Nyege Warmup Set'), findsNothing);
    });

    testWidgets('offline/timeout → calm message + Retry (no auto-retry)',
        (t) async {
      await _pumpScreen(
        t,
        (ref) => Future.error(
          const ZukaRpcException(
            userMessage: 'The network is slow right now — try again in a moment.',
            isNetwork: true,
          ),
        ),
      );
      expect(find.textContaining('network is slow'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('ENDED → honest banner, no LIVE pill', (t) async {
      await _pumpScreen(t, (ref) async => _detail(status: 'ENDED'));
      expect(find.textContaining('has ended'), findsOneWidget);
      expect(find.text('LIVE'), findsNothing);
    });

    testWidgets('CANCELLED → honest banner', (t) async {
      await _pumpScreen(t, (ref) async => _detail(status: 'CANCELLED'));
      expect(find.textContaining('was cancelled'), findsOneWidget);
    });

    testWidgets('LIVE row → LIVE pill', (t) async {
      await _pumpScreen(
        t,
        (ref) async => _detail(status: 'LIVE', isLive: true),
      );
      expect(find.text('LIVE'), findsOneWidget);
    });

    testWidgets('sold-out tier → "Sold out", no price, no "N left"', (t) async {
      await _pumpScreen(
        t,
        (ref) async => _detail(tiers: const [
          DetailTier(id: 's', name: 'Gone', priceUgx: 30000, isSoldOut: true, remaining: 2),
        ]),
      );
      // F008: the sole tier is sold out, so BOTH the tier row and the sticky
      // claim footer's disabled primary read "Sold out" — two, not one.
      expect(find.text('Sold out'), findsNWidgets(2));
      expect(find.textContaining('UGX 30,000'), findsNothing);
      expect(find.textContaining('left'), findsNothing); // sold out suppresses it
    });

    testWidgets('digital gathering → "Online", no venue box', (t) async {
      await _pumpScreen(
        t,
        (ref) async =>
            _detail(medium: 'digital', venueName: null, venueAddress: null),
      );
      expect(find.text('Online'), findsWidgets);
    });

    testWidgets('blank/absent description → no empty box', (t) async {
      await _pumpScreen(t, (ref) async => _detail(description: '   '));
      // The description paragraph is simply absent; the tiers block still shows.
      expect(find.text('Tickets'), findsOneWidget);
    });

    testWidgets('no tiers → honest "tickets aren\'t listed yet" line', (t) async {
      await _pumpScreen(t, (ref) async => _detail(tiers: const []));
      expect(find.textContaining("aren't listed yet"), findsOneWidget);
    });

    // RF024-F1 — the read side of the poster loop. A gathering WITH a poster
    // renders the attendee-facing hero (an Image, served via the public-URL
    // convention). Remove the `if (detail.hasPoster)` hero from _DetailView and
    // this turns red — proving the loop the write side (F024) opened is closed.
    testWidgets('poster present → Detail hero renders', (t) async {
      await _pumpScreen(
        t,
        (ref) async => _detail(posterObjectPath: 'ZKA_GATH_1/abc.webp'),
        extraOverrides: [
          supabaseClientProvider.overrideWithValue(_dummySupabase),
        ],
      );
      expect(find.byType(Image), findsOneWidget);
    });

    // The NULL-poster contract: no reference ⇒ NO hero (the neutral header
    // stands), never a broken image. This is the default _detail (poster null).
    testWidgets('no poster → no hero (never a broken image)', (t) async {
      await _pumpScreen(t, (ref) async => _detail());
      expect(find.byType(Image), findsNothing);
    });

    // ADR-037 T1 — hero priority: a chosen template WINS over the photo. The
    // template renders on-device (a TemplateRenderer), not the raw Image hero.
    testWidgets('template chosen → TemplateRenderer hero (wins over photo)',
        (t) async {
      await _pumpScreen(
        t,
        (ref) async => _detail(
          templateName: 'midnight',
          templateSpec: _posterSpec(),
          posterObjectPath: 'ZKA_GATH_1/abc.webp',
        ),
        extraOverrides: [supabaseClientProvider.overrideWithValue(_dummySupabase)],
      );
      expect(find.byType(TemplateRenderer), findsOneWidget);
    });

    // Regression: a template chosen but NO photo still renders the template hero
    // (every ZUKA style is complete without a photo — Africa-first).
    testWidgets('template chosen, no photo → TemplateRenderer still renders',
        (t) async {
      await _pumpScreen(
        t,
        (ref) async => _detail(templateName: 'midnight', templateSpec: _posterSpec()),
      );
      expect(find.byType(TemplateRenderer), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    // Regression (fallback b): no template but a photo ⇒ the S057 photo hero,
    // unchanged. Removing the `else if (detail.hasPoster)` branch turns this red.
    testWidgets('no template, photo present → the S057 photo hero (no template render)',
        (t) async {
      await _pumpScreen(
        t,
        (ref) async => _detail(posterObjectPath: 'ZKA_GATH_1/abc.webp'),
        extraOverrides: [supabaseClientProvider.overrideWithValue(_dummySupabase)],
      );
      expect(find.byType(TemplateRenderer), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });

    // ADR-037 T1 — defensive parse: a chosen template whose spec declares the
    // forbidden `credential` painter must NOT reach the attendee screen. It
    // parses to NULL upstream, so hasTemplate is false and the photo hero shows —
    // never a crash, never a template that could imply scannable admission.
    testWidgets('malformed template spec (credential painter) → degrades to photo hero',
        (t) async {
      final row = {
        'gathering_id': _id,
        'title': 'Nyege Warmup Set',
        'gathering_types': const ['concert'],
        'gathering_medium': 'physical',
        'status': 'PUBLISHED',
        'is_live': false,
        'starts_at': '2026-07-16T20:00:00Z',
        'poster_object_path': 'ZKA_GATH_1/abc.webp',
        'poster_template_name': 'poisoned',
        'poster_template_spec': {
          'layout': 'poster.4x5',
          'slots': [
            {'id': 'qr', 'kind': 'qr', 'editable': false, 'painter': 'credential'},
          ],
        },
        'tiers': const [],
      };
      final parsed = GatheringDetail.fromRow(row);
      expect(parsed.hasTemplate, isFalse, reason: 'a credential-painter spec must not load');

      await _pumpScreen(
        t,
        (ref) async => parsed,
        extraOverrides: [supabaseClientProvider.overrideWithValue(_dummySupabase)],
      );
      expect(find.byType(TemplateRenderer), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });

    // Proof #2 — zero-login. The screen is pumped with a plain ProviderScope
    // (no session/auth override at all) and renders fully. If it read auth, this
    // would throw or hang.
    testWidgets('zero-login: renders fully with NO auth in the graph', (t) async {
      await _pumpScreen(t, (ref) async => _detail());
      expect(find.text('Nyege Warmup Set'), findsOneWidget);
      expect(find.text('VIP'), findsOneWidget);
    });
  });

  group('GatheringDetail DTO parse (RPC row shape)', () {
    Map<String, dynamic> row() => {
          'gathering_id': _id,
          'title': 'Nyege',
          'description': '   ', // blank → hasDescription false
          'gathering_types': ['concert', 'comedy'],
          'gathering_medium': 'physical',
          'starts_at': '2026-07-16T20:00:00+03:00',
          'ends_at': '2026-07-16T23:30:00+03:00',
          'status': 'PUBLISHED',
          'is_live': false,
          'venue_id': 'v1',
          'venue_name': 'Guvnor',
          'venue_address': 'Kampala Rd',
          'venue_lat': 0.31,
          'venue_lng': 32.58,
          'tiers': <Map<String, dynamic>>[
            {'tier_id': 't1', 'tier_name': 'Free', 'price_ugx': 0, 'is_sold_out': false, 'remaining': null},
            {'tier_id': 't2', 'tier_name': 'VIP', 'price_ugx': 50000, 'is_sold_out': false, 'remaining': 3},
            {'tier_id': 't3', 'tier_name': 'Early', 'price_ugx': 20000, 'is_sold_out': true, 'remaining': null},
          ],
        };

    test('DetailTier parses tier_class + seats_per_unit (T2); defaults when absent', () {
      final withClass = DetailTier.fromJson(const {
        'tier_id': 't', 'tier_name': 'Table of 8', 'price_ugx': 800000,
        'is_sold_out': false, 'tier_class': 'table', 'seats_per_unit': 8,
      });
      expect(withClass.tierClass, 'table');
      expect(withClass.seatsPerUnit, 8);
      // a pre-T2 row (no keys) → null class, seats default 1
      final legacy = DetailTier.fromJson(const {
        'tier_id': 't', 'tier_name': 'GA', 'price_ugx': 25000, 'is_sold_out': false,
      });
      expect(legacy.tierClass, isNull);
      expect(legacy.seatsPerUnit, 1);
    });

    test('fromRow maps fields + tiers; blank description ⇒ hasDescription false',
        () {
      final d = GatheringDetail.fromRow(row());
      expect(d.id, _id);
      expect(d.hasDescription, isFalse); // whitespace-only
      expect(d.tiers, hasLength(3));
      expect(d.tiers[0].priceUgx, 0);
      expect(d.tiers[0].remaining, isNull);
      expect(d.tiers[1].remaining, 3);
      expect(d.tiers[2].isSoldOut, isTrue);
      expect(d.isEnded, isFalse);
    });

    // S060/F018 — the RPC returns `gathering_types` (TEXT[]); the scalar
    // `gathering_type` column is gone, so reading it would yield '' forever.
    test('fromRow reads the gathering_types ARRAY, in order', () {
      final d = GatheringDetail.fromRow(row());
      expect(d.types, ['concert', 'comedy']);
    });

    test('fromRow tolerates a missing/empty types array (renders nothing)', () {
      expect(GatheringDetail.fromRow({...row(), 'gathering_types': null}).types,
          isEmpty);
      expect(GatheringDetail.fromRow({...row(), 'gathering_types': <String>[]})
          .types, isEmpty);
    });

    test('fromRows([]) ⇒ null (DRAFT/stale id not-found)', () {
      expect(GatheringDetail.fromRows(const []), isNull);
    });

    // RF024-F1 — the model MUST read `poster_object_path`. Before the fix this
    // field was silently dropped at the DTO boundary, so an uploaded poster could
    // never render. Delete the `posterObjectPath:` line in fromRow and this reds.
    test('fromRow reads poster_object_path ⇒ posterObjectPath + hasPoster', () {
      final d = GatheringDetail.fromRow({...row(), 'poster_object_path': 'g1/x.webp'});
      expect(d.posterObjectPath, 'g1/x.webp');
      expect(d.hasPoster, isTrue);
    });

    test('fromRow: NULL/absent/blank poster_object_path ⇒ hasPoster false', () {
      // row() carries no poster key → absent.
      expect(GatheringDetail.fromRow(row()).hasPoster, isFalse);
      expect(
        GatheringDetail.fromRow({...row(), 'poster_object_path': null}).hasPoster,
        isFalse,
      );
      expect(
        GatheringDetail.fromRow({...row(), 'poster_object_path': '   '}).hasPoster,
        isFalse,
      );
    });

    test('ENDED/CLOSED ⇒ isEnded; CANCELLED ⇒ isCancelled', () {
      expect(GatheringDetail.fromRow({...row(), 'status': 'ENDED'}).isEnded, isTrue);
      expect(GatheringDetail.fromRow({...row(), 'status': 'CLOSED'}).isEnded, isTrue);
      expect(
        GatheringDetail.fromRow({...row(), 'status': 'CANCELLED'}).isCancelled,
        isTrue,
      );
    });
  });

  group('gatheringWhenLabel', () {
    test('same-day range → single date, two clocks', () {
      final s = gatheringWhenLabel(
        DateTime(2026, 7, 16, 20, 0),
        DateTime(2026, 7, 16, 23, 30),
      );
      expect(s, 'Jul 16, 8:00 PM – 11:30 PM');
    });

    test('crosses midnight → both dates', () {
      final s = gatheringWhenLabel(
        DateTime(2026, 7, 16, 22, 0),
        DateTime(2026, 7, 17, 3, 0),
      );
      expect(s, 'Jul 16, 10:00 PM – Jul 17, 3:00 AM');
    });

    test('no end → start only; no start → empty', () {
      expect(gatheringWhenLabel(DateTime(2026, 7, 16, 20, 0), null),
          'Jul 16, 8:00 PM');
      expect(gatheringWhenLabel(null, null), '');
    });
  });

  group('feed tap → /g/:id (real router)', () {
    testWidgets('tapping a gathering card opens its detail', (tester) async {
      final feed = CityPulseSnapshot(
        bands: [
          Band(
            id: 'nearby',
            title: 'Nearby',
            layout: BandLayout.stack,
            items: const [
              FeedItem(
                id: _id,
                kind: FeedItemKind.gathering,
                provenance: FeedProvenance.organiserVerified,
                state: GatheringState.scheduled,
                title: 'Nyege Warmup Set',
                venueName: 'Guvnor Kampala',
              ),
            ],
          ),
        ],
        liveCount: 0,
        totalCount: 1,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cityPulseControllerProvider.overrideWith(() => _FakeFeed(feed)),
            organiserSessionProvider.overrideWith(() => _FakeSession(null)),
            gatheringDetailProvider(_id).overrideWith((ref) async => _detail()),
          ],
          child: MaterialApp.router(
            theme: ZukaTheme.dark,
            routerConfig: buildRouter(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // The card is on the feed. Tapping it pushes /g/:id → the detail renders.
      // Assert on content unique to the detail (the description and the VIP tier
      // name) — NOT 'Tickets', which is also the shell's bottom-tab label still
      // in the tree beneath the pushed route. Energy is 0 (no live items), so
      // nothing animates forever → pumpAndSettle is safe (cf. app_shell_test).
      await tester.tap(find.text('Nyege Warmup Set').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Two rooms'), findsOneWidget);
      expect(find.text('VIP'), findsOneWidget);
    });
  });
}

class _FakeFeed extends CityPulseController {
  _FakeFeed(this._snap);
  final CityPulseSnapshot _snap;
  @override
  Future<CityPulseSnapshot> build() async => _snap;
}

class _FakeSession extends OrganiserSession {
  _FakeSession(this._personId);
  final String? _personId;
  @override
  Future<String?> build() async => _personId;
}
