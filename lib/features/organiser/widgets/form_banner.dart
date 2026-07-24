import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// A banner slot above a form for RPC/auth/offline errors (§5 component). An
/// offline failure is calmer (info tint) than a hard rejection (error red) —
/// "reconnect" is not "you did something wrong". Uses the SYSTEM `error`/`info`
/// tokens, never `liveCoral` (§10).
class FormBanner extends StatelessWidget {
  const FormBanner({super.key, required this.message, this.offline = false})
      : _success = false;

  /// A completed-action confirmation in the same slot (§5A-R: "password
  /// changed"). A separate CONSTRUCTOR rather than a third flag so no call site
  /// can ask for offline-and-success at once, and so the 15 existing
  /// `FormBanner(...)` uses keep their exact signature.
  const FormBanner.success({super.key, required this.message})
      : offline = false,
        _success = true;

  final String message;
  final bool offline;
  final bool _success;

  @override
  Widget build(BuildContext context) {
    final accent = _success
        ? ZukaColors.success
        : offline
            ? ZukaColors.info
            : ZukaColors.error;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: ZukaSpacing.md),
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            _success
                ? Icons.check_circle_outline_rounded
                : offline
                    ? Icons.wifi_off_rounded
                    : Icons.error_outline_rounded,
            size: 18,
            color: accent,
          ),
          const SizedBox(width: ZukaSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink5),
            ),
          ),
        ],
      ),
    );
  }
}
