import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'template_renderer.dart' show TemplatePalette;

/// Render fidelity for a template's depth/material (Constitution §4 "Depth as Light",
/// ratified 2026-07-24).
///
/// `full` = the sheen + shadow + (later) aura/foil/ghost material. `lite` = flat
/// token fill + a hairline border + type — **no `saveLayer`, no gradients**. The
/// template degrades to `lite`, it never breaks: `lite` is also the error/offline
/// render and the reduce-motion render.
enum DepthTier { full, lite }

/// The LOCKED depth-token vocabulary + the guardrail helpers (Constitution §4).
///
/// Depth here comes only from **light, value, and geometry** — never bitmap texture
/// or blur. Everything is a GPU-cheap gradient/shadow/border, crisp at any DPR and
/// cheap on a 2GB Android. One light source (top), one shadow, never stacked.
abstract final class ZukaTemplateDepth {
  /// `elev.rest` — the ONE resting card shadow (0 8 20 rgba(0,0,0,.35)).
  static const BoxShadow restShadow = BoxShadow(
    color: Color(0x59000000), // 0.35 alpha
    blurRadius: 20,
    offset: Offset(0, 8),
  );

  /// `elev.raised` — selected/pressed (picker) only (0 12 28 rgba(0,0,0,.45)).
  static const BoxShadow raisedShadow = BoxShadow(
    color: Color(0x73000000), // 0.45 alpha
    blurRadius: 28,
    offset: Offset(0, 12),
  );

  /// `ghost` letterform opacity — a second visual plane at zero cost.
  static const double ghostOpacity = 0.08;

  /// Pick the fidelity tier from the environment. `lite` under OS reduce-motion
  /// (the low-power / accessibility signal); `full` otherwise. A caller may force
  /// `lite` for an error/offline surface regardless.
  static DepthTier resolveTier(BuildContext context) =>
      (MediaQuery.maybeOf(context)?.disableAnimations ?? false)
      ? DepthTier.lite
      : DepthTier.full;

  /// WCAG relative-luminance contrast ratio (1..21). Uses Flutter's built-in
  /// [Color.computeLuminance]; no new dependency.
  static double contrastRatio(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = math.max(la, lb);
    final lo = math.min(la, lb);
    return (hi + 0.05) / (lo + 0.05);
  }

  /// The body-text contrast floor (WCAG AA normal text).
  static bool meetsBodyContrast(Color fg, Color bg) =>
      contrastRatio(fg, bg) >= 4.5;

  /// The hairline colour for a palette — a low-alpha tint of its foreground.
  static Color hairline(TemplatePalette p) =>
      p.foreground.withValues(alpha: 0.14);

  /// The surface decoration for a [tier]. `full` bakes the top sheen into a single
  /// linear-gradient fill (a lightened-foreground tint at the top settling to the
  /// base by 45%) + the one resting shadow — one draw call, no extra layer, no
  /// `saveLayer`. `lite` is a flat fill + a hairline border, gradient-free.
  static BoxDecoration decorationFor(
    TemplatePalette p,
    DepthTier tier, {
    BorderRadius? radius,
  }) {
    final r = radius ?? BorderRadius.circular(12);
    if (tier == DepthTier.lite) {
      return BoxDecoration(
        color: p.background,
        borderRadius: r,
        border: Border.all(color: hairline(p)),
      );
    }
    // sheen.top: rgba(foreground,.06) at the top → base by 45%, as one fill.
    final sheenTop = Color.alphaBlend(
      p.foreground.withValues(alpha: 0.06),
      p.background,
    );
    return BoxDecoration(
      color: p.background,
      borderRadius: r,
      boxShadow: const [restShadow],
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [sheenTop, p.background, p.background],
        stops: const [0.0, 0.45, 1.0],
      ),
    );
  }
}
