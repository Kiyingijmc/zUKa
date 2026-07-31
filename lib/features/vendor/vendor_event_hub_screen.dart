import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/price_text.dart';
import '../organiser/widgets/form_banner.dart' show FormBannerSlot;
import 'vendor_console_screen.dart';
import 'vendor_models.dart';
import 'vendor_providers.dart';

/// The per-event vendor HUB (F032 · C1) — the vendor's command centre for ONE
/// gathering, reached by tapping a row in the `/vendor` "My events" list. A
/// balanced three-tab shell: **Status · Menu · Orders** (design spec §5).
///
/// Status lifts F009's presence control in as-is ([VendorLiveStatusSection]) —
/// go LIVE / pause / "Close for today" (CLOSED terminal, confirmed), the
/// pre-checkin calm note, and the unresolved-context calm note, all unchanged.
/// **Orders** (C3) is wired live below ([_OrdersTab]) — the fulfilment queue.
/// **Menu** (C2) is still an inert "coming soon" placeholder here — no RPC
/// calls, no data fetch; its real build is a separate slice.
///
/// It is NOT the F009 console (`/g/:id/vendors`, still live and unchanged) and NOT
/// the attendee vendor feed. Money-blind throughout (SOUL #4): no payment state,
/// no counts (DRL-safe — C1 ships no analytics).
class VendorEventHubScreen extends ConsumerWidget {
  const VendorEventHubScreen({
    super.key,
    required this.gatheringId,
    this.title,
  });

  final String gatheringId;

  /// The gathering's title, passed via `extra` from the "My events" row so the
  /// app bar reads well immediately. Null on a cold/deep entry → an honest generic
  /// title; the hub never blocks on a title fetch it doesn't need.
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: ZukaColors.midnight,
        appBar: AppBar(
          backgroundColor: ZukaColors.midnight,
          elevation: 0,
          iconTheme: const IconThemeData(color: ZukaColors.ink4),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () =>
                context.canPop() ? context.pop() : context.go('/vendor'),
          ),
          title: Text(
            title ?? 'Vendor hub',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          bottom: const TabBar(
            labelColor: ZukaColors.ink5,
            unselectedLabelColor: ZukaColors.ink4,
            indicatorColor: ZukaColors.emberGold,
            tabs: [
              Tab(text: 'Status'),
              Tab(text: 'Menu'),
              Tab(text: 'Orders'),
            ],
          ),
        ),
        body: SafeArea(
          top: false,
          child: TabBarView(
            children: [
              _StatusTab(gatheringId: gatheringId),
              const _ComingSoonTab(
                icon: Icons.restaurant_menu_rounded,
                title: 'Your live menu',
                body:
                    "You'll edit this event's menu and push updates live here — "
                    'coming soon.',
              ),
              _OrdersTab(gatheringId: gatheringId),
            ],
          ),
        ),
      ),
    );
  }
}

/// The **Status** tab — F009's presence control, unchanged. Reuses the SAME
/// `vendorConsoleContextProvider` the console uses (SECURITY DEFINER, own-team-
/// scoped), so the toggle behaviour, notes, and CLOSED-confirm are identical.
class _StatusTab extends ConsumerWidget {
  const _StatusTab({required this.gatheringId});

  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contextAsync = ref.watch(vendorConsoleContextProvider(gatheringId));
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.xxl,
      ),
      children: [
        VendorLiveStatusSection(
          gatheringId: gatheringId,
          vendorContext: contextAsync.valueOrNull,
          contextLoading: contextAsync.isLoading,
        ),
      ],
    );
  }
}

