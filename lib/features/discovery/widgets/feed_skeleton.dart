import 'package:flutter/material.dart';

import '../../../core/motion.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';

/// Skeleton feed — NEVER a spinner on blank (§1 STATES / Africa-first). Shows
/// the shape of the feed while it loads so the first paint is instant and
/// legible under 3G. A single gentle shimmer controller drives all blocks
/// (cheap — no per-block animation).
class FeedSkeleton extends StatefulWidget {
  const FeedSkeleton({super.key});

  @override
  State<FeedSkeleton> createState() => _FeedSkeletonState();
}

class _FeedSkeletonState extends State<FeedSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
    value: 1.0,
  );

  @override
  void initState() {
    super.initState();
    if (!zukaReduceMotion) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween(begin: 0.4, end: 0.9).animate(_c),
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.md),
        children: [
          _block(width: 220, height: 34, indent: true),
          const SizedBox(height: ZukaSpacing.md),
          _block(width: 140, height: 22, indent: true),
          const SizedBox(height: ZukaSpacing.sm),
          for (var i = 0; i < 4; i++) ...[
            _card(),
            const SizedBox(height: ZukaSpacing.md),
          ],
        ],
      ),
    );
  }

  Widget _block({required double width, required double height, bool indent = false}) {
    return Padding(
      padding: EdgeInsets.only(left: indent ? ZukaSpacing.md : 0),
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: ZukaColors.ink2,
          borderRadius: BorderRadius.circular(6),
        ),
      ),
    );
  }

  Widget _card() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
      height: 96,
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ZukaColors.ink2),
      ),
    );
  }
}
