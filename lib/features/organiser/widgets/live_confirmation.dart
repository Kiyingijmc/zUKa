import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// The single moment `liveCoral` appears in the whole Go-Live flow (§10): the
/// confirmation AFTER `go_live` returns, because the gathering IS live now.
/// Never the green `success` token — a live state wears coral (hard rule). This
/// is the whole point of reserving coral: when it blooms, it MEANS something.
///
/// Auto-routes to City Pulse after ~1.5s, or immediately on [onSeeItLive].
class LiveConfirmation extends StatelessWidget {
  const LiveConfirmation({
    super.key,
    required this.title,
    required this.onSeeItLive,
  });

  final String? title;
  final VoidCallback onSeeItLive;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ZukaColors.midnight,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(),
              // The coral bloom.
              Container(
                width: 96,
                height: 96,
                decoration: const BoxDecoration(
                  color: ZukaColors.liveCoral,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.bolt_rounded,
                    color: ZukaColors.midnight, size: 52),
              ),
              const SizedBox(height: ZukaSpacing.lg),
              Text(
                'You’re live.',
                textAlign: TextAlign.center,
                style: ZukaTypography.display.copyWith(
                  color: ZukaColors.liveCoral,
                ),
              ),
              const SizedBox(height: ZukaSpacing.sm),
              Text(
                title == null
                    ? 'Kampala can see it now.'
                    : '“${title!}” — Kampala can see it now.',
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const Spacer(),
              OutlinedButton(
                onPressed: onSeeItLive,
                style: OutlinedButton.styleFrom(
                  foregroundColor: ZukaColors.liveCoral,
                  side: const BorderSide(color: ZukaColors.liveCoral),
                  minimumSize: const Size(double.infinity, 52),
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                  ),
                ),
                child: Text('See it live',
                    style: ZukaTypography.bodyStrong
                        .copyWith(color: ZukaColors.liveCoral)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
