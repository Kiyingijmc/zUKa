import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_booths_models.dart';
import 'vendor_menu_models.dart';

/// The vendor hub Menu tab's read/write surface (F045 · C2). Wraps TWO real,
/// unmodified backend RPCs — `import_menu_template` (S022) and
/// `push_menu_template_to_live` (S075/ADR-035 O1) — plus two RLS-scoped direct
/// table reads and one existing read RPC (`my_vendor_booths`, S077).
///
/// **No backend work belongs to C2**: this layer only consumes what S022/S075/S077
/// already ship. RPCs go through [ZukaRpcClient]; table reads are done HERE (the
/// one place raw `_supabase` access is allowed), mapping every failure to a
/// [ZukaRpcException] exactly like an RPC so offline/error states key off
/// `isNetwork` — the same discipline as `VendorBoothsRepository`.
///
/// Kept separate from `VendorRepository` (the F009/F032/C-track console + orders
/// code, RPC-only) because the Menu tab needs direct table reads; kept separate
/// from `VendorBoothsRepository` because that is the DURABLE booth manager and
/// this is the per-event snapshot.
class VendorMenuRepository {
  VendorMenuRepository(this._rpc, this._supabase);

  final ZukaRpcClient _rpc;
  final SupabaseClient _supabase;

  /// Everything the Menu tab renders for one `(team, gathering)`, resolved in the
  /// fewest reads: the live snapshot alone in the common case (ONE table read),
  /// and only on a first visit (no snapshot) the two extra reads the import
  /// affordance needs. Africa-first: the hot path costs one round trip.
  Future<VendorEventMenuView> loadEventMenu({
    required String gatheringId,
    required String vendorTeamId,
  }) async {
    final live = await _selectEventMenu(
      gatheringId: gatheringId,
      vendorTeamId: vendorTeamId,
    );
    if (live != null) return VendorEventMenuView(live: live);

    // First visit — offer an import. Scope the offer to the acting team's OWN
    // company: `import_menu_template` raises `42501` for a template from another
    // company the caller happens to also belong to, so a cross-company lineage is
    // never offered as a dead end.
    final companyId = await _selectTeamCompanyId(vendorTeamId);
    final booths = await _listMyBooths();
    return VendorEventMenuView(
      importable: [
        for (final b in booths)
          if (b.vendorCompanyId == companyId) b,
      ],
    );
  }

  /// The `(team, gathering)` snapshot, or `null` when nothing has been imported
  /// yet. A DIRECT RLS-scoped read of `vendor_event_menu` (`GRANT SELECT
  /// authenticated`; policy `vendor_event_menu_select_owner_or_member` scopes it
  /// to the caller's own companies' teams) — there is no read RPC for it, and
  /// `vendor_feed` is the attendee-side path, not this one. The table's UNIQUE
  /// `(vendor_team_id, gathering_id)` guarantees at most one row.
  Future<VendorEventMenu?> _selectEventMenu({
    required String gatheringId,
    required String vendorTeamId,
  }) {
    return _guardTableRead<VendorEventMenu?>('vendor_event_menu.select', () async {
      final rows = await _supabase
          .from('vendor_event_menu')
          .select(
            'id,source_template_id,source_template_version,items,imported_at',
          )
          .eq('vendor_team_id', vendorTeamId)
          .eq('gathering_id', gatheringId)
          .limit(1)
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      final list = (rows as List).cast<Map<String, dynamic>>();
      if (list.isEmpty) return null;
      return VendorEventMenu.fromRow(list.first);
    });
  }

