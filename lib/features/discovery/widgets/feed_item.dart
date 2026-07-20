import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../models.dart';
import 'feed_time.dart';
import 'status_pill.dart';

/// FeedItem (Shared Component Library) — the ONE polymorphic card the feed
/// renders. A new content type is new `kind`+`provenance` DATA, never a new
/// card codepath: this widget branches on [FeedItem.kind], it is not duplicated
/// per type. EventCard is the `gathering`/`digital` render; SignalCard is the
/// `signal, external-unverified` render.
class FeedItemCard extends StatelessWidget {
  const FeedItemCard({
    super.key,
    required this.item,
    this.onTap,
    this.width,
  });

  final FeedItem item;
  final VoidCallback? onTap;

  /// Non-null in a horizontal rail (Live Now); null = full-width stack.
  final double? width;

  @override
  Widget build(BuildContext context) {
    final card = item.kind == FeedItemKind.signal
        ? _SignalCard(item: item, onTap: onTap)
        : _EventCard(item: item, onTap: onTap);
    return width == null ? card : SizedBox(width: width!, child: card);
  }
}

// RF024-F1 decision — feed cards stay TEXT-ONLY for now (no poster thumbnail).
// This is a deliberate call, not an oversight: (1) the two feed RPCs
// (`discovery_feed`/`discovery_feed_nearby`) do not project `poster_object_path`
// today, so a thumbnail here needs a backend change first; and (2) density-vs-
// richness on a 2GB/3G target is a zuka-designer decision, not an engineering
// default. The poster loop is closed on the attendee-facing Detail hero
// (`gathering_detail_screen.dart`); the feed thumbnail is a separate, deliberate
// follow-up when both the RPC projection and a design pass are ready.
class _EventCard extends StatelessWidget {
  const _EventCard({required this.item, this.onTap});
  final FeedItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final where = [
      if (item.venueName != null) item.venueName!,
      if (item.distanceKm != null) '${item.distanceKm!.toStringAsFixed(1)} km',
      if (item.kind == FeedItemKind.digital) 'Online',
    ].join('  ·  ');

    return _CardShell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  item.title,
                  style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              StatusPill(kind: item.kind, state: item.state),
            ],
          ),
          if (where.isNotEmpty) ...[
            const SizedBox(height: ZukaSpacing.sm),
            Text(
              where,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          const SizedBox(height: ZukaSpacing.sm),
          Row(
            children: [
              Text(
                feedTimeLabel(item),
                style: ZukaTypography.data.copyWith(color: ZukaColors.ink5),
              ),
              const Spacer(),
              _PriceChip(item: item),
            ],
          ),
        ],
      ),
    );
  }
}

/// The `provenance:external-unverified` variant. Ghosted, dashed edge, an
/// "Unconfirmed · spotted on [source]" ribbon, confidence as a HUMAN STATE
/// (never a number), corroborate-first. Never rendered above a real Gathering
/// — the band assembly floors it beneath everything real.
class _SignalCard extends StatelessWidget {
  const _SignalCard({required this.item, this.onTap});
  final FeedItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedBorderPainter(color: ZukaColors.ink3),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.blur_on, size: 16, color: ZukaColors.ink3),
                    const SizedBox(width: ZukaSpacing.xs),
                    Expanded(
                      child: Text(
                        'Unconfirmed · spotted on ${item.signalSource ?? 'the street'}',
                        style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: ZukaSpacing.sm),
                Text(
                  item.title,
                  style: ZukaTypography.h3.copyWith(color: ZukaColors.ink4),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: ZukaSpacing.xs),
                Text(
                  item.confidenceState ?? 'a few people mention it',
                  style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
                ),
                const SizedBox(height: ZukaSpacing.sm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: onTap,
                    style: TextButton.styleFrom(
                      foregroundColor: ZukaColors.ink5,
                      padding: const EdgeInsets.symmetric(
                        horizontal: ZukaSpacing.sm,
                      ),
                      minimumSize: const Size(0, 36),
                    ),
                    child: const Text('Do you know this?'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CardShell extends StatelessWidget {
  const _CardShell({required this.child, this.onTap});
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: ZukaColors.ink1,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: ZukaColors.ink2),
          ),
          padding: const EdgeInsets.all(ZukaSpacing.md),
          child: child,
        ),
      ),
    );
  }
}

class _PriceChip extends StatelessWidget {
  const _PriceChip({required this.item});
  final FeedItem item;

  @override
  Widget build(BuildContext context) {
    // Free entry → neutral (Vol 25 §4: Free = ink4 neutral, never a brand
    // colour). A price → Space Mono data style (precision).
    final free = item.isFree;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.sm,
        vertical: ZukaSpacing.xs,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Text(
        priceLabel(item),
        style: (free ? ZukaTypography.caption : ZukaTypography.data).copyWith(
          color: free ? ZukaColors.ink4 : ZukaColors.ink5,
        ),
      ),
    );
  }
}

/// Cheap dashed rounded-rect border for the Signal ghost look.
class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(12),
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()..addRRect(rrect);
    const dash = 5.0, gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var d = 0.0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + dash), paint);
        d += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter old) => old.color != color;
}
