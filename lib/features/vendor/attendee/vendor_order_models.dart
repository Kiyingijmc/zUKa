import 'package:flutter/widgets.dart';

import '../../../core/theme/zuka_colors.dart';
import '../vendor_models.dart' show VendorOrderLine, VendorOrderStatus;
import 'vendor_feed_models.dart';

/// The ATTENDEE/buyer-side vendor-ORDER data contracts (F046 · B2) — the write
/// pair `place_vendor_order` / `cancel_vendor_order` (S025) and the read
/// `my_vendor_orders` (S078). Plain, immutable value types that mirror each
/// RPC's shape 1:1 — no client-side invention.
///
/// **Reuses [VendorOrderStatus] and [VendorOrderLine] from `../vendor_models.dart`
/// deliberately.** Those two are direct mirrors of the SAME database domain (the
/// `vendor_order_status_chk` set and the `items` jsonb shape) that both sides of
/// the counter read — a second copy here would be a second place for the seven
/// statuses to drift from the CHECK constraint. What is genuinely buyer-specific
/// — the LABELS an attendee reads, which are not the vendor's queue words — lives
/// below in [attendeeOrderStatusLabel]. The screens themselves stay separate from
/// the vendor console, as B1's models already are.
///
/// **Money-blind throughout (SOUL red line 4 · NPS Act 2020).** `listedValueUgx`
/// is the in-app LISTED value the buyer will pay the VENDOR DIRECTLY at the
/// booth. It is never a paid, received, or confirmed amount, there is no PAID
/// state anywhere in the domain, and no in-app payment step exists to build one.

/// The live server's own per-line quantity ceiling
/// (`fn_place_vendor_order_input_bounds.sql:47`, `c_max_qty CONSTANT INT := 99`).
/// [OrderDraft.withQuantity] clamps to it so the composer never offers a
/// quantity `place_vendor_order` is guaranteed to reject (RF046-3).
const int kVendorOrderMaxItemQuantity = 99;

/// One order of the caller's own — a row from `my_vendor_orders(p_gathering_id)`
/// (S078), mirrored 1:1. The server orders these live-first (the three active
/// states before every terminal one, oldest `placed_at` first within each), so
/// render in server order and do NOT re-sort.
@immutable
class MyVendorOrder {
  const MyVendorOrder({
    required this.id,
    required this.vendorCompanyName,
    required this.status,
    required this.items,
    required this.listedValueUgx,
    required this.orderQrToken,
    required this.placedAt,
    this.readyAt,
    this.collectedAt,
    this.terminalAt,
  });

  final String id;

  /// The booth's `vendor_company.name` — who the buyer is waiting on.
  final String vendorCompanyName;

  final VendorOrderStatus status;

  /// The frozen line-item snapshot at placement. Product data, not PII — render
  /// it, never re-price it.
  final List<VendorOrderLine> items;

  /// The in-app LISTED order value (whole shillings UGX) — what to pay the
  /// vendor at the booth. Never a paid/received amount.
  final int listedValueUgx;

  /// The pickup token the vendor scans at handover (`collect_vendor_order` binds
  /// identity by this token, not by the order id — that is the anti-fraud shape).
  final String orderQrToken;

  final DateTime placedAt;
  final DateTime? readyAt;
  final DateTime? collectedAt;
  final DateTime? terminalAt;

  /// True for the three live-queue states — the order is still going somewhere.
  bool get isActive => status.isActive;

  /// The buyer may cancel ONLY while `PLACED` — the exact guard
  /// `cancel_vendor_order` enforces (`fn_vendor_order.sql:398-400`, "cancel only
  /// while PLACED"). The UI offers the action only when this is true, so the
  /// button can never be one the server would refuse with `23514`.
  bool get canCancel => status == VendorOrderStatus.placed;

