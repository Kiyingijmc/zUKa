import 'package:flutter/foundation.dart';

import '../templates/template_fill.dart';
import '../templates/template_spec.dart';

/// The attendee gathering-detail read model (F007). Maps exactly one
/// `gathering_detail(uuid)` row into an immutable DTO — the ONE place that knows
/// that RPC's row shape, so the screen and its widgets never touch a raw map.
///
/// Contract it consumes (docs/flutter/ZUKA_FLUTTER_RPC_CONTRACT.md §5, RS029):
///   • a row is returned ONLY for a discoverable, non-DRAFT gathering — a
///     DRAFT/stale/unknown id yields zero rows → [GatheringDetail.fromRows]
///     returns null (the screen's not-found state);
///   • [tiers] are the **8 cheapest** active non-vendor tiers, price-ordered —
///     a 9th is silently absent, so the UI must never imply completeness;
///   • all post-publish statuses (PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED)
///     are returned, so a returned row is NOT necessarily on sale — branch on
///     [status]; and
///   • `remaining` is a true count ONLY when 1..10, else NULL — never infer a
///     number from its absence.
@immutable
class GatheringDetail {
  const GatheringDetail({
    required this.id,
    required this.title,
    required this.types,
    required this.medium,
    required this.status,
    required this.isLive,
    required this.tiers,
    this.description,
    this.venueName,
    this.venueAddress,
    this.startsAt,
    this.endsAt,
    this.posterObjectPath,
    this.posterTemplateName,
    this.posterTemplateSpec,
    this.posterFill,
  });

  final String id;
  final String title;
  /// Raw `gathering_types` tokens, 1..6 (e.g. `['music','comedy']`) — S060
  /// replaced the scalar `gathering_type` with this array. Empty only if the
  /// RPC returned NULL, which the table's NOT NULL makes unreachable in
  /// practice; the UI still degrades quietly rather than asserting.
  final List<String> types;
  final String medium; // physical | digital | hybrid
  final String status; // PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED

  final bool isLive;

  /// The cheapest ≤8 active non-vendor tiers, price-ordered (RPC cap).
  final List<DetailTier> tiers;

  /// The gathering's own words. NULL/blank for a gathering created before the
  /// description field had a writer — the UI omits it gracefully, never an
  /// empty box.
  final String? description;

  /// Physical venue. Null for a purely digital gathering (no venue row).
  final String? venueName;
  final String? venueAddress;

  final DateTime? startsAt;
  final DateTime? endsAt;

  /// The gathering's poster as a Storage object *key* (ADR-009 — a reference,
  /// never bytes). NULL ⇒ no poster: the UI renders the neutral hero, never a
  /// broken image. When present, it is served public/zero-login via the
  /// documented URL convention (RPC contract §5) — see the Detail hero
  /// (`OrganiserRepository.posterPublicUrl` builds the same URL S057's
  /// public-READ bucket serves to both the anon reader and the organiser). The
  /// path is opaque; never parse the `<gathering_id>/<uuid>.<ext>` shape here.
  final String? posterObjectPath;

  /// The organiser's chosen ZUKA display style (ADR-037, T1). NULL ⇒ no style
  /// picked; the Detail hero falls back to the photo, then the neutral header.
  /// The name is the catalog identity (e.g. `midnight`); the spec drives the
  /// on-device render; the fill carries the bounded edits.
  final String? posterTemplateName;
  final TemplateSpec? posterTemplateSpec;
  final TemplateFill? posterFill;

  bool get isDigital => medium == 'digital';

  /// True only when a real poster reference exists — a NULL/blank path renders
  /// the neutral hero, never a broken image (RPC contract §5).
  bool get hasPoster =>
      posterObjectPath != null && posterObjectPath!.trim().isNotEmpty;

  /// True only when a well-formed chosen template exists. A malformed spec (or a
  /// forbidden QR painter) parses to NULL upstream, so this stays false and the
  /// hero degrades to the photo/neutral path — never a broken render.
  bool get hasTemplate => posterTemplateSpec != null;

  /// A returned row is not necessarily purchasable — these drive the honest
  /// status banner (the reader-sweep says branch on status, never assume "row
  /// returned == on sale").
  bool get isEnded => status == 'ENDED' || status == 'CLOSED';
  bool get isCancelled => status == 'CANCELLED';

