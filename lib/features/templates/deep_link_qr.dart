import 'package:flutter/widgets.dart';

import '../../core/widgets/zuka_qr.dart';

/// The ONE widget that renders a scannable **magnet** QR (ADR-034 addendum).
/// Every template's deep-link magnet renders through this.
///
/// It no longer touches `pretty_qr_code` directly. F037 added a second surface
/// (`features/tickets/bucket_qr.dart`, the Smart Bucket credential) and F046 a
/// third (`features/vendor/attendee/order_pickup_qr.dart`, the vendor pickup
/// token) — which is precisely the trigger ADR-034's standing rule names, so the
/// painter now lives behind [ZukaQrCode] and this file is a POLICY widget on top
/// of it. Swapping the QR package touches the seam alone; what stays here is the
/// magnet's own render settings, which must be allowed to differ from a
/// credential's (a magnet is a public funnel a stranger may photograph).
///
/// It paints dark modules on a **light chip** (QR contrast is non-negotiable — the
/// templates are dark, so the code sits on an ink5 field like a real paper ticket QR).
/// It encodes a **magnet** URL only (the https universal link) — never a credential;
/// the access QR is Smart-Bucket-only (ADR-036).
class DeepLinkQr extends StatelessWidget {
  const DeepLinkQr({
    super.key,
    required this.url,
    this.size = 88,
    this.padding = 4,
  });

  /// The https magnet (from `deep_link.dart`). Any camera funnels to app/store.
  final String url;
  final double size;
  final double padding;

  @override
  Widget build(BuildContext context) {
    // SMOOTH modules on a SHARP chip: a magnet URL is a short, sparse payload,
    // so rounding costs it nothing at on-artifact size, and the square chip sits
    // flush in a printed template.
    return ZukaQrCode(
      data: url,
      size: size,
      padding: padding,
      modules: ZukaQrModules.smooth,
    );
  }
}
