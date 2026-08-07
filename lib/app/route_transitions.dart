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
      return _ZukaCurvedTransition(
        animation: animation,
        builder: (curved) => FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.04),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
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
      return _ZukaCurvedTransition(
        animation: animation,
        builder: (curved) => SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Owns the [CurvedAnimation] both transitions above need — [ZukaMotion.enter]
/// going forward, a DIFFERENT [ZukaMotion.exit] going back — and disposes it
/// (F040 fix). A bare `CurvedAnimation(...)` constructed inline inside a
/// `transitionsBuilder` (this file's original shape) is never disposed by
/// anything: `CustomTransitionPage` owns and disposes the ROUTE's own
/// `animation`/`secondaryAnimation`, not arbitrary child `Animation`s the
/// builder happens to construct from it — and `CurvedAnimation`'s own class
/// doc says exactly this: "you might want to hold this object in a State
/// object", because its constructor registers a status listener on `parent`
/// that only `dispose()` ever removes. Left undisposed it leaks silently in
/// production; under `flutter test`'s leak-tracker, disposing a tree holding
/// two or more of them (reached by pushing a second `/g/:id` over a first —
/// see `test/deep_link_routing_test.dart`'s "through the REAL router" group)
/// made the leak surface as a deterministic, reproducible hang rather than a
/// quiet warning, because that path had never been exercised before F040.
class _ZukaCurvedTransition extends StatefulWidget {
  const _ZukaCurvedTransition({required this.animation, required this.builder});

  final Animation<double> animation;
  final Widget Function(CurvedAnimation curved) builder;

  @override
  State<_ZukaCurvedTransition> createState() => _ZukaCurvedTransitionState();
}

class _ZukaCurvedTransitionState extends State<_ZukaCurvedTransition> {
  late final CurvedAnimation _curved = CurvedAnimation(
    parent: widget.animation,
    curve: ZukaMotion.enter,
    reverseCurve: ZukaMotion.exit,
  );

  @override
  void dispose() {
    _curved.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_curved);
}