/// An inert placeholder for the Menu (C2) tab — no RPC calls, no data fetch.
/// States what the tab will do, honestly, without pretending to hold data it
/// can't yet load. (Orders (C3) is live now — see [_OrdersTab].)
class _ComingSoonTab extends StatelessWidget {
  const _ComingSoonTab({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: ZukaColors.ink3),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              title,
              textAlign: TextAlign.center,
              style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
            ),
            const SizedBox(height: ZukaSpacing.xs),
            Text(
              body,
              textAlign: TextAlign.center,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Orders tab (C3) — the live fulfilment queue. Reads `my_team_vendor_orders`
// (S076) and drives the S025 transitions. Money-blind: the ONLY figure is the
// listed value, shown as "collect at pickup" (the buyer pays the vendor DIRECTLY
// — no PAID state, SOUL red line 4). No polling / Realtime — pull-to-refresh.
// ===========================================================================
class _OrdersTab extends ConsumerWidget {
  const _OrdersTab({required this.gatheringId});

  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ordersAsync = ref.watch(teamVendorOrdersProvider(gatheringId));
    final orders = ordersAsync.valueOrNull;

    return RefreshIndicator(
      color: ZukaColors.emberGold,
      backgroundColor: ZukaColors.ink1,
      onRefresh: () async {
        ref.invalidate(teamVendorOrdersProvider(gatheringId));
        try {
          await ref.read(teamVendorOrdersProvider(gatheringId).future);
        } on Object {
          // The queue's error state renders from the provider; the pull-to-
          // refresh spinner just ends. No auto-retry (ADR-021).
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.xxl,
        ),
        children: [
          _ManualCollectCard(gatheringId: gatheringId),
          const SizedBox(height: ZukaSpacing.lg),
          ..._queue(context, ref, ordersAsync, orders),
        ],
      ),
    );
  }

  /// The queue body: keeps the last list visible during a pull-to-refresh (reads
  /// from `valueOrNull`), and buckets live vs terminal by EFFECTIVE status — a
  /// row an action controller has advanced re-buckets without a refetch.
  List<Widget> _queue(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<VendorOrder>> ordersAsync,
    List<VendorOrder>? orders,
  ) {
    if (orders == null) {
      if (ordersAsync.hasError) {
        return const [
          _OrdersNote(
            icon: Icons.wifi_off_rounded,
            text: "We couldn't load your orders — pull down to try again.",
          ),
        ];
      }
      return const [
        Padding(
          padding: EdgeInsets.only(top: ZukaSpacing.xl),
          child: Center(
            child: CircularProgressIndicator(color: ZukaColors.emberGold),
          ),
        ),
      ];
    }

    final live = <VendorOrder>[];
    final terminal = <VendorOrder>[];
    for (final o in orders) {
      final effective =
          ref.watch(vendorOrderActionControllerProvider(o.id)).currentStatus ??
              o.status;
      (effective.isActive ? live : terminal).add(o);
    }

    if (live.isEmpty && terminal.isEmpty) {
      return const [
        _OrdersNote(
          icon: Icons.receipt_long_rounded,
          text: 'No orders yet. When someone orders, it lands here.',
        ),
      ];
    }

    return [
      if (live.isNotEmpty) ...[
        _SectionHeader('Live queue', count: live.length),
        for (final o in live)
          _OrderCard(order: o, gatheringId: gatheringId),
      ] else
        const _OrdersNote(
          icon: Icons.check_circle_outline_rounded,
          text: 'Nothing waiting right now. You’re all caught up.',
        ),
      if (terminal.isNotEmpty) ...[
        const SizedBox(height: ZukaSpacing.md),
        _TerminalOrders(orders: terminal, gatheringId: gatheringId),
      ],
    ];
  }
}

/// The manual pickup-token collect control — DISTINCT from the per-row buttons
/// because `collect_vendor_order` binds identity by the buyer's TOKEN, not the
/// order id (anti-fraud). Until the camera-scan dep lands (C4), the buyer conveys
/// the token out-of-app and the vendor types it here.
class _ManualCollectCard extends ConsumerStatefulWidget {
  const _ManualCollectCard({required this.gatheringId});

  final String gatheringId;

