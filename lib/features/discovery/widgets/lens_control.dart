import 'package:flutter/material.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../discovery_providers.dart';

/// LensControl (Shared Component Library) — a slim segmented control
/// (All · Live · Nearby · Tonight · Free) + a Map toggle. It RE-EMPHASISES the
/// same feed; it is not page navigation. Selecting a lens narrows the current
/// feed in place.
class LensControl extends StatelessWidget {
  const LensControl({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onMapTapped,
    this.mapEngaged = false,
  });

  final Lens selected;
  final ValueChanged<Lens> onSelect;
  final VoidCallback onMapTapped;

  /// Whether the Map lens is currently engaged — the toggle reads as active
  /// (F013), so it's clear the map is a *toggle* on the same feed, not a nav tab.
  final bool mapEngaged;

  static const _labels = {
    Lens.all: 'All',
    Lens.live: 'Live',
    Lens.nearby: 'Nearby',
    Lens.tonight: 'Tonight',
    Lens.free: 'Free',
  };

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
        children: [
          for (final entry in _labels.entries) ...[
            _Segment(
              label: entry.value,
              active: entry.key == selected,
              onTap: () => onSelect(entry.key),
            ),
            const SizedBox(width: ZukaSpacing.sm),
          ],
          _MapToggle(onTap: onMapTapped, active: mapEngaged),
        ],
      ),
    );
  }
}

class _Segment extends StatelessWidget {
  const _Segment({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? ZukaColors.ink5 : ZukaColors.ink1,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? ZukaColors.ink5 : ZukaColors.ink2),
          ),
          child: Text(
            label,
            style: ZukaTypography.caption.copyWith(
              color: active ? ZukaColors.midnight : ZukaColors.ink4,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _MapToggle extends StatelessWidget {
  const _MapToggle({required this.onTap, this.active = false});
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final fg = active ? ZukaColors.midnight : ZukaColors.ink4;
    return Material(
      color: active ? ZukaColors.ink5 : ZukaColors.ink1,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: active ? ZukaColors.ink5 : ZukaColors.ink2),
          ),
          child: Row(
            children: [
              Icon(active ? Icons.map : Icons.map_outlined, size: 16, color: fg),
              const SizedBox(width: ZukaSpacing.xs),
              Text(
                'Map',
                style: ZukaTypography.caption.copyWith(
                  color: fg,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
