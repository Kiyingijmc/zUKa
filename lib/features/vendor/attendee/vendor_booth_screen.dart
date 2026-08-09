import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/rpc/zuka_rpc_exception.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../../../core/widgets/price_text.dart';
import '../vendor_console_screen.dart' show VendorInlineError, VendorStatusNote;
import 'vendor_feed_models.dart';
import 'vendor_feed_providers.dart';
import 'vendor_feed_screen.dart' show BoothLogo, BoothStatusChip;

/// `/g/:gatheringId/booths/:presenceId` — one booth's detail (F034 · B1). The
/// full menu snapshot (`menu_items`, from the same `vendor_feed` payload) plus
/// the booth's display status and location. Selected from the SAME cached feed
/// read as the list ([boothByPresenceProvider]) — no second network call.
///
/// **Payment-blind.** F046 (B2) added the ONE action this screen carries: an
/// "Order" entry point into the composer at `…/:presenceId/order`, shown ONLY
/// when the booth is `LIVE`. A paused / sold-out / unknown booth stays exactly
/// as read-only as B1 shipped it — status labelled, menu still readable, no way
/// to act. Ordering is in-app; PAYING is not, and never will be from here: the
/// attendee hands the vendor MoMo or cash at pickup (SOUL red line 4).
class VendorBoothScreen extends ConsumerWidget {
  const VendorBoothScreen({
    super.key,
    required this.gatheringId,
    required this.presenceId,
  });

  final String gatheringId;
  final String presenceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(boothByPresenceProvider(
      (gatheringId: gatheringId, presenceId: presenceId),
    ));

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          'Booth',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
      ),
      body: SafeArea(
        top: false,
        child: async.when(
          loading: () => const _BoothSkeleton(),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            child: VendorInlineError(
              message: e is ZukaRpcException
                  ? e.userMessage
                  : 'Something went wrong — try again.',
              onRetry: () => ref.invalidate(vendorFeedProvider(gatheringId)),
            ),
          ),
          data: (booth) => booth == null
              ? const _BoothGone()
              : _BoothDetail(booth: booth, gatheringId: gatheringId),
        ),
      ),
    );
  }
}

class _BoothDetail extends StatelessWidget {
  const _BoothDetail({required this.booth, required this.gatheringId});

  final VendorBooth booth;
  final String gatheringId;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md,
        ZukaSpacing.md,
        ZukaSpacing.md,
        ZukaSpacing.xxl,
      ),
      children: [
        // Header — logo · name · status · category / location.
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            BoothLogo(logoUrl: booth.logoUrl, name: booth.companyName, size: 56),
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
                          style: ZukaTypography.h3
                              .copyWith(color: ZukaColors.ink5),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: ZukaSpacing.sm),
                      BoothStatusChip(status: booth.status),
                    ],
                  ),
                  if (booth.categoryName != null &&
                      booth.categoryName!.isNotEmpty) ...[
                    const SizedBox(height: ZukaSpacing.xs),
                    Text(
                      booth.categoryName!,
                      style: ZukaTypography.caption
                          .copyWith(color: ZukaColors.ink4),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (booth.locationText != null && booth.locationText!.isNotEmpty) ...[
          const SizedBox(height: ZukaSpacing.md),
          Row(
            children: [
              const Icon(Icons.place_outlined, size: 16, color: ZukaColors.ink4),
              const SizedBox(width: ZukaSpacing.xs),
              Expanded(
                child: Text(
                  booth.locationText!,
                  style:
                      ZukaTypography.caption.copyWith(color: ZukaColors.ink5),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: ZukaSpacing.lg),
        Text(
          'Menu',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        const SizedBox(height: ZukaSpacing.sm),
        if (booth.menuItems.isEmpty)
          const VendorStatusNote(
            icon: Icons.restaurant_menu_rounded,
            text: "This booth hasn't posted a menu yet.",
          )
        else ...[
          for (final item in booth.menuItems) ...[
            _MenuRow(item: item),
            const SizedBox(height: ZukaSpacing.sm),
          ],
          // Honour the server-side per-vendor cap (menu_truncated): tell the
          // attendee the on-screen list is partial rather than imply it is whole.
          if (booth.menuTruncated) ...[
            const SizedBox(height: ZukaSpacing.xs),
            Text(
              'Showing ${booth.menuItems.length} of ${booth.menuItemTotal} — '
              'ask at the booth for the full menu.',
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
          ],
        ],
        // The ONE action on this screen (F046 · B2), and only for a booth that
        // is actually open for business. `status.isOpen` is true for `LIVE`
        // alone — paused, sold-out, and the forward-guard `unknown` all keep the
        // screen read-only, which is exactly the posture B1 shipped.
        //
        // Also withheld when nothing on the menu is available: a composer with
        // no orderable line is a dead end, and the server would reject an empty
        // order with `check_violation` anyway.
        if (booth.status.isOpen &&
            booth.menuItems.any((i) => i.available)) ...[
          const SizedBox(height: ZukaSpacing.lg),
          SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: () => context.push(
                '/g/$gatheringId/booths/${booth.vendorPresenceId}/order',
              ),
              // "Order" — never "Buy" / "Pay". Placing the order is the in-app
              // act; the money changes hands at the booth (SOUL red line 4).
              child: const Text('Order from this booth'),
            ),
          ),
        ],
      ],
    );
  }
}

/// One menu line: name + price, muted and "Sold out"-tagged when unavailable.
/// No add/quantity control — ordering is B2.
class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.item});

  final VendorMenuItem item;

  @override
  Widget build(BuildContext context) {
    final available = item.available;
    final nameColour = available ? ZukaColors.ink5 : ZukaColors.ink4;
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: ZukaTypography.body.copyWith(
                    color: nameColour,
                    decoration:
                        available ? null : TextDecoration.lineThrough,
                  ),
                ),
                if (!available) ...[
                  const SizedBox(height: ZukaSpacing.xs),
                  Text(
                    'Sold out',
                    style: ZukaTypography.micro.copyWith(
                      color: ZukaColors.ink4,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: ZukaSpacing.md),
          PriceText(
            item.priceUgx,
            style: ZukaTypography.body.copyWith(color: nameColour),
          ),
        ],
      ),
    );
  }
}

/// The booth is no longer in the feed (went terminal / the caller lost check-in
/// between screens). Honest, not an error — the feed simply no longer lists it.
class _BoothGone extends StatelessWidget {
  const _BoothGone();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(ZukaSpacing.md),
      child: VendorStatusNote(
        icon: Icons.storefront_outlined,
        text: "This booth isn't listed right now — head back to see who's live.",
      ),
    );
  }
}

class _BoothSkeleton extends StatelessWidget {
  const _BoothSkeleton();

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
          bar(200, 24),
          bar(120, 14),
          const SizedBox(height: ZukaSpacing.md),
          bar(double.infinity, 64),
          bar(double.infinity, 64),
        ],
      ),
    );
  }
}
