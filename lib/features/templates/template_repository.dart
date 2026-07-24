import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import 'template_spec.dart';

/// One row of the ZUKA-authored template catalog (`resource_template`, ADR-037).
class ResourceTemplate {
  const ResourceTemplate({
    required this.id,
    required this.name,
    required this.resourceType,
    required this.spec,
  });

  final String id;
  final String name;
  final String resourceType;
  final TemplateSpec spec;

  /// Parse one catalog row. Throws [FormatException] via [TemplateSpec.fromJson]
  /// if the row's spec declares a forbidden QR painter.
  static ResourceTemplate fromRow(Map<String, dynamic> row) => ResourceTemplate(
        id: row['id'] as String,
        name: row['name'] as String,
        resourceType: row['resource_type'] as String,
        spec: TemplateSpec.fromJson(Map<String, dynamic>.from(row['spec'] as Map)),
      );

  /// Map catalog rows to models, **dropping** any row whose spec is malformed or
  /// violates the painter invariant rather than failing the whole picker. A single
  /// bad seed must never blank the template list — the others still render.
  static List<ResourceTemplate> parseRows(List<dynamic> rows) {
    final out = <ResourceTemplate>[];
    for (final r in rows) {
      try {
        out.add(fromRow(Map<String, dynamic>.from(r as Map)));
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
    return out;
  }
}

/// Reads the ZUKA template catalog and writes a gathering's chosen style.
///
/// The write goes through [ZukaRpcClient] to the single organiser-gated RPC
/// (`set_gathering_resource`) — never a raw table write, and never a raw
/// `supabase.rpc` outside this layer (the RPC-contract discipline).
class TemplateRepository {
  TemplateRepository(this._rpc, this._supabase);

  final ZukaRpcClient _rpc;
  final SupabaseClient _supabase;

  /// Active ZUKA-authored templates for a surface, e.g. `'poster'`.
  /// RLS already restricts this to `authorship = 'zuka' AND is_active`.
  Future<List<ResourceTemplate>> listTemplates(String resourceType) async {
    final rows = await _supabase
        .from('resource_template')
        .select('id, name, resource_type, spec')
        .eq('resource_type', resourceType)
        .eq('is_active', true)
        .order('name');
    return ResourceTemplate.parseRows(rows as List<dynamic>);
  }

  /// Bind a template (+ its bounded fill) to a gathering's surface.
  /// The backend re-verifies the caller is the organiser and rejects a template
  /// that does not belong to that surface.
  Future<String?> setGatheringResource({
    required String gatheringId,
    required String resourceType,
    required String templateId,
    Map<String, String> fill = const {},
  }) async {
    final res = await _rpc.call('set_gathering_resource', params: {
      'p_gathering_id': gatheringId,
      'p_resource_type': resourceType,
      'p_template_id': templateId,
      'p_fill': fill,
    });
    if (res is String) return res;
    if (res is List && res.isNotEmpty) {
      final first = res.first;
      if (first is String) return first;
      if (first is Map) return first.values.first?.toString();
    }
    return null;
  }
}
