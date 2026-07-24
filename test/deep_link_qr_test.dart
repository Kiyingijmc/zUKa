import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zuka/features/templates/deep_link.dart';
import 'package:zuka/features/templates/deep_link_qr.dart';

void main() {
  testWidgets('renders a scannable QR for the gathering magnet url', (t) async {
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: DeepLinkQr(url: zukaGatheringUrl('ZKA_GATH_1'), size: 88)),
    ));
    expect(t.takeException(), isNull);
    // The magnet renders through the single pretty_qr_code seam (payload correctness
    // is covered by deep_link_test; here we prove the widget builds a real QR view).
    expect(find.byType(PrettyQrView), findsOneWidget);
  });

  testWidgets('renders at a tiny on-ticket size without exception (36px)', (t) async {
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: DeepLinkQr(url: zukaGatheringUrl('ZKA_GATH_2'), size: 36, padding: 2)),
    ));
    expect(t.takeException(), isNull);
    expect(find.byType(PrettyQrView), findsOneWidget);
  });
}
