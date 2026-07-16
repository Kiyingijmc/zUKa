import 'package:flutter/material.dart';

import '../theme/zuka_colors.dart';
import '../theme/zuka_spacing.dart';
import '../theme/zuka_typography.dart';

/// A DPPA-consent checkbox row — the ONE consent affordance shared by every
/// identity surface (§5D organiser Sign-up AND the §7 attendee AccountSheet), so
/// "one identity surface, two skins" is literal: the tick is `emberGold` (never
/// coral); the required/optional distinction is carried by [label] copy + the
/// [error] slot (shown only for a required consent). Never pre-ticked — an
/// explicit, un-defaulted opt-in (DPPA §12).
class ConsentCheckbox extends StatelessWidget {
  const ConsentCheckbox({
    super.key,
    required this.value,
    required this.label,
    required this.onChanged,
    this.enabled = true,
    this.error,
  });

  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: enabled ? () => onChanged(!value) : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: value,
                  onChanged: enabled ? (v) => onChanged(v ?? false) : null,
                  activeColor: ZukaColors.emberGold,
                  checkColor: ZukaColors.midnight,
                  side: const BorderSide(color: ZukaColors.ink3),
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    label,
                    style:
                        ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(left: 32, top: 2),
            child: Text(
              error!,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.error),
            ),
          ),
      ],
    );
  }
}
