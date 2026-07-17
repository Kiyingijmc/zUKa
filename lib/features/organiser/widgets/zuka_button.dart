import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// Primary/secondary action button (§5 component). Primary is `emberGold` — gold
/// is the primary-ACTION colour (never coral; coral is reserved for the LIVE
/// outcome, never the button that triggers it — §10 colour logic).
///
/// [loading] renders the disable-on-submit state: a spinner + the label, and the
/// button is non-tappable. Since S048 gave `create_gathering` an idempotency
/// `client_key`, this is a first line of defence rather than the sole double-create
/// control — it keeps the replay off the wire; the server converges one that gets
/// through (§8).
class ZukaButton extends StatelessWidget {
  const ZukaButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.secondary = false,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool secondary;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final child = loading
        ? Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: secondary ? ZukaColors.emberGold : ZukaColors.midnight,
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              Text(label, style: _labelStyle),
            ],
          )
        : Text(label, style: _labelStyle);

    return SizedBox(
      width: double.infinity,
      height: 52,
      child: secondary
          ? OutlinedButton(
              onPressed: enabled ? onPressed : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: ZukaColors.emberGold,
                side: const BorderSide(color: ZukaColors.emberGold),
                shape: _shape,
              ),
              child: child,
            )
          : FilledButton(
              onPressed: enabled ? onPressed : null,
              style: FilledButton.styleFrom(
                backgroundColor: ZukaColors.emberGold,
                foregroundColor: ZukaColors.midnight,
                disabledBackgroundColor: ZukaColors.ink2,
                disabledForegroundColor: ZukaColors.ink4,
                shape: _shape,
              ),
              child: child,
            ),
    );
  }

  TextStyle get _labelStyle => ZukaTypography.bodyStrong.copyWith(
        color: secondary ? ZukaColors.emberGold : ZukaColors.midnight,
      );

  static const _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
  );
}
