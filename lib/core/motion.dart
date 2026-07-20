import 'package:flutter/animation.dart';

/// Global reduce-motion switch. Defaults to animated. Flipping it to `true`
/// makes the small looping animations (the LIVE pulse dot, the skeleton
/// shimmer) render a static frame instead of starting a repeating controller,
/// one-shot animations render their end state, and transition durations
/// collapse to zero (via [ZukaMotion.d]).
///
/// Two real uses: (1) an Africa-first / accessibility "reduce motion" hook,
/// wired to the OS setting (`MediaQuery.disableAnimations`) in [ZukaApp], and
/// (2) deterministic golden rendering (an infinite animation otherwise leaves
/// a pending timer and can't be captured to a stable image) — tests set the
/// flag directly.
bool zukaReduceMotion = false;

/// Motion tokens — "Motion as Information" (design tokens doc §5, living doc
/// Design Foundations). The motion analogue of the colour law: the app is
/// calm, instant infrastructure by default, and motion is reserved for
/// liveness. T0 structure is silent; T1 feedback is quick and standard-curved;
/// T2 life ([bloom] / [bloomCurve], [settle]) is the ONLY expressive motion —
/// using any of them on a non-life surface is the same violation class as
/// decorative coral.
class ZukaMotion {
  ZukaMotion._();

  // Durations. Anything that animates goes through [d] so reduce-motion
  // collapses it; [instant] marks the money/trust surfaces that must never
  // animate at all.
  static const instant = Duration.zero;
  static const quick = Duration(milliseconds: 120);
  static const standard = Duration(milliseconds: 200);
  static const route = Duration(milliseconds: 280);
  static const routeBack = Duration(milliseconds: 220);
  static const bloom = Duration(milliseconds: 700);
  static const settle = Duration(milliseconds: 400); // T2 ONLY — ticket/QR reveal arriving

  // Curves.
  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const move = Curves.easeInOutCubic;
  static const bloomCurve = Curves.easeOutBack;

  /// The reduce-motion gate: token in, effective duration out.
  static Duration d(Duration token) =>
      zukaReduceMotion ? Duration.zero : token;
}
