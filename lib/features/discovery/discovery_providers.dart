import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'discovery_repository.dart';
import 'gathering_detail.dart';
import 'models.dart';

// NOTE ON THE SHELL DECISION (ADR-028 §1): state management is Riverpod — that
// holds. ADR-028 also names `riverpod_generator` (codegen) as the authoring
// path; F001 deviates to HAND-WRITTEN providers because `build_runner` is
// non-functional in this WSL2 environment (it hangs/exits abnormally), and per
// ADR-028's own "minimum viable shape / Rule-of-Three" discipline a codegen
// step for five providers is not worth a broken build. This is a
// deviation-with-cause flagged for founder ratification, not a silent change:
// codegen can be reintroduced (a one-line ADR note) once the build_runner
// environment issue is resolved. The providers below are ordinary Riverpod.

/// Kampala CBD. The zero-permission DEFAULT origin the feed queries from — a
/// fixed city centre asks for nothing on open (mirrors zero-login), and is enough
/// to prove zero-login discovery. The opt-in "Use my location" chip (F013 /
/// ADR-033 geolocator) can override it at runtime via [feedOriginProvider].
const kampalaCentreLat = 0.3163;
const kampalaCentreLng = 32.5822;

/// The geographic origin the City Pulse feed queries from. WGS-84. Defaults to
/// the fixed Kampala metro centre — the zero-permission posture (no device
/// location asked on open; mirrors zero-login). The map lens's "Use my location"
/// chip, on an explicit OS-permission GRANT, switches this to the device
/// position (design spec §3.3: grant → the feed source reflects the real
/// location), which re-runs the feed load from that point. Deny leaves it at
/// Kampala — nothing changes. Kept in Riverpod so [CityPulseController] watches
/// it and re-fetches when it changes, no manual refresh wiring.
final feedOriginProvider =
    NotifierProvider<FeedOrigin, ({double lat, double lng})>(FeedOrigin.new);

class FeedOrigin extends Notifier<({double lat, double lng})> {
  @override
  ({double lat, double lng}) build() =>
      (lat: kampalaCentreLat, lng: kampalaCentreLng);

  /// Switch the feed origin to a granted device position (spec §3.3). Only ever
  /// called from an explicit "Use my location" grant — never on map open.
  void useDeviceLocation(double lat, double lng) =>
      state = (lat: lat, lng: lng);
}

final discoveryRepositoryProvider = Provider<DiscoveryRepository>(
  (ref) => DiscoveryRepository(
    ref.watch(rpcClientProvider),
    ref.watch(supabaseClientProvider),
  ),
);

/// One gathering's full detail (F007), keyed by id — the reader behind a feed
/// tap. `autoDispose` so leaving the screen frees it, and `.family` so each
/// gathering is a distinct cache entry. Loading/error/data are the provider's
/// job (ADR-028); the screen renders `.when`, and Retry is
/// `ref.invalidate(gatheringDetailProvider(id))`.
///
/// A `null` value is the honest not-found state (zero rows: DRAFT/stale id); a
/// thrown [ZukaRpcException] is the offline/slow path — the two are distinct.
final gatheringDetailProvider =
    FutureProvider.autoDispose.family<GatheringDetail?, String>(
  (ref, gatheringId) =>
      ref.watch(discoveryRepositoryProvider).gatheringDetail(gatheringId),
);

/// The re-emphasis lenses (§1 LensControl). Not page navigation — the SAME feed
/// filtered.
enum Lens { all, live, nearby, tonight, free }

final lensSelectionProvider =
    NotifierProvider<LensSelection, Lens>(LensSelection.new);

class LensSelection extends Notifier<Lens> {
  @override
  Lens build() => Lens.all;
  void select(Lens lens) => state = lens;
}

/// Map lens engaged? (F013) The Map toggle is a *canvas swap on the same
/// screen*, NOT a `go_router` route and NOT a [Lens] value — so it is its own
/// bit of state, independent of the segmented lens. Kept in Riverpod so it
/// survives lens switches and rebuilds (toggle-state survival, DoD). The segment
/// [Lens] still applies to the pins shown on the map.
final mapEngagedProvider =
    NotifierProvider<MapEngaged, bool>(MapEngaged.new);

class MapEngaged extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
  void set(bool v) => state = v;
}

