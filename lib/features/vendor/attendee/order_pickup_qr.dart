import 'package:flutter/widgets.dart';

import '../../../core/widgets/zuka_qr.dart';

/// The ONE widget that renders a vendor order's **pickup token** (F046 · B2).
///
/// The THIRD ZUKA QR policy surface, and the one whose arrival triggered
/// ADR-034's standing rule (`ADR-034-client-dependency-pile.md:250`) — so the
/// painter lives in [ZukaQrCode] and this file states only what is true of a
/// pickup token. It is deliberately neither of the other two:
///
///   * not `DeepLinkQr` — a magnet is a public funnel a stranger may photograph;
///     a pickup token is the key `collect_vendor_order` binds a handover by.
///   * not `BucketQr` — that is the DOOR (ADR-036, an Ed25519-signed credential
///     at gate size). This is a food counter, and its payload is a bare UUID.
///
/// Encodes `vendor_order.order_qr_token` **verbatim** — a UUID the server minted
/// at placement. This widget never constructs, derives, or reformats it.
///
/// **Money-blind (SOUL red line 4).** Scanning this marks the order COLLECTED;
/// it asserts a HANDOVER, never a payment. The buyer pays the vendor directly at
/// that same moment and ZUKA is blind to it — so nothing on or around this code
/// may read as proof of payment.
class OrderPickupQr extends StatelessWidget {
  const OrderPickupQr({
    super.key,
    required this.orderQrToken,
    this.size = 200,
    this.padding = 12,
  });

  /// `vendor_order.order_qr_token`, exactly as the RPC returned it.
  final String orderQrToken;

  final double size;
  final double padding;

  @override
  Widget build(BuildContext context) {
    // SQUARE modules, like the credential's and unlike the magnet's. The payload
    // is short, but the scanner here is a vendor's own cheap phone in a crowd,
    // often one-handed over a counter — the same reasoning that keeps the door's
    // modules square applies, and rounding buys nothing at this size.
    //
    // Smaller than the gate credential (200 vs 232): this is read across a
    // counter at arm's length, not held up at a gate, and the confirmation
    // screen has copy that must stay on one screen on a small Android.
    return ZukaQrCode(
      data: orderQrToken,
      size: size,
      padding: padding,
      modules: ZukaQrModules.square,
      chipRadius: 12,
    );
  }
}
