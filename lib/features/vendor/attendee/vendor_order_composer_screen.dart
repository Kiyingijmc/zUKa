import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/rpc/zuka_rpc_exception.dart';
import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../../../core/widgets/price_text.dart';
import '../vendor_console_screen.dart' show VendorInlineError, VendorStatusNote;
import 'order_pickup_qr.dart';
import 'vendor_feed_models.dart';
import 'vendor_feed_providers.dart';
import 'vendor_order_models.dart';
import 'vendor_order_providers.dart';

/// `/g/:gatheringId/booths/:presenceId/order` — the ORDER COMPOSER (F046 · B2):
/// pick quantities off one booth's live menu, see the running total, and place
/// the order with `place_vendor_order`. On success this same screen becomes the
/// confirmation, pickup QR and all.
///
/// **Order in-app, pay AT THE BOOTH** (design spec §3.1, SOUL red line 4). There
/// is no payment step anywhere in this flow and no PAID state to build toward —
/// the attendee hands the vendor MoMo or cash at pickup, and ZUKA is blind to it.
/// Every money word on this screen is therefore a LISTED value framed as
/// "pay … at the booth", never a payment, a charge, or a receipt.
///
/// It reads the booth from the SAME cached feed the B1 detail screen uses — no
/// second network call to open the composer. The route is only reachable for a
/// `LIVE` booth (the detail screen offers the entry point only then), and the
/// screen re-checks that itself so a deep link can't route around it.
class VendorOrderComposerScreen extends ConsumerWidget {
  const VendorOrderComposerScreen({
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
    final state = ref.watch(orderComposerControllerProvider(
      (gatheringId: gatheringId, presenceId: presenceId),
    ));

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          state.phase == OrderComposerPhase.placed ? 'Order placed' : 'Order',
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
          loading: () => const _ComposerSkeleton(),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            child: VendorInlineError(
              message: e is ZukaRpcException
                  ? e.userMessage
                  : 'Something went wrong — try again.',
              onRetry: () => ref.invalidate(vendorFeedProvider(gatheringId)),
            ),
          ),
          data: (booth) {
            // The order landed — the basket no longer matters, only the pickup
            // credential does. Rendered even if the booth has since left the
            // feed: a placed order is the attendee's, not the feed's.
            if (state.phase == OrderComposerPhase.placed &&
                state.placed != null) {
              return _OrderPlaced(
                gatheringId: gatheringId,
                placed: state.placed!,
                boothName: booth?.companyName,
              );
            }
            if (booth == null) return const _BoothGoneNote();
            // Same gate the entry point applies, re-checked here so a deep link
            // into this route can't compose against a paused / sold-out booth.
            if (!booth.status.isOpen) return _BoothNotOpen(booth: booth);
            return _Composer(
              gatheringId: gatheringId,
              presenceId: presenceId,
              booth: booth,
              state: state,
            );
          },
        ),
      ),
    );
  }
}

class _Composer extends ConsumerWidget {
  const _Composer({
    required this.gatheringId,
    required this.presenceId,
    required this.booth,
    required this.state,
  });

  final String gatheringId;
  final String presenceId;
  final VendorBooth booth;
  final OrderComposerState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Only AVAILABLE items are orderable — an item the vendor has marked sold
    // out is not offered a stepper at all (B1 already shows it struck through on
    // the menu, and the server rejects it with `check_violation` anyway).
    final orderable = [
      for (final i in booth.menuItems)
        if (i.available) i,
    ];
    final total = state.draft.totalUgx(orderable);
    // What a tap would ACTUALLY send: the draft filtered through the live
    // orderable menu, exactly as `place()` recomputes it. Gating the button on
    // this rather than on raw draft keys means an enabled button can never
    // no-op — a draft line whose item has left the menu drops out of both
    // (RF046-2).
    final sendable = state.draft.toRpcItems(orderable);
    final key = (gatheringId: gatheringId, presenceId: presenceId);
    final controller =
        ref.read(orderComposerControllerProvider(key).notifier);

