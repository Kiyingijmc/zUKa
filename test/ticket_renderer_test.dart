import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/templates/template_spec.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zuka/features/templates/ticket_renderer.dart';

TemplateSpec _spec(String cls) => TemplateSpec.fromJson({
      'layout': 'ticket.stub',
      'palette': cls == 'table' ? 'kampala_forest' : 'ink',
      'tier_class': cls,
      'structure': const {'stub': 'right', 'tear': 'dashed'},
      'slots': const [
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
      ],
      'brandLaw': const {'noCoral': true},
    });

Map<String, String?> _data({String price = 'UGX 25,000', String? note}) => {
      'tier_name': 'GA',
      'title': 'Nyege Nyege Warm-Up',
      'meta': 'Fri 25 Jul · 8:00pm · Alliance Française',
      'price': price,
      'priceNote': note,
    };

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(body: Center(child: SizedBox(width: 320, child: child))),
      ),
    );

void main() {
  testWidgets('all four classes render without exception at 320 wide', (t) async {
    for (final cls in ['ordinary', 'vip', 'table', 'vendor']) {
      await t.pumpWidget(_host(TicketRenderer(spec: _spec(cls), data: _data(), seatsPerUnit: 1)));
      expect(t.takeException(), isNull, reason: '$cls threw');
      expect(find.text('Open in ZUKA'), findsOneWidget, reason: '$cls stub label');
    }
  });

  testWidgets('ADMIT 1 for a single seat; ADMITS 8 for a table', (t) async {
    await t.pumpWidget(_host(TicketRenderer(spec: _spec('ordinary'), data: _data(), seatsPerUnit: 1)));
    expect(find.text('ADMIT 1'), findsOneWidget);

    await t.pumpWidget(_host(TicketRenderer(
      spec: _spec('table'),
      data: _data(price: 'UGX 800,000', note: 'per table'),
      seatsPerUnit: 8,
    )));
    expect(find.text('ADMITS 8'), findsOneWidget);
    expect(find.text('per table'), findsOneWidget);
  });

  testWidgets('the QR is a non-scannable placeholder labelled "Open in ZUKA" — never entry copy',
      (t) async {
    await t.pumpWidget(_host(TicketRenderer(spec: _spec('ordinary'), data: _data(), seatsPerUnit: 1)));
    expect(find.text('Open in ZUKA'), findsOneWidget);
    expect(find.textContaining('Scan to enter'), findsNothing);
    expect(find.textContaining('Admit at door'), findsNothing);
  });

  testWidgets('no ticket class renders coral anywhere', (t) async {
    for (final cls in ['ordinary', 'vip', 'table', 'vendor']) {
      await t.pumpWidget(_host(TicketRenderer(spec: _spec(cls), data: _data(), seatsPerUnit: 1)));
      for (final txt in t.widgetList<Text>(find.byType(Text))) {
        expect(txt.style?.color, isNot(ZukaColors.liveCoral), reason: '$cls text coral');
      }
    }
  });

  testWidgets('renders the price verbatim from data (canonical money string)', (t) async {
    await t.pumpWidget(_host(TicketRenderer(
      spec: _spec('vip'), data: _data(price: 'UGX 120,000'), seatsPerUnit: 1)));
    expect(find.text('UGX 120,000'), findsOneWidget);
  });

  testWidgets('reduce-motion (lite) drops the VIP die-cut clip + gradient, still renders',
      (t) async {
    await t.pumpWidget(_host(
      TicketRenderer(spec: _spec('vip'), data: _data(), seatsPerUnit: 1),
      reduceMotion: true,
    ));
    expect(t.takeException(), isNull);
    expect(find.text('Open in ZUKA'), findsOneWidget);
  });

  testWidgets('T3: a magnet url renders a real scannable QR (not the placeholder)', (t) async {
    await t.pumpWidget(_host(TicketRenderer(
      spec: _spec('ordinary'), data: _data(), seatsPerUnit: 1,
      deepLinkUrl: 'https://zukaapp.com/g/ZKA_GATH_1',
    )));
    expect(find.byType(PrettyQrView), findsOneWidget);
    expect(find.text('Open in ZUKA'), findsOneWidget); // still the magnet label, never entry
  });

  testWidgets('T3: no magnet url → the non-scannable placeholder, no PrettyQrView', (t) async {
    await t.pumpWidget(_host(TicketRenderer(spec: _spec('ordinary'), data: _data(), seatsPerUnit: 1)));
    expect(find.byType(PrettyQrView), findsNothing);
  });
}
