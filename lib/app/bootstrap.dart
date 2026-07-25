import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/motion.dart';
import '../core/theme/zuka_theme.dart';
import '../features/organiser/auth_repository.dart';
import '../features/organiser/poster/poster_service.dart';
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
      );
      // §5A-R cold-start guard (F038, RF036 MED-1). `Supabase.initialize` has
      // just restored whatever session was persisted. If that session came from
      // a password-reset code verification whose new password was never set —
      // the app was process-killed inside that window, so the screen's abandon
      // path never ran — drop it HERE, before the first frame and before
      // `OrganiserSession.build()` can resolve it into a signed-in organiser.
      // Awaited (not fire-and-forget) for that ordering; internally bounded so a
      // dead network cannot hold the boot (AuthRepository.coldStartSignOutTimeout).
      // A normal persisted session is untouched.
      await AuthRepository(Supabase.instance.client)
          .discardIncompleteRecoverySession();
      // A-08 (F024, caveat a): recover a poster pick interrupted by an Android
      // MainActivity kill mid-pick. Fire-and-forget — best-effort and Android-only;
      // it must never delay or fail the boot path. Any recovered image is parked
      // for the poster editor to drain when the organiser reopens it.
      unawaited(recoverLostPosterPickAtStartup());
      runApp(const ProviderScope(child: ZukaApp()));
    },
  );
}

class ZukaApp extends StatelessWidget {
  const ZukaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'ZUKA',
      debugShowCheckedModeBanner: false,
      theme: ZukaTheme.dark,
      routerConfig: buildRouter(),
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
