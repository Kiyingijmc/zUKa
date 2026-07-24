import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:zuka/core/rpc/zuka_rpc_client.dart';
import 'package:zuka/features/templates/template_repository.dart';

/// T1 — the template catalog boundary: the write passes the four RPC params to the
/// single organiser-gated RPC, and row parsing drops a poisoned seed rather than
/// blanking the whole picker.
final _dummy = SupabaseClient('http://localhost', 'k');

class _StubRpc extends ZukaRpcClient {
  _StubRpc({this.result = const []}) : super(_dummy);

  Object result;
  String? lastFn;
  Map<String, dynamic>? lastParams;

  @override
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async {
    lastFn = fn;
    lastParams = params;
    return result;
  }
}

Map<String, dynamic> _row(String id, String name, {String painter = 'deeplink'}) => {
      'id': id,
      'name': name,
      'resource_type': 'poster',
      'spec': {
        'layout': 'poster.4x5',
        'palette': 'midnight',
        'slots': [
          {'id': 'qr', 'kind': 'qr', 'editable': false, 'locked': true, 'painter': painter},
        ],
        'brandLaw': {'noCoralOnPosters': true},
      },
    };

void main() {
  group('setGatheringResource', () {
    test('calls the organiser-gated RPC with the four named params', () async {
      final rpc = _StubRpc(result: 'binding-1');
      final id = await TemplateRepository(rpc, _dummy).setGatheringResource(
        gatheringId: 'g1',
        resourceType: 'poster',
        templateId: 't1',
        fill: const {'title': 'Ovation'},
      );

      expect(rpc.lastFn, 'set_gathering_resource');
      expect(rpc.lastParams, {
        'p_gathering_id': 'g1',
        'p_resource_type': 'poster',
        'p_template_id': 't1',
        'p_fill': {'title': 'Ovation'},
      });
      expect(id, 'binding-1');
    });

    test('defaults fill to empty rather than sending null', () async {
      final rpc = _StubRpc(result: 'b');
      await TemplateRepository(rpc, _dummy).setGatheringResource(
        gatheringId: 'g1',
        resourceType: 'poster',
        templateId: 't1',
      );
      expect(rpc.lastParams!['p_fill'], <String, String>{});
    });

    test('unwraps a single-row list result', () async {
      final rpc = _StubRpc(result: ['binding-2']);
      final id = await TemplateRepository(rpc, _dummy).setGatheringResource(
        gatheringId: 'g1', resourceType: 'poster', templateId: 't1');
      expect(id, 'binding-2');
    });
  });

  group('ResourceTemplate.parseRows', () {
    test('maps catalog rows to models', () {
      final list = ResourceTemplate.parseRows([_row('1', 'midnight'), _row('2', 'ember_gold')]);
      expect(list.map((e) => e.name), ['midnight', 'ember_gold']);
      expect(list.first.spec.layout, 'poster.4x5');
      expect(list.first.spec.noCoralOnPosters, isTrue);
    });

    test('DROPS a row whose spec declares the credential painter, keeping the rest',
        () {
      final list = ResourceTemplate.parseRows([
        _row('1', 'midnight'),
        _row('2', 'poisoned', painter: 'credential'),
        _row('3', 'kampala_forest'),
      ]);
      expect(list.map((e) => e.name), ['midnight', 'kampala_forest'],
          reason: 'one bad seed must not blank the whole picker');
    });

    test('drops a structurally malformed row without throwing', () {
      final list = ResourceTemplate.parseRows([
        {'id': 'x'}, // missing name/resource_type/spec
        _row('1', 'midnight'),
      ]);
      expect(list.map((e) => e.name), ['midnight']);
    });
  });
}
