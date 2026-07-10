import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'models.dart';

/// The organiser write surface. Every state change goes through the three real,
/// unmodified backend RPCs via [ZukaRpcClient] — never a raw `supabase.rpc` in a
/// widget/provider (the RPC-contract discipline). The RPCs bind the organiser to
/// `auth.uid()` themselves (S005 `fn_rpc_auth_bind`); this layer only passes the
/// caller's own `person.id` as `p_organiser_id`, which the backend re-verifies.
class OrganiserRepository {
  OrganiserRepository(this._rpc, this._supabase);

  final ZukaRpcClient _rpc;
  final SupabaseClient _supabase;

  /// `register_person(...)` (F003 §5D) → the caller's own `person.id`, provisioning
  /// it on first call and returning the existing id on any subsequent call
  /// (idempotent server-side via `ON CONFLICT (auth_user_id)`), so a retry after a
  /// dropped response can never create a second Person. Called right after Supabase
  /// Auth sign-up, once a session exists. The backend gates on `auth.uid()` and
  /// requires data-processing consent (DPPA §12) — a refused consent or blank name
  /// raises `23514`, mapped by [ZukaRpcClient] to user-safe copy.
  ///
  /// A `40001` (serialization_failure) from the extreme-race branch is retried
  /// ONCE — the only place a retry is safe, because this RPC is idempotent and the
  /// server explicitly marks 40001 retriable. Not a blanket retry (ADR-021): any
  /// other error rethrows, and a second 40001 surfaces to the user.
  Future<String> registerPerson({
    required String displayName,
    required bool consentDataProcessing,
    required bool consentMarketing,
  }) async {
    try {
      return await _callRegisterPerson(
        displayName, consentDataProcessing, consentMarketing);
    } on ZukaRpcException catch (e) {
      if (e.rawCode != '40001') rethrow;
      return await _callRegisterPerson(
        displayName, consentDataProcessing, consentMarketing);
    }
  }

  Future<String> _callRegisterPerson(
    String displayName,
    bool consentDataProcessing,
    bool consentMarketing,
  ) async {
    final id = await _rpc.call('register_person', params: {
      'p_display_name': displayName.trim(),
      'p_consent_data_processing': consentDataProcessing,
      'p_consent_marketing': consentMarketing,
    });
    return id as String;
  }

  /// `create_gathering(...)` → the new gathering's id (status DRAFT,
  /// is_discoverable=false). Money-free; no idempotency key server-side, so the
  /// caller MUST disable-on-submit to avoid a double-create (§8).
  Future<String> createGathering({
    required String organiserPersonId,
    required String? venueId,
    required String title,
    required DateTime startsAt,
    required DateTime endsAt,
    required String gatheringType,
    required String gatheringMedium,
  }) async {
    final id = await _rpc.call('create_gathering', params: {
      'p_organiser_id': organiserPersonId,
      'p_venue_id': venueId,
      'p_title': title.trim(),
      'p_starts_at': startsAt.toUtc().toIso8601String(),
      'p_ends_at': endsAt.toUtc().toIso8601String(),
      'p_gathering_type': gatheringType,
      'p_gathering_medium': gatheringMedium,
    });
    return id as String;
  }

  /// `publish_gathering(id)` — DRAFT → PUBLISHED (is_discoverable=true). The
  /// gathering is now on the feed but not yet LIVE.
  Future<void> publishGathering(String gatheringId) async {
    await _rpc.call('publish_gathering',
        params: {'p_gathering_id': gatheringId});
  }

  /// `go_live(id)` — PUBLISHED/ACTIVE → LIVE. The coral moment.
  Future<void> goLive(String gatheringId) async {
    await _rpc.call('go_live', params: {'p_gathering_id': gatheringId});
  }

  /// VenuePicker source (§5B). Reads the anon/auth-readable `venue` table
  /// (`venue_select_active` RLS: is_active=true). A table read, not an RPC, so
  /// it does not use [ZukaRpcClient]; bounded with the same 10s ceiling so a
  /// wedged gateway can't hang the picker forever.
  Future<List<VenueOption>> fetchVenues() async {
    final rows = await _supabase
        .from('venue')
        .select('id,name') // no space — PostgREST 400s on a space in the list
        .order('name')
        .timeout(ZukaRpcClient.kDefaultRpcTimeout);
    return [
      for (final r in (rows as List).cast<Map<String, dynamic>>())
        VenueOption(id: r['id'] as String, name: (r['name'] as String?) ?? '—'),
    ];
  }
}