  factory MyVendorOrder.fromRow(Map<String, dynamic> r) => MyVendorOrder(
        id: r['id'] as String,
        vendorCompanyName: r['vendor_company_name'] as String? ?? 'Vendor',
        status: VendorOrderStatus.fromWire(r['status'] as String),
        items: ((r['items'] as List<dynamic>?) ?? const <dynamic>[])
            .cast<Map<String, dynamic>>()
            .map(VendorOrderLine.fromJson)
            .toList(growable: false),
        listedValueUgx: (r['listed_value_ugx'] as num?)?.toInt() ?? 0,
        orderQrToken: r['order_qr_token'] as String,
        placedAt: DateTime.parse(r['placed_at'] as String),
        readyAt: _time(r['ready_at']),
        collectedAt: _time(r['collected_at']),
        terminalAt: _time(r['terminal_at']),
      );

  static DateTime? _time(Object? v) =>
      v == null ? null : DateTime.parse(v as String);
}

/// What `place_vendor_order` itself returns — `(order_id, order_qr_token,
/// listed_value_ugx, status)`. The confirmation beat renders the pickup QR from
/// THIS, not from a follow-up read: the token the server just minted is already
/// on the wire, so a second round trip would only add a failure mode on a 3G
/// connection at a live event.
@immutable
class PlacedVendorOrder {
  const PlacedVendorOrder({
    required this.orderId,
    required this.orderQrToken,
    required this.listedValueUgx,
    required this.status,
  });

  final String orderId;
  final String orderQrToken;

  /// Server-computed from the FROZEN menu snapshot, never from what the client
  /// sent (anti-tamper — `fn_place_vendor_order_input_bounds.sql:100-130`, the
  /// LIVE body, resolves every line
  /// against `vendor_event_menu`). The composer's running total is a preview of
  /// this; this is the truth, so the confirmation shows THIS number.
  final int listedValueUgx;

  final VendorOrderStatus status;

  factory PlacedVendorOrder.fromRow(Map<String, dynamic> r) => PlacedVendorOrder(
        orderId: r['order_id'] as String,
        orderQrToken: r['order_qr_token'] as String,
        listedValueUgx: (r['listed_value_ugx'] as num?)?.toInt() ?? 0,
        status: VendorOrderStatus.fromWire(r['status'] as String),
      );
}

/// The attendee's words for each of the seven statuses, with the colour the
/// state chip carries. Deliberately NOT the vendor console's labels: the vendor
/// reads a work queue ("New" / "Preparing"), the buyer reads their own order's
/// journey ("Sent" / "Being made"). `REJECTED` reads "Declined" — the vendor
/// turned it down, which is a fact about the booth, not a verdict on the person.
///
/// None of the seven mentions payment: there is no PAID state to name, and
/// "Collected" is a handover fact, never a payment assertion (SOUL red line 4).
({String label, Color color}) attendeeOrderStatus(VendorOrderStatus s) =>
    switch (s) {
      VendorOrderStatus.placed => (
          label: 'Sent to the booth',
          color: ZukaColors.emberGold,
        ),
      VendorOrderStatus.preparing => (
          label: 'Being made',
          color: ZukaColors.warning,
        ),
      VendorOrderStatus.ready => (
          label: 'Ready to collect',
          color: ZukaColors.success,
        ),
      VendorOrderStatus.collected => (
          label: 'Collected',
          color: ZukaColors.success,
        ),
      VendorOrderStatus.rejected => (
          label: 'Declined',
          color: ZukaColors.error,
        ),
      VendorOrderStatus.cancelled => (
          label: 'Cancelled',
          color: ZukaColors.ink3,
        ),
      VendorOrderStatus.expired => (
          label: 'Expired',
          color: ZukaColors.ink3,
        ),
    };

