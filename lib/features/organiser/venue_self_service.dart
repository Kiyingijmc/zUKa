import 'package:flutter/foundation.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import 'models.dart';

// ─────────────────────────────────────────────────────────────────────────────
// VENUE SELF-SERVICE (F021, map-lens slice 3b) — the client side of S051's
// `create_venue` / `deactivate_venue` RPCs. Pin-drop a venue inside the go-live
// flow when yours isn't seeded, and deactivate venues you created. Client-only:
// the backend (RPCs, RLS, bbox, rate limit) is locked and shipped (S051).
//
// This file holds the PURE, widget-free parts — models, the client-side bbox
// mirror, and the error-code → user-copy maps — so the guard logic is
// unit-testable without pumping a map (the same discipline as models.dart's
// GatheringDraft/TierEntry). The controllers + providers live in
// organiser_providers.dart alongside GoLiveController.
// ─────────────────────────────────────────────────────────────────────────────

/// Uganda bounding box — MIRRORS `create_venue`'s server constants (padded UG
/// extent, fn_create_venue S051). This is the CLIENT-SIDE first line of defence
/// so a pin dropped outside the country gives instant inline feedback and never
/// fires a doomed RPC; the RPC's `23514` stays the backstop, never the first
/// line (§5B discipline, RPC contract §create_venue).
const double kUgLatMin = -1.5;
const double kUgLatMax = 4.3;
const double kUgLngMin = 29.5;
const double kUgLngMax = 35.1;

bool isInsideUganda(double lat, double lng) =>
    lat >= kUgLatMin &&
    lat <= kUgLatMax &&
    lng >= kUgLngMin &&
    lng <= kUgLngMax;

/// `venue.name` is `TEXT` with NO length cap in the schema and `create_venue`
/// only checks non-blank — so, exactly like a tier name (there is no venue-edit
/// RPC), an absurd name would be permanent on the picker/detail. The client is
/// the only line of defence on length; mirror the title/tier-name ceiling.
const int kMaxVenueNameLength = 120;

/// Map a `create_venue` failure to actionable inline copy — never raw Postgres
/// text. `ZukaRpcClient` already mapped the SQLSTATE to a generic line but
/// preserved [ZukaRpcException.rawCode]; we refine the venue-specific codes here
/// (the `classifyRegisterError` pattern the client comments cite).
///
/// The bbox reject and the blank-name reject BOTH raise `23514` server-side —
/// but the name is validated client-side before the RPC fires and the pin always
/// carries a coordinate, so the only `23514` reachable from this UI is the
/// out-of-Uganda pin. A network failure keeps its calm offline copy.
String mapCreateVenueError(ZukaRpcException e) {
  if (e.isNetwork) return e.userMessage;
  switch (e.rawCode) {
    case 'ZK429': // per-Person rate limit (5 / rolling hour)
      return 'You’ve added a lot of venues just now — give it a few minutes '
          'before adding another.';
    case '23514': // check_violation — the out-of-Uganda pin (see above)
      return 'That pin is outside Uganda — move it onto a spot inside the country.';
    case '23505': // unique_violation — slug collision (astronomically rare)
      return 'Couldn’t save that venue just now — try again.';
    default:
      return e.userMessage;
  }
}

/// Map a `deactivate_venue` failure to actionable inline copy. The no-orphan
/// block (`23514`) is the one an organiser will actually hit; creator-only
/// (`42501`) should never surface because we only ever list the caller's OWN
/// venues, but it is mapped honestly as a backstop.
String mapDeactivateVenueError(ZukaRpcException e) {
  if (e.isNetwork) return e.userMessage;
  switch (e.rawCode) {
    case '23514': // no-orphan block — a live/upcoming gathering still uses it
      return 'This venue still has a live or upcoming gathering — end or move '
          'those first, then deactivate it.';
    case '42501': // creator-only (shouldn't reach: own-venues list only)
      return 'You can only deactivate venues you created.';
    case 'P0002': // no_data_found — the venue is gone
    case '02000':
      return 'That venue isn’t available anymore.';
    default:
      return e.userMessage;
  }
}

/// One venue the organiser created, for the "Manage your venues" list. Loaded
/// from a creator-scoped, RLS-bounded direct read of the `venue` table (own +
/// active). Render-ready — the screen never sees a raw row.
@immutable
class MyVenue {
  const MyVenue({required this.id, required this.name, this.addressText});

  final String id;
  final String name;

  /// Optional free-text address (stored `NULL` when blank at create).
  final String? addressText;

  factory MyVenue.fromRow(Map<String, dynamic> r) => MyVenue(
        id: r['id'] as String,
        name: (r['name'] as String?) ?? '—',
        addressText: (r['address_text'] as String?)?.trim().isEmpty ?? true
            ? null
            : (r['address_text'] as String).trim(),
      );

