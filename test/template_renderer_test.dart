import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/templates/template_fill.dart';
import 'package:pretty_qr_code/pretty_qr_code.dart';
import 'package:zuka/features/templates/template_renderer.dart';
import 'package:zuka/features/templates/template_spec.dart';

TemplateSpec _spec({String palette = 'midnight'}) => TemplateSpec.fromJson({
      'layout': 'poster.4x5',
      'palette': palette,
      'slots': const [
        {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title'},
        {'id': 'datetime', 'kind': 'text', 'editable': false, 'source': 'gathering.starts_at'},
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
      ],
      'brandLaw': const {'noCoralOnPosters': true},
    });

const _data = {'gathering.title': 'Fallback', 'gathering.starts_at': 'Fri 8pm'};

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('renders the resolved slot values', (t) async {
    await t.pumpWidget(_host(TemplateRenderer(
      spec: _spec(),
      fill: TemplateFill.fromJson(const {'title': 'Ovation'}),
      data: _data,
    )));
    expect(find.text('Ovation'), findsOneWidget);
    expect(find.text('Fri 8pm'), findsOneWidget);
    expect(find.text('Fallback'), findsNothing);
  });

  testWidgets('a locked slot ignores the fill even through the renderer', (t) async {
    await t.pumpWidget(_host(TemplateRenderer(
      spec: _spec(),
      fill: TemplateFill.fromJson(const {'datetime': 'HACKED'}),
      data: _data,
    )));
    expect(find.text('Fri 8pm'), findsOneWidget);
    expect(find.text('HACKED'), findsNothing);
  });

  testWidgets('no poster palette renders coral anywhere (A-09 law)', (t) async {
    for (final p in ['midnight', 'emberGold', 'kampalaForest', 'unknown-style']) {
      final palette = paletteFor(p);
      expect(palette.background, isNot(ZukaColors.liveCoral), reason: '$p background');
      expect(palette.foreground, isNot(ZukaColors.liveCoral), reason: '$p foreground');
      expect(palette.accent, isNot(ZukaColors.liveCoral), reason: '$p accent');

      await t.pumpWidget(_host(TemplateRenderer(
        spec: _spec(palette: p),
        fill: const TemplateFill({}),
        data: _data,
      )));
      for (final txt in t.widgetList<Text>(find.byType(Text))) {
        expect(txt.style?.color, isNot(ZukaColors.liveCoral),
            reason: 'A-09 law: no coral on posters ($p)');
      }
    }
  });

  testWidgets('renders completely with NO photo (Africa-first)', (t) async {
    await t.pumpWidget(_host(TemplateRenderer(
      spec: _spec(),
      fill: const TemplateFill({}),
      data: _data,
    )));
    expect(find.byType(Image), findsNothing);
    // Every slot still resolves and the surface is fully painted — the photo is
    // an enhancement, never a requirement.
    expect(find.text('Fallback'), findsOneWidget);
    expect(find.text('Fri 8pm'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('an unknown palette falls back rather than rendering broken', (t) async {
    await t.pumpWidget(_host(TemplateRenderer(
      spec: _spec(palette: 'no-such-palette'),
      fill: const TemplateFill({}),
      data: _data,
    )));
    expect(find.text('Fallback'), findsOneWidget);
  });

  testWidgets('a ticket layout uses the 5:2 stub aspect, poster uses 4:5', (t) async {
    await t.pumpWidget(_host(TemplateRenderer(
      spec: _spec(),
      fill: const TemplateFill({}),
      data: _data,
    )));
    expect(t.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio, 4 / 5);

    final ticket = TemplateSpec.fromJson(const {
      'layout': 'ticket.stub',
      'palette': 'midnight',
      'slots': [
        {'id': 'title', 'kind': 'text', 'editable': false, 'source': 'gathering.title'},
      ],
    });
    await t.pumpWidget(_host(TemplateRenderer(
      spec: ticket,
      fill: const TemplateFill({}),
      data: _data,
    )));
    expect(t.widget<AspectRatio>(find.byType(AspectRatio)).aspectRatio, 5 / 2);
  });

  testWidgets('T3: a poster with a magnet url + qr slot renders a corner QR', (t) async {
    final spec = TemplateSpec.fromJson(const {
      'layout': 'poster.4x5', 'palette': 'midnight',
      'slots': [
        {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title'},
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
      ],
      'brandLaw': {'noCoralOnPosters': true},
    });
    await t.pumpWidget(_host(TemplateRenderer(
      spec: spec, fill: const TemplateFill({}),
      data: const {'gathering.title': 'X'}, deepLinkUrl: 'https://zukaapp.com/g/ZKA_GATH_1',
    )));
    expect(find.byType(PrettyQrView), findsOneWidget);
  });
}
