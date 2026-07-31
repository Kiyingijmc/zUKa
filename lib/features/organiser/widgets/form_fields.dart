import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/motion.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';

/// A small red note under a field (§5 component). System `error` red, never
/// `liveCoral` (§10). Renders nothing when [message] is null.
class FieldError extends StatelessWidget {
  const FieldError(this.message, {super.key});
  final String? message;

  @override
  Widget build(BuildContext context) {
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: ZukaSpacing.xs, left: ZukaSpacing.xs),
      child: Text(
        message!,
        style: ZukaTypography.caption.copyWith(color: ZukaColors.error),
      ),
    );
  }
}

/// Field label (Inter, tertiary) above every input.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: ZukaSpacing.xs),
        child: Text(
          text,
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
      );
}

/// Themed text input (§5 component). Gold focus border; system-red border on
/// error. Body never below 16 (the accessibility floor — typography note).
class ZukaTextField extends StatelessWidget {
  const ZukaTextField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.error,
    this.obscure = false,
    this.enabled = true,
    this.maxLength,
    this.keyboardType,
    this.inputFormatters,
    this.suffix,
    this.onChanged,
    this.focusNode,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? error;
  final bool obscure;
  final bool enabled;
  final int? maxLength;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;

  /// Optional external focus node. Lets a combobox (e.g. the §5E tier-name
  /// [RawAutocomplete]) drive the field's focus so its suggestion overlay can
  /// open/dismiss. Null keeps the field's own internal focus (every other use).
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final hasError = error != null;
    OutlineInputBorder border(Color c) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: c),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        TextField(
          controller: controller,
          focusNode: focusNode,
          enabled: enabled,
          obscureText: obscure,
          maxLength: maxLength,
          keyboardType: keyboardType,
          inputFormatters: inputFormatters,
          onChanged: onChanged,
          style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: ZukaTypography.body.copyWith(color: ZukaColors.ink3),
            counterText: '',
            filled: true,
            fillColor: ZukaColors.ink1,
            suffixIcon: suffix,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: ZukaSpacing.md,
              vertical: ZukaSpacing.md,
            ),
            enabledBorder:
                border(hasError ? ZukaColors.error : ZukaColors.ink2),
            focusedBorder:
                border(hasError ? ZukaColors.error : ZukaColors.emberGold),
            disabledBorder: border(ZukaColors.ink2),
          ),
        ),
        FieldError(error),
      ],
    );
  }
}

/// A single-select chip group (§5 component). Used for Medium and Type. Gold =
/// selected (it is a choice/action affordance, not a live state).
class ChoiceSelector<T> extends StatelessWidget {
  const ChoiceSelector({
    super.key,
    required this.label,
    required this.options,
    required this.labelOf,
    required this.selected,
    required this.onSelect,
    this.enabled = true,
    this.error,
  });

  final String label;
  final List<T> options;
  final String Function(T) labelOf;
  final T? selected;
  final ValueChanged<T> onSelect;
  final bool enabled;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        Wrap(
          spacing: ZukaSpacing.sm,
          runSpacing: ZukaSpacing.sm,
          children: [
            for (final o in options)
              _Chip(
                label: labelOf(o),
                selected: o == selected,
                onTap: enabled ? () => onSelect(o) : null,
              ),
          ],
        ),
        FieldError(error),
      ],
    );
  }
}

/// A multi-select chip group (§5B, S060) — 1..[max] choices, tap to toggle.
///
/// Deliberately a SEPARATE widget from [ChoiceSelector]: Medium is still a
/// genuine single-select and its contract must not bend to accommodate this.
///
/// The bounds are enforced in the TAP HANDLER, not only in `validate()`, so an
/// out-of-range selection is unreachable rather than merely reported:
///   • deselecting the sole remaining chip is a no-op (min-1) — the last chip
///     reads as selected and simply does not respond;
///   • once [max] are chosen, the unselected chips go dimmed-disabled — you
///     can still deselect a chosen one to free a slot.
/// Sacred-proof guard: the group starts empty and ONE tap satisfies submit, so
/// the 60-second Go Live path gains zero required interactions.
class MultiChoiceSelector<T> extends StatelessWidget {
  const MultiChoiceSelector({
    super.key,
    required this.label,
    required this.options,
    required this.labelOf,
    required this.selected,
    required this.onToggle,
    required this.max,
    this.enabled = true,
    this.error,
    this.hint,
  });

