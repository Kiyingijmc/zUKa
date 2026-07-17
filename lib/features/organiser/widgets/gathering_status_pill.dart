import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../../discovery/models.dart';
import '../../discovery/widgets/status_pill.dart';

/// The status pill on the "Your gatherings" recovery list (Hosting A2, F014).
///
/// **Colour law, literal:** a `LIVE` gathering wears the ONE shared coral
/// [StatusPill] (Colour-as-Information — coral can only ever mean LIVE). Every
/// other lifecycle state — DRAFT/PUBLISHED/ACTIVE/ENDED/CLOSED/CANCELLED — is
/// NOT live, so it renders as a NEUTRAL word-pill, never a brand colour. This is
/// the same distinction §5C's `_StatusChip` already draws (a draft/published
/// gathering is not live); the recovery list just needs it keyed off the raw
/// `list_my_gatherings` status token instead of a create-flow phase.
///
/// It is a status *label*, not a card — the row's card codepath is untouched
/// (§0 contract 1 / DoD: no new FeedItem-like widget class).
class GatheringStatusPill extends StatelessWidget {
  const GatheringStatusPill({super.key, required this.status});

  /// One of DRAFT/PUBLISHED/ACTIVE/LIVE/ENDED/CLOSED/CANCELLED.
  final String status;

  @override
  Widget build(BuildContext context) {
    if (status == 'LIVE') {
      // The real shared component, unmodified — the coral pulse pill.
      return const StatusPill(
        kind: FeedItemKind.gathering,
        state: GatheringState.live,
      );
    }
    return _NeutralStatusPill(label: _words(status));
  }

  /// Status token → a plain human word. In words, never a colour or number
  /// (recovery surface, not a dashboard).
  static String _words(String status) => switch (status) {
        'DRAFT' => 'Draft',
        'PUBLISHED' => 'Published',
        'ACTIVE' => 'Active',
        'ENDED' => 'Ended',
        'CLOSED' => 'Closed',
        'CANCELLED' => 'Cancelled',
        _ => status, // unknown token: show it verbatim rather than hide it
      };
}

/// A muted neutral pill — no information-colour claim (mirrors §5C `_StatusChip`).
class _NeutralStatusPill extends StatelessWidget {
  const _NeutralStatusPill({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.sm,
        vertical: ZukaSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Text(
        label,
        style: ZukaTypography.micro.copyWith(
          color: ZukaColors.ink4,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}
