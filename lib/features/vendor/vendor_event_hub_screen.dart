import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/price_text.dart';
import '../organiser/widgets/form_banner.dart' show FormBannerSlot;
import 'vendor_booths_models.dart' show VendorBooth;
import 'vendor_console_screen.dart';
import 'vendor_menu_models.dart';
import 'vendor_menu_providers.dart';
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
/// **Menu** (C2) is wired live below ([_MenuTab]) — the frozen `vendor_event_menu`
/// snapshot, its first import, and the ADR-035 O1 push-to-live.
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
              _MenuTab(gatheringId: gatheringId),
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

// ===========================================================================
// Menu tab (C2) — the event's LIVE listing: the frozen `vendor_event_menu`
// snapshot (a direct RLS-scoped table read, no new RPC), its first import
// (`import_menu_template`), and the ADR-035 O1 refresh
// (`push_menu_template_to_live`). DISPLAY + PUSH only: the durable booth in
// `/vendor/booths` (F035) is the one writable surface, so item, price AND
// availability edits happen there and land here on a push. Money-blind: prices
// go through `PriceText`, nothing else. No polling / Realtime — pull-to-refresh.
// ===========================================================================
class _MenuTab extends ConsumerWidget {
  const _MenuTab({required this.gatheringId});

  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Same team resolver the Status tab uses (SECURITY DEFINER, own-team-scoped)
    // — the client never chooses or asserts a team id.
    final contextAsync = ref.watch(vendorConsoleContextProvider(gatheringId));
    final teamId = contextAsync.valueOrNull?.vendorTeamId;
    if (teamId != null) {
      return _MenuBody(gatheringId: gatheringId, vendorTeamId: teamId);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.xxl,
      ),
      children: [
        if (contextAsync.isLoading)
          const _MenuSkeleton()
        else if (contextAsync.hasError)
          VendorInlineError(
            message: "We couldn't load your menu for this event.",
            onRetry: () =>
                ref.invalidate(vendorConsoleContextProvider(gatheringId)),
          )
        else
          // Resolved, but the caller has no acting team here — the same calm,
          // non-error state the console shows for an unresolved context.
          const _HubNote(
            icon: Icons.storefront_outlined,
            text: "We couldn't find your stall for this event — your menu lives "
                "on the events you're registered for.",
          ),
      ],
    );
  }
}

/// The Menu tab once the acting team is known. Renders exactly ONE of the three
/// honest states ([VendorEventMenuView]) — live menu · first-visit import · no
/// booths at all — never a blank or fabricated menu.
class _MenuBody extends ConsumerWidget {
  const _MenuBody({required this.gatheringId, required this.vendorTeamId});

  final String gatheringId;
  final String vendorTeamId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final menuKey = (gatheringId: gatheringId, vendorTeamId: vendorTeamId);
    final menuAsync = ref.watch(vendorEventMenuProvider(menuKey));

