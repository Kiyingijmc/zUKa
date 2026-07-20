import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'models.dart';
import 'venue_self_service.dart';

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
    required List<String> gatheringTypes,
    required String gatheringMedium,
    required String clientKey,
  }) async {
    final id = await _withIdempotentRetry(() => _rpc.call('create_gathering', params: {
      'p_organiser_id': organiserPersonId,
      'p_venue_id': venueId,
      'p_title': title.trim(),
      'p_starts_at': startsAt.toUtc().toIso8601String(),
      'p_ends_at': endsAt.toUtc().toIso8601String(),
      // S060: TEXT[] of 1..6 tokens. The server re-checks the band and rejects a
      // NULL element; the form makes both unreachable from the UI.
      'p_gathering_types': gatheringTypes,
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

  /// The organiser's OWN active ticket tiers for one gathering (F017), loaded
  /// for amendment. A DIRECT RLS-scoped table read (not an RPC) — the same
  /// pattern as [fetchVenues] — because `gathering_tier` carries a SELECT policy
  /// (`gathering_tier_select_own_or_active`) that returns the caller's own
  /// tiers with their FULL rows (incl. raw `capacity` + `tickets_sold`), which
  /// no read RPC exposes (`gathering_detail` deliberately hides both). The base
  /// migration created that policy explicitly "for a future tier-management
  /// dashboard" — this is it. Filters to the organiser's OWN ticket tiers:
  /// `vendor_category_id IS NULL` (vendor tiers are not amendable here — S059)
  /// and `is_active` (retired tiers are out of scope). Server-ordered by price
  /// then name (matches `gathering_detail`'s tier order).
  ///
  /// Errors are mapped to [ZukaRpcException] so the screen's offline/error state
  /// keys off `isNetwork` exactly like every RPC path (a raw table read would
  /// otherwise surface `PostgrestException`/`SocketException` unmapped).
  Future<List<AmendableTier>> listMyTiers(String gatheringId) async {
    try {
      final rows = await _supabase
          .from('gathering_tier')
          // No spaces in the column list — PostgREST 400s on a space.
          .select('id,tier_name,price_ugx,capacity,tickets_sold')
          .eq('gathering_id', gatheringId)
          .isFilter('vendor_category_id', null) // organiser ticket tiers only
          .eq('is_active', true)
          .order('price_ugx')
          .order('tier_name')
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      return [
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          AmendableTier.fromRow(r),
      ];
    } on PostgrestException catch (e, st) {
      throw ZukaRpcClient.mapPostgrestError('gathering_tier.select', e, st);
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
      // Terminal catch-all (RS/RF security review, LOW): a direct table read has
      // no ZukaRpcClient wrapper, so an unexpected type (e.g. AuthException, a
      // decode error) would otherwise escape [_load]'s `ZukaRpcException` catch
      // and hang the screen on its skeleton forever. Degrade to the generic error
      // state instead — every failure surfaces as a mapped ZukaRpcException.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
  }

  /// `amend_tier(p_tier_id, p_tier_name?, p_price_ugx?, p_capacity?)` (S059) →
  /// the AUTHORITATIVE post-amend row (render from it, no re-read). Edits ONE of
  /// the organiser's own ticket tiers after go-live. SECURITY DEFINER, auth-bound
  /// + ownership-guarded, emits `TierAmended` (ADR-015). **Listed price only — no
  /// funds move, no payment rail touched** (ZUKA is not an aggregator, NPS Act
  /// 2020); an already-issued ticket keeps its own price snapshot.
  ///
  /// **Partial update:** pass ONLY the fields the organiser changed — a `NULL`
  /// param leaves that column unchanged. The caller diffs the edited form against
  /// the loaded tier and must never fire an all-NULL call (a `23514`, and pointless
  /// event-log noise even if it were allowed); the assert makes that a hard error
  /// in debug. `priceUgx` is BIGINT integer UGX (SOUL.md) — no `double` on the
  /// price path.
  ///
  /// **NOT idempotent — never auto-retried.** Unlike `create_tier`, `amend_tier`
  /// has no `client_key`: it SETs absolute values, so a blind replay is a redundant
  /// `TierAmended` event. On a network failure it throws upward; the caller re-reads
  /// and reconciles rather than looping (RPC contract §6). So this deliberately does
  /// NOT use [_withIdempotentRetry].
  Future<AmendableTier> amendTier({
    required String tierId,
    String? tierName,
    int? priceUgx,
    int? capacity,
  }) async {
    assert(tierName != null || priceUgx != null || capacity != null,
        'amend_tier: never fire an all-NULL call — it is a 23514 and a no-op.');
    final params = <String, dynamic>{'p_tier_id': tierId};
    if (tierName != null) params['p_tier_name'] = tierName.trim();
    if (priceUgx != null) params['p_price_ugx'] = priceUgx;
    if (capacity != null) params['p_capacity'] = capacity;
    final raw = await _rpc.call('amend_tier', params: params);
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return AmendableTier.fromAmendResult(rows.first);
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

  /// `create_venue(p_name, p_address_text, p_lat, p_lng) → {venue_id, slug}`
  /// (S051, map-lens venue self-service). Mints a venue from a pin-drop inside
  /// the go-live flow and returns it as a [VenueOption] ready to fold into the
  /// draft. SECURITY DEFINER, `authenticated`-only (anon denied), auth-bound;
  /// sets `created_by_person_id` and emits `VenueCreated` (ADR-015). The slug is
  /// server-minted and OPAQUE — we only need the `venue_id` to select it.
  ///
  /// **NOT idempotent — never auto-retried.** Unlike `create_gathering`/`create_tier`,
  /// `create_venue` carries no `client_key`, so a blind replay of a network-ambiguous
  /// failure could mint a DUPLICATE venue. Duplicates are tolerated at MVP (disputes
  /// are human, ADR-014) and the per-Person rate limit bounds the blast radius, but
  /// the client must not manufacture them: on a network failure this throws upward and
  /// the organiser re-taps by hand (same posture as `amend_tier`). So it deliberately
  /// does NOT use [_withIdempotentRetry].
  ///
  /// [addressText] blank → sent `NULL` (stored `NULL`). [lat]/[lng] are the pin,
  /// validated client-side against the Uganda bbox before this is called; the RPC's
  /// `23514` is the backstop.
  Future<VenueOption> createVenue({
    required String name,
    required String? addressText,
    required double lat,
    required double lng,
  }) async {
    final address = addressText?.trim();
    final raw = await _rpc.call('create_venue', params: {
      'p_name': name.trim(),
      'p_address_text': (address == null || address.isEmpty) ? null : address,
      'p_lat': lat,
      'p_lng': lng,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return VenueOption(id: rows.first['venue_id'] as String, name: name.trim());
  }

  /// `deactivate_venue(p_venue_id) → boolean` (S051). Retires a venue the caller
  /// created (removes it from the picker; `is_active=false` only, the row + geo
  /// are retained). SECURITY DEFINER, `authenticated`-only, creator-only,
  /// **blocked while any non-terminal gathering still uses it** (`23514` — the
  /// no-orphan guard), idempotent (already-inactive → `true`, no second event).
  /// Emits `VenueDeactivated` (ADR-015). No funds move.
  ///
  /// Human-only revocation (ADR-014): the CALLER gates this behind a confirm
  /// dialog — the RPC just executes the confirmed intent. Not auto-retried.
  Future<void> deactivateVenue(String venueId) async {
    await _rpc.call('deactivate_venue', params: {'p_venue_id': venueId});
  }

  /// The organiser's OWN active venues, for the "Manage your venues" surface
  /// (F021). A DIRECT RLS-scoped table read (like [fetchVenues]/[listMyTiers]) —
  /// `venue`'s `venue_select_active` policy returns only `is_active=true` rows,
  /// and the full-column `GRANT SELECT` exposes `created_by_person_id`, so
  /// filtering on the caller's own [personId] yields exactly their live venues
  /// (a deactivated one flips `is_active=false` and simply drops out — which is
  /// the intended "it's gone" outcome). No new RLS/RPC is needed; this session is
  /// client-only.
  ///
  /// Errors are mapped to [ZukaRpcException] so the screen's offline/error state
  /// keys off `isNetwork` exactly like every RPC path.
  Future<List<MyVenue>> listMyVenues(String personId) async {
    try {
      final rows = await _supabase
          .from('venue')
          // No spaces in the column list — PostgREST 400s on a space.
          .select('id,name,address_text')
          .eq('created_by_person_id', personId)
          .eq('is_active', true) // RLS enforces this too; explicit for clarity
          .order('name')
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      return [
        for (final r in (rows as List).cast<Map<String, dynamic>>())
          MyVenue.fromRow(r),
      ];
    } on PostgrestException catch (e, st) {
      throw ZukaRpcClient.mapPostgrestError('venue.select', e, st);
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
      // Terminal catch-all (matches [listMyTiers]): a direct table read has no
      // ZukaRpcClient wrapper, so an unexpected type would otherwise escape the
      // caller's ZukaRpcException catch and hang the surface. Degrade to generic.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
  }

  // ── POSTER MEDIA (F024) ──────────────────────────────────────────────────────
  // The client of S057's poster pipeline. The two link/takedown RPCs
  // (attach_gathering_poster / clear_gathering_poster) go through [ZukaRpcClient]
  // like every other write; the Storage-API legs (upload / remove / public URL)
  // use [_supabase.storage] directly and map failures to [ZukaRpcException] — the
  // same "direct client call, mapped error" shape as fetchVenues/listMyTiers, since
  // a Storage call has no RPC wrapper. No funds move; no event is emitted here (the
  // RPCs own GatheringPosterAttached/Cleared, ADR-015).

  static const String kPosterBucket = 'gathering-poster';

  /// Storage uploads get a longer ceiling than the 10s RPC timeout: ≤ 96 KiB over a
  /// weak 3G radio can legitimately take longer than a metadata RPC, and a poster is
  /// an enrichment (never on the 60s path) so a patient upload is the right trade.
  static const Duration _kUploadTimeout = Duration(seconds: 30);

  /// Upload compressed poster [bytes] to `<gatheringId>/<uuid>.<ext>` and return the
  /// object path. The path's FIRST segment MUST be the gathering id — that is what
  /// binds the object to the gathering (Storage RLS and attach both re-check it, RPC
  /// contract §6). The `<uuid>` is minted client-side ([mintClientKey]). `upsert:
  /// false` — every poster is a fresh object (replace = new object + re-attach, never
  /// overwrite-in-place), so the (astronomically unlikely) uuid collision fails loud
  /// instead of clobbering another object.
  Future<String> uploadPosterBytes({
    required String gatheringId,
    required Uint8List bytes,
    required String ext,
    required String mime,
  }) async {
    final objectPath = '$gatheringId/${mintClientKey()}.$ext';
    try {
      await _supabase.storage
          .from(kPosterBucket)
          .uploadBinary(
            objectPath,
            bytes,
            fileOptions: FileOptions(contentType: mime, upsert: false),
          )
          .timeout(_kUploadTimeout);
      return objectPath;
    } on StorageException catch (e, st) {
      throw _mapStorageError(e, st);
    } on SocketException {
      throw const ZukaRpcException(
        userMessage: "You're offline — try again when you're back on.",
        isNetwork: true,
      );
    } on TimeoutException {
      throw const ZukaRpcException(
        userMessage: 'The upload is taking too long — try again in a moment.',
        isNetwork: true,
      );
    } catch (_) {
      throw const ZukaRpcException(
        userMessage: 'That photo could not be uploaded — try again.',
      );
    }
  }

  /// Link an uploaded object to the gathering via `attach_gathering_poster` and
  /// return the stored `poster_object_path`. Two-step, ORDERED: the bytes must be
  /// uploaded first — attach re-validates that the object exists, is ≤ 80 KB
  /// (`ZK413`), belongs to a gathering the caller organises, and is an allowed image
  /// mime. **NOT auto-retried:** a blind replay just re-points the same reference (no
  /// idempotency win), and a lost response is better surfaced for a manual re-tap
  /// than looped — same posture as amend_tier/create_venue (ADR-021).
  Future<String> attachGatheringPoster({
    required String gatheringId,
    required String objectPath,
  }) async {
    final raw = await _rpc.call('attach_gathering_poster', params: {
      'p_gathering_id': gatheringId,
      'p_object_path': objectPath,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.first['poster_object_path'] as String;
  }

  /// `clear_gathering_poster(id)` — human takedown (ADR-014). Drops the reference;
  /// the caller pairs it with [removePosterBytesBestEffort] to delete the bytes.
  /// Not auto-retried (a takedown is an explicit human intent, not a replay).
  Future<void> clearGatheringPoster(String gatheringId) async {
    await _rpc
        .call('clear_gathering_poster', params: {'p_gathering_id': gatheringId});
  }

  /// Best-effort deletion of a poster object (owner-only DELETE policy, ADR-014).
  /// Cleans the client-KNOWN orphan cases: the OLD object after a successful
  /// replace, the just-uploaded object after an attach fails, and the bytes after a
  /// clear. Swallows failure — a byte that can't be deleted now is a harmless orphan
  /// for a future server-side janitor. The orphan this canNOT reach — an app kill
  /// BETWEEN upload and attach, leaving bytes with no client memory of the path — is
  /// exactly the case S057 left to that janitor (still deferred, F024).
  Future<void> removePosterBytesBestEffort(String objectPath) async {
    try {
      await _supabase.storage
          .from(kPosterBucket)
          .remove([objectPath]).timeout(_kUploadTimeout);
    } catch (_) {
      // Orphan tolerated; server-side janitor territory (S057 carry).
    }
  }

  /// The public, zero-login serve URL for a poster object
  /// (`<SUPABASE_URL>/storage/v1/object/public/gathering-poster/<path>` — RPC
  /// contract §5). The bucket is public-READ (S057), so this same URL renders on the
  /// anon Detail hero and on the organiser's own poster surface.
  String posterPublicUrl(String objectPath) =>
      _supabase.storage.from(kPosterBucket).getPublicUrl(objectPath);

  /// The gathering's CURRENT poster object path (or null), read via the anon
  /// `gathering_detail` RPC — the ONLY read that exposes `poster_object_path` to a
  /// client (the `gathering` table's direct SELECT is REVOKED, migration
  /// 20260713100005). It resolves only for a discoverable, non-DRAFT gathering; a
  /// DRAFT (or a hidden row) returns no row, so "no row" is read as "no known
  /// poster" and the surface opens in add mode. Read-only; a failure throws
  /// [ZukaRpcException] upward for the surface's error state.
  Future<String?> fetchPosterPath(String gatheringId) async {
    final raw = await _rpc
        .call('gathering_detail', params: {'p_gathering_id': gatheringId});
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return null;
    return rows.first['poster_object_path'] as String?;
  }

  /// Maps a raw Storage-API failure to the app's error language. The budget and
  /// ownership INVARIANTS live in attach_gathering_poster (mapped in
  /// [ZukaRpcClient]); this only covers the upload leg: 413/400 (the bucket's 96 KiB
  /// backstop — unreachable in practice since we compress ≤ 80 KB first), 403 (RLS —
  /// not the organiser), else generic. `statusCode` is stringified defensively (it
  /// has been both String and int across storage_client versions).
  static ZukaRpcException _mapStorageError(StorageException e, StackTrace st) {
    final code = e.statusCode?.toString();
    if (code == '413' || code == '400') {
      return const ZukaRpcException(
        userMessage:
            'That photo is too large even after compressing — pick a lighter one.',
        rawCode: 'ZK413',
      );
    }
    if (code == '403') {
      return const ZukaRpcException(
        userMessage: 'Only the organiser can add this gathering’s poster.',
        rawCode: '403',
      );
    }
    return ZukaRpcException(
      userMessage: 'That photo could not be uploaded — try again.',
      rawCode: code,
    );
  }
}
