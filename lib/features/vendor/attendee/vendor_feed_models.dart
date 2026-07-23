import 'package:flutter/foundation.dart';

/// The ATTENDEE-side vendor-feed data contracts (F034 · B1). Plain, immutable
/// value types that mirror `vendor_feed(p_gathering_id, p_limit,
/// p_menu_item_limit)`'s RETURNS TABLE shape 1:1 — no client-side invention.
///
/// This is a SEPARATE surface from the organiser/vendor-side console models in
/// `../vendor_models.dart` (F009/F032/C3): those back the vendor's OWN console
/// (register / toggle / orders queue); these back the attendee's read-only
/// discovery of booths at a gathering they are CHECKED_IN to. Money-blind — a
/// menu item carries a LISTED `price_ugx` only (pay-at-booth, B2), never a paid
/// amount.

/// A booth's live display status, projected from `vendor_presence.status`. The
/// feed only ever returns the visible set — `LIVE` / `PAUSED` / `SOLD_OUT` — so a
/// paused or sold-out booth stays **visible-but-labelled** (the whole reason the
/// backend keeps them in the feed rather than hiding them). [unknown] is a
/// forward-guard for a status this client version has not been taught; the RPC
/// never returns one today.
enum BoothStatus {
  live('LIVE', 'Open'),
  paused('PAUSED', 'Paused'),
  soldOut('SOLD_OUT', 'Sold out'),
  unknown('', '—');

  const BoothStatus(this.wire, this.label);

  /// The exact `display_status` string the RPC returns.
  final String wire;

  /// The attendee-facing label shown on the status chip. `Open` — not `Live`:
  /// coral "Live" is reserved for a gathering that is live right now (FDES-02),
  /// never a booth's own presence, so a booth reads `Open` / `Paused` /
  /// `Sold out`.
  final String label;

  /// True only for a booth actually open for business right now.
  bool get isOpen => this == BoothStatus.live;

  static BoothStatus fromWire(String? w) =>
      values.firstWhere((s) => s.wire == w, orElse: () => BoothStatus.unknown);
}

/// One frozen line on a booth's menu — an element of the `menu_items` JSONB the
/// feed carries (the `vendor_event_menu` snapshot: `{name, price_ugx, category,
/// sort_order, available}`). Product data, not PII — render it, never re-price
/// it. The array arrives already ordered (server `sort_order, name`) and capped
/// to `p_menu_item_limit`, so render in array order.
@immutable
class VendorMenuItem {
  const VendorMenuItem({
    required this.name,
    required this.priceUgx,
    this.category,
    this.available = true,
  });

  final String name;

  /// Whole shillings (BIGINT UGX). `0` renders "Free" through [PriceText]; never
  /// a `double` on a price path (SOUL.md).
  final int priceUgx;

  /// The item's menu section, or `null` when uncategorised — render nothing, not
  /// a fabricated heading.
  final String? category;

  /// Whether the vendor still has it. A false item stays visible-but-labelled
  /// (mirrors the booth-status posture) — struck through / "Sold out", never
  /// silently dropped.
  final bool available;

  factory VendorMenuItem.fromJson(Map<String, dynamic> j) => VendorMenuItem(
        name: j['name'] as String,
        priceUgx: (j['price_ugx'] as num).toInt(),
        category: j['category'] as String?,
        available: j['available'] as bool? ?? true,
      );
}

/// One booth at a gathering — a row from `vendor_feed`, mirrored 1:1. The RPC is
/// attendance-gated (a caller without a CHECKED_IN ticket for the gathering gets
/// ZERO rows, non-leaky), SECURITY DEFINER, `auth.uid()`-bound, and caps both
/// axes (≤200 booths, ≤200 menu items) — so this layer passes only ids and never
/// trusts the payload unbounded.
@immutable
class VendorBooth {
  const VendorBooth({
    required this.vendorCompanyId,
    required this.companyName,
    required this.vendorTeamId,
    required this.vendorPresenceId,
    required this.status,
    required this.menuItems,
    required this.menuItemTotal,
    required this.menuTruncated,
    this.logoUrl,
    this.teamLabel,
    this.categoryName,
    this.locationText,
  });

  final String vendorCompanyId;
  final String companyName;
  final String vendorTeamId;

  /// The booth's stable id for this gathering — the row the detail screen is
  /// addressed by (`/g/:gid/booths/:presenceId`) and the key `place_vendor_order`
  /// will bind against in B2.
  final String vendorPresenceId;

  final BoothStatus status;

  /// The booth's imported menu snapshot, capped to `p_menu_item_limit` server-side
  /// and rendered in array order (already `sort_order, name`).
  final List<VendorMenuItem> menuItems;

  /// The TRUE item count on the booth's menu — may exceed `menuItems.length` when
  /// [menuTruncated]. Never render a fabricated count; render this.
  final int menuItemTotal;

  /// True when the booth's menu had more items than the per-vendor cap returned —
  /// the detail screen surfaces an honest "more at the booth" note (RS022-F1: the
  /// snapshot is uncapped at storage, so the feed caps and flags it).
  final bool menuTruncated;

  /// The company logo URL, or `null` — render an initial-letter fallback, never a
  /// broken image.
  final String? logoUrl;

  /// The vendor team's label (e.g. a stall name distinct from the company), or
  /// `null`.
  final String? teamLabel;

  /// The booth's category (`vendor_category.name`), or `null` when the credential
  /// carried none.
  final String? categoryName;

  /// Where to find the booth on the ground, or `null` when the vendor set none.
  final String? locationText;

  factory VendorBooth.fromRow(Map<String, dynamic> r) => VendorBooth(
        vendorCompanyId: r['vendor_company_id'] as String,
        companyName: r['company_name'] as String? ?? 'Vendor',
        vendorTeamId: r['vendor_team_id'] as String,
        vendorPresenceId: r['vendor_presence_id'] as String,
        status: BoothStatus.fromWire(r['display_status'] as String?),
        menuItems: ((r['menu_items'] as List<dynamic>?) ?? const <dynamic>[])
            .cast<Map<String, dynamic>>()
            .map(VendorMenuItem.fromJson)
            .toList(growable: false),
        menuItemTotal: (r['menu_item_total'] as num?)?.toInt() ?? 0,
        menuTruncated: r['menu_truncated'] as bool? ?? false,
        logoUrl: r['logo_url'] as String?,
        teamLabel: r['team_label'] as String?,
        categoryName: r['category_name'] as String?,
        locationText: r['location_text'] as String?,
      );
}