    if (orderable.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(ZukaSpacing.md),
        child: VendorStatusNote(
          icon: Icons.restaurant_menu_rounded,
          text: "Nothing on this booth's menu is available right now.",
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              ZukaSpacing.md,
              ZukaSpacing.md,
              ZukaSpacing.md,
              ZukaSpacing.md,
            ),
            children: [
              Text(
                booth.companyName,
                style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                'Order here, then pay the vendor at the booth when you collect.',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.lg),
              for (final item in orderable) ...[
                _ItemStepper(
                  item: item,
                  quantity: state.draft.quantityOf(item.name),
                  enabled: !state.isPlacing,
                  onChanged: (q) => controller.setQuantity(item.name, q),
                ),
                const SizedBox(height: ZukaSpacing.sm),
              ],
              if (booth.menuTruncated) ...[
                const SizedBox(height: ZukaSpacing.xs),
                Text(
                  'Showing ${booth.menuItems.length} of ${booth.menuItemTotal} — '
                  'ask at the booth for the full menu.',
                  style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                ),
              ],
              if (state.phase == OrderComposerPhase.error &&
                  state.error != null) ...[
                const SizedBox(height: ZukaSpacing.md),
                _ErrorNote(
                  message: state.error!,
                  onDismiss: controller.dismissError,
                ),
              ],
            ],
          ),
        ),
        _PlaceBar(
          totalUgx: total,
          // A basket with nothing sendable in it can't be sent, and neither can
          // one that's already on its way — the SAME conditions `place()`
          // enforces (`items.isEmpty` + commit-once), mirrored here so the
          // button can never read enabled while a tap would do nothing.
          enabled: sendable.isNotEmpty && !state.isPlacing,
          working: state.isPlacing,
          onPlace: () => controller.place(
            vendorTeamId: booth.vendorTeamId,
            menu: orderable,
          ),
        ),
      ],
    );
  }
}

/// One orderable menu line with a quantity stepper. `−` disappears below 1 by
/// clamping, so a quantity can never go to 0-as-a-line — the server rejects
/// `quantity < 1` outright, and [OrderDraft] drops the line instead.
class _ItemStepper extends StatelessWidget {
  const _ItemStepper({
    required this.item,
    required this.quantity,
    required this.enabled,
    required this.onChanged,
  });

  final VendorMenuItem item;
  final int quantity;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: quantity > 0 ? ZukaColors.emberGold : ZukaColors.ink2,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
                ),
                const SizedBox(height: ZukaSpacing.xs),
                PriceText(
                  item.priceUgx,
                  style:
                      ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                ),
              ],
            ),
          ),
          const SizedBox(width: ZukaSpacing.sm),
          _StepButton(
            icon: Icons.remove_rounded,
            semanticLabel: 'One fewer ${item.name}',
            onTap: enabled && quantity > 0
                ? () => onChanged(quantity - 1)
                : null,
          ),
          SizedBox(
            width: 36,
            child: Text(
              '$quantity',
              textAlign: TextAlign.center,
              style: ZukaTypography.bodyStrong.copyWith(
                color: quantity > 0 ? ZukaColors.ink5 : ZukaColors.ink3,
              ),
            ),
          ),
          _StepButton(
            icon: Icons.add_rounded,
            semanticLabel: 'One more ${item.name}',
            // RF046-3: the model clamps at kVendorOrderMaxItemQuantity too, but
            // disabling the control here is what stops the tap from reading as
            // "worked" past the ceiling — parallel to the `-` button disabling
            // at 0 above, not a new pattern.
            onTap: enabled && quantity < kVendorOrderMaxItemQuantity
                ? () => onChanged(quantity + 1)
                : null,
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // 48×48 is PINNED here, not left to Material's own padded tap target — the
    // Africa-first floor is a thumb on a small Android, and a test that asserts
    // the pin can see it (RF041: `getSize(button).height >= 48` reads green on a
    // stock button regardless).
    return SizedBox(
      width: 48,
      height: 48,
      child: IconButton(
        onPressed: onTap,
        tooltip: semanticLabel,
        icon: Icon(icon, size: 20),
        color: ZukaColors.ink5,
        disabledColor: ZukaColors.ink3,
      ),
    );
  }
}

/// The commit bar. States the TOTAL and that payment happens at the booth — the
/// button copy is the whole money posture in one line (design spec §4.3).
class _PlaceBar extends StatelessWidget {
  const _PlaceBar({
    required this.totalUgx,
    required this.enabled,
    required this.working,
    required this.onPlace,
  });