    return RefreshIndicator(
      color: ZukaColors.emberGold,
      backgroundColor: ZukaColors.ink1,
      onRefresh: () async {
        ref.invalidate(vendorEventMenuProvider(menuKey));
        try {
          await ref.read(vendorEventMenuProvider(menuKey).future);
        } on Object {
          // The error state renders from the provider; the spinner just ends.
          // No auto-retry (ADR-021).
        }
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.xxl,
        ),
        children: _body(ref, menuKey, menuAsync),
      ),
    );
  }

  /// Keeps the last menu visible during a pull-to-refresh (reads `valueOrNull`),
  /// exactly like the Orders queue.
  List<Widget> _body(
    WidgetRef ref,
    VendorMenuKey menuKey,
    AsyncValue<VendorEventMenuView> menuAsync,
  ) {
    final view = menuAsync.valueOrNull;
    if (view == null) {
      if (menuAsync.hasError) {
        final e = menuAsync.error;
        return [
          VendorInlineError(
            message: e is ZukaRpcException
                ? e.userMessage
                : "We couldn't load your menu — try again.",
            onRetry: () => ref.invalidate(vendorEventMenuProvider(menuKey)),
          ),
        ];
      }
      return const [_MenuSkeleton()];
    }

    if (view.hasLiveMenu) {
      final live = view.live!;
      // RF048-2b · CR-5: a gathering that is over is history — the snapshot is
      // what buyers saw and nothing can change that, so the tab renders it
      // read-only and the push action is ABSENT, not disabled. (Unknown status
      // keeps the shipped affordance — see `VendorEventMenuView.isGatheringOver`.)
      final over = view.isGatheringOver;
      return [
        if (over)
          _PastMenuCard(itemCount: live.items.length)
        else
          _LiveMenuCard(
            menuKey: menuKey,
            itemCount: live.items.length,
            // RF048-2b · CR-4: null when the lineage version couldn't be read —
            // the card then says nothing about freshness rather than guessing.
            freshness: menuFreshnessNote(view),
            freshnessIsAction: view.hasNewerBoothItems,
          ),
        const SizedBox(height: ZukaSpacing.lg),
        for (final section in groupMenuSections(live.items)) ...[
          _SectionHeader(section.category ?? 'Menu',
              count: section.items.length),
          for (final item in section.items) _MenuItemRow(item),
          const SizedBox(height: ZukaSpacing.md),
        ],
        // The booth deep-link stays either way (a vendor still edits their booth
        // for the NEXT event) — but its push-oriented note would be a lie on a
        // gathering nobody can push to anymore.
        //
        // RF049-2 design pass: the terminal branch must REPLACE that note, not
        // drop it. A bare "Edit your menu" sitting directly under "This event is
        // over" reads as *edit this menu* — reintroducing the exact ambiguity
        // CR-5 set out to remove. Say where the edit actually lands instead.
        if (over)
          const _EditYourMenuFooter(
            note: "Editing your booth won't change this event — it'll show at "
                'your next one.',
          )
        else
          const _EditYourMenuFooter(
            note: 'Items, prices and sold-out changes happen on your booth — push '
                'them here when you want buyers to see them.',
          ),
      ];
    }

    if (view.canImport) {
      return [
        const _HubNote(
          icon: Icons.restaurant_menu_rounded,
          text: "This event doesn't have your menu yet — bring one of your "
              'booths so buyers can order.',
        ),
        const SizedBox(height: ZukaSpacing.md),
        for (final booth in view.importable)
          _ImportBoothCard(menuKey: menuKey, booth: booth),
        const SizedBox(height: ZukaSpacing.md),
        const _EditYourMenuFooter(),
      ];
    }

    // No active booth lineage at all — the honest first-time state.
    return const [
      _HubNote(
        icon: Icons.restaurant_menu_rounded,
        text: "You haven't built a menu yet. Build a booth — its items and "
            'prices — then bring it to this event.',
      ),
      SizedBox(height: ZukaSpacing.md),
      _EditYourMenuFooter(label: 'Build your menu', primary: true),
    ];
  }
}

/// The live-menu header: what buyers see, plus the ONE write action this tab owns
/// — "Push updates to this event" (ADR-035 O1). Commit-once via the controller.
class _LiveMenuCard extends ConsumerWidget {
  const _LiveMenuCard({
    required this.menuKey,
    required this.itemCount,
    this.freshness,
    this.freshnessIsAction = false,
  });

  final VendorMenuKey menuKey;
  final int itemCount;

  /// RF048-2b · CR-4: whether pushing would actually change anything, in words.
  /// The action stays available either way — an unchanged push is a safe no-op,
  /// just an honest one now — but a vendor can finally tell the two apart.
  /// `null` = the lineage version couldn't be read; say nothing.
  final String? freshness;

  /// True when [freshness] is the "you have newer items" line — it earns `ink5`
  /// (the card's operative weight, same as its title) because it asks for the
  /// tap; the "already current" line stays `ink4` with the other calm captions.
  /// No new colour is introduced: coral/gold/success carry fixed meanings
  /// (§17 colour law) that neither of these two states is.
  final bool freshnessIsAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final action = ref.watch(vendorMenuActionControllerProvider(menuKey));
    final busy = action.isWorking;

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
            'Your live menu',
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
          ),
          const SizedBox(height: ZukaSpacing.xs),
          Text(
            itemCount == 1
                ? 'Buyers at this event order from this 1 item.'
                : 'Buyers at this event order from these $itemCount items.',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
          if (freshness != null) ...[
            const SizedBox(height: ZukaSpacing.xs),
            Text(
              freshness!,
              style: ZukaTypography.caption.copyWith(
                color: freshnessIsAction ? ZukaColors.ink5 : ZukaColors.ink4,
              ),
            ),
          ],
          const SizedBox(height: ZukaSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy
                  ? null
                  : () => ref
                      .read(vendorMenuActionControllerProvider(menuKey).notifier)
                      .push(),
              style: FilledButton.styleFrom(
                backgroundColor: ZukaColors.emberGold,
                foregroundColor: ZukaColors.midnight,
                // RF045 design retro-pass CR-1: without these, Material 3
                // resolves the DISABLED fill to `onSurface@12%` while the
                // spinner stays midnight — ~1.5:1, so the in-flight feedback on
                // this screen's one write action goes invisible. Busy ≠
                // disabled-looking: keep the same gold/midnight pair while the
                // request is in flight, `onPressed: null` is what stops the tap.
                disabledBackgroundColor: ZukaColors.emberGold,
                disabledForegroundColor: ZukaColors.midnight,
              ),
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2, color: ZukaColors.midnight,
                      ),
                    )
                  : const Text('Push updates to this event'),
            ),
          ),
          _MenuActionBanner(action),
        ],
      ),
    );
  }
}

