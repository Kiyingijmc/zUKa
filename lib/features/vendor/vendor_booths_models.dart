import 'package:flutter/foundation.dart';

/// The Vendor Booths Manager's data contracts (F035 · sub-project A1). A "booth"
/// is a category-typed S022 `menu_template` lineage (ADR-035) — NOT a new entity.
/// These plain, immutable value types mirror the S075/S077 backend RPC shapes 1:1
/// (`get_vendor_company`, `my_vendor_booths`, `vendor_menu_item` reads). Money is
/// whole-shilling `int` UGX (SOUL.md; never `double` on a price path).
///
/// NOTE — `vendor_company.vendor_status` (the durable capability flag exposed here)
/// is a DIFFERENT concept from the per-event `VendorPresence` lifecycle status
/// (`vendor_status_toggle` / `vendorStatusLabel`) in `vendor_console_screen.dart`.
/// This file names it [VendorBoothCompany.vendorStatus] — a booth-world capability
/// gate, never a live-presence state — so the two never collide in code.

/// The caller's acting vendor company for the booths manager — the curated
/// `get_vendor_company(p_company_id)` row (S077), member-visible fields only
/// (`momo_number`/`owner_person_id` come back NULL for a non-owner and are not
/// modelled here). Drives the `/vendor/booths` entry gate ([vendorStatus]) and the
/// PlanCapMeter / at-cap affordance ([maxActiveTemplates] vs [activeTemplateCount]).
@immutable
class VendorBoothCompany {
  const VendorBoothCompany({
    required this.companyId,
    required this.name,
    required this.vendorStatus,
    required this.plan,
    required this.maxActiveTemplates,
    required this.activeTemplateCount,
  });

  final String companyId;
  final String name;

  /// The durable booth-world capability flag (ADR-035 §5), auto-granted on the
  /// first successful vendor-credential issue. The `/vendor/booths` entry gate
  /// shows only when this is true. NOT the live `VendorPresence` status.
  final bool vendorStatus;

  /// The plan slug — `'free'` today; real tiers are sub-project E (ADR/legal-gated).
  final String plan;

  /// The active-template cap for the plan, or `null` when uncapped (any non-free
  /// plan today). `null` = PlanCapMeter renders nothing, and the at-cap affordance
  /// never fires — never fabricate a limit (§17 colour/limit law).
  final int? maxActiveTemplates;

  /// The company's current count of ACTIVE booth lineages — the figure the client
  /// compares against [maxActiveTemplates] to disable "+ New booth" at the cap.
  final int activeTemplateCount;

  /// True only when the cap is known (a real plan/cap read) — PlanCapMeter and the
  /// at-cap disable both gate on this; when unknown they are absent, not faked.
  bool get capKnown => maxActiveTemplates != null;

  /// At the plan cap — "+ New booth" disables with the §17 explain-why copy. The
  /// server is the guarantee (a raw over-cap `save` still raises); this is courtesy.
  bool get atCap =>
      maxActiveTemplates != null && activeTemplateCount >= maxActiveTemplates!;

  factory VendorBoothCompany.fromRow(Map<String, dynamic> r) => VendorBoothCompany(
        companyId: r['id'] as String,
        name: r['name'] as String,
        vendorStatus: (r['vendor_status'] as bool?) ?? false,
        plan: (r['plan'] as String?) ?? 'free',
        maxActiveTemplates: (r['max_active_templates'] as num?)?.toInt(),
        activeTemplateCount: (r['active_template_count'] as num?)?.toInt() ?? 0,
      );
}

/// One booth — a row from `my_vendor_booths()` (S077): the current active version
/// of a `(vendor_company_id, name)` lineage, with the derived signals the manager
/// renders. All counts/flags are computed across the WHOLE lineage server-side, so
/// a re-version never resets them.
@immutable
class VendorBooth {
  const VendorBooth({
    required this.templateId,
    required this.vendorCompanyId,
    required this.name,
    required this.vendorCategoryId,
    required this.categoryName,
    required this.version,
    required this.usedAtCount,
    required this.categoryLocked,
    required this.liveGatheringRefs,
  });

  final String templateId;
  final String vendorCompanyId;
  final String name;

  /// The booth's category, or `null` for an uncategorized lineage (never
  /// paid-usable until categorized). Drives the CategoryBadge + CategorySelector.
  final String? vendorCategoryId;

