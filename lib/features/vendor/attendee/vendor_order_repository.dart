import '../../../core/rpc/zuka_rpc_client.dart';
import '../../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_order_models.dart';

/// The ATTENDEE/buyer order surface (F046 · B2). Wraps THREE real, unmodified
/// backend RPCs through [ZukaRpcClient] — never a raw `supabase.rpc` in a
/// widget/provider:
///
///   * `place_vendor_order(p_gathering_id, p_vendor_team_id, p_items)` — S025,
///     LIVE body `20260710110000_fn_place_vendor_order_input_bounds.sql:20`
///     (a `CREATE OR REPLACE` over the original `…100001:91`, RS025-F1 — cite
///     the later file; the original body no longer runs)
///   * `cancel_vendor_order(p_order_id)` — S025, still
///     `20260710100001_fn_vendor_order.sql:377`, PLACED-only
///   * `my_vendor_orders(p_gathering_id)` — S078,
///     `20260723100000_fn_my_vendor_orders.sql:73`
///
/// **No backend work belongs to B2**: this layer only consumes what S025/S078
/// already ship. All three are SECURITY DEFINER, `auth.uid()`-bound, `anon`-
/// REVOKEd; `place_vendor_order` is additionally gated on the caller holding a
/// **CHECKED_IN** ticket for the gathering — the same gate `vendor_feed` applies
/// to the booth list this composer is reached from.
///
/// It is DISTINCT from `vendor_feed_repository.dart` (the read-only B1 booth
/// discovery) and from `../vendor_repository.dart` (the VENDOR's own console
/// queue: accept / ready / reject / collect). Same table, opposite sides of the
/// counter.
///
/// **Money-blind (SOUL red line 4).** Nothing here initiates, splits, confirms,
/// or observes a payment. `listed_value_ugx` is what the buyer will hand the
/// vendor at the booth; ZUKA is blind to whether they did.
class VendorOrderRepository {
  VendorOrderRepository(this._rpc);

  final ZukaRpcClient _rpc;

  /// `place_vendor_order(gathering, team, items)` → the placed order, pickup
  /// token included.
  ///
  /// A REAL write with no idempotency key: **no auto-retry** (ADR-021). A
  /// network-ambiguous call MAY have landed, so the caller settles into a state
  /// that tells the attendee to look at My orders — never one that re-fires.
  ///
  /// `p_items` is `[{"name": …, "quantity": …}]`, the exact shape the RPC's own
  /// item resolution reads (`fn_place_vendor_order_input_bounds.sql:117-128` —
  /// the LIVE body). Prices are NOT sent:
  /// the server takes every unit price from the frozen `vendor_event_menu`
  /// snapshot, which is what makes the total un-tamperable from a client.
  ///
  /// Argument order matches the LIVE signature `place_vendor_order(
  /// p_gathering_id, p_vendor_team_id, p_items)` — named params, so order is
  /// documentary, but pinned here so a signature drift is caught in review.
  Future<PlacedVendorOrder> placeOrder({
    required String gatheringId,
    required String vendorTeamId,
    required List<Map<String, dynamic>> items,
  }) async {
    final raw = await _rpc.call('place_vendor_order', params: {
      'p_gathering_id': gatheringId,
      'p_vendor_team_id': vendorTeamId,
      'p_items': items,
    });
    return PlacedVendorOrder.fromRow(_singleRow(raw));
  }

  /// `cancel_vendor_order(order)` — the buyer's ONLY in-app terminal, legal only
  /// while the order is still `PLACED` (`fn_vendor_order.sql:398-400`; once the
  /// vendor starts preparing, disputes are off-rail because ZUKA isn't in the
  /// money). No funds move in-app on this or any other terminal.
  ///
  /// A real write: **no auto-retry**. The caller re-reads `my_vendor_orders`
  /// rather than flipping a status locally.
  Future<void> cancelOrder(String orderId) async {
    await _rpc.call('cancel_vendor_order', params: {'p_order_id': orderId});
  }

  /// `my_vendor_orders(p_gathering_id)` → the caller's OWN orders at ONE
  /// gathering, live-queue-first. Bounded server-side at **200 rows** (echoed to
  /// the RPC contract §5) — a trim drops terminal rows first, never a live one,
  /// so the queue an attendee is actually waiting on can't fall off the end.
  ///
  /// The RPC's `NULL` "every gathering" mode is deliberately not used here: this
  /// screen is entered from one gathering's booth feed and shows that
  /// gathering's orders. Zero rows is the honest empty state, never an error —
  /// an authed caller who has ordered nothing gets an empty set, not a raise.
  Future<List<MyVendorOrder>> listMyOrders(String gatheringId) async {
    final raw = await _rpc.call('my_vendor_orders', params: {
      'p_gathering_id': gatheringId,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.map(MyVendorOrder.fromRow).toList(growable: false);
  }

  /// A `RETURNS TABLE` RPC arrives as a LIST even when it yields exactly one
  /// row. An empty list would mean the function returned nothing where its own
  /// body guarantees a row — a contract violation. It surfaces as a
  /// [ZukaRpcException] (not a bare `StateError`) so it lands in the SAME
  /// `on ZukaRpcException` catch every other failure does, and the attendee is
  /// told to check My orders rather than being dropped on an unhandled error:
  /// the order may well have been written before the response went wrong.
  static Map<String, dynamic> _singleRow(Object? raw) {
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    return rows.first;
  }
}
