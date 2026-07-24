import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/core/theme/zuka_colors.dart';
import 'package:zuka/features/templates/template_depth.dart';
import 'package:zuka/features/templates/template_fill.dart';
import 'package:zuka/features/templates/template_renderer.dart';
import 'package:zuka/features/templates/template_spec.dart';

const _white = Color(0xFFFFFFFF);
const _black = Color(0xFF000000);

TemplateSpec _spec() => TemplateSpec.fromJson(const {
  'layout': 'poster.4x5',
  'palette': 'midnight',
  'slots': [
    {
      'id': 'title',
      'kind': 'text',
      'editable': true,
      'source': 'fill|gathering.title',
    },
  ],
  'brandLaw': {'noCoralOnPosters': true},
});

void main() {
  group('contrast', () {
    test('black on white is the WCAG maximum (~21:1)', () {
      expect(ZukaTemplateDepth.contrastRatio(_black, _white), closeTo(21, 0.1));
    });

    test('a colour on itself is 1:1', () {
      expect(
        ZukaTemplateDepth.contrastRatio(_white, _white),
        closeTo(1, 0.001),
      );
    });

    test('every seeded palette clears the 4.5:1 body-contrast floor', () {
      for (final name in [
        'midnight',
        'emberGold',
        'kampalaForest',
        'unknown',
      ]) {
        final p = paletteFor(name);
        expect(
          ZukaTemplateDepth.meetsBodyContrast(p.foreground, p.background),
          isTrue,
          reason:
              '$name fg/bg contrast = '
              '${ZukaTemplateDepth.contrastRatio(p.foreground, p.background).toStringAsFixed(2)}',
        );
      }
    });

    test('a hostile pairing (ink4 on ink3) fails the floor', () {
      expect(
        ZukaTemplateDepth.meetsBodyContrast(ZukaColors.ink4, ZukaColors.ink3),
        isFalse,
      );
    });
  });

  group('fidelity tier', () {
    test('decorationFor(full) has the resting shadow + a gradient sheen', () {
      final d = ZukaTemplateDepth.decorationFor(
        paletteFor('midnight'),
        DepthTier.full,
      );
      expect(d.boxShadow, isNotNull);
      expect(d.boxShadow!.single, ZukaTemplateDepth.restShadow);
      expect(d.gradient, isA<LinearGradient>());
      expect(d.border, isNull);
    });

    test(
      'decorationFor(lite) is flat — no shadow, no gradient, a hairline border',
      () {
        final d = ZukaTemplateDepth.decorationFor(
          paletteFor('midnight'),
          DepthTier.lite,
        );
        expect(d.boxShadow, anyOf(isNull, isEmpty));
        expect(d.gradient, isNull);
        expect(d.border, isNotNull);
      },
    );

    testWidgets('resolveTier → full normally, lite under OS reduce-motion', (
      t,
    ) async {
      late DepthTier normal;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              normal = ZukaTemplateDepth.resolveTier(c);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(normal, DepthTier.full);

      late DepthTier reduced;
      await t.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(
              builder: (c) {
                reduced = ZukaTemplateDepth.resolveTier(c);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(reduced, DepthTier.lite);
    });
  });

  group('renderer integration', () {
    testWidgets('wraps in a RepaintBoundary (scroll perf guardrail)', (
      t,
    ) async {
      await t.pumpWidget(
        MaterialApp(
          home: TemplateRenderer(
            spec: _spec(),
            fill: const TemplateFill({}),
            data: const {'gathering.title': 'Ovation'},
          ),
        ),
      );
      expect(find.byType(RepaintBoundary), findsWidgets);
    });
  });
}
