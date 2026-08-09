import 'package:flutter/foundation.dart';

import 'vendor_booths_models.dart';

/// The vendor hub **Menu tab**'s data contracts (F045 · C2). The live listing a
/// buyer orders from is the per-event SNAPSHOT `vendor_event_menu` (S022) — one
/// row per `(vendor_team_id, gathering_id)`, whose `items` JSONB is a FROZEN copy
/// of the durable booth template's items at import/push time. Nothing here is
/// editable: the durable template (F035 `/vendor/booths`) is the only writable
/// surface, and `import_menu_template` / `push_menu_template_to_live` are the only
/// paths that change this snapshot.
///
/// Money is whole-shilling `int` UGX (SOUL.md; never `double` on a price path),
/// rendered only through `PriceText`.

/// One frozen item in a gathering's live vendor menu. Mirrors the snapshot's
/// `items` element 1:1 (`20260708100000_vendor_menu_templates.sql:141-143`):
/// `{name, price_ugx, category, sort_order, available}`.
@immutable
class VendorEventMenuItem {
  const VendorEventMenuItem({
    required this.name,
    required this.priceUgx,
    this.category,
    this.sortOrder = 0,
    this.available = true,
  });

  final String name;

  /// Whole shillings (BIGINT UGX), frozen at import. Display data only — no
  /// payment path dereferences it (the buyer pays the vendor directly at pickup).
  final int priceUgx;

  /// The item's section, or `null` for an unsectioned item — render it in a
  /// generic "Menu" group, never a fabricated category name.
  final String? category;

  final int sortOrder;

  /// The availability the vendor last froze into this snapshot. **Display-only
  /// here**: there is no client write path to `vendor_event_menu` (its INSERT/
  /// UPDATE/DELETE are REVOKEd from `anon, authenticated`, `:216-218`) and no
  /// per-item availability RPC exists, so flipping this means editing the booth
  /// in F035 and pushing again.
  final bool available;

  factory VendorEventMenuItem.fromJson(Map<String, dynamic> r) =>
      VendorEventMenuItem(
        name: r['name'] as String,
        priceUgx: (r['price_ugx'] as num).toInt(),
        category: r['category'] as String?,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
        available: (r['available'] as bool?) ?? true,
      );
}

/// One `(team, gathering)` live menu snapshot — the `vendor_event_menu` row.
@immutable
class VendorEventMenu {
  const VendorEventMenu({
    required this.id,
    required this.sourceTemplateId,
    required this.sourceTemplateVersion,
    required this.items,
    this.importedAt,
  });

  final String id;

  /// The booth template VERSION this snapshot was frozen from. Kept because it is
  /// the lineage key `push_menu_template_to_live` resolves from — not rendered
  /// (F035 surfaces no version number to a vendor either).
  final String sourceTemplateId;
  final int sourceTemplateVersion;

  /// The frozen items, in the server's order (`sort_order, name` — the import's
  /// own `jsonb_agg ... ORDER BY`). Never re-sorted client-side.
  final List<VendorEventMenuItem> items;

  final DateTime? importedAt;

  factory VendorEventMenu.fromRow(Map<String, dynamic> r) => VendorEventMenu(
        id: r['id'] as String,
        sourceTemplateId: r['source_template_id'] as String,
        sourceTemplateVersion: (r['source_template_version'] as num).toInt(),
        items: [
          for (final i in (r['items'] as List<dynamic>? ?? const []))
            VendorEventMenuItem.fromJson(i as Map<String, dynamic>),
        ],
        importedAt: r['imported_at'] == null
            ? null
            : DateTime.parse(r['imported_at'] as String),
      );
}

/// One rendered section of a live menu — a category group.
@immutable
class VendorMenuSection {
  const VendorMenuSection({required this.category, required this.items});

  /// The section's category, or `null` for the unsectioned group.
  final String? category;
  final List<VendorEventMenuItem> items;
}

/// Group a snapshot's items into sections **by first appearance**, preserving the
/// server's item order within each. The snapshot is ordered globally by
/// `sort_order, name`, so categories can interleave; grouping by first appearance
/// keeps the vendor's own sort intent without re-sorting anything. Pure, so a test
/// pins it without a widget.
List<VendorMenuSection> groupMenuSections(List<VendorEventMenuItem> items) {
  final order = <String?>[];
  final buckets = <String?, List<VendorEventMenuItem>>{};
  for (final item in items) {
    final key = (item.category?.trim().isEmpty ?? true) ? null : item.category;
    final bucket = buckets[key];
    if (bucket == null) {
      order.add(key);
      buckets[key] = [item];
    } else {
      bucket.add(item);
    }
  }
  return [
    for (final key in order)
      VendorMenuSection(category: key, items: buckets[key]!),
  ];
}

/// Everything the Menu tab needs for one `(team, gathering)`, in ONE value so the
/// tab renders exactly one of three honest states and never a half-loaded mix.
///
/// * [live] non-null — the event has a menu; the tab shows it + "Push updates".
/// * [live] null, [importable] non-empty — FIRST VISIT: nothing imported yet.
///   `push_menu_template_to_live` would raise `no_data_found` here
///   (`20260722100001_fn_menu_template_category_guards.sql:550-553`), so the tab
///   offers "Import your menu" per active booth lineage instead, never a push.
/// * both empty — the vendor has never built a booth; the tab says so and points
///   at `/vendor/booths`, never a blank or fabricated menu.
@immutable
class VendorEventMenuView {
  const VendorEventMenuView({this.live, this.importable = const []});

  final VendorEventMenu? live;

  /// The caller's ACTIVE booth lineages **for this team's company only**
  /// (`my_vendor_booths`, filtered) — importing another company's template raises
  /// `42501` server-side, so a cross-company row is never offered. Only populated
  /// when [live] is null (the import decision is the only thing it drives).
  final List<VendorBooth> importable;

  bool get hasLiveMenu => live != null;
  bool get canImport => live == null && importable.isNotEmpty;
  bool get hasNoBooths => live == null && importable.isEmpty;
}
