import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_booths_models.dart';

/// The Vendor Booths Manager's read/write surface (F035 · A1). Wraps the FIVE
/// real, unmodified backend RPCs (S075/S077) plus three RLS-scoped direct table
/// reads — never a raw `supabase.rpc` in widget/provider code (the RPC-contract
/// discipline; RPCs go through [ZukaRpcClient], table reads are done HERE in the
/// repository, the one place raw `_supabase` access is allowed, mirroring
/// `OrganiserRepository.listMyTiers`).
///
/// DELIBERATELY SEPARATE from `VendorRepository` (F009/F032/C-track event-hub
/// code): the booths world is durable-manager territory, not per-event console.
/// All RPCs are `authenticated`-only, SECURITY DEFINER, and self-scope every row
/// to the caller's own companies via `_vendor_company_ids_for_caller()` — the
/// client passes only ids, never a person/company/team-membership assertion.
class VendorBoothsRepository {
  VendorBoothsRepository(this._rpc, this._supabase);

  final ZukaRpcClient _rpc;
  final SupabaseClient _supabase;

  /// The caller's vendor companies with their booth-manager context
  /// (`get_vendor_company`, member-visible fields). The company ids are
  /// enumerated from the RLS-scoped `vendor_team` table (SELECT is granted to
  /// `authenticated`, scoped to the caller's own companies) — there is no
  /// param-less "my companies" RPC, and `vendor_company`'s own SELECT is REVOKEd,
  /// so `vendor_team` is the one client-visible source of the caller's company
  /// id(s), and it works even for a vendor with ZERO booths (the A1 entry-gate
  /// audience: a credential-holder who has not built a booth yet).
  ///
  /// Returns one [VendorBoothCompany] per distinct company (usually exactly one at
  /// MVP). Empty for a non-vendor / person-less / signed-out caller.
  Future<List<VendorBoothCompany>> listMyCompanies() async {
    final companyIds = await _selectMyCompanyIds();
    final companies = <VendorBoothCompany>[];
    for (final id in companyIds) {
      final raw = await _rpc.call('get_vendor_company', params: {
        'p_company_id': id,
      });
      final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
      if (rows.isNotEmpty) {
        companies.add(VendorBoothCompany.fromRow(rows.first));
      }
    }
    return companies;
  }

