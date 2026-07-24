import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/widgets/price_text.dart' show groupThousands;
import '../discovery/gathering_detail.dart';
import 'deep_link.dart';
import 'ticket_preview_providers.dart';
import 'ticket_renderer.dart';

/// Renders one [DetailTier] AS ITS CLASS TICKET (ADR-037 T2) at the buy-decision
/// moment — a non-functional preview, not a credential. Graceful and additive: if
/// the tier has no class, or the class template isn't available (loading/error/
/// missing), it renders NOTHING, so the surrounding tier row is never disturbed and
/// no tap is added.
class TierTicketPreview extends ConsumerWidget {
  const TierTicketPreview({
    super.key,
    required this.tier,
    required this.gatheringId,
    required this.gatheringTitle,
    this.venueName,
    this.whenLabel,
  });

  final DetailTier tier;
  final String gatheringId;
  final String gatheringTitle;
  final String? venueName;
  final String? whenLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cls = tier.tierClass;
    if (cls == null) return const SizedBox.shrink();

    final template = ref.watch(ticketPreviewTemplatesProvider).valueOrNull?[cls];
    if (template == null) return const SizedBox.shrink();

    // Money via the ONE canonical helper: 0 ⇒ "Free", else "UGX 25,000".
    final price =
        tier.priceUgx == 0 ? 'Free' : 'UGX ${groupThousands(tier.priceUgx)}';
    // Per-table for a table tier (R2 / A-21); vendor tiers are excluded server-side.
    final priceNote = cls == 'table' ? 'per table' : null;

    final meta = [
      if ((whenLabel ?? '').isNotEmpty) whenLabel,
      if ((venueName ?? '').isNotEmpty) venueName,
    ].whereType<String>().join(' · ');

    return TicketRenderer(
      spec: template.spec,
      seatsPerUnit: tier.seatsPerUnit,
      deepLinkUrl: zukaGatheringUrl(gatheringId), // T3 magnet (non-functional)
      data: {
        'tier_name': tier.name,
        'title': gatheringTitle,
        'meta': meta,
        'price': price,
        'priceNote': priceNote,
      },
    );
  }
}
