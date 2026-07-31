import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/motion.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../organiser/widgets/form_fields.dart';
import 'vendor_booths_models.dart';

/// Shared UI for the Vendor Booths Manager (F035 · §17). Every colour is a
/// semantic token; `liveCoral` appears in exactly one truthful place — a
/// [BoothCard] spine when the booth is attached to a gathering that is live RIGHT
/// NOW. Categories, caps, and locks are neutral facts, never coral, never red.

/// A small neutral pill naming a booth's category (§17 CategoryBadge). `ink2`
/// outline / `ink5` label; the locked variant adds a lock glyph and is announced
/// read-only. Neutral always — a category is classification, not a live/scheduled
/// state, so it never wears an information colour.
class CategoryBadge extends StatelessWidget {
  const CategoryBadge({super.key, required this.label, this.locked = false});

  final String label;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: locked ? '$label, category locked' : label,
      readOnly: locked,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: ZukaSpacing.sm,
          vertical: ZukaSpacing.xs,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: ZukaColors.ink2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (locked) ...[
              const Icon(Icons.lock_outline_rounded,
                  size: 12, color: ZukaColors.ink3),
              const SizedBox(width: ZukaSpacing.xs),
            ],
            Text(
              label,
              style: ZukaTypography.micro.copyWith(color: ZukaColors.ink5),
            ),
          ],
        ),
      ),
    );
  }
}

/// An honest resource counter on the booths list header (§17 PlanCapMeter): "2 of
/// 3 booths" in tabular Space Mono `data`. A capacity count, NOT a trust/score
/// meter — no progress-bar-toward-a-secret, no gamified fill. The caller renders
/// this ONLY when the cap is known ([VendorBoothCompany.capKnown]); it is never
/// faked when unknown.
class PlanCapMeter extends StatelessWidget {
  const PlanCapMeter({
    super.key,
    required this.activeCount,
    required this.maxCount,
  });

  final int activeCount;
  final int maxCount;