  /// Distinct `vendor_company_id`s the caller belongs to, from the RLS-scoped
  /// `vendor_team` read (own-companies-only by policy). A table read, so errors
  /// are mapped to [ZukaRpcException] exactly like an RPC path (offline/error
  /// states key off `isNetwork`).
  Future<List<String>> _selectMyCompanyIds() async {
    try {
      final rows = await _supabase
          .from('vendor_team')
          .select('vendor_company_id')
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      final ids = <String>{
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          r['vendor_company_id'] as String,
      };
      return ids.toList(growable: false);
    } on PostgrestException catch (e, st) {
      throw ZukaRpcClient.mapPostgrestError('vendor_team.select', e, st);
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
      // Any unexpected throw (e.g. a cast failure) becomes a mapped exception so
      // it can never escape a caller's `on ZukaRpcException` catch — matches
      // OrganiserRepository.listMyTiers' terminal catch-all.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
  }

  /// `my_vendor_booths()` → one row per ACTIVE lineage across all of the caller's
  /// companies, with the derived signals the manager renders. Empty for a caller
  /// with no active booths (the honest first-time state, not an error). anon is
  /// blocked at the ACL; a person-less authed caller raises server-side.
  Future<List<VendorBooth>> listMyBooths() async {
    final raw = await _rpc.call('my_vendor_booths');
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.map(VendorBooth.fromRow).toList(growable: false);
  }

  /// The active platform categories for the CategorySelector — a DIRECT RLS-scoped
  /// read of `vendor_category` (GRANT SELECT authenticated; no per-caller RLS —
  /// it is a shared lookup). Ordered by `sort_order` then `name`, `active` only.
  Future<List<VendorCategory>> listActiveCategories() async {
    try {
      final rows = await _supabase
          .from('vendor_category')
          .select('id,name,sort_order')
          .eq('active', true)
          .order('sort_order')
          .order('name')
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      return [
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          VendorCategory.fromRow(r),
      ];
    } on PostgrestException catch (e, st) {
      throw ZukaRpcClient.mapPostgrestError('vendor_category.select', e, st);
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
      // Any unexpected throw (e.g. a cast failure) becomes a mapped exception so
      // it can never escape a caller's `on ZukaRpcException` catch — matches
      // OrganiserRepository.listMyTiers' terminal catch-all.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
  }

  /// The Body items of one booth (editor prefill) — a DIRECT RLS-scoped read of
  /// `vendor_menu_item` (GRANT SELECT authenticated; the row-owner policy scopes it
  /// to the caller's own company templates). Ordered by `sort_order`. `my_vendor_
  /// booths` gives the booth meta; the items are not in any read RPC, so this reads
  /// the table the same way the organiser tier dashboard reads `gathering_tier`.
  Future<List<BoothItemDraft>> loadBoothItems(String templateId) async {
    try {
      final rows = await _supabase
          .from('vendor_menu_item')
          .select('name,price_ugx,category,available,attributes,sort_order')
          .eq('menu_template_id', templateId)
          .order('sort_order')
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      return [
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          BoothItemDraft.fromMenuItemRow(r),
      ];
    } on PostgrestException catch (e, st) {
      throw ZukaRpcClient.mapPostgrestError('vendor_menu_item.select', e, st);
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
      // Any unexpected throw (e.g. a cast failure) becomes a mapped exception so
      // it can never escape a caller's `on ZukaRpcException` catch — matches
      // OrganiserRepository.listMyTiers' terminal catch-all.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
  }

  /// `save_menu_template(company, name, items[], category)` → `{template_id,
  /// version}`. **Versioned, NOT blind-idempotent** — each call mints a new
  /// version (supersede-in-place for a re-save; a new lineage for a new name), so
  /// the caller MUST serialise one in-flight save per booth (commit-once) and
  /// never auto-retry in a loop (§17). The 4-arg live signature
  /// (20260722100001); `p_vendor_category_id` is optional (a re-save inherits the
  /// current category when null, so a category is never silently dropped).
  Future<({String templateId, int version})> saveBooth({
    required String vendorCompanyId,
    required String name,
    required List<Map<String, dynamic>> items,
    String? vendorCategoryId,
  }) async {
    final raw = await _rpc.call('save_menu_template', params: {
      'p_vendor_company_id': vendorCompanyId,
      'p_name': name,
      'p_items': items,
      'p_vendor_category_id': ?vendorCategoryId,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    final row = rows.first;
    return (
      templateId: row['template_id'] as String,
      version: (row['version'] as num).toInt(),
    );
  }

  /// `deactivate_menu_template(id)` → soft-deactivate (menu_template is never
  /// hard-deleted). Two server guards raise `check_violation` (23514): a paid-used
  /// lineage, or one attached to an upcoming/live gathering. The caller distinguishes
  /// them for the exact §17 copy via the booth's own `category_locked` signal
  /// (see `classifyDeactivateError`) — no raw server string is surfaced.
  Future<void> deactivateBooth(String templateId) async {
    await _rpc.call('deactivate_menu_template', params: {
      'p_template_id': templateId,
    });
  }

  /// `push_menu_template_to_live(team, gathering)` → re-imports the lineage's
  /// current active version into a live gathering's snapshot (O1 "push updates").
  /// The manager holds the gathering id (from `live_gathering_refs`) but not a team
  /// id, so the caller's acting team is resolved via the existing
  /// `vendor_console_context(gid)` resolver (own-team-only, SECURITY DEFINER) — no
  /// team id is ever chosen or passed by the client. Design-ahead (primarily a
  /// sub-project C surface); enabled only when the booth is live somewhere.
  Future<void> pushToLive(String gatheringId) async {
    final ctxRaw = await _rpc.call('vendor_console_context', params: {
      'p_gathering_id': gatheringId,
    });
    final ctxRows = (ctxRaw as List<dynamic>).cast<Map<String, dynamic>>();
    if (ctxRows.isEmpty) {
      throw const ZukaRpcException(
        userMessage:
            "We couldn't find your stall for that event — open the event to push "
            'your menu.',
      );
    }
    final teamId = ctxRows.first['vendor_team_id'] as String;
    await _rpc.call('push_menu_template_to_live', params: {
      'p_vendor_team_id': teamId,
      'p_gathering_id': gatheringId,
    });
  }
}