  @override
  ConsumerState<_ManualCollectCard> createState() => _ManualCollectCardState();
}

class _ManualCollectCardState extends ConsumerState<_ManualCollectCard> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Dismiss a lingering settled note (the "Collected — handed over." success
  /// note or a stale error) the moment the vendor starts typing the next token,
  /// so it never hangs over a fresh pickup. No-op while idle/collecting.
  void _clearSettledNote() {
    final phase =
        ref.read(vendorCollectControllerProvider(widget.gatheringId)).phase;
    if (phase == CollectPhase.collected || phase == CollectPhase.error) {
      ref
          .read(vendorCollectControllerProvider(widget.gatheringId).notifier)
          .reset();
    }
  }

  Future<void> _collect() async {
    final token = _controller.text.trim();
    if (token.isEmpty) return;
    final notifier = ref
        .read(vendorCollectControllerProvider(widget.gatheringId).notifier);
    await notifier.collect(token);
    if (!mounted) return;
    final phase = ref.read(vendorCollectControllerProvider(widget.gatheringId)).phase;
    if (phase == CollectPhase.collected) {
      _controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(vendorCollectControllerProvider(widget.gatheringId));
    final busy = state.phase == CollectPhase.collecting;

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
          Text(
            'Hand over an order',
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
          ),
          const SizedBox(height: ZukaSpacing.xs),
          Text(
            'Enter the pickup code the buyer shows you to mark it collected.',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
          const SizedBox(height: ZukaSpacing.sm),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  enabled: !busy,
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
                  onChanged: (_) => _clearSettledNote(),
                  onSubmitted: (_) => _collect(),
                  decoration: InputDecoration(
                    hintText: 'Pickup code',
                    hintStyle: ZukaTypography.body
                        .copyWith(color: ZukaColors.ink3),
                    isDense: true,
                    filled: true,
                    fillColor: ZukaColors.ink0,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: ZukaSpacing.sm, vertical: ZukaSpacing.sm,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: ZukaColors.ink2),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: ZukaColors.emberGold),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              FilledButton(
                onPressed: busy ? null : _collect,
                style: FilledButton.styleFrom(
                  backgroundColor: ZukaColors.emberGold,
                  foregroundColor: ZukaColors.midnight,
                ),
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2, color: ZukaColors.midnight,
                        ),
                      )
                    : const Text('Collect'),
              ),
            ],
          ),
          FormBannerSlot(
            banner: state.phase == CollectPhase.collected
                ? Padding(
                    key: const ValueKey('collected'),
                    padding: const EdgeInsets.only(top: ZukaSpacing.sm),
                    child: _InlineNote(
                      icon: Icons.check_circle_rounded,
                      color: ZukaColors.success,
                      text: 'Collected — handed over.',
                    ),
                  )
                : state.phase == CollectPhase.error && state.error != null
                    ? Padding(
                        key: const ValueKey('collect-error'),
                        padding: const EdgeInsets.only(top: ZukaSpacing.sm),
                        child: _InlineNote(
                          icon: Icons.error_outline_rounded,
                          color: ZukaColors.error,
                          text: state.error!,
                        ),
                      )
                    : null,
          ),
        ],
      ),
    );
  }
}

/// One order in the queue. Buyer name + status + line items + the money-blind
/// listed value; and, when the effective status allows, ONLY the legal next
/// transitions (accept/ready/reject) — never a button the server would refuse.
class _OrderCard extends ConsumerWidget {
  const _OrderCard({required this.order, required this.gatheringId});

  final VendorOrder order;
  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final action = ref.watch(vendorOrderActionControllerProvider(order.id));
    final status = action.currentStatus ?? order.status;
    final legal = VendorOrder.legalActionsFor(status);
    final working = action.phase == OrderActionPhase.working;

