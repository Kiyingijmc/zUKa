import 'package:flutter/widgets.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../../core/theme/zuka_colors.dart';

/// The ONE widget that renders a scannable **magnet** QR (ADR-034 addendum).
/// Every template's deep-link magnet renders through this.
///
/// It is no longer the codebase's only `pretty_qr_code` call site: F037 added
/// `features/tickets/bucket_qr.dart` for the Smart Bucket credential, which is a
/// different security surface with different render settings (square modules for
/// a denser payload). Swapping the QR painter now means touching **two** files —
/// deliberately, because collapsing them would let a magnet and a credential
/// share a code path.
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
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: const BoxDecoration(color: ZukaColors.ink5), // light chip for contrast
        child: Padding(
          padding: EdgeInsets.all(padding),
          child: PrettyQrView.data(
            data: url,
            // Medium EC: enough resilience for a short URL while staying sparse
            // enough to scan at a small on-artifact size on a 2GB-Android photo.
            errorCorrectLevel: QrErrorCorrectLevel.M,
            decoration: const PrettyQrDecoration(
              shape: PrettyQrSmoothSymbol(color: ZukaColors.ink0),
              // Never an embedded brand image: an occluded centre lowers scannability
              // and this is a functional funnel, not decoration.
            ),
          ),
        ),
      ),
    );
  }
}
