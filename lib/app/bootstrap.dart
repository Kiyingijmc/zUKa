import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/motion.dart';
import '../core/rpc/zuka_contract.dart';
import '../core/theme/zuka_theme.dart';
import '../features/organiser/auth_repository.dart';
import '../features/organiser/poster/poster_service.dart';
import 'deep_link_listener.dart';
import 'env.dart';
import 'router.dart';

/// One entry path for the whole app: verify config → init Sentry → init
/// Supabase → run under a Riverpod scope. If required env is missing we render
/// an explicit misconfiguration screen rather than crashing on a null client —
/// a first-Flutter-code session should fail legibly, not silently.
Future<void> bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  final misconfig = Env.misconfigurationReason;
  if (misconfig != null) {
    runApp(_MisconfiguredApp(reason: misconfig));
    return;
  }

  // Sentry wraps everything (locked stack). An empty DSN makes it a no-op,
  // which is the correct local-dev behaviour — no crash reports leave the box.
  await SentryFlutter.init(
    (options) {
      options.dsn = Env.sentryDsn;
      options.environment = Env.environment;
      options.tracesSampleRate = Env.environment == 'prod' ? 0.2 : 1.0;
    },
    appRunner: () async {
      await Supabase.initialize(
        url: Env.supabaseUrl,
        // The value is an anon JWT (public-by-design). `anonKey` is the correct
        // slot for a JWT-format key; the newer `publishableKey` slot expects the
        // sb_publishable_* format. Deprecation is expected here.
        // ignore: deprecated_member_use
        anonKey: Env.supabaseAnonKey,
        // N-1 client compatibility (ORR §2.1, spec §3.2). One header, set once,
        // forwarded by supabase_flutter as `customHeaders` on every request.
        //
        // Deliberately NOT an RPC parameter: adding one to each guarded RPC
        // would change every signature, forcing DROP+recreate and destroying
        // exact-signature grants — precisely the breakage this guards against.
        // The control must not be the hazard.
        headers: {'x-zuka-contract': '$kZukaContractVersion'},
      );
      // §5A-R cold-start guard (F038, RF036 MED-1). `Supabase.initialize` has
      // just restored whatever session was persisted. If that session came from
      // a password-reset code verification whose new password was never set —
      // the app was process-killed inside that window, so the screen's abandon
      // path never ran — drop it HERE, before the first frame and before
      // `OrganiserSession.build()` can resolve it into a signed-in organiser.
      // Awaited (not fire-and-forget) for that ordering; internally bounded so a
      // dead network cannot hold the boot (AuthRepository.signOutTimeout).
      // A normal persisted session is untouched.
      await AuthRepository(Supabase.instance.client)
          .discardIncompleteRecoverySession();
      // A-08 (F024, caveat a): recover a poster pick interrupted by an Android
      // MainActivity kill mid-pick. Fire-and-forget — best-effort and Android-only;
      // it must never delay or fail the boot path. Any recovered image is parked
      // for the poster editor to drain when the organiser reopens it.
      unawaited(recoverLostPosterPickAtStartup());
      // T3 magnet, receiving half (F040). If an App Link / `zuka://` intent
      // cold-started us, resolve it BEFORE the first frame so the app opens ON
      // the gathering rather than flashing the feed and jumping. Bounded and
      // error-swallowing inside — a dead platform channel degrades to the
      // default route, it does not hold the boot.
      final deepLinkLocation = await resolveColdStartLocation();
      runApp(ProviderScope(
        child: ZukaApp(initialLocation: deepLinkLocation),
      ));
    },
  );
}

class ZukaApp extends StatefulWidget {
  const ZukaApp({super.key, this.initialLocation});

  /// The location a cold-start deep link resolved to, or `null` for a normal
  /// launch (the router then starts at `/` as it always has).
  final String? initialLocation;

  @override
  State<ZukaApp> createState() => _ZukaAppState();
}

class _ZukaAppState extends State<ZukaApp> {
  late final GoRouter _router;
  late final ZukaDeepLinkRouter _deepLinks;

  @override
  void initState() {
    super.initState();
    // Built once and held: the warm-start listener needs a stable router to
    // navigate on, and a rebuild must not reset the person's back stack.
    _router = buildRouter(
      initialLocation: widget.initialLocation ?? '/',
    );
    // Warm start — links that arrive while the app is already alive (F040).
    // The listener reads the live location so it can decline to interrupt (the
    // gate scanner) and decline to re-navigate to where we already are.
    _deepLinks = ZukaDeepLinkRouter(
      // push, not go (F040 fix): every other navigation TO /g/:id in this
      // app (the feed card tap, city_pulse_screen.dart:331) pushes, keeping
      // the existing stack underneath — go() REPLACES the whole stack,
      // which strands Back with nowhere sane to land.
      //
      // KNOWN OPEN ISSUE (see docs/session-reviews/RF040.md and
      // test/deep_link_routing_test.dart's "through the REAL router" group,
      // test "a warm link drives the real router to the gathering reader",
      // currently `skip:`-ed): a warm link arriving while a DIFFERENT
      // /g/:id is already showing — i.e. re-matching /g/:gid twice against
      // buildRouter()'s full, real route table — reproducibly hangs on
      // disposal. This was isolated (17+ separate bisections) to NOT be
      // caused by GatheringDetailScreen's content, zukaFadeThroughPage
      // alone, the shell alone, /g/:id's child routes alone, or which
      // navigation primitive (go/push/pop-then-push/go-to-root-then-push)
      // is used — every mitigation attempted still reproduces it. Most
      // likely a go_router-internal edge case specific to this app's route
      // table size/shape, not application code, but unconfirmed pending a
      // live-debugger session. Left as plain push() (the same primitive
      // every OTHER entry point to /g/:id already uses, so this is not a
      // NEW risk for the common "feed → detail" path) rather than adding
      // unverified navigation-sequencing complexity that didn't fix it.
      navigate: (location) => _router.push(location),
      // NOT `currentConfiguration.uri` — go_router's own doc on
      // RouteMatchList.uri is explicit: "This uri only reflects [RouteMatch]s
      // that are not [ImperativeRouteMatch]" — i.e. it silently EXCLUDES
      // anything reached via push(), always reporting the last go()'d
      // location instead. `.matches.last.matchedLocation` is what go_router's
      // own canPop()/pop() use internally to find the true top-of-stack (F040
      // fix — the wrong reading here would make every already-here check in
      // _onUri compare against a stale base location after any push).
      currentLocation: () => _router
          .routerDelegate.currentConfiguration.matches.last.matchedLocation,
    )..start();
  }

  @override
  void dispose() {
    unawaited(_deepLinks.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'ZUKA',
      debugShowCheckedModeBanner: false,
      theme: ZukaTheme.dark,
      routerConfig: _router,
      // The OS accessibility "remove animations" setting drives the global
      // reduce-motion flag (tokens doc §5 — every animation must respect it).
      // Tests never build ZukaApp, so setting the flag directly still works
      // for goldens.
      builder: (context, child) {
        zukaReduceMotion = MediaQuery.disableAnimationsOf(context);
        return child!;
      },
    );
  }
}

/// Shown only when SUPABASE_URL / SUPABASE_ANON_KEY were not injected.
class _MisconfiguredApp extends StatelessWidget {
  const _MisconfiguredApp({required this.reason});
  final String reason;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ZukaTheme.dark,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'ZUKA is not configured.\n\n$reason',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
