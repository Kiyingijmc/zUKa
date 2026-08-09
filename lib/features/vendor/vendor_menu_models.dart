import 'package:flutter/foundation.dart';

import 'vendor_booths_models.dart';
import 'vendor_models.dart' show kTerminalGatheringStatuses;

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

/// One `menu_template` row reduced to the four fields the CR-4 staleness check
/// needs — the durable booth library's lineage key `(vendor_company_id, name)`,
/// its [version], and whether it is the lineage's CURRENT row.
///
/// Never rendered: a vendor is shown "your booth has newer items", never a
/// version number (F035 surfaces none either).
@immutable
class MenuTemplateRef {
  const MenuTemplateRef({
    required this.id,
    required this.vendorCompanyId,
    required this.name,
    required this.version,
    required this.active,
  });

  final String id;
  final String vendorCompanyId;
  final String name;
  final int version;
  final bool active;

  factory MenuTemplateRef.fromRow(Map<String, dynamic> r) => MenuTemplateRef(
        id: r['id'] as String,
        vendorCompanyId: r['vendor_company_id'] as String,
        name: r['name'] as String,
        version: (r['version'] as num).toInt(),
        active: (r['active'] as bool?) ?? false,
      );
}

/// The CURRENT active version of the lineage [sourceTemplateId] belongs to, or
/// `null` when [rows] cannot answer it.
///
/// Mirrors `push_menu_template_to_live`'s OWN resolution exactly
/// (`20260722100001_fn_menu_template_category_guards.sql:557-571`): the source
/// template row → its `(vendor_company_id, name)` lineage → that lineage's
/// `active = true` row. Reproducing the server's rule is the point — a staleness
/// signal that disagreed with what the push would actually do would be a lie.
///
/// `null` (source row not in [rows], or the lineage has no active version left —
/// the deactivated-booth case the push itself raises `no_data_found` for) means
/// **unknown**, and the tab then says nothing about freshness rather than
/// guessing. At most one row can match: the partial unique active index
/// (`20260708100000_vendor_menu_templates.sql`) is the DB's guarantee.
///
/// Pure, so a test pins the comparison without a widget or a network.
int? activeLineageVersion(
  List<MenuTemplateRef> rows,
  String sourceTemplateId,
) {
  MenuTemplateRef? source;
  for (final r in rows) {
    if (r.id == sourceTemplateId) {
      source = r;
      break;
    }
  }
  if (source == null) return null;

  for (final r in rows) {
    if (r.active &&
        r.vendorCompanyId == source.vendorCompanyId &&
        r.name == source.name) {
      return r.version;
    }
  }
  return null;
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
  const VendorEventMenuView({
    this.live,
    this.importable = const [],
    this.currentTemplateVersion,
    this.gatheringStatus,
  });

  final VendorEventMenu? live;

  /// The caller's ACTIVE booth lineages **for this team's company only**
  /// (`my_vendor_booths`, filtered) — importing another company's template raises
  /// `42501` server-side, so a cross-company row is never offered. Only populated
  /// when [live] is null (the import decision is the only thing it drives).
  final List<VendorBooth> importable;

  /// The booth lineage's CURRENT active version (RF048-2b · CR-4), or `null` when
  /// unknown — only read when [live] exists (nothing to be stale against
  /// otherwise), and `null` on any read failure so a blip degrades to the shipped
  /// behaviour (menu renders, freshness silent) instead of blanking the tab.
  final int? currentTemplateVersion;

  /// The gathering's own lifecycle status (RF048-2b · CR-5), or `null` when
  /// unknown — same read/degradation posture as [currentTemplateVersion].
  final String? gatheringStatus;

  bool get hasLiveMenu => live != null;
  bool get canImport => live == null && importable.isNotEmpty;
  bool get hasNoBooths => live == null && importable.isEmpty;

  /// The booth has moved on since this snapshot was frozen — pushing WOULD change
  /// what buyers see. Any difference counts, not just a higher version: a vendor
  /// who rolled a lineage back to an older active version has also drifted, and
  /// the push would apply that rollback here too.
  bool get hasNewerBoothItems =>
      live != null &&
      currentTemplateVersion != null &&
      currentTemplateVersion != live!.sourceTemplateVersion;

  /// This event already shows the booth's current items — a push here is a
  /// genuine no-op. Distinct from "unknown": both are `false` when
  /// [currentTemplateVersion] is `null`.
  bool get menuIsCurrent =>
      live != null &&
      currentTemplateVersion != null &&
      currentTemplateVersion == live!.sourceTemplateVersion;

  /// The gathering is history — the snapshot is frozen for good, so the tab shows
  /// it read-only and offers no push. Unknown status ⇒ `false` (the tab keeps the
  /// shipped affordance rather than hiding a vendor's only action on a guess).
  bool get isGatheringOver =>
      gatheringStatus != null &&
      kTerminalGatheringStatuses.contains(gatheringStatus);
}

/// The one honest line under a live menu about whether pushing would change
/// anything — `null` when the lineage version could not be read, because "we
/// don't know" is silence, never a fabricated reassurance.
///
/// Pure, so a test pins all three branches without a widget (F041 lesson).
String? menuFreshnessNote(VendorEventMenuView view) {
  if (view.hasNewerBoothItems) {
    return 'Your booth has newer items — push them to this event.';
  }
  if (view.menuIsCurrent) return 'This event has your latest menu.';
  return null;
}