  /// The acting team's `vendor_company_id` — a DIRECT RLS-scoped read of
  /// `vendor_team` (the same client-visible company-id source the booths manager
  /// uses; `vendor_company`'s own SELECT is REVOKEd). The caller reached this code
  /// path only because `vendor_console_context` resolved an own-company team, so a
  /// missing row is a contract violation, surfaced generically rather than
  /// silently offering every company's booths.
  Future<String> _selectTeamCompanyId(String vendorTeamId) {
    return _guardTableRead<String>('vendor_team.select', () async {
      final rows = await _supabase
          .from('vendor_team')
          .select('vendor_company_id')
          .eq('id', vendorTeamId)
          .limit(1)
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      final list = (rows as List).cast<Map<String, dynamic>>();
      if (list.isEmpty) {
        throw const ZukaRpcException(
          userMessage: 'Something went wrong — try again.',
        );
      }
      return list.first['vendor_company_id'] as String;
    });
  }

  /// `my_vendor_booths()` (S077) → one row per ACTIVE lineage across the caller's
  /// companies. Unbounded by design (the plan cap bounds it); the caller filters
  /// to the acting team's company. Zero rows = the honest "no booths yet" state.
  Future<List<VendorBooth>> _listMyBooths() async {
    final raw = await _rpc.call('my_vendor_booths');
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.map(VendorBooth.fromRow).toList(growable: false);
  }

  /// `import_menu_template(template, gathering, team)` — the FIRST import of a
  /// booth into this event, freezing its items into a new snapshot. Supersede-by-
  /// replace server-side, so a repeat is effectively idempotent, but it is a real
  /// write: no auto-retry (ADR-021) — a network-ambiguous import MAY have landed,
  /// and the tab re-reads rather than blind-resubmitting.
  ///
  /// Argument order matches the LIVE signature `import_menu_template(
  /// p_menu_template_id, p_gathering_id, p_vendor_team_id)` (20260708100001:185-189)
  /// — named params, so order is documentary, but pinned here so a signature drift
  /// is caught in review.
  Future<void> importMenu({
    required String templateId,
    required String gatheringId,
    required String vendorTeamId,
  }) async {
    await _rpc.call('import_menu_template', params: {
      'p_menu_template_id': templateId,
      'p_gathering_id': gatheringId,
      'p_vendor_team_id': vendorTeamId,
    });
  }

  /// `push_menu_template_to_live(team, gathering)` (ADR-035 O1) — refresh an
  /// EXISTING snapshot from the booth lineage's current active version. Requires a
  /// prior import: with no snapshot it raises `no_data_found`, which is why the
  /// tab never offers this action in the first-visit state.
  ///
  /// Unlike `VendorBoothsRepository.pushToLive` (which resolves the team from a
  /// gathering id because the booths manager holds no team), the hub already has
  /// the acting team from `vendor_console_context` — so this passes it straight
  /// through, one RPC instead of two.
  Future<void> pushToLive({
    required String vendorTeamId,
    required String gatheringId,
  }) async {
    await _rpc.call('push_menu_template_to_live', params: {
      'p_vendor_team_id': vendorTeamId,
      'p_gathering_id': gatheringId,
    });
  }

  /// Run a direct table read with the RPC-path error contract: PostgREST errors go
  /// through [ZukaRpcClient.mapPostgrestError], offline/timeout become `isNetwork`
  /// exceptions, and ANY other throw (a cast failure, a contract violation) becomes
  /// a mapped generic one — so nothing can escape a caller's
  /// `on ZukaRpcException` catch. Mirrors `OrganiserRepository.listMyTiers` /
  /// `VendorBoothsRepository`, factored once instead of per-read.
  Future<T> _guardTableRead<T>(String surface, Future<T> Function() body) async {
    try {
      return await body();
    } on ZukaRpcException catch (_) {
      rethrow;
    } on PostgrestException catch (e, st) {
      throw ZukaRpcClient.mapPostgrestError(surface, e, st);
    } on SocketException {
      throw const ZukaRpcException(
        userMessage: "You're offline — showing what we can.",
        isNetwork: true,
      );
    } on TimeoutException {
      throw const ZukaRpcException(
        userMessage: 'The network is slow right now — try again in a moment.',
        isNetwork: true,
      );
    } catch (_) {
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
  }
}
