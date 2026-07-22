import 'package:flutter/material.dart';

import '../../core/theme/zuka_colors.dart';

/// The state a single inbox row carries — it drives the 6px state spine AND, when
/// the row wears a chip, the chip's colour (A-13 §13: "spine = state"). ZUKA's
/// colour law is load-bearing here: [InboxTone.live] is the ONLY tone that wears
/// [ZukaColors.liveCoral] — LIVE RIGHT NOW and nothing else. A "ticket secured"
/// row is [InboxTone.secured] (success green), never coral; "waiting for payment"
/// is [InboxTone.pending] (ember gold). [InboxTone.neutral] is the resting spine
/// (Kampala forest) for a system row with no live/urgent state.
enum InboxTone {
  live,
  secured,
  pending,
  neutral;

  /// The 6px spine colour for a row of this tone (mockup `--statusc`).
  Color get spineColor => switch (this) {
        InboxTone.live => ZukaColors.liveCoral,
        InboxTone.secured => ZukaColors.success,
        InboxTone.pending => ZukaColors.emberGold,
        InboxTone.neutral => ZukaColors.kampalaForest,
      };

  /// The chip's foreground/tint colour when a row of this tone shows a chip.
  Color get chipColor => switch (this) {
        InboxTone.live => ZukaColors.liveCoral,
        InboxTone.secured => ZukaColors.success,
        InboxTone.pending => ZukaColors.emberGold,
        InboxTone.neutral => ZukaColors.ink4,
      };
}

/// The AT-MOST-ONE state chip a row may wear on line 2 (A-13). A glance, not a
/// card: a short label (e.g. "LIVE", "Pending") tinted by its [tone]. The live
/// chip is the only one that pulses; that is decided at render, not here.
@immutable
class InboxChip {
  const InboxChip({required this.label, required this.tone});

  final String label;
  final InboxTone tone;

  @override
  bool operator ==(Object other) =>
      other is InboxChip && other.label == label && other.tone == tone;

  @override
  int get hashCode => Object.hash(label, tone);
}

/// One notification row — the A-13 canonical grammar as pure data. **No transport
/// concerns live here**: this model knows nothing about FCM, device tokens, or the
/// network. It is what a rendered row needs and no more, so the later push session
/// only has to MAP its payloads into this shape (the `inboxItemsProvider` seam) —
/// the screen never changes.
///
/// Grammar mapping (see `inbox_screen.dart`):
///   • line 1 = [title] only (the inbox context owns no right-aligned fact — §13).
///   • line 2 = [contextLine] + at most one [stateChip].
///   • the 6px spine = `(stateChip?.tone ?? InboxTone.neutral)`.
///   • unread ([isRead] == false) = a quiet gold dot, never a count.
///   • tap → [location], then the row flips to read.
@immutable
class InboxItem {
  const InboxItem({
    required this.id,
    required this.title,
    required this.contextLine,
    required this.targetRoute,
    required this.receivedAt,
    this.stateChip,
    this.targetParams = const {},
    this.isRead = false,
  });

  final String id;

  /// Line 1 — the whole row's headline (e.g. "Sky Lounge just went live").
  final String title;

  /// Line 2 lede — the quiet context ("Bell Lager Rooftop — you follow this
  /// venue", "Poetry & Chill · ZKA_TCK_2C81").
  final String contextLine;

  /// The AT-MOST-ONE chip (right of line 2). Null = no chip; the spine still
  /// shows the resting neutral state.
  final InboxChip? stateChip;

  /// This item's OWN deep-link target — the concrete in-app location a tap opens
  /// (e.g. `/g/<id>` for a "went live" row, `/tickets/<id>` for a ticket row).
  /// The push carried its own link; the row just replays it.
  final String targetRoute;

  /// Optional query parameters appended to [targetRoute] (e.g. a payment-return
  /// token). Empty for the common case.
  final Map<String, String> targetParams;

  /// When the notification arrived. Retained for ordering and future grouping;
  /// the inbox context deliberately renders NO right-aligned time on line 1 (§13
  /// "nothing in inbox"), so this is not painted onto the row.
  final DateTime receivedAt;

  final bool isRead;

  /// The 6px spine tone — [stateChip]'s tone when chipped, else the resting
  /// neutral spine.
  InboxTone get spineTone => stateChip?.tone ?? InboxTone.neutral;

  /// The full navigation location: [targetRoute] with [targetParams] as a query
  /// string. `context.push(item.location)` is the tap target.
  String get location {
    if (targetParams.isEmpty) return targetRoute;
    // Percent-encode (space → %20), NOT form-encode (space → +). `+`-for-space is
    // only defined for application/x-www-form-urlencoded, not a generic URI query
    // (RFC 3986); this location is pushed as a deep link (incl. the zuka://
    // payment-return round-trip through native URI parsers), where a literal `+`
    // would be read as a plus, not a space. `Uri.encodeComponent` is the portable
    // choice — `Uri.encodeQueryComponent` and the `Uri(queryParameters:)` ctor
    // both form-encode and are wrong here.
    final query = targetParams.entries
        .map((e) =>
            '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}')
        .join('&');
    return '$targetRoute?$query';
  }

  InboxItem copyWith({bool? isRead}) => InboxItem(
        id: id,
        title: title,
        contextLine: contextLine,
        targetRoute: targetRoute,
        receivedAt: receivedAt,
        stateChip: stateChip,
        targetParams: targetParams,
        isRead: isRead ?? this.isRead,
      );
}