  /// The category's display name, or `null` when uncategorized — render nothing,
  /// never a placeholder category.
  final String? categoryName;

  final int version;

  /// How many tickets reference any version of this lineage. Render only when
  /// `> 0` (see [usedAtLabel]) — a zero is never surfaced as "used at 0" (§17: never
  /// fabricate a metric).
  final int usedAtCount;

  /// True once the lineage has issued a paid (non-terminal) vendor credential — its
  /// category is fixed by rule (ADR-035 §3). Also implies the paid-used delete guard
  /// will fire, so the delete copy is chosen off this without reading the raw error.
  final bool categoryLocked;

  /// The LIVE gatherings this booth is imported into — non-empty only when the booth
  /// backs a stall that is live RIGHT NOW (the one truthful place coral appears on
  /// this surface, §17 colour law) and enables the push-to-live affordance.
  final List<String> liveGatheringRefs;

  /// True iff the booth is attached to a gathering that is live right now.
  bool get isLiveNow => liveGatheringRefs.isNotEmpty;

  /// "used at N gatherings", or `null` when the count is zero (nothing rendered).
  String? get usedAtLabel => usedAtCount > 0
      ? 'used at $usedAtCount ${usedAtCount == 1 ? 'gathering' : 'gatherings'}'
      : null;

  factory VendorBooth.fromRow(Map<String, dynamic> r) => VendorBooth(
        templateId: r['template_id'] as String,
        vendorCompanyId: r['vendor_company_id'] as String,
        name: r['name'] as String,
        vendorCategoryId: r['vendor_category_id'] as String?,
        categoryName: r['category_name'] as String?,
        version: (r['version'] as num).toInt(),
        usedAtCount: (r['used_at_count'] as num?)?.toInt() ?? 0,
        categoryLocked: (r['category_locked'] as bool?) ?? false,
        liveGatheringRefs: ((r['live_gathering_refs'] as List<dynamic>?) ??
                const <dynamic>[])
            .cast<String>()
            .toList(growable: false),
      );
}

/// One active platform category — a row from the RLS-scoped `vendor_category`
/// table (GRANT SELECT authenticated). The CategorySelector single-selects over
/// these; the curated Body schema is resolved from the name via [BoothCategoryKind].
@immutable
class VendorCategory {
  const VendorCategory({
    required this.id,
    required this.name,
    required this.sortOrder,
  });

  final String id;
  final String name;
  final int sortOrder;

  /// The curated Body-band schema this category renders (§17.6). Resolved by a
  /// name heuristic because production `vendor_category` rows carry NO canonical
  /// kind/slug (only a free `name` + `trackability_level`) — an unrecognised
  /// category falls back to [BoothCategoryKind.generic] (name + price + stock),
  /// never a wrong schema. A future backend `category_kind` column would make this
  /// exact; until then the heuristic + generic fallback is the honest mapping.
  BoothCategoryKind get kind => BoothCategoryKind.fromName(name);

  factory VendorCategory.fromRow(Map<String, dynamic> r) => VendorCategory(
        id: r['id'] as String,
        name: r['name'] as String,
        sortOrder: (r['sort_order'] as num?)?.toInt() ?? 0,
      );
}

/// The one schema-specific field a curated category adds to the common
/// ItemEditorRow (name · price · in-stock). Everything else rides the generic
/// `vendor_menu_item` shape (ADR-035 decision 6 — one persisted shape, category
/// labels only).
enum BoothItemExtraField {
  /// Food → a free-text "Section" (Mains/Sides/Drinks…) stored on the row's
  /// `category` COLUMN (not attributes).
  section,

  /// Merch → a free-text "Variant / size" stored on `attributes.variant`.
  variant,

  /// Services → a numeric "Duration (min)" stored on `attributes.duration_min`.
  duration,

  /// Generic fallback — no schema-specific field.
  none,
}

/// The curated Body-band schema for the first three categories (§17.6), plus a
/// generic fallback. Adds ONE field + category-specific labels over the common
/// row; never a new persisted shape or a new codepath.
enum BoothCategoryKind {
  food('Menu items', 'Dish name', BoothItemExtraField.section, 'Section',
      'Mains / Sides / Drinks'),
  merch('Products', 'Product', BoothItemExtraField.variant, 'Variant / size',
      'e.g. Large, Red'),
  service('Bookables', 'Service', BoothItemExtraField.duration, 'Duration (min)',
      'e.g. 30'),
  generic('Items', 'Item', BoothItemExtraField.none, '', '');

