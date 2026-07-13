import 'package:flutter/widgets.dart';

import '../theme/zuka_colors.dart';
import '../theme/zuka_typography.dart';

/// **THE money renderer, defined once** (living doc, 2026-07-10). `price_ugx` is
/// whole shillings (BIGINT integer UGX — UGX has no working subunit, so the
/// Edge Function passes it to Flutterwave unconverted). This is the first code
/// surface that renders a price; the attendee-side TierRow reuses it.
///
/// The **PriceText law**: `0` renders **"Free"** (a neutral pill), never
/// "UGX 0"; a positive amount renders `UGX 25,000` — thousands-separated, no
/// decimals. No strikethroughs, no "was/now" theatre (Vol 16). The client NEVER
/// computes or edits an amount — it only formats a server integer.
class PriceText extends StatelessWidget {
  const PriceText(this.priceUgx, {super.key, this.style, this.freeStyle});

  /// Whole shillings. Must be >= 0 (a negative is a caller bug — the parser and
  /// the RPC both reject it before it could reach here).
  final int priceUgx;

  /// Style for a priced amount. Defaults to the body money style.
  final TextStyle? style;

  /// Style for the "Free" label. Defaults to a muted caption.
  final TextStyle? freeStyle;

  @override
  Widget build(BuildContext context) {
    if (priceUgx == 0) {
      return Text(
        'Free',
        style: freeStyle ??
            ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
      );
    }
    return Text(
      'UGX ${groupThousands(priceUgx)}',
      style: style ?? ZukaTypography.body.copyWith(color: ZukaColors.ink5),
    );
  }
}

/// Hand-rolled thousands grouping in pure Dart — deliberately NOT
/// `intl`/`NumberFormat`, which would be a new dependency (ADR-016: propose via
/// ADR, never add silently in a session). UGX has no subunit, so this is only
/// ever integer grouping.
///
/// `25000 → "25,000"`, `5000 → "5,000"`, `100 → "100"`. Negative input is a
/// caller bug (prices are >= 0 everywhere upstream); it is grouped by magnitude
/// with the sign preserved rather than crashing.
String groupThousands(int value) {
  final neg = value < 0;
  final digits = value.abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buf.write(',');
    buf.write(digits[i]);
  }
  return neg ? '-$buf' : buf.toString();
}