  @override
  Widget build(BuildContext context) {
    final noun = maxCount == 1 ? 'booth' : 'booths';
    return Text(
      '$activeCount of $maxCount $noun',
      style: ZukaTypography.data.copyWith(
        color: ZukaColors.ink4,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// One booth in the durable-manager list (§17 BoothCard). Ember-Edge card; spine
/// is neutral `ink2` by default, `liveCoral` ONLY when the booth is live right now
/// (a truthful live state). Body: name (h3) · CategoryBadge · "used at N
/// gatherings" (only when N > 0). Whole card taps → editor; trailing ⋯ → overflow.
class BoothCard extends StatelessWidget {
  const BoothCard({
    super.key,
    required this.booth,
    required this.onTap,
    required this.onOverflow,
  });

  final VendorBooth booth;
  final VoidCallback onTap;
  final VoidCallback onOverflow;

  @override
  Widget build(BuildContext context) {
    final live = booth.isLiveNow;
    final spine = live ? ZukaColors.liveCoral : ZukaColors.ink2;
    // Ink (not Container) paints the fill/border/spine gradient — an InkWell's
    // splash is hosted by the nearest ancestor Material and painted BELOW normal
    // descendant content, so an opaque Container swallows it (the trailing
    // overflow IconButton stays a normal nested tap target either way — Ink only
    // changes how the decoration paints, not the widget tree's hit-testing).
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Ink(
          decoration: BoxDecoration(
            color: ZukaColors.ink1,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: ZukaColors.ink2),
            // The Ember-Edge "spine" — a left accent bar carrying the live state.
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              stops: const [0.0, 0.012, 0.012],
              colors: [spine, spine, ZukaColors.ink1],
            ),
          ),
          padding: const EdgeInsets.fromLTRB(
            ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.sm, ZukaSpacing.md),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      booth.name,
                      style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: ZukaSpacing.xs),
                    Row(
                      children: [
                        if (booth.categoryName != null) ...[
                          CategoryBadge(
                            label: booth.categoryName!,
                            locked: booth.categoryLocked,
                          ),
                          const SizedBox(width: ZukaSpacing.sm),
                        ],
                        if (live) ...[
                          const _LiveDot(),
                          const SizedBox(width: ZukaSpacing.xs),
                          Text('Live now',
                              style: ZukaTypography.micro
                                  .copyWith(color: ZukaColors.liveCoral)),
                        ],
                      ],
                    ),
                    if (booth.usedAtLabel != null) ...[
                      const SizedBox(height: ZukaSpacing.xs),
                      Text(
                        booth.usedAtLabel!,
                        style: ZukaTypography.caption
                            .copyWith(color: ZukaColors.ink3),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.more_vert_rounded, color: ZukaColors.ink3),
                tooltip: 'Booth options',
                onPressed: onOverflow,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveDot extends StatelessWidget {
  const _LiveDot();
  @override
  Widget build(BuildContext context) => Container(
        width: 8,
        height: 8,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: ZukaColors.liveCoral,
        ),
      );
}

/// The editor's category single-select (§17 CategorySelector). Editable: a wrap of
/// gold-selected chips over the active categories. Locked: READ-ONLY (not
/// disabled) — the settled category stays fully legible as a locked [CategoryBadge]
/// with the §17 reason line, announced read-only. Disabled/dimmed would wrongly
/// imply "temporarily unavailable / your fault"; the category is fixed by rule.
class CategorySelector extends StatelessWidget {
  const CategorySelector({
    super.key,
    required this.options,
    required this.selectedId,
    required this.onSelect,
    this.locked = false,
    this.lockedLabel,
    this.error,
  });

  final List<VendorCategory> options;
  final String? selectedId;
  final ValueChanged<VendorCategory> onSelect;

  /// When true the category is fixed by a paid credential — render read-only.
  final bool locked;

  /// The locked category's display name (used when [locked] and [options] may not
  /// contain it, e.g. an inactive category kept on a locked booth).
  final String? lockedLabel;

  final String? error;

  static const _lockReason =
      'This booth has sold at a paid event, so its category is fixed. '
      'Create a new booth for a different category.';

  @override
  Widget build(BuildContext context) {
    if (locked) {
      final label = lockedLabel ??
          options
              .cast<VendorCategory?>()
              .firstWhere((c) => c?.id == selectedId, orElse: () => null)
              ?.name ??
          'Category';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('Category'),
          CategoryBadge(label: label, locked: true),
          const SizedBox(height: ZukaSpacing.xs),
          Text(
            _lockReason,
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Category'),
        Wrap(
          spacing: ZukaSpacing.sm,
          runSpacing: ZukaSpacing.sm,
          children: [
            for (final c in options)
              _CategoryChip(
                label: c.name,
                selected: c.id == selectedId,
                onTap: () => onSelect(c),
              ),
          ],
        ),
        FieldError(error),
      ],
    );
  }
}

class _CategoryChip extends StatelessWidget {
  const _CategoryChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // Pressed feedback + T1 selection ease — same treatment as the organiser
    // Medium/Type chip (form_fields.dart _Chip): the splash-hosting Material
    // sits ABOVE the animated background so the ripple stays visible, the
    // colour ease collapses to an instant swap under reduce-motion via
    // ZukaMotion.d, and minHeight 48 keeps the tap target at the floor.
    return AnimatedContainer(
      duration: ZukaMotion.d(ZukaMotion.quick),
      curve: ZukaMotion.enter,
      constraints: const BoxConstraints(minHeight: 48),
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
    );
  }
}

/// The vendor's own goods price entry (§17 PriceInput): UGX integer, numeric
/// keyboard, no decimals, live thousands grouping. Distinct from `PriceText`
/// (read-only render) and NEVER used for a ZUKA fee — vendor goods pricing is
/// vendor-set and vendor-direct. Owns no state; the parent row owns [controller].
class PriceInput extends StatelessWidget {
  const PriceInput({
    super.key,
    required this.controller,
    this.enabled = true,
    this.onChanged,
  });

  final TextEditingController controller;
  final bool enabled;
  final ValueChanged<String>? onChanged;

  /// The whole-shilling value in [text], or `null` when blank/unparseable — the
  /// editor blocks a save until every price parses to a non-negative int.
  static int? parse(String text) {
    final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return null;
    return int.tryParse(digits);
  }

  /// Group a raw integer with thousands separators for display seeding.
  static String format(int value) {
    final s = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
      buf.write(s[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      enabled: enabled,
      keyboardType: const TextInputType.numberWithOptions(decimal: false),
      inputFormatters: [_ThousandsFormatter()],
      onChanged: onChanged,
      style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
      decoration: InputDecoration(
        prefixText: 'UGX ',
        prefixStyle: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
        hintText: '0',
        hintStyle: ZukaTypography.body.copyWith(color: ZukaColors.ink3),
        isDense: true,
        filled: true,
        fillColor: ZukaColors.ink1,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: ZukaSpacing.md,
          vertical: ZukaSpacing.sm,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: ZukaColors.ink2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: ZukaColors.emberGold),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: ZukaColors.ink2),
        ),
      ),
    );
  }
}

/// Strips non-digits and regroups with thousands separators as the vendor types —
/// keeps the field showing a clean integer (no decimals, Africa-first) without a
/// separate blur pass.
class _ThousandsFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      return const TextEditingValue(text: '');
    }
    final grouped = PriceInput.format(int.parse(digits));
    return TextEditingValue(
      text: grouped,
      selection: TextSelection.collapsed(offset: grouped.length),
    );
  }
}

