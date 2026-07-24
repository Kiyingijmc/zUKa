import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/templates/template_providers.dart';
import 'package:zuka/features/templates/template_renderer.dart';
import 'package:zuka/features/templates/template_repository.dart';
import 'package:zuka/features/templates/template_picker_screen.dart';

/// T1 — the A-09 picker: renders one preview per ZUKA style and binds the tapped
/// one through the repository (which the backend gates to the organiser).
class _FakeRepo implements TemplateRepository {
  int calls = 0;
  String? lastTemplateId;
  String? lastGatheringId;
  Map<String, String>? lastFill;

  @override
  Future<List<ResourceTemplate>> listTemplates(String resourceType) async =>
      throw UnimplementedError();

  @override
  Future<String?> setGatheringResource({
    required String gatheringId,
    required String resourceType,
    required String templateId,
    Map<String, String> fill = const {},
  }) async {
    calls++;
    lastGatheringId = gatheringId;
    lastTemplateId = templateId;
    lastFill = fill;
    return 'binding-1';
  }
}

ResourceTemplate _tpl(String id, String name) => ResourceTemplate.fromRow({
      'id': id,
      'name': name,
      'resource_type': 'poster',
      'spec': {
        'layout': 'poster.4x5',
        'palette': name,
        'slots': [
          {'id': 'title', 'kind': 'text', 'editable': true, 'source': 'fill|gathering.title'},
          {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
        ],
        'brandLaw': {'noCoralOnPosters': true},
      },
    });

Widget _host(ProviderContainer c) => UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(
        home: TemplatePickerScreen(
          args: TemplatePickerArgs(gatheringId: 'g1', title: 'Ovation'),
        ),
      ),
    );

void main() {
  testWidgets('renders one preview per ZUKA style, filled with the real title',
      (t) async {
    // A tall surface so the lazy ListView builds all three previews (three 4:5
    // posters exceed the default 800px test fold).
    t.view.physicalSize = const Size(400, 2000);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    final c = ProviderContainer(overrides: [
      posterTemplatesProvider.overrideWith(
          (ref) async => [_tpl('1', 'midnight'), _tpl('2', 'ember_gold'), _tpl('3', 'kampala_forest')]),
    ]);
    addTearDown(c.dispose);

    await t.pumpWidget(_host(c));
    await t.pumpAndSettle();

    expect(find.byType(TemplateRenderer), findsNWidgets(3));
    expect(find.text('Ovation'), findsWidgets); // the real title, not invented data
    expect(find.text('midnight'), findsOneWidget);
  });

  testWidgets('tapping a style opens the customize sheet; "Use this style" binds it',
      (t) async {
    final repo = _FakeRepo();
    final c = ProviderContainer(overrides: [
      templateRepositoryProvider.overrideWithValue(repo),
      posterTemplatesProvider.overrideWith((ref) async => [_tpl('t-mid', 'midnight')]),
    ]);
    addTearDown(c.dispose);

    await t.pumpWidget(_host(c));
    await t.pumpAndSettle();

    // Tap the style → the customize sheet opens (no RPC yet).
    await t.tap(find.byType(TemplateRenderer).first);
    await t.pumpAndSettle();
    expect(find.text('Make it yours'), findsOneWidget);
    expect(repo.calls, 0);

    // "Use this style" WITHOUT changing the headline → empty fill (auto-fill stays live).
    await t.tap(find.text('Use this style'));
    await t.pumpAndSettle();
    expect(repo.calls, 1);
    expect(repo.lastTemplateId, 't-mid');
    expect(repo.lastGatheringId, 'g1');
    expect(repo.lastFill, isEmpty);
  });

  testWidgets('T4a: editing the headline persists it as the bounded fill', (t) async {
    final repo = _FakeRepo();
    final c = ProviderContainer(overrides: [
      templateRepositoryProvider.overrideWithValue(repo),
      posterTemplatesProvider.overrideWith((ref) async => [_tpl('t-mid', 'midnight')]),
    ]);
    addTearDown(c.dispose);

    await t.pumpWidget(_host(c));
    await t.pumpAndSettle();
    await t.tap(find.byType(TemplateRenderer).first);
    await t.pumpAndSettle();

    await t.enterText(find.byType(TextField), 'A Very Late Night');
    await t.pump();
    await t.tap(find.text('Use this style'));
    await t.pumpAndSettle();

    expect(repo.lastFill, {'title': 'A Very Late Night'});
  });

  testWidgets('shows a retryable message on load error', (t) async {
    final c = ProviderContainer(overrides: [
      posterTemplatesProvider.overrideWith((ref) async => throw Exception('net')),
    ]);
    addTearDown(c.dispose);

    await t.pumpWidget(_host(c));
    await t.pumpAndSettle();

    expect(find.text('Try again'), findsOneWidget);
  });
}
