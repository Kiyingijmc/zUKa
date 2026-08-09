import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/rpc/rpc_providers.dart';
import '../../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_feed_models.dart';
import 'vendor_order_models.dart';
import 'vendor_order_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// vendor_feed_providers.dart / vendor_menu_providers.dart — build_runner is
// unusable in this WSL2 env). Ordinary providers.

final vendorOrderRepositoryProvider = Provider<VendorOrderRepository>(
  (ref) => VendorOrderRepository(ref.watch(rpcClientProvider)),
);

/// One gathering's "My orders" list (`my_vendor_orders`), keyed by gathering id.
/// `autoDispose` so leaving the screen frees it; `.family` so each gathering is
/// isolated. Re-fetched on `ref.invalidate` — which is how EVERY settled write
/// on this surface updates it: the client never flips a status locally.
///
/// This is a LIVE queue whose rows change from the vendor's device, so it is
/// re-resolved on entry and on pull-to-refresh; nothing here is cached across
/// screens.
final myVendorOrdersProvider =
    FutureProvider.autoDispose.family<List<MyVendorOrder>, String>(
  (ref, gatheringId) =>
      ref.watch(vendorOrderRepositoryProvider).listMyOrders(gatheringId),
);

// ===========================================================================
// The composer — draft + one commit-once place.
// ===========================================================================

/// The composer's family key: one draft per booth per gathering. A record, so
/// Riverpod's family equality is structural.
typedef OrderComposerKey = ({String gatheringId, String presenceId});

/// Where the composer sits. `composing` while the attendee picks items;
/// `placing` while the single in-flight `place_vendor_order` runs; `placed` once
/// the server has minted the order (the confirmation beat, pickup QR and all);
/// `error` for mapped copy the attendee can act on, back over the draft they
/// still have.
enum OrderComposerPhase { composing, placing, placed, error }

@immutable
class OrderComposerState {
  const OrderComposerState({
    this.phase = OrderComposerPhase.composing,
    this.draft = const OrderDraft(),
    this.placed,
    this.error,
    this.errorIsNetwork = false,
  });

  final OrderComposerPhase phase;

  /// What the attendee has picked so far. Survives an error so a failed place
  /// doesn't cost them the basket they just built — on a 3G connection at a live
  /// event, losing it is the difference between re-tapping and giving up.
  final OrderDraft draft;

  /// The server's own `place_vendor_order` return — present ONLY in
  /// [OrderComposerPhase.placed]. The confirmation renders the pickup QR and the
  /// listed total from THIS, so no follow-up read stands between placing an
  /// order and being able to show it at the booth.
  final PlacedVendorOrder? placed;

  final String? error;
  final bool errorIsNetwork;

  bool get isPlacing => phase == OrderComposerPhase.placing;
}

/// The composer controller, keyed by `(gathering, booth)`. **Commit-once**: an
/// in-flight place is never re-fired, and once an order is `placed` the action
/// is gone entirely — `place_vendor_order` carries no idempotency key, so a
/// double-fire is a real second order the attendee would have to pay for twice
/// at the booth.
///
/// **No auto-retry (ADR-021).** A network-ambiguous place MAY have landed, so
/// the error copy sends the attendee to My orders to look, never "try again".
final orderComposerControllerProvider = NotifierProvider.autoDispose
    .family<OrderComposerController, OrderComposerState, OrderComposerKey>(
  OrderComposerController.new,
);

class OrderComposerController
    extends AutoDisposeFamilyNotifier<OrderComposerState, OrderComposerKey> {
  @override
  OrderComposerState build(OrderComposerKey key) => const OrderComposerState();

  /// Set one item's quantity. Ignored once a place is in flight or done — the
  /// basket that was sent is the basket that was sent.
  void setQuantity(String itemName, int quantity) {
    if (state.phase == OrderComposerPhase.placing ||
        state.phase == OrderComposerPhase.placed) {
      return;
    }
    state = OrderComposerState(
      draft: state.draft.withQuantity(itemName, quantity),
    );
  }

  /// Place the order. [menu] is the booth's LIVE snapshot as the screen has it,
  /// used only to shape `p_items` in menu order — every price still comes from
  /// the server's own frozen copy.
  ///
  /// [vendorTeamId] is the booth's team: `place_vendor_order` binds a team, not
  /// a presence row, so the screen passes the id it read from the feed.
  Future<void> place({
    required String vendorTeamId,
    required List<VendorMenuItem> menu,
  }) async {
    if (state.isPlacing || state.phase == OrderComposerPhase.placed) return;
    final items = state.draft.toRpcItems(menu);
    // An empty basket never reaches the wire: the server rejects it with
    // `check_violation` and the button is disabled anyway — this is the guard
    // that keeps both true if a caller ever gets here another way.
    if (items.isEmpty) return;

    state = OrderComposerState(
      phase: OrderComposerPhase.placing,
      draft: state.draft,
    );
    try {
      final placed = await ref.read(vendorOrderRepositoryProvider).placeOrder(
            gatheringId: arg.gatheringId,
            vendorTeamId: vendorTeamId,
            items: items,
          );
      state = OrderComposerState(
        phase: OrderComposerPhase.placed,
        draft: state.draft,
        placed: placed,
      );
      // The list this order now belongs to is stale the moment it is written.
      ref.invalidate(myVendorOrdersProvider(arg.gatheringId));
    } on ZukaRpcException catch (e) {
      state = OrderComposerState(
        phase: OrderComposerPhase.error,
        draft: state.draft,
        error: classifyPlaceOrderError(e),
        errorIsNetwork: e.isNetwork,
      );
      // A network-ambiguous place may still have landed. Drop the cached list so
      // the attendee's next look at My orders is a real read, not a stale one
      // that would tell them nothing happened.
      if (e.isNetwork) ref.invalidate(myVendorOrdersProvider(arg.gatheringId));
    }
  }

  /// Clear a settled error and return to the basket the attendee still holds.
  void dismissError() {
    if (state.phase != OrderComposerPhase.error) return;
    state = OrderComposerState(draft: state.draft);
  }
}

