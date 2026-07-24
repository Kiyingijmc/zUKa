import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/templates/template_spec.dart';

const _json = {
  'layout': 'poster.4x5',
  'palette': 'midnight',
  'slots': [
    {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title', 'maxLen': 60},
    {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
  ],
  'colorSet': ['midnight', 'ink5'],
  'locked': ['typography', 'spacing', 'qr'],
  'brandLaw': {'noCoralOnPosters': true},
};

void main() {
  test('parses layout, palette and slots', () {
    final spec = TemplateSpec.fromJson(_json);
    expect(spec.layout, 'poster.4x5');
    expect(spec.palette, 'midnight');
    expect(spec.slots.length, 2);
    expect(spec.slotById('title')!.maxLen, 60);
  });

  test('carries the no-coral brand law', () {
    expect(TemplateSpec.fromJson(_json).noCoralOnPosters, isTrue);
  });

  test('a qr slot is always the deeplink painter, never credential', () {
    final qr = TemplateSpec.fromJson(_json).slotById('qr')!;
    expect(qr.painter, 'deeplink');
    expect(qr.locked, isTrue);
    expect(qr.editable, isFalse);
  });

  test('rejects a spec whose qr slot claims the credential painter', () {
    final bad = Map<String, dynamic>.from(_json)
      ..['slots'] = [
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'painter': 'credential'}
      ];
    expect(() => TemplateSpec.fromJson(bad), throwsA(isA<FormatException>()));
  });

  test('parses a ticket_preview spec: tier_class + structure', () {
    final spec = TemplateSpec.fromJson(const {
      'layout': 'ticket.stub',
      'tier_class': 'vip',
      'structure': {'stub': 'right', 'foil': 'emberGold', 'ghost': 'VIP'},
      'slots': [
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
      ],
    });
    expect(spec.tierClass, 'vip');
    expect(spec.structure['foil'], 'emberGold');
    expect(spec.layout, 'ticket.stub');
  });

  test('a poster spec has null tier_class and empty structure', () {
    final spec = TemplateSpec.fromJson(const {'layout': 'poster.4x5', 'slots': []});
    expect(spec.tierClass, isNull);
    expect(spec.structure, isEmpty);
  });
}