/// One repeatable Body-band line (§17 ItemEditorRow), rendered from the active
/// category's curated schema ([BoothCategoryKind]). Left drag-handle (explicit
/// affordance, ≥48dp) · name · price · availability toggle · the ONE
/// schema-specific field · trailing remove. Owns no controllers — the editor owns
/// them so their lifecycle is disposed correctly.
class ItemEditorRow extends StatelessWidget {
  const ItemEditorRow({
    super.key,
    required this.index,
    required this.kind,
    required this.nameController,
    required this.priceController,
    required this.extraController,
    required this.available,
    required this.onAvailableChanged,
    required this.onRemove,
  });

  final int index;
  final BoothCategoryKind kind;
  final TextEditingController nameController;
  final TextEditingController priceController;

  /// The schema-specific field's controller (section / variant / duration). Unused
  /// text when [BoothCategoryKind.extraField] is `none`.
  final TextEditingController extraController;

  final bool available;
  final ValueChanged<bool> onAvailableChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final hasExtra = kind.extraField != BoothItemExtraField.none;
    return Container(
      margin: const EdgeInsets.only(bottom: ZukaSpacing.sm),
      padding: const EdgeInsets.all(ZukaSpacing.sm),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Explicit drag handle — a ≥48dp target; reorder starts only from here
          // (never long-press-anywhere, which would fight scroll/tap-to-edit).
          ReorderableDragStartListener(
            index: index,
            child: const SizedBox(
              width: 40,
              height: 48,
              child: Icon(Icons.drag_indicator_rounded, color: ZukaColors.ink3),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ZukaTextField(
                  label: kind.nameLabel,
                  controller: nameController,
                  hint: kind.nameLabel,
                  maxLength: 80,
                ),
                const SizedBox(height: ZukaSpacing.sm),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const FieldLabel('Price'),
                          PriceInput(controller: priceController),
                        ],
                      ),
                    ),
                    const SizedBox(width: ZukaSpacing.md),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FieldLabel(kind.availableLabel),
                        Switch(
                          value: available,
                          onChanged: onAvailableChanged,
                          activeThumbColor: ZukaColors.emberGold,
                        ),
                      ],
                    ),
                  ],
                ),
                if (hasExtra) ...[
                  const SizedBox(height: ZukaSpacing.sm),
                  ZukaTextField(
                    label: kind.extraLabel,
                    controller: extraController,
                    hint: kind.extraHint,
                    maxLength: 60,
                    keyboardType: kind.extraField == BoothItemExtraField.duration
                        ? const TextInputType.numberWithOptions(decimal: false)
                        : null,
                    inputFormatters:
                        kind.extraField == BoothItemExtraField.duration
                            ? [FilteringTextInputFormatter.digitsOnly]
                            : null,
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded, color: ZukaColors.ink3),
            tooltip: 'Remove item',
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

/// The editor's save/offline state in words (§17 SyncStatusChip). Never coral;
/// the offline variant is calm `info`, a failure is a muted retry (not a red
/// alarm — a sync hiccup is not "you did something wrong"). Announced with a
/// polite live region; never steals focus.
///
/// HONEST-STATES NOTE (RF035 designer gap #1): A1 has **no local-draft
/// persistence** — edits live only in the editor's in-memory controllers, so a
/// dismiss/kill loses them. The chip copy therefore does NOT claim "saved on this
/// phone" / "saved here" (which would be a false durability promise — a dark
/// pattern); it says "Unsaved changes" and "Offline — tap Save to retry", which
/// are true. The §17-verbatim "saved here, will sync" copy returns when
/// local-first draft persistence lands (§17.10, deferred).
enum BoothSyncStatus { hidden, localDraft, saving, saved, offline, syncFailed }

class SyncStatusChip extends StatelessWidget {
  const SyncStatusChip({
    super.key,
    required this.status,
    this.message,
    this.onRetry,
  });

  final BoothSyncStatus status;

  /// An override label (e.g. the specific sync-failed reason). Defaults to the
  /// status's canonical §17 copy.
  final String? message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    // The chip's caller (booth_editor_screen.dart) re-renders it with a new
    // `status` in place rather than swapping it in/out of the tree, so a plain
    // build swap is a hard cut every time the sync state changes — the classic
    // "elements appearing without transition feel broken" case. Keying an
    // AnimatedSwitcher by status here (inside the chip, since the call site is
    // out of scope) gets the same T1 fade without touching the caller.
    return AnimatedSwitcher(
      duration: ZukaMotion.d(ZukaMotion.quick),
      switchInCurve: ZukaMotion.enter,
      child: KeyedSubtree(
        key: ValueKey(status),
        child: _content(),
      ),
    );
  }

  Widget _content() {
    if (status == BoothSyncStatus.hidden) return const SizedBox.shrink();

    late final IconData icon;
    late final Color color;
    late final String label;
    switch (status) {
      case BoothSyncStatus.localDraft:
        icon = Icons.edit_note_rounded;
        color = ZukaColors.ink4;
        label = 'Unsaved changes';
      case BoothSyncStatus.saving:
        icon = Icons.sync_rounded;
        color = ZukaColors.ink4;
        label = 'Saving…';
      case BoothSyncStatus.saved:
        icon = Icons.check_circle_outline_rounded;
        color = ZukaColors.success;
        label = 'Saved';
      case BoothSyncStatus.offline:
        icon = Icons.cloud_off_rounded;
        color = ZukaColors.info;
        label = 'Offline — tap Save to retry';
      case BoothSyncStatus.syncFailed:
        icon = Icons.error_outline_rounded;
        color = ZukaColors.warning;
        label = message ?? "Couldn't save — retry";
      case BoothSyncStatus.hidden:
        return const SizedBox.shrink();
    }

    return Semantics(
      liveRegion: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: ZukaSpacing.xs),
          Flexible(
            child: Text(
              status == BoothSyncStatus.offline || status == BoothSyncStatus.syncFailed
                  ? label
                  : (message ?? label),
              style: ZukaTypography.micro.copyWith(color: color),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (status == BoothSyncStatus.syncFailed && onRetry != null) ...[
            const SizedBox(width: ZukaSpacing.sm),
            // TextButton (not a raw GestureDetector+Text) — this is the
            // error-recovery action, so a ≥48dp tap target matters most exactly
            // where a mis-tap is most frustrating.
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(48, 32),
                tapTargetSize: MaterialTapTargetSize.padded,
                alignment: Alignment.centerLeft,
              ),
              child: Text(
                'Retry',
                style: ZukaTypography.micro.copyWith(
                  color: ZukaColors.emberGold,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
