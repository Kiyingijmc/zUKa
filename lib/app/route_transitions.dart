import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/motion.dart';

/// The two T1 route transitions of the motion law (tokens doc §5 · living doc
/// "Motion as Information"). Everything here is opacity+transform only, runs
/// on [ZukaMotion] tokens, and collapses to an instant swap under
/// reduce-motion via [ZukaMotion.d]. Taps register mid-transition (the
/// navigator delivers input to the incoming route while it animates) — motion
/// never gates a sacred proof.

/// Fade-through + slight slide-up — the reader entrance (feed → Gathering
/// Detail). Quiet: the page arrives, it doesn't perform.
CustomTransitionPage<void> zukaFadeThroughPage({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: ZukaMotion.d(ZukaMotion.route),
    reverseTransitionDuration: ZukaMotion.d(ZukaMotion.routeBack),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: ZukaMotion.enter,
        reverseCurve: ZukaMotion.exit,
      );
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Modal slide-up from the bottom — mode entry (`/host`, vendor console).
/// The motion states "you entered a mode", matching the router's own
/// top-level / chrome-less semantics for these routes.
CustomTransitionPage<void> zukaModalSlidePage({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: key,
    child: child,
    transitionDuration: ZukaMotion.d(ZukaMotion.route),
    reverseTransitionDuration: ZukaMotion.d(ZukaMotion.routeBack),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(CurvedAnimation(
          parent: animation,
          curve: ZukaMotion.enter,
          reverseCurve: ZukaMotion.exit,
        )),
        child: child,
      );
    },
  );
}
