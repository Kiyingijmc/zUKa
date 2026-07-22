import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'vendor_console_screen.dart';
import 'vendor_providers.dart';

/// The per-event vendor HUB (F032 · C1) — the vendor's command centre for ONE
/// gathering, reached by tapping a row in the `/vendor` "My events" list. A
/// balanced three-tab shell: **Status · Menu · Orders** (design spec §5).
///
/// C1 wires the SHELL and the **Status** tab only: Status lifts F009's presence
/// control in as-is ([VendorLiveStatusSection]) — go LIVE / pause / "Close for
/// today" (CLOSED terminal, confirmed), the pre-checkin calm note, and the
/// unresolved-context calm note, all unchanged. **Menu** (C2) and **Orders** (C3)
/// are inert "coming soon" placeholders here — no RPC calls, no data fetch; their
/// real builds are separate slices.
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
              const _ComingSoonTab(
                icon: Icons.receipt_long_rounded,
                title: 'Live orders',
                body:
                    "You'll take, prepare, and hand over orders here — coming soon.",
              ),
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

/// An inert placeholder for the Menu (C2) and Orders (C3) tabs — no RPC calls, no
/// data fetch. States what the tab will do, honestly, without pretending to hold
/// data it can't yet load.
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