  const BoothCategoryKind(
    this.bodyNoun,
    this.nameLabel,
    this.extraField,
    this.extraLabel,
    this.extraHint,
  );

  /// The Body band's noun ("Menu items" / "Products" / "Bookables" / "Items").
  final String bodyNoun;

  /// The label for the item's name field ("Dish name" / "Product" / "Service").
  final String nameLabel;

  final BoothItemExtraField extraField;

  /// The label for the schema-specific field (empty for [generic]).
  final String extraLabel;

  /// The hint for the schema-specific field (empty for [generic]).
  final String extraHint;

  /// Availability label ("In stock" for goods, "Taking bookings" for services).
  String get availableLabel =>
      this == BoothCategoryKind.service ? 'Taking bookings' : 'In stock';

  /// Resolve a category kind from its display name (case-insensitive keyword
  /// match). Unknown → [generic]. Deliberately conservative: it only claims a
  /// curated schema when the name clearly signals one.
  static BoothCategoryKind fromName(String? name) {
    final n = (name ?? '').toLowerCase();
    if (n.contains('food') ||
        n.contains('drink') ||
        n.contains('bar') ||
        n.contains('menu')) {
      return BoothCategoryKind.food;
    }
    if (n.contains('merch') ||
        n.contains('goods') ||
        n.contains('craft') ||
        n.contains('retail') ||
        n.contains('art')) {
      return BoothCategoryKind.merch;
    }
    if (n.contains('service') ||
        n.contains('booking') ||
        n.contains('salon') ||
        n.contains('spa')) {
      return BoothCategoryKind.service;
    }
    return BoothCategoryKind.generic;
  }
}

/// One editable Body item — the client-side draft that seeds an ItemEditorRow and
/// serialises into the `save_menu_template` items array. Immutable; the editor
/// holds live [TextEditingController]s and rebuilds a draft on save. The
/// schema-specific value lives in whichever field the category's
/// [BoothCategoryKind.extraField] selects.
@immutable
class BoothItemDraft {
  const BoothItemDraft({
    this.name = '',
    this.priceUgx,
    this.available = true,
    this.section,
    this.variant,
    this.durationMin,
    this.note,
  });

  final String name;

  /// Whole shillings (UGX). `null` while the price field is blank (invalid — the
  /// editor blocks a save until every item has a non-negative price).
  final int? priceUgx;

  final bool available;

  /// Food → the section (also serialised into the row's `category` column).
  final String? section;

  /// Merch → the variant/size (→ `attributes.variant`).
  final String? variant;

  /// Services → the duration in minutes (→ `attributes.duration_min`).
  final int? durationMin;

  /// Food → an optional note (→ `attributes.note`).
  final String? note;

  /// This draft as one element of the `save_menu_template` items JSON array.
  /// Maps to the generic `vendor_menu_item` shape: `name` · `price_ugx` ·
  /// `category` (Food section) · `available` · `sort_order` · `attributes.*`.
  Map<String, dynamic> toItemJson(int sortOrder) {
    final attributes = <String, dynamic>{
      if (note != null && note!.trim().isNotEmpty) 'note': note!.trim(),
      if (variant != null && variant!.trim().isNotEmpty) 'variant': variant!.trim(),
      if (durationMin != null) 'duration_min': durationMin,
    };
    return <String, dynamic>{
      'name': name.trim(),
      'price_ugx': priceUgx ?? 0,
      'category': (section != null && section!.trim().isNotEmpty)
          ? section!.trim()
          : null,
      'available': available,
      'sort_order': sortOrder,
      if (attributes.isNotEmpty) 'attributes': attributes,
    };
  }

  /// Parse one `vendor_menu_item` row (editor prefill) back into a draft. The
  /// category column carries the Food section; the schema-specific attributes
  /// (`variant` / `duration_min` / `note`) come off `attributes`.
  factory BoothItemDraft.fromMenuItemRow(Map<String, dynamic> r) {
    final attrs = (r['attributes'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    return BoothItemDraft(
      name: (r['name'] as String?) ?? '',
      priceUgx: (r['price_ugx'] as num?)?.toInt(),
      available: (r['available'] as bool?) ?? true,
      section: r['category'] as String?,
      variant: attrs['variant'] as String?,
      durationMin: (attrs['duration_min'] as num?)?.toInt(),
      note: attrs['note'] as String?,
    );
  }
}