final cityPulseControllerProvider =
    AsyncNotifierProvider<CityPulseController, CityPulseSnapshot>(
  CityPulseController.new,
);

/// Loads and holds the City Pulse feed. Keeps the last-good snapshot in memory
/// so a mid-session network drop re-shows it (the offline state), rather than
/// blanking. Durable cross-cold-start caching would need a storage dependency
/// (path_provider/shared_preferences) → a new ADR; deliberately not added here.
class CityPulseController extends AsyncNotifier<CityPulseSnapshot> {
  CityPulseSnapshot? _lastGood;

  @override
  Future<CityPulseSnapshot> build() => _load();

  Future<CityPulseSnapshot> _load() async {
    final repo = ref.watch(discoveryRepositoryProvider);
    // Watched, not read: a granted "Use my location" changes the origin and
    // this build re-runs from the new point (spec §3.3). `_lastGood` survives
    // the rebuild (same notifier instance), so the offline law still holds.
    final origin = ref.watch(feedOriginProvider);
    final forceOffline = ref.watch(debugForceOfflineProvider);
    try {
      // Debug affordance only — lets a real hand exercise the offline path
      // without physically dropping the loopback network to local Supabase.
      // Never triggers in a release build (the toggle UI is kDebugMode-gated).
      if (forceOffline) {
        throw const ZukaRpcException(
          userMessage: "You're offline — showing what we can.",
          isNetwork: true,
        );
      }
      final sw = Stopwatch()..start();
      final snap = await repo.loadCityPulse(
        lat: origin.lat,
        lng: origin.lng,
      );
      // Perf marker (stripped in release). Measures feed fetch → data ready:
      // device compute + RPC round-trip. Read via `adb logcat | grep ZUKA-PERF`.
      if (!kReleaseMode) {
        debugPrint('[ZUKA-PERF] feed loaded in ${sw.elapsedMilliseconds}ms '
            '(${snap.totalCount} items, ${snap.bands.length} bands)');
      }
      _lastGood = snap;
      return snap;
    } on ZukaRpcException catch (e) {
      // Network unreachable → re-show last view as cached (quiet ribbon). No
      // last view yet (cold offline) → surface the error so the screen shows
      // its offline-empty affordance, never a fake "live" feed.
      if (e.isNetwork && _lastGood != null) return _lastGood!.asCached();
      rethrow;
    }
  }

  /// Pull-to-refresh.
  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(_load);
  }
}

/// Debug-only demonstration toggles. Automatic offline / low-data detection
/// needs a connectivity / data-saver signal that is NOT in the ADR-028
/// authorised dependency set — so for F001 these let a real hand FORCE each
/// state (DoD §4: "force each"), and automatic triggers are logged as an
/// F002/ADR follow-on rather than silently adding a dependency.
final debugForceOfflineProvider =
    NotifierProvider<DebugForceOffline, bool>(DebugForceOffline.new);

class DebugForceOffline extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
}

final lowDataModeProvider =
    NotifierProvider<LowDataMode, bool>(LowDataMode.new);

class LowDataMode extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
}

/// Applies a lens to a snapshot — pure, so it is trivially testable and the
/// screen stays declarative. Filters items within each band and drops any band
/// left empty. Live can never be invented by a lens; it only ever narrows.
CityPulseSnapshot applyLens(CityPulseSnapshot snap, Lens lens) {
  if (lens == Lens.all) return snap;

  bool keep(FeedItem i) {
    switch (lens) {
      case Lens.all:
        return true;
      case Lens.live:
        return i.isLive;
      case Lens.nearby:
        return i.distanceKm != null;
      case Lens.tonight:
        return i.state == GatheringState.tonight ||
            i.state == GatheringState.live;
      case Lens.free:
        return i.isFree;
    }
  }

  final filtered = <Band>[];
  var live = 0;
  var total = 0;
  for (final band in snap.bands) {
    final items = band.items.where(keep).toList();
    if (items.isEmpty) continue;
    filtered.add(Band(
      id: band.id,
      title: band.title,
      layout: band.layout,
      items: items,
    ));
    for (final i in items) {
      total++;
      if (i.isLive) live++;
    }
  }

  return CityPulseSnapshot(
    bands: filtered,
    liveCount: live,
    totalCount: total,
    fromCache: snap.fromCache,
    nearestActivityHint:
        total == 0 ? 'Nothing matches that lens right now — try All.' : null,
  );
}
