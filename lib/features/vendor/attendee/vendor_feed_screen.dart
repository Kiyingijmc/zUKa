import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/rpc/zuka_rpc_exception.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../vendor_console_screen.dart' show VendorInlineError, VendorStatusNote;
import 'vendor_feed_models.dart';
import 'vendor_feed_providers.dart';

/// `/g/:gatheringId/booths` — the ATTENDEE vendor feed (F034 · B1): the live
/// booths at a gathering the caller is CHECKED_IN to, read from `vendor_feed`.
/// A top-level, chrome-less reading surface reached ONLY from a checked-in ticket
/// (and later the live gathering detail) — never from the zero-login feed (SOUL
/// red line 5: discovery stays anon + untouched; this is a separate, attendance-
/// gated RPC).
///
/// It is NOT the F009 vendor CONSOLE at `/g/:id/vendors` (the vendor's own
/// register/toggle surface) — a distinct path, a distinct audience. A caller who
/// is not checked in gets zero rows from the RPC → the honest "check in to see
/// vendors" empty state, never an error.
///
/// F046 (B2) added the one persistent affordance in the app bar: **My orders**,
/// to `/g/:id/orders`. It is shown unconditionally — including on the empty and
/// error states — because an attendee whose order was placed on a flaky
/// connection needs a way back to it even when the booth list won't load.
class VendorFeedScreen extends ConsumerWidget {
  const VendorFeedScreen({super.key, required this.gatheringId});

  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feedAsync = ref.watch(vendorFeedProvider(gatheringId));

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          'Vendors',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
        actions: [
          TextButton(
            onPressed: () => context.push('/g/$gatheringId/orders'),
            style: TextButton.styleFrom(foregroundColor: ZukaColors.emberGold),
            child: const Text('My orders'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: feedAsync.when(
          loading: () => const _FeedSkeleton(),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            child: VendorInlineError(
              message: e is ZukaRpcException
                  ? e.userMessage
                  : 'Something went wrong — try again.',
              onRetry: () => ref.invalidate(vendorFeedProvider(gatheringId)),
            ),
          ),
          data: (booths) => booths.isEmpty
              ? const _FeedEmpty()
              : RefreshIndicator(
                  color: ZukaColors.emberGold,
                  backgroundColor: ZukaColors.ink1,
                  onRefresh: () async {
                    ref.invalidate(vendorFeedProvider(gatheringId));
                    await ref.read(vendorFeedProvider(gatheringId).future);
                  },
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      ZukaSpacing.md,
                      ZukaSpacing.sm,
                      ZukaSpacing.md,
                      ZukaSpacing.xxl,
                    ),
                    itemCount: booths.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
                      child: _BoothCard(
                        gatheringId: gatheringId,
                        booth: booths[i],
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// One booth in the feed → opens its detail. Shows logo · company name ·
/// category · display status (visible-but-labelled) · location text.
class _BoothCard extends StatelessWidget {
  const _BoothCard({required this.gatheringId, required this.booth});

  final String gatheringId;
  final VendorBooth booth;

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (booth.categoryName != null && booth.categoryName!.isNotEmpty)
        booth.categoryName!,
      if (booth.locationText != null && booth.locationText!.isNotEmpty)
        booth.locationText!,
    ].join('  ·  ');

    // Ink (not Container) paints the card's fill/border — see the identical note
    // on _EventRow in vendor_events_screen.dart: an opaque Container between the
    // InkWell and its Material ancestor swallows the ripple; Ink doesn't.
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => context.push(
        '/g/$gatheringId/booths/${booth.vendorPresenceId}',
      ),
      child: Ink(
        padding: const EdgeInsets.all(ZukaSpacing.md),
        decoration: BoxDecoration(
          color: ZukaColors.ink1,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ZukaColors.ink2),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BoothLogo(logoUrl: booth.logoUrl, name: booth.companyName),
            const SizedBox(width: ZukaSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          booth.companyName,
                          style: ZukaTypography.bodyStrong
                              .copyWith(color: ZukaColors.ink5),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: ZukaSpacing.sm),
                      BoothStatusChip(status: booth.status),
                    ],
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: ZukaSpacing.xs),
                    Text(
                      meta,
                      style: ZukaTypography.caption
                          .copyWith(color: ZukaColors.ink4),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(left: ZukaSpacing.sm),
              child: Icon(Icons.chevron_right_rounded, color: ZukaColors.ink3),
            ),
          ],
        ),
      ),
    );
  }
}

/// The company logo, or a calm initial-letter fallback when there is no URL or it
/// fails to load — never a broken image (Africa-first: images are optional). Kept
/// public so the booth detail header reuses the exact same avatar.
class BoothLogo extends StatelessWidget {
  const BoothLogo({super.key, required this.logoUrl, required this.name, this.size = 44});

  final String? logoUrl;
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = _Initial(name: name, size: size);
    final url = logoUrl;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: size,
        height: size,
        child: (url == null || url.isEmpty)
            ? fallback
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              ),
      ),
    );
  }
}

class _Initial extends StatelessWidget {
  const _Initial({required this.name, required this.size});
  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final letter = trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
    return Container(
      color: ZukaColors.ink2,
      alignment: Alignment.center,
      child: Text(
        letter,
        style: ZukaTypography.bodyStrong.copyWith(
          color: ZukaColors.ink4,
          fontSize: size * 0.42,
        ),
      ),
    );
  }
}

/// The booth's display-status chip — visible-but-labelled for every returned
/// status (LIVE / PAUSED / SOLD_OUT). `Open` wears success green (never coral —
/// coral is reserved for a gathering that is live right now, FDES-02); `Paused`
/// warning amber; `Sold out` a muted ink. Public so the detail header reuses it.
class BoothStatusChip extends StatelessWidget {
  const BoothStatusChip({super.key, required this.status});

  final BoothStatus status;

  @override
  Widget build(BuildContext context) {
    final colour = switch (status) {
      BoothStatus.live => ZukaColors.success,
      BoothStatus.paused => ZukaColors.warning,
      BoothStatus.soldOut => ZukaColors.ink4,
      BoothStatus.unknown => ZukaColors.ink3,
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.sm,
        vertical: ZukaSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colour.withValues(alpha: 0.5)),
      ),
      child: Text(
        status.label,
        style: ZukaTypography.micro.copyWith(
          color: colour,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

/// The honest empty state — the caller is not CHECKED_IN for this gathering (the
/// RPC returns zero rows, non-leaky), or no vendor has gone live yet. NEVER an
/// error: a zero-row feed is a legitimate, expected condition.
class _FeedEmpty extends StatelessWidget {
  const _FeedEmpty();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(ZukaSpacing.md),
      child: VendorStatusNote(
        icon: Icons.storefront_outlined,
        text:
            'No vendors live yet. Check in at the gate to see the booths here — '
            "they'll show up once vendors go live.",
      ),
    );
  }
}

class _FeedSkeleton extends StatelessWidget {
  const _FeedSkeleton();

  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h) => Container(
          width: w,
          height: h,
          margin: const EdgeInsets.only(bottom: ZukaSpacing.sm),
          decoration: BoxDecoration(
            color: ZukaColors.ink1,
            borderRadius: BorderRadius.circular(6),
          ),
        );
    return Padding(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar(double.infinity, 72),
          bar(double.infinity, 72),
          bar(double.infinity, 72),
        ],
      ),
    );
  }
}
