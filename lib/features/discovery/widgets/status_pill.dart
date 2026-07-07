import 'package:flutter/material.dart';

import '../../../core/motion.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../models.dart';

/// StatusPill (Shared Component Library) — a small rounded label carrying ONE
/// information-colour. Colour-as-Information is literal: the colour comes only
/// from [colourFor], never a raw hex, so a coral pill can only ever mean LIVE.
/// A scheduled item (no colour claim) renders a muted neutral pill; a Signal
/// renders ghosted and never claims a brand colour.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.kind, required this.state});

  final FeedItemKind kind;
  final GatheringState state;

  @override
  Widget build(BuildContext context) {
    final colour = colourFor(kind, state);
    final isLive = state == GatheringState.live && kind != FeedItemKind.signal;
    final label = kind == FeedItemKind.signal ? 'Unconfirmed' : labelFor(state);

    final fg = colour == null
        ? ZukaColors.ink4
        : (colour == ZukaColors.kampalaForest ? ZukaColors.ink5 : ZukaColors.midnight);
    final bg = colour ?? Colors.transparent;
    final border = colour == null ? ZukaColors.ink2 : Colors.transparent;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.sm,
        vertical: ZukaSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isLive) ...[
            const _LivePulseDot(),
            const SizedBox(width: ZukaSpacing.xs),
          ],
          Text(
            label,
            style: ZukaTypography.micro.copyWith(
              color: fg,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// A gentle pulse on the LIVE dot only. Kept cheap (one small controller, low
/// frame cost) — Africa-first battery discipline means we don't animate large
/// surfaces; a 6px dot is the whole of it.
class _LivePulseDot extends StatefulWidget {
  const _LivePulseDot();

  @override
  State<_LivePulseDot> createState() => _LivePulseDotState();
}

class _LivePulseDotState extends State<_LivePulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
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
      opacity: Tween(begin: 0.35, end: 1.0).animate(_c),
      child: Container(
        width: 6,
        height: 6,
        decoration: const BoxDecoration(
          color: ZukaColors.midnight,
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