/// The live-menu header's read-only twin for a gathering that is OVER
/// (RF048-2b · CR-5). Same frame, past tense, and **no action at all** — not a
/// disabled button: there is nothing a vendor could do here even in principle, so
/// offering a greyed affordance would only invite a tap and an error. The menu
/// items themselves still render below (that IS the record of what buyers saw).
///
/// Stateless by construction — it holds no `menuKey` and cannot reach the
/// import/push controller, so the read-only promise is structural, not a
/// convention a later edit could quietly break.
class _PastMenuCard extends StatelessWidget {
  const _PastMenuCard({required this.itemCount});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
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
            'Your menu at this event',
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
          ),
          const SizedBox(height: ZukaSpacing.xs),
          // RF049-2 design pass: "Buyers ordered from …" asserted order data
          // this tab never reads — it holds only the frozen snapshot and is
          // deliberately count-free (DRL-safe; C1 ships no analytics). A stall
          // that took zero orders was being told buyers ordered, contradicting
          // this card's own note three lines below. Say what the snapshot
          // actually proves: what buyers were shown.
          Text(
            itemCount == 1
                ? 'Buyers saw this 1 item.'
                : 'Buyers saw these $itemCount items.',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
          const SizedBox(height: ZukaSpacing.sm),
          const _InlineNote(
            icon: Icons.history_rounded,
            color: ZukaColors.ink4,
            text: 'This event is over — this is the menu buyers saw.',
          ),
        ],
      ),
    );
  }
}

/// One importable booth lineage — the FIRST-visit affordance. `push` is NOT
/// offered here: with no snapshot `push_menu_template_to_live` raises
/// `no_data_found`, so the tab only ever shows the action the server would accept.
class _ImportBoothCard extends ConsumerWidget {
  const _ImportBoothCard({required this.menuKey, required this.booth});

  final VendorMenuKey menuKey;
  final VendorBooth booth;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final action = ref.watch(vendorMenuActionControllerProvider(menuKey));
    final mine = action.actingTemplateId == booth.templateId;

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
          Text(
            booth.name,
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (booth.categoryName != null) ...[
            const SizedBox(height: 2),
            Text(
              booth.categoryName!,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
          ],
          const SizedBox(height: ZukaSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: action.isWorking
                  ? null
                  : () => ref
                      .read(vendorMenuActionControllerProvider(menuKey).notifier)
                      .importBooth(booth.templateId),
              style: FilledButton.styleFrom(
                backgroundColor: ZukaColors.emberGold,
                foregroundColor: ZukaColors.midnight,
                // RF045 design retro-pass CR-1: without these, Material 3
                // resolves the DISABLED fill to `onSurface@12%` while the
                // spinner stays midnight — ~1.5:1, so the in-flight feedback on
                // this screen's one write action goes invisible. Busy ≠
                // disabled-looking: keep the same gold/midnight pair while the
                // request is in flight, `onPressed: null` is what stops the tap.
                disabledBackgroundColor: ZukaColors.emberGold,
                disabledForegroundColor: ZukaColors.midnight,
              ),
              child: action.isWorking && mine
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2, color: ZukaColors.midnight,
                      ),
                    )
                  : const Text('Import your menu'),
            ),
          ),
          if (mine) _MenuActionBanner(action),
        ],
      ),
    );
  }
}

/// The settled note under an import/push — a calm confirmation or mapped error.
/// Never a raw server string (the classifiers own the copy).
class _MenuActionBanner extends StatelessWidget {
  const _MenuActionBanner(this.action);

  final VendorMenuActionState action;

