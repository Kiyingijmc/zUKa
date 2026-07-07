import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// CityPulseStrip (Shared Component Library) — the top-of-feed summary that
/// communicates city energy BEFORE any single event is read: the live count +
/// an energy bar that climbs gold→coral "as energy climbs" (§1 colour logic).
///
/// The full Vol 25 spec also names a 6-hour activity sparkline; that needs a
/// time-series the backend does not yet expose, so F001 ships the live-count +
/// energy bar and the sparkline is a logged follow-on (it is additive to this
/// same strip — no rework).
class CityPulseStrip extends StatelessWidget {
  const CityPulseStrip({
    super.key,
    required this.liveCount,
    required this.energy,
    this.lowData = false,
  });

  final int liveCount;
  final double energy; // 0..1
  final bool lowData;

  @override
  Widget build(BuildContext context) {
    final headline = liveCount == 0
        ? 'Quiet in Kampala right now'
        : '$liveCount ${liveCount == 1 ? 'event' : 'events'} live in Kampala';

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              if (liveCount > 0) ...[
                Text(
                  '$liveCount',
                  style: ZukaTypography.display.copyWith(
                    color: ZukaColors.liveCoral,
                  ),
                ),
                const SizedBox(width: ZukaSpacing.sm),
                Expanded(
                  child: Text(
                    liveCount == 1 ? 'event live in Kampala' : 'events live in Kampala',
                    style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
                  ),
                ),
              ] else
                Expanded(
                  child: Text(
                    headline,
                    style: ZukaTypography.h2.copyWith(color: ZukaColors.ink4),
                  ),
                ),
            ],
          ),
          if (!lowData) ...[
            const SizedBox(height: ZukaSpacing.sm),
            _EnergyBar(key: const Key('cityPulseEnergyBar'), energy: energy),
          ],
        ],
      ),
    );
  }
}

/// A slim bar filled proportionally to city energy, tinted gold→coral. Not a
/// number to the world — energy is shown as colour + fill, never "84%".
class _EnergyBar extends StatelessWidget {
  const _EnergyBar({super.key, required this.energy});
  final double energy;

  @override
  Widget build(BuildContext context) {
    final fill = energy.clamp(0.05, 1.0);
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 6,
        color: ZukaColors.ink2,
        child: FractionallySizedBox(
          alignment: Alignment.centerLeft,
          widthFactor: fill,
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [ZukaColors.emberGold, ZukaColors.liveCoral],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