    return Container(
      margin: const EdgeInsets.only(top: ZukaSpacing.sm),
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
            children: [
              Expanded(
                child: Text(
                  order.buyerDisplay?.trim().isNotEmpty == true
                      ? order.buyerDisplay!
                      : 'Guest',
                  style: ZukaTypography.bodyStrong
                      .copyWith(color: ZukaColors.ink5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              _StatusChip(status),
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
                'Collect at pickup',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
              ),
              const SizedBox(width: ZukaSpacing.xs),
              PriceText(
                order.listedValueUgx,
                style: ZukaTypography.bodyStrong
                    .copyWith(color: ZukaColors.ink5),
              ),
            ],
          ),
          if (legal.isNotEmpty) ...[
            const SizedBox(height: ZukaSpacing.sm),
            Row(
              children: [
                for (final a in legal) ...[
                  _ActionButton(
                    action: a,
                    working: working && action.inFlight == a,
                    disabled: working,
                    onTap: () => _onAction(context, ref, a),
                  ),
                  const SizedBox(width: ZukaSpacing.sm),
                ],
              ],
            ),
          ],
          if (action.phase == OrderActionPhase.error && action.error != null) ...[
            const SizedBox(height: ZukaSpacing.sm),
            _InlineNote(
              icon: Icons.error_outline_rounded,
              color: ZukaColors.error,
              text: action.error!,
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _onAction(
    BuildContext context,
    WidgetRef ref,
    VendorOrderAction a,
  ) async {
    final notifier =
        ref.read(vendorOrderActionControllerProvider(order.id).notifier);
    switch (a) {
      case VendorOrderAction.accept:
        await notifier.accept();
      case VendorOrderAction.ready:
        await notifier.ready();
      case VendorOrderAction.reject:
        final reason = await _pickRejectReason(context);
        if (reason == null) return;
        await notifier.reject(reasonCode: reason.code);
    }
  }
}

/// The reject reason picker — a bottom sheet over EXACTLY the four backend-legal
/// codes ([VendorRejectReason]). There is no free-text field, so no raw text can
/// reach the immutable VendorOrderRejected payload.
Future<VendorRejectReason?> _pickRejectReason(BuildContext context) {
  return showModalBottomSheet<VendorRejectReason>(
    context: context,
    backgroundColor: ZukaColors.ink1,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.xs,
            ),
            child: Text(
              'Why are you rejecting this order?',
              style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
            ),
          ),
          for (final r in VendorRejectReason.values)
            ListTile(
              title: Text(
                r.label,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
              ),
              onTap: () => Navigator.of(ctx).pop(r),
            ),
          const SizedBox(height: ZukaSpacing.sm),
        ],
      ),
    ),
  );
}

/// The collapsed "Past orders" section — terminal orders, read-only (no actions).
class _TerminalOrders extends StatelessWidget {
  const _TerminalOrders({required this.orders, required this.gatheringId});

  final List<VendorOrder> orders;
  final String gatheringId;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        title: Text(
          'Past orders (${orders.length})',
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
        iconColor: ZukaColors.ink4,
        collapsedIconColor: ZukaColors.ink4,
        children: [
          for (final o in orders)
            _OrderCard(order: o, gatheringId: gatheringId),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, {required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: ZukaSpacing.xs),
      child: Text(
        '$title ($count)',
        style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);

  final VendorOrderStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      VendorOrderStatus.placed => ('New', ZukaColors.emberGold),
      VendorOrderStatus.preparing => ('Preparing', ZukaColors.warning),
      VendorOrderStatus.ready => ('Ready', ZukaColors.success),
      VendorOrderStatus.collected => ('Collected', ZukaColors.success),
      VendorOrderStatus.rejected => ('Rejected', ZukaColors.error),
      VendorOrderStatus.cancelled => ('Cancelled', ZukaColors.ink3),
      VendorOrderStatus.expired => ('Expired', ZukaColors.ink3),
    };
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: ZukaSpacing.sm, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: ZukaTypography.micro.copyWith(color: color),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.action,
    required this.working,
    required this.disabled,
    required this.onTap,
  });

  final VendorOrderAction action;
  final bool working;
  final bool disabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final reject = action == VendorOrderAction.reject;
    final label = switch (action) {
      VendorOrderAction.accept => 'Accept',
      VendorOrderAction.ready => 'Ready',
      VendorOrderAction.reject => 'Reject',
    };
    final child = working
        ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label);

    if (reject) {
      return OutlinedButton(
        onPressed: disabled ? null : onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: ZukaColors.error,
          side: const BorderSide(color: ZukaColors.error),
        ),
        child: child,
      );
    }
    return FilledButton(
      onPressed: disabled ? null : onTap,
      style: FilledButton.styleFrom(
        backgroundColor: ZukaColors.emberGold,
        foregroundColor: ZukaColors.midnight,
      ),
      child: child,
    );
  }
}

class _OrdersNote extends StatelessWidget {
  const _OrdersNote({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: ZukaSpacing.xl),
      child: Column(
        children: [
          Icon(icon, size: 36, color: ZukaColors.ink3),
          const SizedBox(height: ZukaSpacing.sm),
          Text(
            text,
            textAlign: TextAlign.center,
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ],
      ),
    );
  }
}

class _InlineNote extends StatelessWidget {
  const _InlineNote({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: ZukaSpacing.xs),
        Expanded(
          child: Text(
            text,
            style: ZukaTypography.caption.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
