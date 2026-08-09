import 'package:flutter/widgets.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../theme/zuka_colors.dart';

/// **The one place `pretty_qr_code` is touched.** The low-level painter seam
/// ADR-034's standing rule calls for (`ADR-034-client-dependency-pile.md:250`):
/// *"a further `pretty_qr_code` call site requires another amendment here. If a
/// third appears, that is the signal to introduce a shared low-level painter
/// seam with the two policy widgets on top — not to keep adding rows to this
/// table."* F046 (the vendor-order pickup QR) is that third surface, so the seam
/// exists and the three POLICY widgets sit on it:
///
/// | Policy widget | Encodes | Modules · chip |
/// |---|---|---|
/// | `features/templates/deep_link_qr.dart` | the public https **magnet** link | smooth · sharp, small |
/// | `features/tickets/bucket_qr.dart` | the Smart Bucket **credential** (ADR-036) | **square** · rounded, gate size |
/// | `features/vendor/attendee/order_pickup_qr.dart` | a vendor order's **pickup token** | **square** · rounded, booth size |
///
/// The seam deliberately does NOT collapse those three into one widget. Each is
/// a distinct security surface with a distinct audience — a magnet is a public
/// funnel a stranger may photograph, a credential and a pickup token are not —
/// and a shared *default* is exactly how one ends up rendered with another's
/// settings. What the seam owns is the **painter**, so a package swap touches
/// one file instead of three, and each policy widget states its own settings
/// explicitly at its own call site.
///
/// Contrast is not a knob: every ZUKA code paints dark modules on a **light
/// chip**, because the app is dark and a camera needs the light quiet zone.
class ZukaQrCode extends StatelessWidget {
  const ZukaQrCode({
    super.key,
    required this.data,
    required this.size,
    required this.padding,
    required this.modules,
    this.chipRadius = 0,
  });

  /// The exact payload to encode, verbatim. The seam never constructs, pads, or
  /// derives content — the policy widget above it owns what goes in.
  final String data;

  /// The outer square edge, chip included.
  final double size;

  /// The light chip's quiet-zone padding around the symbol.
  final double padding;

  /// Whether the symbol's modules are rounded or square. **Square is not a
  /// style choice** on a dense payload: module rounding costs the most exactly
  /// when modules are smallest, on exactly the cheap cameras ZUKA is aimed at.
  final ZukaQrModules modules;

  /// The chip's corner radius. `0` (the default) is the sharp on-artifact chip.
  final double chipRadius;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ZukaColors.ink5, // light chip — QR contrast is non-negotiable
          borderRadius: BorderRadius.circular(chipRadius),
        ),
        child: Padding(
          padding: EdgeInsets.all(padding),
          child: PrettyQrView.data(
            data: data,
            // Medium EC across all three surfaces today: enough resilience for a
            // short payload while staying sparse enough to scan on a 2GB-Android
            // camera. If ONE surface ever needs a different level, add the knob
            // here — a per-surface EC parameter on this seam — rather than a
            // fourth direct `pretty_qr_code` call site. That is the seam's job.
            errorCorrectLevel: QrErrorCorrectLevel.M,
            // The two shapes are spelled out as consts rather than computed from
            // a `roundFactor` expression, so `smooth` keeps the package's OWN
            // default rounding verbatim (what `DeepLinkQr` has always painted)
            // instead of this file hard-coding a number it would have to keep in
            // sync with the package across upgrades.
            //
            // Never an embedded brand image on any ZUKA code: an occluded centre
            // lowers scannability, and every one of these is functional (a
            // funnel, a door, a handover), not decoration.
            decoration: switch (modules) {
              ZukaQrModules.smooth => const PrettyQrDecoration(
                  shape: PrettyQrSmoothSymbol(color: ZukaColors.ink0),
                ),
              ZukaQrModules.square => const PrettyQrDecoration(
                  shape: PrettyQrSmoothSymbol(
                    color: ZukaColors.ink0,
                    roundFactor: 0,
                  ),
                ),
            },
          ),
        ),
      ),
    );
  }
}

/// How a code's modules are painted. See [ZukaQrCode.modules] — the choice is
/// made per surface by payload density, never inherited from a default.
enum ZukaQrModules { smooth, square }