  final int totalUgx;
  final bool enabled;
  final bool working;
  final VoidCallback onPlace;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md,
        ZukaSpacing.md,
        ZukaSpacing.md,
        ZukaSpacing.lg,
      ),
      decoration: const BoxDecoration(
        color: ZukaColors.ink1,
        border: Border(top: BorderSide(color: ZukaColors.ink2)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                'Total',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
              const Spacer(),
              PriceText(
                totalUgx,
                style:
                    ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
              ),
            ],
          ),
          const SizedBox(height: ZukaSpacing.sm),
          SizedBox(
            height: 48,
            child: FilledButton(
              onPressed: enabled ? onPlace : null,
              child: working
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  // Never "Pay now" / "Buy" — the money moves at the booth, in
                  // person, and ZUKA never touches it (SOUL red line 4). The
                  // zero case honours the PriceText law (a 0 is "free", never
                  // "UGX 0"): a wholly-free basket is legal, since a menu item
                  // may be priced 0.
                  : Text(
                      totalUgx == 0
                          ? 'Place order — nothing to pay at the booth'
                          : 'Place order — pay UGX '
                              '${groupThousands(totalUgx)} at the booth',
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The confirmation beat — rendered from `place_vendor_order`'s OWN return, so
/// the pickup QR is on screen without a second round trip (which on 3G at a live
/// event is a real failure mode, not a nicety).
class _OrderPlaced extends StatelessWidget {
  const _OrderPlaced({
    required this.gatheringId,
    required this.placed,
    required this.boothName,
  });

  final String gatheringId;
  final PlacedVendorOrder placed;
  final String? boothName;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md,
        ZukaSpacing.lg,
        ZukaSpacing.md,
        ZukaSpacing.xxl,
      ),
      children: [
        Text(
          boothName == null
              ? 'Your order is with the booth.'
              : 'Your order is with $boothName.',
          textAlign: TextAlign.center,
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        const SizedBox(height: ZukaSpacing.sm),
        Text(
          "We'll show it as Ready when the booth has it made.",
          textAlign: TextAlign.center,
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
        const SizedBox(height: ZukaSpacing.lg),
        Center(child: OrderPickupQr(orderQrToken: placed.orderQrToken)),
        const SizedBox(height: ZukaSpacing.md),
        Center(
          child: Text(
            'Show this at the booth when you collect.',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ),
        const SizedBox(height: ZukaSpacing.lg),
        // The server's OWN listed value, not the composer's preview — prices come
        // from the frozen menu snapshot, so this is the number that counts.
        Center(
          child: Text(
            'Pay UGX ${groupThousands(placed.listedValueUgx)} to the vendor '
            'at the booth.',
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
          ),
        ),
        const SizedBox(height: ZukaSpacing.lg),
        SizedBox(
          height: 48,
          child: FilledButton(
            onPressed: () => context.go('/g/$gatheringId/orders'),
            child: const Text('My orders'),
          ),
        ),
        const SizedBox(height: ZukaSpacing.sm),
        SizedBox(
          height: 48,
          child: OutlinedButton(
            onPressed: () => context.go('/g/$gatheringId/booths'),
            child: const Text('Back to vendors'),
          ),
        ),
      ],
    );
  }
}

class _ErrorNote extends StatelessWidget {
  const _ErrorNote({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        VendorStatusNote(icon: Icons.error_outline_rounded, text: message),
        const SizedBox(height: ZukaSpacing.sm),
        // "OK" — deliberately NOT "Try again". `place_vendor_order` carries no
        // idempotency key, so a retry affordance on an ambiguous failure is how
        // an attendee ends up paying for two lunches (ADR-021).
        OutlinedButton(onPressed: onDismiss, child: const Text('OK')),
      ],
    );
  }
}

class _BoothNotOpen extends StatelessWidget {
  const _BoothNotOpen({required this.booth});

  final VendorBooth booth;

  @override
  Widget build(BuildContext context) {
    // Names the status only when it is one this client version understands.
    // `BoothStatus.unknown`'s label is a dash — a forward guard, not a word —
    // so a booth in a status we've never been taught reads as a plain closed
    // door rather than "is — right now".
    final because = booth.status == BoothStatus.unknown
        ? "isn't open for orders"
        : 'is ${booth.status.label.toLowerCase()}';
    return Padding(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      child: VendorStatusNote(
        icon: Icons.pause_circle_outline_rounded,
        text: "${booth.companyName} $because right now — you can't order "
            'from it yet.',
      ),
    );
  }
}

class _BoothGoneNote extends StatelessWidget {
  const _BoothGoneNote();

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

class _ComposerSkeleton extends StatelessWidget {
  const _ComposerSkeleton();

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
          bar(240, 14),
          const SizedBox(height: ZukaSpacing.md),
          bar(double.infinity, 76),
          bar(double.infinity, 76),
        ],
      ),
    );
  }
}
