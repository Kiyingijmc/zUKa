import 'package:flutter/material.dart';

import '../../core/theme/zuka_colors.dart';
import 'deep_link_qr.dart';
import 'template_depth.dart';
import 'template_fill.dart';
import 'template_spec.dart';

/// The resolved colour pair for a named template palette.
typedef TemplatePalette = ({Color background, Color foreground, Color accent});

/// Palette lookup for the A-09 named styles, built from the LOCKED Vol 25 tokens
/// in [ZukaColors] — never a second copy of a brand colour.
///
/// THE LAW (A-08/A-09, ratified 2026-07-18): **no coral on a poster.** A poster
/// advertises the FUTURE; [ZukaColors.liveCoral] means live NOW and only the feed's
/// LIVE pill owns it. No palette below may return coral in any role, and
/// [TemplateRenderer] asserts that in debug.
TemplatePalette paletteFor(String name) => switch (name) {
  'emberGold' => (
    background: ZukaColors.emberGold,
    foreground: ZukaColors.midnight,
    accent: ZukaColors.midnight,
  ),
  'kampalaForest' => (
    background: ZukaColors.kampalaForest,
    foreground: ZukaColors.ink5,
    accent: ZukaColors.emberGold,
  ),
  // 'midnight' and any unknown palette fall back to the default, most
  // versatile style — an unknown name must never render a broken surface.
  _ => (
    background: ZukaColors.midnight,
    foreground: ZukaColors.ink5,
    accent: ZukaColors.emberGold,
  ),
};

/// Renders `spec ⊕ fill ⊕ data` to native widgets on-device (ADR-037 Option A).
///
/// No server-baked images: the payload is a small JSONB spec, which is what keeps
/// this affordable on a 2GB Android over 3G. Slot values come ONLY from
/// [resolveSlot], so a locked slot can never be overridden by a user fill.
///
/// The QR and brandmark slots render as a reserved placeholder here: the deep-link
/// magnet QR is T3's job. No template ever paints an access-granting credential
/// (ADR-036 — that lives only in the Smart Bucket).
class TemplateRenderer extends StatelessWidget {
  const TemplateRenderer({
    super.key,
    required this.spec,
    required this.fill,
    required this.data,
    this.imageUrl,
    this.deepLinkUrl,
  });

  final TemplateSpec spec;
  final TemplateFill fill;
  final Map<String, String?> data;

  /// Optional hero photo. Every template must look complete WITHOUT one.
  final String? imageUrl;

  /// The deep-link magnet URL (T3). When present and the spec declares a `qr` slot, a
  /// real scannable [DeepLinkQr] is painted in the corner; when null (a style preview),
  /// no QR shows. It is a MAGNET (grants nothing), never a credential (ADR-036).
  final String? deepLinkUrl;

  @override
  Widget build(BuildContext context) {
    final palette = paletteFor(spec.palette);

    assert(
      !spec.noCoralOnPosters ||
          (palette.background != ZukaColors.liveCoral &&
              palette.foreground != ZukaColors.liveCoral &&
              palette.accent != ZukaColors.liveCoral),
      'A-09 law violated: palette "${spec.palette}" puts coral on a poster.',
    );

    // Guardrail (Constitution §4): depth must never lower body-text contrast below
    // WCAG AA. Trips in debug for any palette whose foreground/background pairing
    // is unreadable — the seeded styles all pass with headroom.
    assert(
      ZukaTemplateDepth.meetsBodyContrast(
        palette.foreground,
        palette.background,
      ),
      'Palette "${spec.palette}" fails the 4.5:1 body-contrast floor '
      '(${ZukaTemplateDepth.contrastRatio(palette.foreground, palette.background).toStringAsFixed(2)}:1).',
    );

    final isTicket = spec.layout.startsWith('ticket.');
    final tier = ZukaTemplateDepth.resolveTier(context);
    final radius = BorderRadius.circular(12);

    // RepaintBoundary: a scrolling feed/list must never repaint these gradients.
    return RepaintBoundary(
      child: AspectRatio(
        aspectRatio: isTicket ? 5 / 2 : 4 / 5,
        child: ClipRRect(
          borderRadius: radius,
          child: DecoratedBox(
            decoration: ZukaTemplateDepth.decorationFor(
              palette,
              tier,
              radius: radius,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (imageUrl != null)
                  Image.network(
                    imageUrl!,
                    fit: BoxFit.cover,
                    // A failed photo must degrade to the photo-less design, never to
                    // a broken-image box (Africa-first: the photo is an enhancement).
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                Padding(
                  padding: const EdgeInsets.all(16), // md, 8px grid
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      for (final slot in spec.slots)
                        if (slot.kind == 'text')
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4), // xs
                            child: Text(
                              resolveSlot(spec, fill, data, slot.id) ?? '',
                              style: TextStyle(
                                color: palette.foreground,
                                fontSize: slot.id == 'title' ? 26 : 14,
                                fontWeight: slot.id == 'title'
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                    ],
                  ),
                ),
                // T3 deep-link magnet: a real scannable QR in the top-right corner when
                // a gathering url is supplied and the spec declares a qr slot. Grants
                // nothing — funnels a scanner back to ZUKA (ADR-037 §5).
                if (deepLinkUrl != null && spec.slotById('qr') != null)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: DeepLinkQr(url: deepLinkUrl!, size: 56, padding: 4),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
