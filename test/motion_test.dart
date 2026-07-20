// Motion-as-Information (tokens doc §5) — the first-slice teeth. Proves:
// (1) the reduce-motion gate actually collapses durations (mutation tooth:
// flip the guard in ZukaMotion.d and these fail), (2) route pushes animate
// but NEVER gate input — the destination is present and tappable from the
// first frame, (3) under reduce-motion a push lands with no animation
// scheduled at all, and (4) the LiveConfirmation bloom runs once, settles,
// and renders its static end state under reduce-motion. Same fake-provider
// harness as app_shell_test — no Supabase, no network.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/app/router.dart';
import 'package:zuka/core/motion.dart';
import 'package:zuka/core/theme/zuka_theme.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/discovery/models.dart';
import 'package:zuka/features/organiser/go_live_screen.dart';
import 'package:zuka/features/organiser/organiser_providers.dart';
import 'package:zuka/features/organiser/widgets/live_confirmation.dart';

CityPulseSnapshot _feed() => CityPulseSnapshot(
      bands: [
        Band(
          id: 'nearby',
          title: 'Nearby',
          layout: BandLayout.stack,
          items: [
            FeedItem(
              id: 'g1',
              kind: FeedItemKind.gathering,
              provenance: FeedProvenance.organiserVerified,
              state: GatheringState.scheduled,
              title: 'Nearby 0',
              venueName: 'Venue 0',
            ),
          ],
        ),
      ],
      liveCount: 0,
      totalCount: 1,
    );

class _FakeController extends CityPulseController {
  _FakeController(this._snap);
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

Widget _app() {
  return ProviderScope(
    overrides: [
      cityPulseControllerProvider.overrideWith(() => _FakeController(_feed())),
      organiserSessionProvider.overrideWith(() => _FakeSession(null)),
    ],
    child: MaterialApp.router(
      theme: ZukaTheme.dark,
      routerConfig: buildRouter(),
    ),
  );
}

void main() {
  tearDown(() => zukaReduceMotion = false);

  group('ZukaMotion.d — the reduce-motion gate', () {
    test('returns the token when motion is on', () {
      zukaReduceMotion = false;
      expect(ZukaMotion.d(ZukaMotion.route), ZukaMotion.route);
      expect(ZukaMotion.d(ZukaMotion.bloom), ZukaMotion.bloom);
      expect(ZukaMotion.d(ZukaMotion.settle), ZukaMotion.settle);
    });

    test('collapses every token to zero under reduce-motion', () {
      zukaReduceMotion = true;
      expect(ZukaMotion.d(ZukaMotion.route), Duration.zero);
      expect(ZukaMotion.d(ZukaMotion.standard), Duration.zero);
      expect(ZukaMotion.d(ZukaMotion.bloom), Duration.zero);
      expect(ZukaMotion.d(ZukaMotion.settle), Duration.zero);
    });
  });

  group('route transitions', () {
    testWidgets('push /host animates — and the mode is present from the first '
        'frame (motion never gates input)', (tester) async {
      await tester.pumpWidget(_app());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Hosting?'));
      await tester.pump(); // router delegate rebuilds
      await tester.pump(); // transition's first frame
      // Destination mounted as soon as the transition starts — a tap
      // mid-transition has a target.
      expect(find.byType(HostScreen), findsOneWidget);
      // And a real animation is actually running (mutation tooth: hardcoding
      // Duration.zero in zukaModalSlidePage fails this).
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      await tester.pumpAndSettle();
      expect(find.byType(HostScreen), findsOneWidget);
    });

    testWidgets('under reduce-motion the same push lands with no animation '
        'scheduled', (tester) async {
      zukaReduceMotion = true;
      await tester.pumpWidget(_app());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Hosting?'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(HostScreen), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    });
  });

  group('LiveConfirmation bloom (T2)', () {
    Widget confirmation(VoidCallback onSeeItLive) => MaterialApp(
          theme: ZukaTheme.dark,
          home: LiveConfirmation(title: 'Test Night', onSeeItLive: onSeeItLive),
        );

    testWidgets('blooms once, settles, and the CTA works from the first frame',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(confirmation(() => tapped = true));

      // One-shot animation is running…
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.binding.transientCallbackCount, greaterThan(0));

      // …but the action never waits for it (60s-proof rule).
      await tester.tap(find.text('See it live'));
      expect(tapped, isTrue);

      await tester.pumpAndSettle();
      expect(find.text('You’re live.'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    });

    testWidgets('renders the static end state under reduce-motion',
        (tester) async {
      zukaReduceMotion = true;
      await tester.pumpWidget(confirmation(() {}));
      await tester.pump();

      expect(find.text('You’re live.'), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      // End state, not a frozen frame 0: the words are fully opaque.
      final fades =
          tester.widgetList<FadeTransition>(find.byType(FadeTransition));
      for (final fade in fades) {
        expect(fade.opacity.value, 1.0);
      }
    });
  });
}
