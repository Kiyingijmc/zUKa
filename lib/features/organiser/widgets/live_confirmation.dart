import 'package:flutter/material.dart';

import '../../../core/motion.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// The single moment `liveCoral` appears in the whole Go-Live flow (§10): the
/// confirmation AFTER `go_live` returns, because the gathering IS live now.
/// Never the green `success` token — a live state wears coral (hard rule). This
/// is the whole point of reserving coral: when it blooms, it MEANS something.
///
/// And it literally blooms — this is a T2 "Life" surface in the motion law
/// (tokens doc §5), one of the only places expressive motion is allowed: a
/// one-shot ~700ms scale+fade on the coral circle (`bloomCurve` overshoot is
/// permitted HERE and nowhere else), the words settling in behind it. The
/// [onSeeItLive] button is deliberately NOT animated — the action is tappable
/// from the first frame (motion never gates the 60s proof), and the existing
/// ~1.5s auto-route is untouched.
///
/// Under reduce-motion the bloom renders its end state (controller stays at
/// 1.0 — the same static-frame pattern as the LIVE pulse dot).
class LiveConfirmation extends StatefulWidget {
  const LiveConfirmation({
    super.key,
    required this.title,
    required this.onSeeItLive,
    this.onAddPoster,
    this.onDismissOffer,
  });

  final String? title;
  final VoidCallback onSeeItLive;

  /// A-08 (F024) — the skippable "Add a poster" offer. When non-null the offer
  /// renders below [onSeeItLive] (gold/ink — **never coral**, the no-coral-on-
  /// posters law) and the caller suppresses the auto-route so the organiser can
  /// choose; null → the confirmation is byte-identical to the pre-F024 coral
  /// moment, auto-route and all.
  final VoidCallback? onAddPoster;

  /// Skip the offer ("Not now") — the caller records the per-gathering dismissal
  /// and lets the normal auto-route resume ("never nags twice", A-08).
  final VoidCallback? onDismissOffer;

  @override
  State<LiveConfirmation> createState() => _LiveConfirmationState();
}

class _LiveConfirmationState extends State<LiveConfirmation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: ZukaMotion.bloom,
    value: 1.0,
  );

  @override
  void initState() {
    super.initState();
    if (!zukaReduceMotion) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The bloom: the coral circle overshoots gently into place while fading
    // in; the words follow in the back half of the same controller.
    final circleScale = Tween(begin: 0.6, end: 1.0).animate(CurvedAnimation(
      parent: _c,
      curve: const Interval(0.0, 0.8, curve: ZukaMotion.bloomCurve),
    ));
    final circleFade = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.0, 0.3, curve: ZukaMotion.enter),
    );
    final wordsFade = CurvedAnimation(
      parent: _c,
      curve: const Interval(0.35, 1.0, curve: ZukaMotion.enter),
    );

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
              FadeTransition(
                opacity: circleFade,
                child: ScaleTransition(
                  scale: circleScale,
                  child: Container(
                    width: 96,
                    height: 96,
                    decoration: const BoxDecoration(
                      color: ZukaColors.liveCoral,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.bolt_rounded,
                        color: ZukaColors.midnight, size: 52),
                  ),
                ),
              ),
              const SizedBox(height: ZukaSpacing.lg),
              FadeTransition(
                opacity: wordsFade,
                child: Column(
                  children: [
                    Text(
                      'You’re live.',
                      textAlign: TextAlign.center,
                      style: ZukaTypography.display.copyWith(
                        color: ZukaColors.liveCoral,
                      ),
                    ),
                    const SizedBox(height: ZukaSpacing.sm),
                    Text(
                      widget.title == null
                          ? 'Kampala can see it now.'
                          : '“${widget.title!}” — Kampala can see it now.',
                      textAlign: TextAlign.center,
                      style:
                          ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              // Coral-Action Fence (Living Doc §10): the one *sanctioned* coral
              // *action* in ZUKA. Legal here because the gathering is ALREADY
              // live (go_live succeeded) — coral is truth, not decoration;
              // outline-only (gold keeps action-fill); bloom surface only. As of
              // F012 (2026-07-17) this is the ONLY coral action in the codebase:
              // vendor_console_screen.dart's "Close for today" (previously a second,
              // UNFENCED coral action failing Fence clauses 1/3/5) was restyled to
              // `error` red and its §10 OPEN-violation entry marked RESOLVED. This
              // button is not a precedent for any other coral button. Do not copy.
              OutlinedButton(
                onPressed: widget.onSeeItLive,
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
              // A-08 poster offer — gold/ink, never coral. Skippable; the caller
              // pauses the auto-route while it's shown so it isn't whisked away.
              if (widget.onAddPoster != null) ...[
                const SizedBox(height: ZukaSpacing.lg),
                Text('Make it easier to find?',
                    textAlign: TextAlign.center,
                    style:
                        ZukaTypography.caption.copyWith(color: ZukaColors.ink4)),
                const SizedBox(height: ZukaSpacing.xs),
                TextButton.icon(
                  onPressed: widget.onAddPoster,
                  icon: const Icon(Icons.image_outlined,
                      color: ZukaColors.emberGold, size: 18),
                  label: Text('Add a poster',
                      style: ZukaTypography.bodyStrong
                          .copyWith(color: ZukaColors.emberGold)),
                ),
                if (widget.onDismissOffer != null)
                  TextButton(
                    onPressed: widget.onDismissOffer,
                    child: Text('Not now',
                        style: ZukaTypography.caption
                            .copyWith(color: ZukaColors.ink3)),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
