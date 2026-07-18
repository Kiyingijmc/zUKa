import 'dart:math';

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
  OrganiserRepository(
    this._rpc,
    this._supabase, {
    this.retryBackoff = kDefaultRetryBackoff,
  });

  final ZukaRpcClient _rpc;
  final SupabaseClient _supabase;

  /// Base spacing between bounded network retries (see [_withIdempotentRetry]).
  /// Injectable so tests exercise the retry loop without sleeping.
  final Duration retryBackoff;

  static const Duration kDefaultRetryBackoff = Duration(milliseconds: 600);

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
  /// is_discoverable=false). Money-free. **Idempotent (S048 A1):** [clientKey] is
  /// a per-form-fill key the backend converges a replay onto — a dropped response
  /// + a re-tap returns the SAME id instead of double-creating. So a
  /// network-ambiguous failure is now SAFE to retry (bounded, [_withIdempotentRetry]);
  /// disable-on-submit stays as UX, but it is no longer the only guard (§8's
  /// submit-ambiguity state is deleted).
  Future<String> createGathering({
    required String organiserPersonId,
    required String? venueId,
    required String title,
    required DateTime startsAt,
    required DateTime endsAt,
    required String gatheringType,
    required String gatheringMedium,
    required String clientKey,
  }) async {
    final id = await _withIdempotentRetry(() => _rpc.call('create_gathering', params: {
      'p_organiser_id': organiserPersonId,
      'p_venue_id': venueId,
      'p_title': title.trim(),
      'p_starts_at': startsAt.toUtc().toIso8601String(),
      'p_ends_at': endsAt.toUtc().toIso8601String(),
      'p_gathering_type': gatheringType,
      'p_gathering_medium': gatheringMedium,
      'p_client_key': clientKey,
    }));
    return id as String;
  }

  /// Bounded auto-retry for the two organiser writes. Both now carry an A1
  /// `client_key`, so a network-ambiguous failure is safe to replay — a landed
  /// write converges on the same row. Retry ONLY on `isNetwork`, at most
  /// [_kNetworkRetries] extra attempts, then let the last exception surface for
  /// the caller's banner (bounded-then-banner). This is NOT a blanket retry
  /// (ADR-021): it is scoped to network failures of an idempotent call, exactly
  /// the register_person precedent generalised to the keyed organiser writes.
  ///
  /// **Attempts are spaced by [retryBackoff] (RS048-F4).** The 10s [ZukaRpcClient]
  /// timeout only spaces the TIMEOUT class of failure; a fast-fail — no route to
  /// host, DNS failure, connection refused: the ordinary shape of a dropped 3G
  /// radio — returns in milliseconds, so without a delay all three attempts burn
  /// into the same dead radio window in ~5ms and the retry buys nothing precisely
  /// when it is meant to help. The delay is jittered so two organisers who dropped
  /// on the same cell don't retry in lockstep. It costs nothing on the timeout path
  /// (which is already ≥10s apart).
  static const int _kNetworkRetries = 2;
  final Random _jitter = Random();
  Future<T> _withIdempotentRetry<T>(Future<T> Function() op) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await op();
      } on ZukaRpcException catch (e) {
        if (!e.isNetwork || attempt >= _kNetworkRetries) rethrow;
        final base = retryBackoff.inMilliseconds;
        if (base > 0) {
          await Future<void>.delayed(
              Duration(milliseconds: base + _jitter.nextInt(base)));
        }
      }
    }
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

  /// `create_tier(gid, name, price_ugx, capacity)` → the new `gathering_tier`'s
  /// id (F006). Server-side: SECURITY DEFINER, auth-bound + ownership-guarded,
  /// 8-tier-capped (Vol 14 Ch2), emits `GatheringTierCreated` (ADR-015). It
  /// accepts DRAFT/PUBLISHED/ACTIVE/LIVE — so a tier can legally be added even
  /// AFTER go-live (the R1 post-live retry path).
  ///
  /// **Idempotent (S048 A1):** [clientKey] is a per-tier-row key the backend
  /// converges a replay onto — a dropped response + a re-tap returns the SAME id
  /// instead of creating a DUPLICATE tier. The caller (GoLiveController) still
  /// enforces commit-once as a first line of defence, but the client_key is what
  /// makes a network-ambiguous retry safe ([_withIdempotentRetry], bounded).
  ///
  /// [priceUgx] is BIGINT integer UGX (SOUL.md) — the caller parses to `int`
  /// with `parseIntField`; no `double` ever touches this path. [capacity] null
  /// = unlimited. This sets a LISTED price only: no funds move, no payment rail
  /// is touched (ticket money settles via Flutterwave; ZUKA is not an
  /// aggregator — NPS Act 2020).
  Future<String> createTier({
    required String gatheringId,
    required String tierName,
    required int priceUgx,
    required int? capacity,
    required String clientKey,
  }) async {
    final id = await _withIdempotentRetry(() => _rpc.call('create_tier', params: {
      'p_gathering_id': gatheringId,
      'p_tier_name': tierName.trim(),
      'p_price_ugx': priceUgx,
      'p_capacity': capacity,
      'p_client_key': clientKey,
    }));
    return id as String;
  }

  /// `list_my_gatherings()` (S052, Hosting A2) → the caller's OWN gatherings,
  /// render-ready for the "Your gatherings" recovery screen. No parameters — the
  /// backend resolves the caller via `auth.uid()` (never `current_user`) and
  /// returns only their rows, ordered live → upcoming → draft → past. Read-only,
  /// no funds move, no event emitted.
  ///
  /// **Empty is the honest zero state, not an error** (contract): a caller with
  /// no gatherings (or a person-less authed caller) gets zero rows and no
  /// exception. The screen maps empty → straight-to-Create, exactly as the
  /// Hosting entry does. A network/timeout failure still throws
  /// [ZukaRpcException] upward for the screen's offline/error state; `anon` can't
  /// EXECUTE (42501 → the wrapper's generic error). Not blind-retried (ADR-021) —
  /// a read is safe for the SCREEN to retry by re-resolving, not for the wrapper
  /// to loop.
  Future<List<MyGathering>> listMyGatherings() async {
    final raw = await _rpc.call('list_my_gatherings');
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return [for (final r in rows) MyGathering.fromRow(r)];
  }

  /// `my_tier_name_suggestions()` (S058, §5E) → the organiser's OWN past
  /// tier-name history, as presets for the create-tier name combobox. **No
  /// parameters** — the backend binds the caller via `auth.uid()` (never
  /// `current_user`) and returns only their own names. Read-only, STABLE, no
  /// funds move, no event emitted.
  ///
  /// **Bounded ≤ 20**, most-recently-used first; a 21st distinct name is
  /// silently absent (a deliberate MVP bound, RPC contract §5E). **Empty is the
  /// honest zero state, not an error**: a caller with no tier history — or a
  /// person-less authed caller — gets an empty list and no exception. These are
  /// only SUGGESTIONS: the field always free-types, so this never limits what
  /// `create_tier(p_tier_name …)` accepts.
  ///
  /// A network/timeout failure throws [ZukaRpcException] upward for the provider
  /// to swallow to the plain typable field (the suggestions are an enhancement,
  /// never a gate on tier entry); `anon` can't EXECUTE (`42501`). Not
  /// blind-retried (ADR-021) — a read re-resolves on the next tier-step entry.
  Future<List<String>> fetchTierNameSuggestions() async {
    final raw = await _rpc.call('my_tier_name_suggestions');
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return [for (final r in rows) r['tier_name'] as String];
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