  @override
  Widget build(BuildContext context) {
    return FormBannerSlot(
      banner: action.phase == MenuActionPhase.done && action.doneMessage != null
          ? Padding(
              key: const ValueKey('menu-done'),
              padding: const EdgeInsets.only(top: ZukaSpacing.sm),
              child: _InlineNote(
                icon: Icons.check_circle_rounded,
                color: ZukaColors.success,
                text: action.doneMessage!,
              ),
            )
          : action.phase == MenuActionPhase.error && action.error != null
              ? Padding(
                  key: const ValueKey('menu-error'),
                  padding: const EdgeInsets.only(top: ZukaSpacing.sm),
                  child: _InlineNote(
                    icon: Icons.error_outline_rounded,
                    color: ZukaColors.error,
                    text: action.error!,
                  ),
                )
              : null,
    );
  }
}

/// One frozen menu line. `available` is a VISUAL state only — there is no client
/// write path to the snapshot, so a sold-out item is fixed by editing the booth
/// and pushing, never by a toggle here.
class _MenuItemRow extends StatelessWidget {
  const _MenuItemRow(this.item);

  final VendorEventMenuItem item;

  @override
  Widget build(BuildContext context) {
    final dim = !item.available;
    return Padding(
      padding: const EdgeInsets.only(bottom: ZukaSpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.name,
              // RF045 design retro-pass CR-2: `ink3` on Midnight body text is
              // ~3.6:1 — under the 4.5:1 AA floor. `ink4` (~7.1:1, §19's own
              // dimmed-item colour) is the floor-clearing choice for this exact
              // "sold out, still legible" state.
              style: ZukaTypography.body
                  .copyWith(color: dim ? ZukaColors.ink4 : ZukaColors.ink5),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (dim) ...[
            const SizedBox(width: ZukaSpacing.sm),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: ZukaSpacing.sm, vertical: 2,
              ),
              // RF045 design retro-pass CR-3: one colour drives both the fill
              // alpha and the label, matching `_StatusChip`'s own grammar
              // (`color.withValues(alpha: 0.14)` + the SAME `color` on the
              // text) — the previous `ink3` fill / `ink4` label pairing was an
              // internally inconsistent one-off.
              decoration: BoxDecoration(
                color: ZukaColors.ink4.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'Sold out',
                style: ZukaTypography.micro.copyWith(color: ZukaColors.ink4),
              ),
            ),
          ],
          const SizedBox(width: ZukaSpacing.sm),
          PriceText(
            item.priceUgx,
            style: ZukaTypography.body
                .copyWith(color: dim ? ZukaColors.ink4 : ZukaColors.ink5),
          ),
        ],
      ),
    );
  }
}

/// The deep-link into F035's durable booth manager (`/vendor/booths`) — the only
/// place a menu is actually edited. Unchanged by this slice; the Menu tab just
/// points at it.
class _EditYourMenuFooter extends StatelessWidget {
  const _EditYourMenuFooter({
    this.label = 'Edit your menu',
    this.note,
    this.primary = false,
  });

  final String label;
  final String? note;

  /// RF045 design retro-pass CR-6: the zero-booth state's ONLY action was a
  /// recessive `OutlinedButton` — for that state (and only that one) this
  /// deep-link is the entire path forward, so it earns the gold `FilledButton`
  /// treatment. The live-menu and first-visit footers stay outlined: there the
  /// push/import button above is already the primary action.
  final bool primary;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (note != null) ...[
          Text(
            note!,
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
          const SizedBox(height: ZukaSpacing.sm),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: primary
              ? FilledButton(
                  onPressed: () => context.push('/vendor/booths'),
                  style: FilledButton.styleFrom(
                    backgroundColor: ZukaColors.emberGold,
                    foregroundColor: ZukaColors.midnight,
                  ),
                  child: Text(label),
                )
              : OutlinedButton(
                  onPressed: () => context.push('/vendor/booths'),
                  child: Text(label),
                ),
        ),
      ],
    );
  }
}

class _MenuSkeleton extends StatelessWidget {
  const _MenuSkeleton();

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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        bar(double.infinity, 96),
        const SizedBox(height: ZukaSpacing.sm),
        bar(140, 14),
        bar(double.infinity, 20),
        bar(double.infinity, 20),
      ],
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
          _HubNote(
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
        _HubNote(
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
        const _HubNote(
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

class _HubNote extends StatelessWidget {
  const _HubNote({required this.icon, required this.text});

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
