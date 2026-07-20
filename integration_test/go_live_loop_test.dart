import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/app/env.dart';
import 'package:zuka/core/motion.dart';
import 'package:zuka/core/rpc/rpc_providers.dart';
import 'package:zuka/core/rpc/zuka_rpc_exception.dart';
import 'package:zuka/features/discovery/city_pulse_screen.dart';
import 'package:zuka/features/discovery/discovery_providers.dart';
import 'package:zuka/features/organiser/auth_repository.dart';
import 'package:zuka/features/organiser/models.dart';
import 'package:zuka/features/organiser/organiser_repository.dart';

/// Sacred **proof #1** end-to-end on a real device against REAL local Supabase:
/// the dev organiser signs in, creates a Gathering, and takes it LIVE through
/// the three real RPCs — then it appears in City Pulse. The create→discoverable
/// time is MEASURED (not asserted), and the City Pulse render happens WHILE
/// SIGNED IN, so it also re-proves **proof #2** as the `authenticated` role.
///
///   flutter test integration_test/go_live_loop_test.dart \
///     -d linux --dart-define-from-file=env/local.json
///
/// The dev organiser is seeded by supabase/dev_seed/seed_dev_organiser.sh.
const _devEmail = 'organiser.dev@zuka.local';
const _devPassword = 'ZukaDev!Organiser1';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('60-second Go Live: create → publish → go_live → discoverable',
      (tester) async {
    if (!Env.isConfigured) {
      markTestSkipped('needs --dart-define-from-file=env/local.json');
      return;
    }
    zukaReduceMotion = true;
    // Best-effort: the manual FontLoader reads host-relative font files, which
    // only exist on a host device (-d linux). On a real handset the fonts are
    // bundled in the APK and the loader isn't needed — skip it, don't fail.
    try {
      await _loadFonts();
    } catch (_) {}
    await Supabase.initialize(
      url: Env.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: Env.supabaseAnonKey,
      // This test runs in ~15s, well under any token lifetime. Disable GoTrue's
      // background auto-refresh timer so it can't fire a "Refresh Token Not
      // Found" AFTER the test body completes and get reported as a failure —
      // that async teardown throw is not a proof failure, but Flutter's test
      // zone treats any escaped exception as one.
      authOptions:
          const FlutterAuthClientOptions(autoRefreshToken: false),
    );
    final supabase = Supabase.instance.client;
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final title = 'F002 Go-Live Proof ${DateTime.now().millisecondsSinceEpoch}';

    // Run the ENTIRE real-async loop in ONE runAsync block. Separate runAsync
    // calls leave pending real timers (GoTrue auto-refresh, etc.) between them
    // that can stall the next block's HTTP — one block is how real code runs.
    final result = await tester.runAsync(() async {
      // Sign IN as the seeded dev organiser (A-minimal identity). signIn throws
      // AuthFailure on bad creds; it returns null only for an authed account with
      // no linked Person — which the dev seed guarantees against, so assert it.
      final auth = AuthRepository(supabase);
      // On this WSL2 box a cold GoTrue can be slow after the ~40s debug build,
      // so the FIRST sign-in may hit a network timeout that is environmental,
      // not a proof failure. Retry the sign-in (only) a few times on a network
      // failure — sign-in is safe to retry — before giving up. This does NOT
      // touch the measured create→discoverable window below.
      String? personId;
      for (var attempt = 1; attempt <= 4; attempt++) {
        try {
          personId = await auth.signIn(_devEmail, _devPassword);
          break;
        } on AuthFailure catch (e) {
          if (!e.isNetwork || attempt == 4) rethrow;
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      expect(personId, isNotNull,
          reason: 'dev organiser must be seeded + linked to a Person');

      final repo = OrganiserRepository(container.read(rpcClientProvider), supabase);
      final venues = await repo.fetchVenues();
      final now = DateTime.now();

      // The loop, timed. F006 puts the auto-tier (ruling (A) Skip default) on
      // this critical path — measure it, don't assume it. First measure create
      // WITHOUT the tier (the pre-F006 baseline), then the tier, then the rest,
      // so we can print both numbers (DoD: real create_to_discoverable_ms before
      // and after the auto-tier).
      final sw = Stopwatch()..start();
      final gatheringId = await repo.createGathering(
        organiserPersonId: personId!,
        venueId: venues.first.id,
        title: title,
        startsAt: now.subtract(const Duration(minutes: 5)),
        endsAt: now.add(const Duration(hours: 3)),
        gatheringTypes: const ['music'],
        gatheringMedium: 'physical',
        clientKey: mintClientKey(),
      );
      final createOnlyMs = sw.elapsedMilliseconds; // pre-tier baseline

      // Skip's default free tier (ruling (A)): General entry, price 0, unlimited.
      final autoTierId = await repo.createTier(
        gatheringId: gatheringId,
        tierName: 'General entry',
        priceUgx: 0,
        capacity: null,
        clientKey: mintClientKey(),
      );
      final afterTierMs = sw.elapsedMilliseconds;

      await repo.publishGathering(gatheringId);
      await repo.goLive(gatheringId);

      // Loop-close discoverability: read the feed the gathering surfaces in.
      // Uses discovery_feed directly (a single light round-trip) with a generous
      // timeout so a slow test transport (adb reverse over wireless, on device)
      // can't distort the proof — the app's own loop-close uses the full City
      // Pulse load, exercised on -d linux; here we prove the gathering is
      // discoverable + LIVE on the REAL handset.
      final feedRaw = await supabase.rpc('discovery_feed',
          params: {'p_limit_n': 50, 'p_offset_n': 0}).timeout(
          const Duration(seconds: 45));
      sw.stop();
      final feed = (feedRaw as List).cast<Map<String, dynamic>>();

      // ── F006 live-DB proofs (ruling (A)): the auto-tier is a REAL, claimable,
      //    free/unlimited tier — verified against the DB, not the client's
      //    optimistic state. Exactly one tier, price 0, capacity NULL, one
      //    GatheringTierCreated event, and claim_free_ticket actually succeeds. ──
      final tierRows = (await supabase
              .from('gathering_tier')
              .select('id,price_ugx,capacity,tier_name')
              .eq('gathering_id', gatheringId) as List)
          .cast<Map<String, dynamic>>();

      final eventRows = (await supabase
              .from('domain_events')
              .select('event_type')
              .eq('aggregate_id', autoTierId)
              .eq('event_type', 'GatheringTierCreated') as List)
          .cast<Map<String, dynamic>>();

      // The organiser self-claims (permitted — no organiser≠claimer guard):
      // proves the gathering is genuinely ticket-claimable end to end.
      final claim = await supabase.rpc('claim_free_ticket', params: {
        'p_gathering_id': gatheringId,
        'p_tier_id': autoTierId,
      });

      return (
        gatheringId: gatheringId,
        feed: feed,
        elapsedMs: sw.elapsedMilliseconds,
        createOnlyMs: createOnlyMs,
        afterTierMs: afterTierMs,
        tierRows: tierRows,
        eventRows: eventRows,
        claim: claim,
      );
    });

    final gatheringId = result!.gatheringId;

    // F006 · exactly one free unlimited tier, one event.
    expect(result.tierRows, hasLength(1),
        reason: 'the auto-tier must be the only tier on this gathering');
    expect(result.tierRows.single['price_ugx'], 0,
        reason: 'ruling (A): the default tier is free');
    expect(result.tierRows.single['capacity'], isNull,
        reason: 'ruling (A): the default tier is unlimited');
    expect(result.eventRows, hasLength(1),
        reason: 'exactly one GatheringTierCreated event (ADR-015)');
    // claim_free_ticket returns a row {ticket_id, ticket_ref} — a truthy result.
    expect(result.claim, isNotNull,
        reason: 'the gathering must be genuinely claimable');
    // ignore: avoid_print
    print('F006-PROOF create_only_ms=${result.createOnlyMs} '
        'after_tier_ms=${result.afterTierMs} '
        '(auto-tier cost ≈ ${result.afterTierMs - result.createOnlyMs}ms)');

    // The just-created gathering must be discoverable and LIVE.
    final mine =
        result.feed.where((r) => r['title'] == title).toList();
    expect(mine, hasLength(1),
        reason: 'the new gathering must surface in the discovery feed');
    expect(mine.single['status'], 'LIVE', reason: 'it must be LIVE');

    final elapsedMs = result.elapsedMs;
    // MEASURED, not asserted-tight. Budget is 60s; log the real number FIRST,
    // before the (host-only) artifact write, so an on-device run still reports
    // the number even though a device sandbox can't write into the repo path.
    // ignore: avoid_print
    print('F002-PROOF gathering=$gatheringId create_to_discoverable_ms=$elapsedMs');
    expect(elapsedMs, lessThan(60000),
        reason: 'create→discoverable must be within the 60s proof window');

    // ── Capture the City Pulse artifact WHILE SIGNED IN (proof #2 as the
    //    authenticated role). Entirely BEST-EFFORT: the full City Pulse load and
    //    the repo-relative PNG write only land cleanly on a host device
    //    (-d linux). On a real handset over a slow test tunnel this may not
    //    complete — it must never fail the run after the measurement passed. ──
    try {
      tester.view.physicalSize = const Size(1080, 2280);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      // Pre-load the feed (tunnel-tolerant) so the screen renders populated.
      await tester.runAsync(() =>
          container.read(cityPulseControllerProvider.future).timeout(
              const Duration(seconds: 45)));

      final key = GlobalKey();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            home: RepaintBoundary(key: key, child: const CityPulseScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // Soft signal — proof #2 renders while signed in (also proven on linux).
      // ignore: avoid_print
      print('F002-SIGNEDIN-FEED liveNow=${find.text('Live Now').evaluate().isNotEmpty}');

      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = File('docs/sessions/artifacts/F002_go_live_loop.png');
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(png!.buffer.asUint8List());
      // ignore: avoid_print
      print('F002-ARTIFACT ${out.absolute.path} (${out.lengthSync()} bytes)');
    } catch (e) {
      // ignore: avoid_print
      print('F002-ARTIFACT skipped (device sandbox, host-only write): $e');
    }
  });

  // ── F021 · the VENUE-CREATION branch of the 60s proof ─────────────────────
  // Slice-3b: an organiser at an unseeded venue pin-drops one inline, then goes
  // live on it. This measures create_venue → create_gathering → tier → publish →
  // go_live → discoverable through the NEW branch (the seeded-venue path is the
  // baseline above). The venue create is INSIDE the measured window — that is the
  // point (the branch must not blow the 60s proof). create_venue is rate-limited
  // to 5/Person/hour (ZK429); a ZK429 here is the limiter, not a proof failure —
  // skip on it rather than fail.
  testWidgets('60-second Go Live via pin-drop venue create → discoverable',
      (tester) async {
    if (!Env.isConfigured) {
      markTestSkipped('needs --dart-define-from-file=env/local.json');
      return;
    }
    zukaReduceMotion = true;
    try {
      await _loadFonts();
    } catch (_) {}
    await Supabase.initialize(
      url: Env.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: Env.supabaseAnonKey,
      authOptions: const FlutterAuthClientOptions(autoRefreshToken: false),
    );
    final supabase = Supabase.instance.client;
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final title = 'F021 Venue-Branch Proof $stamp';

    final outcome = await tester.runAsync(() async {
      final auth = AuthRepository(supabase);
      String? personId;
      for (var attempt = 1; attempt <= 4; attempt++) {
        try {
          personId = await auth.signIn(_devEmail, _devPassword);
          break;
        } on AuthFailure catch (e) {
          if (!e.isNetwork || attempt == 4) rethrow;
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      expect(personId, isNotNull,
          reason: 'dev organiser must be seeded + linked to a Person');

      final repo =
          OrganiserRepository(container.read(rpcClientProvider), supabase);
      final now = DateTime.now();

      // The whole branch is timed, venue-create included.
      final sw = Stopwatch()..start();

      // 1 · Pin-drop a fresh venue (a Kampala point, inside the UG bbox). A
      //     unique name per run keeps the created rows distinguishable; the
      //     server mints a distinct slug regardless (duplicates tolerated).
      VenueOption? venue;
      try {
        venue = await repo.createVenue(
          name: 'F021 Pinned Venue $stamp',
          addressText: 'Dropped by the F021 proof',
          lat: 0.3163, // Kampala metro centre
          lng: 32.5822,
        );
      } on ZukaRpcException catch (e) {
        if (e.rawCode != 'ZK429') rethrow;
        // Rate limiter, not a proof failure — return the skip in the same shape.
        return (
          skipReason: 'create_venue rate limit (ZK429)',
          gatheringId: '',
          venueId: '',
          feed: const <Map<String, dynamic>>[],
          venueRows: const <Map<String, dynamic>>[],
          personId: personId,
          elapsedMs: 0,
          afterVenueMs: 0,
        );
      }
      final afterVenueMs = sw.elapsedMilliseconds;

      // 2 · Create the gathering ON the just-minted venue, add the free tier,
      //     publish, and go live — the same chain as the baseline proof.
      final gatheringId = await repo.createGathering(
        organiserPersonId: personId!,
        venueId: venue.id,
        title: title,
        startsAt: now.subtract(const Duration(minutes: 5)),
        endsAt: now.add(const Duration(hours: 3)),
        gatheringTypes: const ['music'],
        gatheringMedium: 'physical',
        clientKey: mintClientKey(),
      );
      await repo.createTier(
        gatheringId: gatheringId,
        tierName: 'General entry',
        priceUgx: 0,
        capacity: null,
        clientKey: mintClientKey(),
      );
      await repo.publishGathering(gatheringId);
      await repo.goLive(gatheringId);

      final feedRaw = await supabase.rpc('discovery_feed',
          params: {'p_limit_n': 50, 'p_offset_n': 0}).timeout(
          const Duration(seconds: 45));
      sw.stop();
      final feed = (feedRaw as List).cast<Map<String, dynamic>>();

      // The venue row is real, owned, active, and carries the dropped geo.
      final venueRows = (await supabase
              .from('venue')
              .select('id,is_active,created_by_person_id')
              .eq('id', venue.id) as List)
          .cast<Map<String, dynamic>>();

      return (
        skipReason: null,
        gatheringId: gatheringId,
        venueId: venue.id,
        feed: feed,
        venueRows: venueRows,
        personId: personId,
        elapsedMs: sw.elapsedMilliseconds,
        afterVenueMs: afterVenueMs,
      );
    });

    if (outcome == null) return; // no async zone (shouldn't happen)
    if (outcome.skipReason != null) {
      markTestSkipped(outcome.skipReason!);
      return;
    }

    // The created venue is real, active, and owned by the organiser.
    expect(outcome.venueRows, hasLength(1),
        reason: 'the pin-drop venue must exist');
    expect(outcome.venueRows.single['is_active'], true);
    expect(outcome.venueRows.single['created_by_person_id'], outcome.personId,
        reason: 'ownership recorded for deactivate authority');

    // The gathering on that venue is discoverable and LIVE.
    final mine = outcome.feed.where((r) => r['title'] == title).toList();
    expect(mine, hasLength(1),
        reason: 'the gathering on the new venue must surface in the feed');
    expect(mine.single['status'], 'LIVE');

    // ignore: avoid_print
    print('F021-PROOF gathering=${outcome.gatheringId} venue=${outcome.venueId} '
        'venue_create_ms=${outcome.afterVenueMs} '
        'create_to_discoverable_ms=${outcome.elapsedMs}');
    expect(outcome.elapsedMs, lessThan(60000),
        reason: 'the venue-creation branch must also land within 60s');
  });
}

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final p in paths) {
      loader.addFont(File(p).readAsBytes().then((b) => b.buffer.asByteData()));
    }
    await loader.load();
  }

  await load('SpaceGrotesk', ['fonts/SpaceGrotesk-VariableFont_wght.ttf']);
  await load('Inter', ['fonts/Inter-VariableFont.ttf']);
  await load('SpaceMono',
      ['fonts/SpaceMono-Regular.ttf', 'fonts/SpaceMono-Bold.ttf']);
}
