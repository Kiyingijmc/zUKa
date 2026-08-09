import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_booths_models.dart';
import 'vendor_menu_models.dart';

/// The vendor hub Menu tab's read/write surface (F045 · C2). Wraps TWO real,
/// unmodified backend RPCs — `import_menu_template` (S022) and
/// `push_menu_template_to_live` (S075/ADR-035 O1) — plus FOUR RLS-scoped direct
/// table reads (`vendor_event_menu`, `vendor_team`, and RF048-2b's `menu_template`
/// + `gathering`) and one existing read RPC (`my_vendor_booths`, S077).
///
/// **No backend work belongs to C2**: this layer only consumes what S022/S075/S077
/// already ship — RF048-2b's staleness signal and lifecycle gate included, since
/// both facts were already readable under existing grants (no new RPC, no
/// migration). RPCs go through [ZukaRpcClient]; table reads are done HERE (the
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
  /// fewest reads: the live snapshot, then the two RF048-2b facts about it
  /// CONCURRENTLY (so the hot path costs TWO round trips, not three); and only on
  /// a first visit (no snapshot) the two different reads the import affordance
  /// needs instead. Africa-first: nothing is fetched the rendered state can't use.
  ///
  /// The staleness/lifecycle reads are deliberately skipped when there is no
  /// snapshot — with nothing frozen there is nothing to be stale against, and
  /// CR-5's "this is the menu buyers saw" has no menu to freeze. See the
  /// `first-visit on a terminal gathering` carry in this session's record.
  Future<VendorEventMenuView> loadEventMenu({
    required String gatheringId,
    required String vendorTeamId,
  }) async {
    final live = await selectEventMenu(
      gatheringId: gatheringId,
      vendorTeamId: vendorTeamId,
    );
    if (live != null) {
      // Both started before either is awaited, so the pair overlaps on the wire
      // — the enrichment costs ONE round trip, not two. Neither can throw (each
      // catches its own failure and degrades to null), so the second future is
      // never left dangling with an unhandled error.
      final version = readCurrentLineageVersion(live.sourceTemplateId);
      final status = readGatheringStatus(gatheringId);
      return VendorEventMenuView(
        live: live,
        currentTemplateVersion: await version,
        gatheringStatus: await status,
      );
    }

    // First visit — offer an import. Scope the offer to the acting team's OWN
    // company: `import_menu_template` raises `42501` for a template from another
    // company the caller happens to also belong to, so a cross-company lineage is
    // never offered as a dead end.
    final companyId = await selectTeamCompanyId(vendorTeamId);
    final booths = await listMyBooths();
    return VendorEventMenuView(
      importable: [
        for (final b in booths)
          if (b.vendorCompanyId == companyId) b,
      ],
    );
  }

  /// The booth lineage's CURRENT active version (RF048-2b · CR-4) — a DIRECT
  /// RLS-scoped read of `menu_template` (`GRANT SELECT ... TO authenticated`,
  /// `20260708100000_vendor_menu_templates.sql:185`; policy
  /// `menu_template_select_owner_or_member` scopes it to the caller's OWN
  /// companies, `:177-181`). No RPC exists for this and none is needed.
  ///
  /// ONE read, not two: the lineage key lives on the SOURCE row, so the filter
  /// asks for that row **or** the caller's active rows in a single round trip,
  /// and [activeLineageVersion] does the `(company, name)` match client-side —
  /// the same resolution `push_menu_template_to_live` performs server-side. The
  /// `active` half is bounded by the plan's active-template cap, exactly like
  /// `my_vendor_booths` (which returns that same set).
  ///
  /// ADVISORY: any failure returns `null` (= unknown) rather than propagating.
  /// The snapshot has already loaded by this point; losing a vendor's whole menu
  /// at a live event because a freshness hint timed out would be the worse bug.
  /// Unknown renders as SILENCE, never as a reassurance.
  @protected
  @visibleForTesting
  Future<int?> readCurrentLineageVersion(String sourceTemplateId) async {
    try {
      return await _guardTableRead<int?>('menu_template.select', () async {
        final rows = await _supabase
            .from('menu_template')
            .select('id,vendor_company_id,name,version,active')
            .or('id.eq.$sourceTemplateId,active.eq.true')
            .timeout(ZukaRpcClient.kDefaultRpcTimeout);
        final refs = [
          for (final r in (rows as List).cast<Map<String, dynamic>>())
            MenuTemplateRef.fromRow(r),
        ];
        return activeLineageVersion(refs, sourceTemplateId);
      });
    } on ZukaRpcException {
      return null;
    }
  }

  /// The gathering's lifecycle status (RF048-2b · CR-5) — a DIRECT RLS-scoped
  /// read of `gathering`. Policy `auth_select_all` is `USING (true)` for
  /// `authenticated` (`20260630140006_rls_discovery.sql:40-43`): a gathering's
  /// status is not sensitive, so no ownership scoping is needed or available.
  ///
  /// **Columns are named, never `*`**: the table-wide grant was REVOKEd and
  /// re-granted column-scoped to keep `admit_salt`/`admit_kdf_iterations` off the
  /// client (`20260727150000_gathering_admit_kdf_param_grant_scope.sql:38-61`), so
  /// a `SELECT *` here would 42501 the whole read. `status` IS in that grant
  /// (`:48`).
  ///
  /// ADVISORY, same posture as [readCurrentLineageVersion]: `null` = unknown, and
  /// unknown keeps the shipped push affordance rather than hiding a vendor's only
  /// action on a failed read.
  @protected
  @visibleForTesting
  Future<String?> readGatheringStatus(String gatheringId) async {
    try {
      return await _guardTableRead<String?>('gathering.select', () async {
        final rows = await _supabase
            .from('gathering')
            .select('status')
            .eq('id', gatheringId)
            .limit(1)
            .timeout(ZukaRpcClient.kDefaultRpcTimeout);
        final list = (rows as List).cast<Map<String, dynamic>>();
        if (list.isEmpty) return null;
        return list.first['status'] as String?;
      });
    } on ZukaRpcException {
      return null;
    }
  }

  /// The `(team, gathering)` snapshot, or `null` when nothing has been imported
  /// yet. A DIRECT RLS-scoped read of `vendor_event_menu` (`GRANT SELECT
  /// authenticated`; policy `vendor_event_menu_select_owner_or_member` scopes it
  /// to the caller's own companies' teams) — there is no read RPC for it, and
  /// `vendor_feed` is the attendee-side path, not this one. The table's UNIQUE
  /// `(vendor_team_id, gathering_id)` guarantees at most one row.
  ///
  /// Named (not `_`-private) so a test can override it and drive
  /// [loadEventMenu]'s REAL branch logic — which is what decides whether the two
  /// RF048-2b reads are issued at all — without a network.
  @protected
  @visibleForTesting
  Future<VendorEventMenu?> selectEventMenu({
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
  @protected
  @visibleForTesting
  Future<String> selectTeamCompanyId(String vendorTeamId) {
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
  @protected
  @visibleForTesting
  Future<List<VendorBooth>> listMyBooths() async {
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
