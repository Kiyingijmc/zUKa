import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/rpc/zuka_rpc_exception.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../../../core/widgets/price_text.dart';
import '../vendor_console_screen.dart' show VendorInlineError, VendorStatusNote;
import '../vendor_models.dart' show VendorOrderStatus;
import 'order_pickup_qr.dart';
import 'vendor_order_models.dart';
import 'vendor_order_providers.dart';

/// `/g/:gatheringId/orders` — MY ORDERS (F046 · B2): every order the attendee
/// has placed at this gathering, read from `my_vendor_orders(p_gathering_id)`.
///
/// A sibling of `/g/:id/booths`, not a child of it: an attendee comes back to
/// this screen to check on an order long after they've left the booth they
/// ordered from, so it is addressed by the GATHERING, never by a booth.
///
/// **Live-queue-first, in server order.** The RPC sorts the three active states
/// before every terminal one (oldest first within each) and caps at 200 rows,
/// dropping terminal rows first — so what an attendee is actually waiting on can
/// never fall off the end. This screen renders that order as given and does not
/// re-sort.
///
/// **Money-blind (SOUL red line 4).** Every amount is the LISTED value, framed
/// as what to pay the vendor at the booth. There is no PAID state in the domain
/// and no in-app payment step; "Collected" is a handover fact, never a receipt.
class MyVendorOrdersScreen extends ConsumerWidget {
  const MyVendorOrdersScreen({super.key, required this.gatheringId});

  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myVendorOrdersProvider(gatheringId));

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          'My orders',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop()
              ? context.pop()
              : context.go('/g/$gatheringId/booths'),
        ),
      ),
      body: SafeArea(
        top: false,
        child: async.when(
          loading: () => const _OrdersSkeleton(),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            child: VendorInlineError(
              message: e is ZukaRpcException
                  ? e.userMessage
                  : 'Something went wrong — try again.',
              onRetry: () => ref.invalidate(myVendorOrdersProvider(gatheringId)),
            ),
          ),
          data: (orders) => RefreshIndicator(
            color: ZukaColors.emberGold,
            backgroundColor: ZukaColors.ink1,
            onRefresh: () async {
              ref.invalidate(myVendorOrdersProvider(gatheringId));
              await ref.read(myVendorOrdersProvider(gatheringId).future);
            },
            child: orders.isEmpty
                // Always scrollable, so pull-to-refresh still works on the empty
                // state — an attendee whose order was placed on a flaky
                // connection lands here first and needs to be able to re-check.
                ? ListView(
                    padding: const EdgeInsets.all(ZukaSpacing.md),
                    children: const [_OrdersEmpty()],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(
                      ZukaSpacing.md,
                      ZukaSpacing.sm,
                      ZukaSpacing.md,
                      ZukaSpacing.xxl,
                    ),
                    itemCount: orders.length,
                    itemBuilder: (context, i) => Padding(
                      padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
                      child: _OrderCard(
                        gatheringId: gatheringId,
                        order: orders[i],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// One order. Renders for ALL SEVEN statuses — the three live ones and all four
/// terminals — because `my_vendor_orders` returns the whole domain, not just the
/// happy path, and an attendee needs to see a Declined or Expired order exactly
/// as clearly as a Ready one.
class _OrderCard extends ConsumerWidget {
  const _OrderCard({required this.gatheringId, required this.order});

  final String gatheringId;
  final MyVendorOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cancel = ref.watch(cancelOrderControllerProvider(gatheringId));
    final actingOnThisRow = cancel.orderId == order.id;
    final working = cancel.isWorking && actingOnThisRow;
    final status = attendeeOrderStatus(order.status);
    final note = attendeeOrderNote(order.status);

    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  order.vendorCompanyName,
                  style:
                      ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              _StatusChip(label: status.label, color: status.color),
            ],
          ),
          const SizedBox(height: ZukaSpacing.xs),
          for (final line in order.items)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '${line.quantity}× ${line.name}',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
            ),
          const SizedBox(height: ZukaSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                // Never "Paid" / "Total paid" — the money moves in person and
                // ZUKA never sees it. Past tense for a settled order is a
                // statement about what was owed, not about what was received.
                order.isActive ? 'Pay at the booth' : 'Listed at',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
              ),
              const SizedBox(width: ZukaSpacing.xs),
              PriceText(
                order.listedValueUgx,
                style:
                    ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
              ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: ZukaSpacing.xs),
            Text(
              note,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
          ],
          // READY is the moment the credential matters: the vendor scans this to
          // mark the order COLLECTED, and the attendee pays them right then.
          if (order.status == VendorOrderStatus.ready) ...[
            const SizedBox(height: ZukaSpacing.md),
            Center(child: OrderPickupQr(orderQrToken: order.orderQrToken)),
            const SizedBox(height: ZukaSpacing.sm),
            Center(
              child: Text(
                'Show this at the booth and pay the vendor when you collect.',
                textAlign: TextAlign.center,
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
            ),
          ],
          // Offered ONLY on a PLACED order — the exact window
          // `cancel_vendor_order` allows. Never render a button the server would
          // refuse.
          if (order.canCancel) ...[
            const SizedBox(height: ZukaSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                height: 48,
                child: OutlinedButton(
                  // Disabled while ANY cancel on this list is in flight —
                  // commit-once, mirroring the controller's own guard.
                  onPressed: cancel.isWorking
                      ? null
                      : () => ref
                          .read(cancelOrderControllerProvider(gatheringId)
                              .notifier)
                          .cancel(order.id),
                  child: working
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Cancel order'),
                ),
              ),
            ),
          ],
          if (actingOnThisRow && cancel.error != null) ...[
            const SizedBox(height: ZukaSpacing.sm),
            VendorStatusNote(
              icon: Icons.error_outline_rounded,
              text: cancel.error!,
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: ZukaSpacing.sm, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label, style: ZukaTypography.micro.copyWith(color: color)),
    );
  }
}

class _OrdersEmpty extends StatelessWidget {
  const _OrdersEmpty();

  @override
  Widget build(BuildContext context) {
    return const VendorStatusNote(
      icon: Icons.receipt_long_outlined,
      text: "You haven't ordered from a booth at this gathering yet.",
    );
  }
}

class _OrdersSkeleton extends StatelessWidget {
  const _OrdersSkeleton();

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
          bar(double.infinity, 96),
          bar(double.infinity, 96),
        ],
      ),
    );
  }
}