  /// True only when the gathering's own words are worth rendering — a NULL or
  /// whitespace-only description shows nothing (no empty box).
  bool get hasDescription =>
      description != null && description!.trim().isNotEmpty;

  /// Zero rows ⇒ the id is DRAFT/non-discoverable/stale ⇒ not-found.
  static GatheringDetail? fromRows(List<Map<String, dynamic>> rows) {
    if (rows.isEmpty) return null;
    return GatheringDetail.fromRow(rows.first);
  }

  factory GatheringDetail.fromRow(Map<String, dynamic> r) {
    final rawTiers = (r['tiers'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    return GatheringDetail(
      id: r['gathering_id'] as String,
      title: (r['title'] as String?) ?? 'Untitled',
      types: [
        for (final t in (r['gathering_types'] as List<dynamic>? ?? const []))
          if (t != null) t as String,
      ],
      medium: (r['gathering_medium'] as String?) ?? 'physical',
      status: (r['status'] as String?) ?? '',
      isLive: (r['is_live'] as bool?) ?? false,
      description: r['description'] as String?,
      venueName: r['venue_name'] as String?,
      venueAddress: r['venue_address'] as String?,
      startsAt: _parse(r['starts_at']),
      endsAt: _parse(r['ends_at']),
      posterObjectPath: r['poster_object_path'] as String?,
      posterTemplateName: r['poster_template_name'] as String?,
      posterTemplateSpec: _parseSpec(r['poster_template_spec']),
      posterFill: _parseFill(r['poster_fill']),
      tiers: [for (final t in rawTiers) DetailTier.fromJson(t)],
    );
  }

  /// Parse the chosen template's spec defensively: a malformed spec — or one that
  /// declares a forbidden QR painter (throws in [TemplateSpec.fromJson]) — yields
  /// NULL so the hero falls back to the photo, never a broken render or a crash on
  /// the attendee-facing screen.
  static TemplateSpec? _parseSpec(dynamic v) {
    if (v is! Map) return null;
    try {
      return TemplateSpec.fromJson(Map<String, dynamic>.from(v));
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static TemplateFill? _parseFill(dynamic v) =>
      v is Map ? TemplateFill.fromJson(Map<String, dynamic>.from(v)) : null;

  static DateTime? _parse(dynamic v) =>
      v == null ? null : DateTime.tryParse(v as String);
}

/// One attendee ticket tier as the Detail screen sees it. Money is integer UGX
/// minor units (SOUL.md) — `0` renders "Free" (PriceText law), never "UGX 0".
@immutable
class DetailTier {
  const DetailTier({
    required this.id,
    required this.name,
    required this.priceUgx,
    required this.isSoldOut,
    this.remaining,
    this.tierClass,
    this.seatsPerUnit = 1,
  });

  final String id;
  final String name;

  /// Whole shillings (BIGINT integer UGX). `0` ⇒ Free.
  final int priceUgx;

  /// The platform-administered class (`ordinary|vip|table|vendor`, ADR-037 decision 9)
  /// that selects this tier's ticket-preview look. NULL for a pre-T2 row (renders the
  /// plain tier row). Vendor tiers are excluded from this list server-side.
  final String? tierClass;

  /// Seats admitted per unit (1 for ordinary/vip; >1 for a table). Drives "ADMIT/ADMITS N".
  final int seatsPerUnit;

  /// Sold-out is an explicit server fact — always present. The UI renders the
  /// sold-out treatment from THIS, not from [remaining].
  final bool isSoldOut;

  /// A true remaining count ONLY when 1..10 (RS029 rule 8); else null. "N left"
  /// is shown only when this is non-null — a NULL means >10, unlimited, or sold
  /// out, and the UI never reconstructs a number from it.
  final int? remaining;

  factory DetailTier.fromJson(Map<String, dynamic> j) => DetailTier(
        id: j['tier_id'] as String,
        name: (j['tier_name'] as String?) ?? 'Ticket',
        priceUgx: (j['price_ugx'] as num?)?.toInt() ?? 0,
        isSoldOut: (j['is_sold_out'] as bool?) ?? false,
        remaining: (j['remaining'] as num?)?.toInt(),
        tierClass: j['tier_class'] as String?,
        seatsPerUnit: (j['seats_per_unit'] as num?)?.toInt() ?? 1,
      );
}