  /// The picker's [VenueOption] shape, for folding a freshly-created venue back
  /// into the draft.
  VenueOption toOption() => VenueOption(id: id, name: name);
}

/// Which step the pin-drop create-venue sub-flow is on. A single sheet mode
/// switches on this rather than a route (in-flow discipline, F013).
enum VenueCreatePhase {
  /// Dropping/confirming the pin on the map.
  locating,

  /// The pin is confirmed; typing name + optional address.
  naming,

  /// `create_venue` is in flight.
  submitting,

  /// `create_venue` returned — [VenueCreateState.created] is set; the sheet pops
  /// with it and selects it.
  done,
}

/// The pin-drop create-venue flow's state. Immutable snapshot the controller
/// emits — coordinates are plain doubles (no latlong2 dependency here) so the
/// guard logic is testable without a map.
@immutable
class VenueCreateState {
  const VenueCreateState({
    this.phase = VenueCreatePhase.locating,
    this.lat,
    this.lng,
    this.locationError,
    this.nameError,
    this.bannerError,
    this.bannerOffline = false,
    this.created,
  });

  final VenueCreatePhase phase;

  /// The confirmed pin (set once the organiser confirms an in-Uganda point).
  final double? lat;
  final double? lng;

  /// A client-side bbox rejection shown on the map step (pin outside Uganda).
  final String? locationError;

  /// Client name validation (blank / too long).
  final String? nameError;

  /// A mapped, user-safe `create_venue` failure shown on the naming step.
  final String? bannerError;
  final bool bannerOffline;

  /// Non-null ⟺ [VenueCreatePhase.done]: the created venue to select + return.
  final VenueOption? created;

  bool get submitting => phase == VenueCreatePhase.submitting;
  bool get hasLocation => lat != null && lng != null;

  VenueCreateState copyWith({
    VenueCreatePhase? phase,
    double? lat,
    double? lng,
    String? locationError,
    bool clearLocationError = false,
    String? nameError,
    bool clearNameError = false,
    String? bannerError,
    bool clearBanner = false,
    bool? bannerOffline,
    VenueOption? created,
  }) {
    return VenueCreateState(
      phase: phase ?? this.phase,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      locationError:
          clearLocationError ? null : (locationError ?? this.locationError),
      nameError: clearNameError ? null : (nameError ?? this.nameError),
      bannerError: clearBanner ? null : (bannerError ?? this.bannerError),
      bannerOffline: clearBanner ? false : (bannerOffline ?? this.bannerOffline),
      created: created ?? this.created,
    );
  }
}

/// One row in the "Manage your venues" list, with its per-row deactivate
/// lifecycle. Immutable — the controller replaces it wholesale (same discipline
/// as [AmendRow]).
@immutable
class MyVenueRow {
  const MyVenueRow({
    required this.venue,
    this.deactivating = false,
    this.error,
    this.errorOffline = false,
  });

  final MyVenue venue;

  /// `deactivate_venue` is in flight for this row.
  final bool deactivating;

  /// A mapped, user-safe deactivate failure (e.g. the no-orphan block), or null.
  final String? error;
  final bool errorOffline;

  MyVenueRow copyWith({
    bool? deactivating,
    String? error,
    bool clearError = false,
    bool? errorOffline,
  }) {
    return MyVenueRow(
      venue: venue,
      deactivating: deactivating ?? this.deactivating,
      error: clearError ? null : (error ?? this.error),
      errorOffline: clearError ? false : (errorOffline ?? this.errorOffline),
    );
  }
}

/// The "Manage your venues" surface state. The initial creator-scoped read's
/// loading/error live here; once loaded, [rows] carries one row per own active
/// venue.
@immutable
class MyVenuesState {
  const MyVenuesState({
    this.loading = true,
    this.loadError,
    this.loadErrorOffline = false,
    this.rows = const [],
  });

  final bool loading;
  final String? loadError;
  final bool loadErrorOffline;
  final List<MyVenueRow> rows;

  bool get hasLoadError => loadError != null;
  bool get isEmpty => !loading && loadError == null && rows.isEmpty;

  MyVenuesState copyWith({
    bool? loading,
    String? loadError,
    bool clearLoadError = false,
    bool? loadErrorOffline,
    List<MyVenueRow>? rows,
  }) {
    return MyVenuesState(
      loading: loading ?? this.loading,
      loadError: clearLoadError ? null : (loadError ?? this.loadError),
      loadErrorOffline:
          clearLoadError ? false : (loadErrorOffline ?? this.loadErrorOffline),
      rows: rows ?? this.rows,
    );
  }
}
