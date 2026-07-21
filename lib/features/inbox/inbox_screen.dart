import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'inbox_models.dart';
import 'inbox_providers.dart';

/// §9.5 `/inbox` — the notification list, assembled from the A-13 canonical row
/// grammar (LIVING_DOC §13, founder-approved 2026-07-18). This is a RENDER-ONLY
/// surface: items come from [inboxItemsProvider], which yields an empty list in
/// production today (honest empty state) and is the seam the later FCM session
/// fills. No transport, no persistence, no network lives here.
///
/// A-13 grammar, per row: a 6px state spine · line 1 = title only (the inbox
/// context owns no right-aligned fact, §13) · line 2 = context line + AT MOST one
/// state chip · unread = a quiet gold dot, never a count (Vol 16: direction, not
/// lure). A tap replays the notification's own deep link, then flips it to read.
class InboxScreen extends ConsumerWidget {
  const InboxScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(inboxItemsProvider);

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          'Inbox',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
      ),
      body: SafeArea(
        child: items.isEmpty
            ? const _InboxEmpty()
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(
                  ZukaSpacing.md,
                  ZukaSpacing.md,
                  ZukaSpacing.md,
                  ZukaSpacing.xxl,
                ),
                itemCount: items.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: ZukaSpacing.sm),
                itemBuilder: (_, i) => _InboxRow(item: items[i]),
              ),
      ),
    );
  }
}

/// One A-13 row. Tap → replay the item's own deep link, then flip it to read.
class _InboxRow extends ConsumerWidget {
  const _InboxRow({required this.item});

  final InboxItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chip = item.stateChip;
    return Material(
      color: ZukaColors.ink1,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // Per §13: replay the push's own deep link, THEN mark it read.
        onTap: () {
          context.push(item.location);
          ref.read(inboxItemsProvider.notifier).markRead(item.id);
        },
        child: Stack(
          children: [
            // The 6px state spine (mockup `.row::before`).
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              child: Container(width: 6, color: item.spineTone.spineColor),
            ),
            // The quiet gold unread dot — never a count (Vol 16).
            if (!item.isRead)
              Positioned(
                right: 10,
                top: 10,
                child: _UnreadDot(key: Key('inbox-unread-${item.id}')),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                ZukaSpacing.md + 6,
                ZukaSpacing.sm,
                ZukaSpacing.md,
                ZukaSpacing.sm,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Line 1 — title only.
                  Padding(
                    // Leave room for the unread dot on unread rows.
                    padding: EdgeInsets.only(
                      right: item.isRead ? 0 : ZukaSpacing.md,
                    ),
                    child: Text(
                      item.title,
                      style: ZukaTypography.bodyStrong
                          .copyWith(color: ZukaColors.ink5),
                    ),
                  ),
                  const SizedBox(height: 2),
                  // Line 2 — context line + at most one chip.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          item.contextLine,
                          style: ZukaTypography.caption
                              .copyWith(color: ZukaColors.ink3),
                        ),
                      ),
                      if (chip != null) ...[
                        const SizedBox(width: ZukaSpacing.sm),
                        _StateChip(chip: chip),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The at-most-one A-13 state chip — a pill tinted by its tone. The live chip
/// carries a small coral dot; it is intentionally NOT animated (an infinite
/// pulse would both fight reduce-motion and hang `pumpAndSettle` in tests — the
/// same live-energy trap the feed avoids).
class _StateChip extends StatelessWidget {
  const _StateChip({required this.chip});

  final InboxChip chip;

  @override
  Widget build(BuildContext context) {
    final color = chip.tone.chipColor;
    final neutral = chip.tone == InboxTone.neutral;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: neutral ? Colors.transparent : color.withValues(alpha: 0.14),
        border: neutral ? Border.all(color: ZukaColors.ink2) : null,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (chip.tone == InboxTone.live) ...[
            Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: ZukaColors.liveCoral,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            chip.label,
            style: ZukaTypography.micro.copyWith(
              color: neutral ? ZukaColors.ink4 : color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// The 8px quiet gold unread marker (mockup `.unread`). One dot, never a number.
class _UnreadDot extends StatelessWidget {
  const _UnreadDot({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: const BoxDecoration(
        color: ZukaColors.emberGold,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// Empty — NEVER blank. Direction, not mood (Vol 16). No fake notifications: an
/// empty inbox is the whole truth until the FCM session feeds the seam.
class _InboxEmpty extends StatelessWidget {
  const _InboxEmpty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.notifications_none_rounded,
                size: 40, color: ZukaColors.ink3),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              'Nothing here yet. When a venue you follow goes live, or a '
              'ticket updates, it lands here.',
              textAlign: TextAlign.center,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.lg),
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Back to Pulse'),
            ),
          ],
        ),
      ),
    );
  }
}