/// The one-line explanation under a settled order — what actually happened, in
/// the buyer's terms. `null` for the states whose chip already says everything.
String? attendeeOrderNote(VendorOrderStatus s) => switch (s) {
      VendorOrderStatus.placed => 'Waiting for the booth to accept it.',
      VendorOrderStatus.preparing => null,
      VendorOrderStatus.ready => null,
      VendorOrderStatus.collected => null,
      // The bounded reject reason (`sold_out`/`closing`/`cannot_fulfil`/`other`)
      // is recorded on the VendorOrderRejected event but is NOT a column
      // `my_vendor_orders` returns — so this copy must not pretend to know it.
      // Surfacing the reason needs a backend change; see the F046 hand-off.
      VendorOrderStatus.rejected =>
        "The booth couldn't take this one — order again or try another booth.",
      VendorOrderStatus.cancelled => 'You cancelled this order.',
      VendorOrderStatus.expired =>
        'It waited too long at the booth and was closed off.',
    };

// ===========================================================================
// The composer's draft — pure, testable, no widgets.
// ===========================================================================

/// An in-progress order: how many of each menu item the attendee has picked.
/// Immutable — every stepper tap produces a new draft, so the controller's state
/// transitions are as inspectable as any other provider's.
///
/// Keyed by item NAME because that is what `place_vendor_order` resolves against
/// (`p_items` is `[{"name": …, "quantity": …}]`, matched to the frozen snapshot's
/// own `name` — `fn_place_vendor_order_input_bounds.sql:117-128`, the LIVE body
/// that superseded `fn_vendor_order.sql`'s). The menu snapshot has no item id
/// on the wire, so a name key is the contract, not a shortcut.
@immutable
class OrderDraft {
  const OrderDraft([this.quantities = const <String, int>{}]);

  final Map<String, int> quantities;

  int quantityOf(String name) => quantities[name] ?? 0;

  bool get isEmpty => quantities.isEmpty;

  /// Total distinct lines — what the server will receive as `p_items`.
  int get lineCount => quantities.length;

  /// Set one item's quantity. A quantity of `0` or less REMOVES the line rather
  /// than sending a zero: the server rejects `quantity < 1` outright — and
  /// `quantity > 99` with it (`fn_place_vendor_order_input_bounds.sql:108`,
  /// RS025-F1) — so a zero line would fail the whole order.
  ///
  /// RF046-3: clamped to [kVendorOrderMaxItemQuantity] here, not just at the
  /// stepper — this is the one place every caller's quantity passes through, so
  /// the guard holds even if a future entry point (bulk-add, a deep link) skips
  /// the stepper widget. A quantity the server would refuse must never be
  /// representable in a draft at all.
  OrderDraft withQuantity(String name, int quantity) {
    final next = Map<String, int>.from(quantities);
    final clamped = quantity > kVendorOrderMaxItemQuantity
        ? kVendorOrderMaxItemQuantity
        : quantity;
    if (clamped <= 0) {
      next.remove(name);
    } else {
      next[name] = clamped;
    }
    return OrderDraft(Map<String, int>.unmodifiable(next));
  }

  /// The running total, computed ONLY from the menu snapshot's own prices — the
  /// client never invents or edits an amount. This is a PREVIEW of what the
  /// server will compute; the placed order's `listed_value_ugx` is the truth.
  ///
  /// An item that has vanished from the snapshot contributes nothing rather than
  /// crashing — the composer re-reads the feed on entry, and the server would
  /// reject the stale line anyway with `check_violation`.
  int totalUgx(List<VendorMenuItem> menu) {
    var total = 0;
    for (final item in menu) {
      total += item.priceUgx * quantityOf(item.name);
    }
    return total;
  }

  /// `p_items` for `place_vendor_order`, in menu order so the frozen `items`
  /// array reads the way the attendee saw the menu.
  List<Map<String, dynamic>> toRpcItems(List<VendorMenuItem> menu) => [
        for (final item in menu)
          if (quantityOf(item.name) > 0)
            {'name': item.name, 'quantity': quantityOf(item.name)},
      ];
}
