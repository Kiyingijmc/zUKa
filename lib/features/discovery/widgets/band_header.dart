import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// A band's section header (§1 STRUCTURE). Live Now gets a coral accent dot —
/// the only place coral appears outside a live card, and still meaning "live".
class BandHeader extends StatelessWidget {
  const BandHeader({super.key, required this.title, this.live = false});
  final String title;
  final bool live;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, ZukaSpacing.lg, ZukaSpacing.md, ZukaSpacing.sm,
      ),
      child: Row(
        children: [
          if (live) ...[
            Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: ZukaColors.liveCoral,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: ZukaSpacing.sm),
          ],
          Text(
            title,
            style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5),
          ),
        ],
      ),
    );
  }
}