// ===========================================================================
// Cancel — one commit-once controller per gathering's order list.
// ===========================================================================

/// Where the cancel action sits. [orderId] names WHICH row is acting, so the
/// spinner and any error land on the card the attendee actually tapped.
@immutable
class CancelOrderState {
  const CancelOrderState({this.orderId, this.error, this.errorIsNetwork = false});

  /// The order with a cancel in flight, or `null` when nothing is in flight.
  final String? orderId;

  final String? error;
  final bool errorIsNetwork;

  bool get isWorking => orderId != null && error == null;
}

/// The cancel controller, keyed by gathering id (the list's own key).
/// **Commit-once**: one cancel at a time across the list, and never a re-fire of
/// an in-flight one. On success the list is INVALIDATED rather than locally
/// flipped to `CANCELLED` — the server owns the state machine, and re-reading is
/// also what catches the race where the vendor accepted the order a second
/// before the tap (the RPC would have refused it with `23514`).
final cancelOrderControllerProvider = NotifierProvider.autoDispose
    .family<CancelOrderController, CancelOrderState, String>(
  CancelOrderController.new,
);

class CancelOrderController
    extends AutoDisposeFamilyNotifier<CancelOrderState, String> {
  @override
  CancelOrderState build(String gatheringId) => const CancelOrderState();

  Future<void> cancel(String orderId) async {
    if (state.isWorking) return;
    state = CancelOrderState(orderId: orderId);
    try {
      await ref.read(vendorOrderRepositoryProvider).cancelOrder(orderId);
      state = const CancelOrderState();
      ref.invalidate(myVendorOrdersProvider(arg));
    } on ZukaRpcException catch (e) {
      state = CancelOrderState(
        orderId: orderId,
        error: classifyCancelOrderError(e),
        errorIsNetwork: e.isNetwork,
      );
      // Whatever went wrong, the row's real status is now a question only the
      // server can answer — re-read rather than leave a stale "Cancel" offered.
      ref.invalidate(myVendorOrdersProvider(arg));
    }
  }
}

// ===========================================================================
// Error classifiers — pure, so a test pins each documented CODE to its copy
// without a widget or a network.
// ===========================================================================

/// Map a `place_vendor_order` failure to attendee-facing copy.
///
/// Documented hard-fails (`20260710100001_fn_vendor_order.sql`), by ERRCODE:
///   * `insufficient_privilege` → **42501** — no session (`:124`), or **the
///     attendance gate**: no CHECKED_IN ticket for this gathering (`:139-142`).
///     The two are indistinguishable by code, and the composer is only reachable
///     from an attendance-gated feed, so the copy names the actionable one.
///   * `no_data_found` → **P0002 / 02000** — no Person for the account (`:129`),
///     the vendor team is gone (`:148`), or this vendor has no menu at this
///     gathering (`:157`). All three read the same way to a buyer: the booth
///     isn't taking orders here.
///   * `check_violation` → **23514** — an empty `p_items` (`:161`), or an
///     unknown / unavailable / bad-quantity line (`:193-194`). At a live booth
///     the real cause is almost always an item that sold out since the menu
///     loaded, so the copy sends them back to a fresh menu.
///   * network/timeout — the order MAY have landed; check My orders, never
///     re-fire (ADR-021: `place_vendor_order` has no idempotency key).
String classifyPlaceOrderError(ZukaRpcException e) {
  if (e.isNetwork) {
    return "We couldn't confirm your order went through — check My orders "
        'before ordering again.';
  }
  switch (e.rawCode) {
    case '42501':
      return 'You need to be checked in to this gathering to order — check in '
          'at the gate, then try again.';
    case 'P0002':
    case '02000':
      return "This booth isn't taking orders here right now — go back and "
          'refresh the vendor list.';
    case '23514':
      return 'Something on the menu just changed — go back, refresh the menu, '
          'and order again.';
    default:
      return e.userMessage;
  }
}

/// Map a `cancel_vendor_order` failure to attendee-facing copy.
///
/// Documented hard-fails (same file, `:377-415`), by ERRCODE:
///   * `insufficient_privilege` → **42501** — no session, or the order is not
///     the caller's to cancel (`:394-396`).
///   * `no_data_found` → **P0002 / 02000** — the order id is gone (`:391-393`).
///   * `check_violation` → **23514** — the order is no longer `PLACED`
///     (`:398-400`). The UI only offers Cancel on a PLACED row, so this is the
///     RACE: the vendor accepted it between the read and the tap. Say exactly
///     that — it is true and it tells the attendee what to do.
///   * network/timeout — the cancel MAY have landed; refresh and look.
String classifyCancelOrderError(ZukaRpcException e) {
  if (e.isNetwork) {
    return "We couldn't confirm the cancellation — refresh and check the "
        "order's status.";
  }
  switch (e.rawCode) {
    case '23514':
      return 'Too late to cancel — the booth has already started on it.';
    case 'P0002':
    case '02000':
      return "That order isn't there anymore — refresh to see what happened.";
    case '42501':
      return "That order isn't yours to cancel.";
    default:
      return e.userMessage;
  }
}
