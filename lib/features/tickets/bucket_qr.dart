import 'package:flutter/material.dart';

import '../../core/motion.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/widgets/zuka_qr.dart';
import 'bucket_credential_source.dart';

/// Renders a Smart Bucket credential as a scannable code.
///
/// Deliberately **not** `DeepLinkQr` (`features/templates/deep_link_qr.dart`),
/// whose docstring scopes it to magnet URLs and says so explicitly: "the access
/// QR is Smart-Bucket-only (ADR-036)". Both now share one painter ([ZukaQrCode],
/// so still no second QR dependency) but stay SEPARATE widgets, so the two
/// surfaces can never drift into each other: a magnet is a public funnel a
/// stranger may photograph, a credential is not.
///
/// It no longer touches `pretty_qr_code` directly. F046's vendor-order pickup QR
/// was the THIRD surface, which is exactly the trigger ADR-034's standing rule
/// names (`ADR-034-client-dependency-pile.md:250`), so the painter moved behind
/// [ZukaQrCode] and this file became a POLICY widget on top of it. The
/// square-module setting is stated HERE, at the credential's own call site, so a
/// painter swap in the seam can never silently restore module rounding at the
/// door — which was the property the two-call-site rule was protecting.
///
/// Dark modules on a light chip, at gate size. QR contrast is non-negotiable and
/// the app is dark, so the code sits on an ink5 field like a paper ticket's.
class BucketQr extends StatelessWidget {
  const BucketQr({
    super.key,
    required this.credential,
    this.size = 232,
    this.padding = 12,
  });

  /// The server-issued credential, verbatim. Typed as [ValidatedBucketCredential]
  /// — NOT a bare `String` — so this widget can ONLY ever be handed a value that
  /// has passed [assertWellFormedBucketCredential]. It never constructs, pads, or
  /// derives credential content; it only paints what the gated seam produced, and
  /// the compiler now guarantees an ungated string cannot reach it (RF037-C).
  final ValidatedBucketCredential credential;

  final double size;
  final double padding;

  @override
  Widget build(BuildContext context) {
    // SQUARE modules, unlike the magnet QR's smooth ones. A real credential
    // (`ZUKA:BKT:v1:<uuid>:<nonce>:<Ed25519 sig>`) is several times longer than
    // a magnet URL, so its symbol is far denser; module rounding costs the most
    // precisely when modules are smallest, on precisely the cheap gate cameras
    // this is aimed at. Prettiness loses to the door.
    return ZukaQrCode(
      data: credential.value,
      size: size,
      padding: padding,
      modules: ZukaQrModules.square,
      chipRadius: 12,
    );
  }
}

/// The one motion the credential is allowed: a **constant-rate** cosmetic
/// shimmer around the code.
///
/// It is a compile-time constant and it is the SAME for every bucket, in every
/// state, for every Person — [kBucketShimmerPeriod], which is now the named
/// motion token [ZukaMotion.credentialBreath] (zuka-designer ruling R2,
/// LIVING_DOC §22 · RF037-8: it belonged in the token system, and a token is
/// still a compile-time constant). That is a security
/// property, not a style choice. Rotation cadence is state-change-driven and
/// must never become a client-visible channel (design §3.2 / §6, trust-state
/// non-exposure): so there is no countdown, no next-rotation time, no freshness
/// indicator, and no manual refresh affordance anywhere on this screen. A
/// shimmer whose rate varied with anything would leak precisely what those rules
/// forbid.
///
/// The child's own opacity is never touched — the code itself must stay at full
/// contrast for the camera. Only the decorative ring breathes.
const Duration kBucketShimmerPeriod = ZukaMotion.credentialBreath;

class BucketShimmer extends StatefulWidget {
  const BucketShimmer({super.key, required this.child});

  final Widget child;

  @override
  State<BucketShimmer> createState() => _BucketShimmerState();
}

class _BucketShimmerState extends State<BucketShimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: kBucketShimmerPeriod,
    value: 1.0,
  );

  @override
  void initState() {
    super.initState();
    // Same reduce-motion gate the feed skeleton uses: an infinite controller
    // would otherwise leave a pending timer in golden/widget tests and burn
    // battery on the Africa-first target.
    if (!zukaReduceMotion) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) => Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            // NEUTRAL, not `emberGold` (zuka-designer ruling R1, LIVING_DOC §22
            // · RF037-8). Gold is the ratified energy/action colour
            // (`zuka_colors.dart`) and a credential ring is not an action — in
            // UPCOMING a gold ring would say "act now" while the lede says "Not
            // yet". Not `success` green either: green reads as *valid*, and the
            // phone must never assert a verdict only the server can make.
            color: ZukaColors.ink4.withValues(alpha: 0.10 + 0.22 * _c.value),
            width: 1.5,
          ),
        ),
        child: child,
      ),
      child: widget.child,
    );
  }
}
