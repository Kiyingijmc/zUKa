import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/rpc/rpc_providers.dart';
import 'vendor_feed_models.dart';
import 'vendor_feed_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// discovery_providers.dart / vendor_providers.dart — build_runner is unusable
// in this WSL2 env). Ordinary providers.

final vendorFeedRepositoryProvider = Provider<VendorFeedRepository>(
  (ref) => VendorFeedRepository(ref.watch(rpcClientProvider)),
);

/// One gathering's attendee vendor feed (`vendor_feed`), keyed by gathering id.
/// `autoDispose` so leaving the feed frees it; `.family` so each gathering is
/// isolated. Re-fetched on `ref.invalidate` (pull-to-refresh / the Retry
/// affordance). Yields an **empty list** for a caller who is not CHECKED_IN for
/// this gathering (the RPC returns zero rows, non-leaky) → the honest "check in
/// to see vendors" empty state, never an error.
final vendorFeedProvider =
    FutureProvider.autoDispose.family<List<VendorBooth>, String>(
  (ref, gatheringId) =>
      ref.watch(vendorFeedRepositoryProvider).listBooths(gatheringId),
);

/// A single booth, selected from the SAME cached [vendorFeedProvider] read by its
/// `vendor_presence_id`. The detail screen reuses the feed rather than firing a
/// second network call — the whole booth (menu included) already arrived in the
/// feed payload. Returns `null` when the feed loaded but holds no booth with that
/// id (a booth that went terminal / the caller lost check-in between screens) —
/// the screen renders an honest "no longer available" state, not an error. The
/// provider re-emits the feed's own loading/error, so those propagate too.
final boothByPresenceProvider = Provider.autoDispose
    .family<AsyncValue<VendorBooth?>, ({String gatheringId, String presenceId})>(
  (ref, args) {
    final feed = ref.watch(vendorFeedProvider(args.gatheringId));
    return feed.whenData(
      (booths) => booths
          .cast<VendorBooth?>()
          .firstWhere((b) => b!.vendorPresenceId == args.presenceId,
              orElse: () => null),
    );
  },
);
