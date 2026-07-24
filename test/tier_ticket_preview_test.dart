import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zuka/features/discovery/gathering_detail.dart';
import 'package:zuka/features/templates/template_repository.dart';
import 'package:zuka/features/templates/ticket_preview_providers.dart';
import 'package:zuka/features/templates/ticket_renderer.dart';
import 'package:zuka/features/templates/tier_ticket_preview.dart';

ResourceTemplate _ticketTemplate(String cls) => ResourceTemplate.fromRow({
      'id': 'tpl-$cls',
      'name': 'stub_$cls',
      'resource_type': 'ticket_preview',
      'spec': {
        'layout': 'ticket.stub',
        'palette': cls == 'table' ? 'kampala_forest' : 'ink',
        'tier_class': cls,
        'slots': [
          {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': 'deeplink'},
        ],
        'brandLaw': {'noCoral': true},
      },
    });

DetailTier _tier({required String cls, int seats = 1, int price = 25000}) => DetailTier(
      id: 't-$cls', name: cls.toUpperCase(), priceUgx: price, isSoldOut: false,
      tierClass: cls, seatsPerUnit: seats,
    );

Widget _host(ProviderContainer c, Widget child) => UncontrolledProviderScope(
      container: c,
      child: MaterialApp(home: Scaffold(body: Center(child: SizedBox(width: 340, child: child)))),
    );

ProviderContainer _containerWith(List<String> classes) => ProviderContainer(overrides: [
      ticketPreviewTemplatesProvider.overrideWith(
        (ref) async => {for (final c in classes) c: _ticketTemplate(c)},
      ),
    ]);

void main() {
  testWidgets('a table tier renders its class ticket: ADMITS 8 + per table', (t) async {
    final c = _containerWith(['table']);
    addTearDown(c.dispose);
    await t.pumpWidget(_host(c, TierTicketPreview(
      gatheringId: 'ZKA_GATH_1',
      tier: _tier(cls: 'table', seats: 8, price: 800000),
      gatheringTitle: 'Nyege Nyege', venueName: 'Alliance Française', whenLabel: 'Fri 8pm',
    )));
    await t.pumpAndSettle();

    expect(find.byType(TicketRenderer), findsOneWidget);
    expect(find.text('ADMITS 8'), findsOneWidget);
    expect(find.text('per table'), findsOneWidget);
    expect(find.text('UGX 800,000'), findsOneWidget);
  });

  testWidgets('a free ordinary tier renders "Free", not "UGX 0"', (t) async {
    final c = _containerWith(['ordinary']);
    addTearDown(c.dispose);
    await t.pumpWidget(_host(c, TierTicketPreview(
      gatheringId: 'ZKA_GATH_1',
      tier: _tier(cls: 'ordinary', price: 0), gatheringTitle: 'X',
    )));
    await t.pumpAndSettle();
    expect(find.text('Free'), findsOneWidget);
    expect(find.textContaining('UGX 0'), findsNothing);
  });

  testWidgets('a tier with no class renders NOTHING (graceful, no regression)', (t) async {
    final c = _containerWith(['ordinary']);
    addTearDown(c.dispose);
    await t.pumpWidget(_host(c, TierTicketPreview(
      gatheringId: 'ZKA_GATH_1',
      tier: const DetailTier(id: 't', name: 'GA', priceUgx: 100, isSoldOut: false),
      gatheringTitle: 'X',
    )));
    await t.pumpAndSettle();
    expect(find.byType(TicketRenderer), findsNothing);
  });

  testWidgets('a class whose template is absent renders NOTHING (no broken UI)', (t) async {
    final c = _containerWith(['ordinary']); // no 'vip' template loaded
    addTearDown(c.dispose);
    await t.pumpWidget(_host(c, TierTicketPreview(
      gatheringId: 'ZKA_GATH_1',
      tier: _tier(cls: 'vip'), gatheringTitle: 'X',
    )));
    await t.pumpAndSettle();
    expect(find.byType(TicketRenderer), findsNothing);
  });
}
