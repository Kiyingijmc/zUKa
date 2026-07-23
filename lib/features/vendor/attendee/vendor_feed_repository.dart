import '../../../core/rpc/zuka_rpc_client.dart';
import 'vendor_feed_models.dart';

/// The ATTENDEE vendor-feed read surface (F034 · B1). Wraps the single, real,
/// unmodified backend RPC `vendor_feed` (S023) through [ZukaRpcClient] — never a
/// raw `supabase.rpc` in a widget/provider.
///
/// It is DISTINCT from `../vendor_repository.dart` (the organiser/vendor-side
/// console: register / toggle / orders queue). `vendor_feed` is `authenticated`-
/// only, SECURITY DEFINER, `auth.uid()`-bound, and **attendance-gated**: a caller
/// without a CHECKED_IN ticket for the gathering gets ZERO rows (non-leaky — they
/// cannot even tell whether any vendor exists). This layer therefore maps zero
/// rows to an empty list, which the screen renders as the honest "check in / no
/// vendors yet" state — never an error. anon is blocked at the ACL layer.
class VendorFeedRepository {
  VendorFeedRepository(this._rpc);

  final ZukaRpcClient _rpc;

  /// `vendor_feed(gid)` → the gathering's visible booths (LIVE / PAUSED /
  /// SOLD_OUT), each carrying its display status, company/logo/category,
  /// location, and its capped menu snapshot. Bounded server-side on BOTH axes
  /// (≤200 booths, ≤200 menu items — the RPC clamps, echoed to the RPC contract
  /// §5); the client passes only the gathering id. A [ZukaRpcException]
  /// propagates so the screen can show its offline/retry state — a read failure
  /// is NEVER swallowed into a false "no vendors".
  Future<List<VendorBooth>> listBooths(String gatheringId) async {
    final raw = await _rpc.call('vendor_feed', params: {
      'p_gathering_id': gatheringId,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.map(VendorBooth.fromRow).toList(growable: false);
  }
}
