import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../models.dart';
import '../organiser_providers.dart';
import 'form_fields.dart';

/// Pick an existing venue from the active `venue` list (§5B). No venue-creation
/// UI in scope — if an organiser's venue isn't listed, that is a flagged
/// dependency, not a path this session builds.
class VenuePicker extends ConsumerWidget {
  const VenuePicker({
    super.key,
    required this.selected,
    required this.onSelect,
    this.error,
    this.enabled = true,
  });

  final VenueOption? selected;
  final ValueChanged<VenueOption> onSelect;
  final String? error;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasError = error != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FieldLabel('Venue'),
        InkWell(
          onTap: enabled ? () => _openSheet(context, ref) : null,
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
                Icon(Icons.place_outlined, size: 18, color: ZukaColors.ink4),
                const SizedBox(width: ZukaSpacing.sm),
                Expanded(
                  child: Text(
                    selected?.name ?? 'Pick a venue',
                    style: ZukaTypography.body.copyWith(
                      color: selected == null
                          ? ZukaColors.ink3
                          : ZukaColors.ink5,
                    ),
                  ),
                ),
                Icon(Icons.expand_more, size: 20, color: ZukaColors.ink4),
              ],
            ),
          ),
        ),
        FieldError(error),
      ],
    );
  }

  Future<void> _openSheet(BuildContext context, WidgetRef ref) async {
    final picked = await showModalBottomSheet<VenueOption>(
      context: context,
      backgroundColor: ZukaColors.ink1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => const _VenueSheet(),
    );
    if (picked != null) onSelect(picked);
  }
}

class _VenueSheet extends ConsumerWidget {
  const _VenueSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(venuesProvider);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.md),
        child: async.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(ZukaSpacing.xl),
            child: Center(
              child: CircularProgressIndicator(color: ZukaColors.emberGold),
            ),
          ),
          error: (_, _) => Padding(
            padding: const EdgeInsets.all(ZukaSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  "Couldn’t load venues — check your connection.",
                  textAlign: TextAlign.center,
                  style:
                      ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                ),
                const SizedBox(height: ZukaSpacing.md),
                OutlinedButton(
                  onPressed: () => ref.invalidate(venuesProvider),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
          data: (venues) => venues.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(ZukaSpacing.xl),
                  child: Text(
                    'No venues listed yet.',
                    textAlign: TextAlign.center,
                    style:
                        ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        ZukaSpacing.md, 0, ZukaSpacing.md, ZukaSpacing.sm,
                      ),
                      child: Text('Where is it?',
                          style: ZukaTypography.h3
                              .copyWith(color: ZukaColors.ink5)),
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: venues.length,
                        itemBuilder: (_, i) => ListTile(
                          title: Text(
                            venues[i].name,
                            style: ZukaTypography.body
                                .copyWith(color: ZukaColors.ink5),
                          ),
                          leading: Icon(Icons.place_outlined,
                              color: ZukaColors.ink4),
                          onTap: () => Navigator.of(context).pop(venues[i]),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
