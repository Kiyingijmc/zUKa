import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/templates/template_spec.dart';
import 'package:zuka/features/templates/template_fill.dart';

TemplateSpec _spec() => TemplateSpec.fromJson(const {
      'layout': 'poster.4x5',
      'slots': [
        {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title', 'maxLen': 10},
        {'id': 'datetime', 'kind': 'text', 'editable': false, 'source': 'gathering.starts_at'},
        {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
      ],
    });

void main() {
  const data = {'gathering.title': 'Real Title', 'gathering.starts_at': 'Fri 8pm'};

  test('an editable slot prefers the user fill', () {
    final v = resolveSlot(_spec(), TemplateFill.fromJson(const {'title': 'Mine'}), data, 'title');
    expect(v, 'Mine');
  });

  test('an editable slot falls back to gathering data when unfilled', () {
    expect(resolveSlot(_spec(), const TemplateFill({}), data, 'title'), 'Real Title');
  });

  test('a NON-editable slot ignores the fill entirely', () {
    final v = resolveSlot(
        _spec(), TemplateFill.fromJson(const {'datetime': 'HACKED'}), data, 'datetime');
    expect(v, 'Fri 8pm', reason: 'locked slots must not be overridable by fill');
  });

  test('maxLen truncates an over-long fill', () {
    final v = resolveSlot(
        _spec(), TemplateFill.fromJson(const {'title': 'way way way too long'}), data, 'title');
    expect(v!.length, 10);
  });

  test('a locked slot cannot be overridden even if the spec also marks it editable', () {
    // Defence in depth: `locked` wins over a contradictory `editable: true`, so a
    // malformed/hostile spec cannot open a structurally locked region to fill.
    final contradictory = TemplateSpec.fromJson(const {
      'layout': 'poster.4x5',
      'slots': [
        {'id': 'brandmark', 'kind': 'text', 'editable': true, 'locked': true, 'source': 'gathering.title'},
      ],
    });
    final v = resolveSlot(
        contradictory, TemplateFill.fromJson(const {'brandmark': 'HACKED'}), data, 'brandmark');
    expect(v, 'Real Title');
  });

  test('an unknown slot id resolves to null', () {
    expect(resolveSlot(_spec(), const TemplateFill({}), data, 'nope'), isNull);
  });
}
