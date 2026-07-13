import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../organiser/organiser_providers.dart';

/// §4 — the personal shelves reached from the Pulse ⋯ sheet (§9.2). At M0 there
/// is no backend for either list, so each renders its §4.7 **empty** state —
/// direction, not mood (Vol 16: no guilt copy). Save/Follow themselves are §3
/// soft-wall write actions that happen elsewhere (ActionRows, Detail — the §4
/// build); these surfaces only ever *show* results, so an honest empty is the
/// whole M0 truth. Never first-open prominence — reaching them via ⋯ IS that
/// law's enforcement (§4.10 / §9.9).
enum ShelfKind { saved, following }

class ShelfScreen extends ConsumerWidget {
  const ShelfScreen({super.key, required this.kind});

  final ShelfKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Anon vs authenticated only changes whether the soft-wall account line
    // shows (§4.7): the direction line is the same either way. `person.id` when
    // signed in, null when anon.
    final isAnon = ref.watch(organiserSessionProvider).valueOrNull == null;

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          kind == ShelfKind.saved ? 'Saved' : 'Following',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(ZukaSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  kind == ShelfKind.saved
                      ? Icons.bookmark_border_rounded
                      : Icons.notifications_none_rounded,
                  size: 40,
                  color: ZukaColors.ink3,
                ),
                const SizedBox(height: ZukaSpacing.md),
                // §4.7 empty copy — verbatim.
                Text(
                  kind == ShelfKind.saved
                      ? 'Nothing saved yet. Tonight’s feed has plenty of '
                          'ideas.'
                      : 'Follow a venue or an organiser and it shows up here — '
                          'and can tell you when it goes live.',
                  textAlign: TextAlign.center,
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                ),
                if (isAnon) ...[
                  const SizedBox(height: ZukaSpacing.sm),
                  // §4.7 anon soft-wall line — verbatim. The actual signup still
                  // happens at a write tap (§3), NOT here (viewing is never
                  // walled). No CTA button: this is a note, not a wall.
                  Text(
                    'Save and follow with an account — it takes a minute.',
                    textAlign: TextAlign.center,
                    style: ZukaTypography.caption
                        .copyWith(color: ZukaColors.ink3),
                  ),
                ],
                const SizedBox(height: ZukaSpacing.lg),
                // [Back to Pulse] — this shelf was pushed over the shell, so a
                // pop returns to Pulse (the ⋯ opener). §4.7 empty affordance.
                OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Back to Pulse'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