  final String label;
  final List<T> options;
  final String Function(T) labelOf;
  final List<T> selected;

  /// Called ONLY when the tap is permitted — a blocked tap never fires it.
  final ValueChanged<T> onToggle;

  /// Upper bound on selections (mirrors the server's cardinality guard).
  final int max;

  final bool enabled;
  final String? error;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final atMax = selected.length >= max;
    final isSole = selected.length == 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        if (hint != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: ZukaSpacing.xs),
            child: Text(
              hint!,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
            ),
          ),
        ],
        Wrap(
          spacing: ZukaSpacing.sm,
          runSpacing: ZukaSpacing.sm,
          children: [
            for (final o in options)
              () {
                final isSelected = selected.contains(o);
                // min-1: the sole selection cannot be turned off.
                // max-N: a new selection is refused once the band is full.
                final blocked =
                    isSelected ? isSole : atMax;
                return _Chip(
                  label: labelOf(o),
                  selected: isSelected,
                  dimmed: enabled && blocked && !isSelected,
                  onTap: (enabled && !blocked) ? () => onToggle(o) : null,
                );
              }(),
          ],
        ),
        FieldError(error),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    this.onTap,
    this.dimmed = false,
  });
  final String label;
  final bool selected;

  /// Unselectable-right-now (the max-reached state). Visually recedes; it is
  /// not an error, so it never borrows the error treatment.
  final bool dimmed;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Pressed feedback + T1 selection ease. Ink must be VISIBLE, so the
    // splash-hosting Material sits ABOVE the animated background (an opaque
    // container over an InkWell swallows the ripple — the audit's app-wide
    // regression class). The colour ease is quick/standard-curved T1 feedback
    // on a state the user just caused; it collapses to an instant swap under
    // reduce-motion via [ZukaMotion.d]. minHeight 44 keeps the tap target at
    // the accessibility floor on the sacred Go-Live path.
    return Opacity(
      opacity: dimmed ? 0.4 : 1.0,
      child: AnimatedContainer(
        duration: ZukaMotion.d(ZukaMotion.quick),
        curve: ZukaMotion.enter,
        constraints: const BoxConstraints(minHeight: 44),
        decoration: BoxDecoration(
          color: selected ? ZukaColors.emberGold : ZukaColors.ink1,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? ZukaColors.emberGold : ZukaColors.ink2,
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Center(
              widthFactor: 1,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: ZukaSpacing.md,
                  vertical: ZukaSpacing.sm,
                ),
                child: AnimatedDefaultTextStyle(
                  duration: ZukaMotion.d(ZukaMotion.quick),
                  curve: ZukaMotion.enter,
                  style: ZukaTypography.caption.copyWith(
                    color: selected ? ZukaColors.midnight : ZukaColors.ink5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                  child: Text(label),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tappable field that opens the NATIVE OS date + time pickers (§5B — native
/// pickers are low-memory, Africa-first). Shows the chosen value or a hint.
class DateTimeField extends StatelessWidget {
  const DateTimeField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint = 'Pick a date & time',
    this.error,
    this.enabled = true,
    this.firstDate,
  });

  final String label;
  final DateTime? value;
  final ValueChanged<DateTime> onChanged;
  final String hint;
  final String? error;
  final bool enabled;
  final DateTime? firstDate;

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final base = value ?? firstDate ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: base.isBefore(firstDate ?? now) ? (firstDate ?? now) : base,
      firstDate: firstDate ?? now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
    );
    if (time == null) return;
    onChanged(DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final hasError = error != null;
    final text = value == null ? hint : _format(value!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        InkWell(
          onTap: enabled ? () => _pick(context) : null,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            decoration: BoxDecoration(
              color: ZukaColors.ink1,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: hasError ? ZukaColors.error : ZukaColors.ink2,
              ),
            ),
            child: Row(
              children: [
                Icon(Icons.event_outlined, size: 18, color: ZukaColors.ink4),
                const SizedBox(width: ZukaSpacing.sm),
                Expanded(
                  child: Text(
                    text,
                    style: ZukaTypography.body.copyWith(
                      color: value == null ? ZukaColors.ink3 : ZukaColors.ink5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        FieldError(error),
      ],
    );
  }

  static String _format(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ap = dt.hour < 12 ? 'am' : 'pm';
    return '${months[dt.month - 1]} ${dt.day}, $h:$m$ap';
  }
}
