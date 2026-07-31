import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/motion.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'discovery_providers.dart';
import 'models.dart';
import 'widgets/band_header.dart';
import 'widgets/city_pulse_strip.dart';
import 'widgets/feed_item.dart';
import 'widgets/feed_skeleton.dart';
import 'widgets/lens_control.dart';
import 'widgets/map_lens.dart';
import 'widgets/overflow_sheet.dart';

/// §1 — City Pulse (Home Feed). The zero-friction-discovery proof made visible:
/// it renders and scrolls with NO account. One feed, many lenses — never a maze
/// of pages.
class CityPulseScreen extends ConsumerWidget {
  const CityPulseScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(cityPulseControllerProvider);
    final lens = ref.watch(lensSelectionProvider);
    final lowData = ref.watch(lowDataModeProvider);
    final mapEngaged = ref.watch(mapEngagedProvider);

    // Apply the current lens to whatever data we have (loading/error keep their
    // own affordance).
    final visible = async.valueOrNull == null
        ? null
        : applyLens(async.valueOrNull!, lens);

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      body: SafeArea(
        child: Column(
          children: [
            _TopBar(),
            CityPulseStrip(
              liveCount: visible?.liveCount ?? 0,
              energy: visible?.energy ?? 0,
              lowData: lowData,
              // First-paint honesty: the strip must never claim "Quiet in
              // Kampala right now" before the first fetch has actually
              // resolved — that would assert a fact before earning it.
              loading: async.isLoading && visible == null,
            ),
            LensControl(
              selected: lens,
              mapEngaged: mapEngaged,
              onSelect: (l) => ref.read(lensSelectionProvider.notifier).select(l),
              onMapTapped: () =>
                  ref.read(mapEngagedProvider.notifier).toggle(),
            ),
            // T1 fade+size on appear/disappear — connectivity flaps on 3G, so
            // this slot toggles repeatedly; a hard cut would jolt the whole
            // feed by the ribbon's full height on every flap. Reduce-motion
            // collapses it to an instant swap via ZukaMotion.d.
            AnimatedSize(
              duration: ZukaMotion.d(ZukaMotion.quick),
              curve: ZukaMotion.enter,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: ZukaMotion.d(ZukaMotion.quick),
                switchInCurve: ZukaMotion.enter,
                switchOutCurve: ZukaMotion.exit,
                child: (visible?.fromCache ?? false)
                    ? const _OfflineRibbon(key: ValueKey('offline-ribbon'))
                    : const SizedBox.shrink(key: ValueKey('no-offline-ribbon')),
              ),
            ),
            Expanded(
              // Feed stays mounted behind the map overlay so its state (and the
              // loaded snapshot) survives toggling the Map lens; the map is an
              // in-place T1 canvas swap on the SAME screen — no route.
              child: Stack(
                fit: StackFit.expand,
                children: [
                  RefreshIndicator(
                color: ZukaColors.emberGold,
                backgroundColor: ZukaColors.ink1,
                onRefresh: () =>
                    ref.read(cityPulseControllerProvider.notifier).refresh(),
                // Skeleton → content is a T1 cross-fade, never a layout pop
                // (motion law: list content arrives via this fade only — no
                // entrance cascades). Keys tell the switcher which state is
                // which; reduce-motion collapses it to an instant swap.
                child: AnimatedSwitcher(
                  duration: ZukaMotion.d(ZukaMotion.standard),
                  switchInCurve: ZukaMotion.enter,
                  switchOutCurve: ZukaMotion.exit,
                  child: async.when(
                    loading: () => const KeyedSubtree(
                      key: ValueKey('feed-skeleton'),
                      child: FeedSkeleton(),
                    ),
                    error: (e, _) => KeyedSubtree(
                      key: const ValueKey('feed-error'),
                      child: _OfflineEmpty(
                        onRetry: () => ref
                            .read(cityPulseControllerProvider.notifier)
                            .refresh(),
                      ),
                    ),
                    data: (_) => KeyedSubtree(
                      key: const ValueKey('feed-content'),
                      child: visible!.isEmpty
                          ? _EmptyRelax(hint: visible.nearestActivityHint)
                          : _FeedList(snapshot: visible),
                    ),
                  ),
                ),
                  ),
                  // Map lens overlay (F013) — the Map toggle swaps to this
                  // canvas in place. IgnorePointer passes feed gestures through
                  // when the lens is off; the map unmounts on disengage,
                  // disposing its tiles (DoD: tiles dispose on Map exit).
                  IgnorePointer(
                    ignoring: !mapEngaged,
                    child: AnimatedSwitcher(
                      duration: ZukaMotion.d(ZukaMotion.standard),
                      switchInCurve: ZukaMotion.enter,
                      switchOutCurve: ZukaMotion.exit,
                      child: mapEngaged
                          ? const MapLensCanvas(key: ValueKey('map-lens'))
                          : const SizedBox.shrink(key: ValueKey('no-map')),
                    ),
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

class _TopBar extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, ZukaSpacing.sm, ZukaSpacing.md, 0,
      ),
      child: Row(
        children: [
          // Brand mark (Vol 25) — PNG via Image.asset (F002 brand adoption). A
          // missing asset must never blank the header, so fall back to the
          // wordmark text (keeps proof #2's zero-login render intact).
          Image.asset(
            'assets/brand/png/zuka-flat-64.png',
            height: 28,
            errorBuilder: (_, _, _) => Text(
              'ZUKA',
              style: ZukaTypography.h1.copyWith(
                color: ZukaColors.ink5,
                letterSpacing: 1.5,
              ),
            ),
          ),
          const Spacer(),
          if (kDebugMode) const _DebugStateSwitcher(),
          const SizedBox(width: ZukaSpacing.sm),
          // A quiet organiser affordance — NOT a competing nav tab; discovery
          // stays the front door (§5 entry points). Routes to /host, which
          // gates on an authenticated organiser session. §9.4 keeps it EXACTLY
          // where §5.2 put it — the shell adds the ⋯ beside it, it does not
          // move it.
          const _HostingAffordance(),
          const SizedBox(width: ZukaSpacing.sm),
          // §9.5 inbox affordance (F019) — a quiet notification-list entry, NOT a
          // competing nav tab. No badge, no count (Vol 16: direction, not lure).
          const _InboxButton(),
          const SizedBox(width: ZukaSpacing.sm),
          // §9.2 ⋯ overflow → Saved · Following · Account. Pulse-only chrome
          // (the Tickets branch has no ⋯); opens for everyone (§9.4).
          const _OverflowButton(),
        ],
      ),
    );
  }
}

/// The ⋯ overflow entry (§9.2). Text-first glyph, neutral ink — no badge, no
/// count (Vol 16). Opens the Saved · Following · Account sheet.
class _OverflowButton extends StatelessWidget {
  const _OverflowButton();

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () => showOverflowSheet(context),
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.more_horiz, color: ZukaColors.ink5),
      tooltip: 'More',
    );
  }
}

/// The §9.5 inbox entry — a quiet glyph, neutral ink, no badge and no count
/// (Vol 16). Opens `/inbox`, the A-13 notification list; Back returns to Pulse.
class _InboxButton extends StatelessWidget {
  const _InboxButton();

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: () => context.push('/inbox'),
      visualDensity: VisualDensity.compact,
      icon: Icon(Icons.notifications_none_rounded, color: ZukaColors.ink5),
      tooltip: 'Inbox',
    );
  }
}

/// "Hosting?" — the one entry into the Go-Live flow (§5). Text-first, low-key.
class _HostingAffordance extends StatelessWidget {
  const _HostingAffordance();

  @override
  Widget build(BuildContext context) {
    // The one door into the 60-second Go-Live proof, so it behaves like a real
    // button: ink pressed feedback (Material above the fill, never under it),
    // an ≥44dp effective tap target (the visual chip stays small; the tap area
    // is the taller centred InkWell), and explicit button semantics.
    return Semantics(
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => context.push('/host'),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.xs),
            alignment: Alignment.center,
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: ZukaSpacing.sm, vertical: ZukaSpacing.xs),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: ZukaColors.ink2),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_circle_outline,
                      size: 16, color: ZukaColors.emberGold),
                  const SizedBox(width: ZukaSpacing.xs),
                  Text(
                    'Hosting?',
                    style:
                        ZukaTypography.caption.copyWith(color: ZukaColors.ink5),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The scrollable band list — the DEFAULT populated state. Live Now is a
/// horizontal coral rail; every other band is a vertical stack.
class _FeedList extends StatelessWidget {
  const _FeedList({required this.snapshot});
  final CityPulseSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(bottom: ZukaSpacing.xxl),
      children: [
        for (final band in snapshot.bands) ...[
          BandHeader(title: band.title, live: band.id == 'live_now'),
          if (band.layout == BandLayout.rail)
            SizedBox(
              height: 150,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
                itemCount: band.items.length,
                separatorBuilder: (_, _) => const SizedBox(width: ZukaSpacing.md),
                itemBuilder: (_, i) => FeedItemCard(
                  item: band.items[i],
                  width: 280,
                  onTap: () => _openDetail(context, band.items[i]),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
              child: Column(
                children: [
                  for (final item in band.items) ...[
                    FeedItemCard(
                      item: item,
                      onTap: () => _openDetail(context, item),
                    ),
                    const SizedBox(height: ZukaSpacing.md),
                  ],
                ],
              ),
            ),
        ],
      ],
    );
  }

  /// Opens the gathering-detail reader (F007). Only a REAL gathering has a
  /// `gathering_detail` row — a Signal card (external-unverified provenance) is
  /// not a gathering, so its tap stays a later-build affordance rather than
  /// routing to a detail that would return no row.
  void _openDetail(BuildContext context, FeedItem item) {
    if (item.kind == FeedItemKind.signal) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Signal detail is a later build.')),
      );
      return;
    }
    context.push('/g/${item.id}');
  }
}

/// Empty — NEVER blank. Direction, not mood (§1 STATES / Voice & Tone).
class _EmptyRelax extends StatelessWidget {
  const _EmptyRelax({this.hint});
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: ZukaSpacing.xxl),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            children: [
              Icon(Icons.explore_outlined, size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                hint ??
                    'Nothing live near you right now — try widening to all of Kampala.',
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Cold offline with no cached view — the ONLY honest fallback is "can't reach
/// ZUKA", never a fake feed. (Once a view has loaded, a network drop re-shows
/// the last one instead — see the offline ribbon.)
class _OfflineEmpty extends StatelessWidget {
  const _OfflineEmpty({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: ZukaSpacing.xxl),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            children: [
              Icon(Icons.wifi_off_rounded, size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                "Can't reach Kampala right now.\nCheck your connection and pull to refresh.",
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.md),
              OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ],
    );
  }
}

/// Quiet ribbon over the last-cached feed (§1 STATES: offline).
class _OfflineRibbon extends StatelessWidget {
  const _OfflineRibbon({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: ZukaColors.ink1,
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.md, vertical: ZukaSpacing.sm,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.history_rounded, size: 14, color: ZukaColors.ink4),
          const SizedBox(width: ZukaSpacing.sm),
          Text(
            'Showing your last view — reconnecting',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ],
      ),
    );
  }
}

/// Debug-only switcher so a real hand can force the offline and low-data states
/// (DoD §4: "force each"). Never present in a release build.
class _DebugStateSwitcher extends ConsumerWidget {
  const _DebugStateSwitcher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(debugForceOfflineProvider);
    final lowData = ref.watch(lowDataModeProvider);
    return Row(
      children: [
        _chip(
          label: 'Offline',
          on: offline,
          onTap: () {
            ref.read(debugForceOfflineProvider.notifier).toggle();
            ref.read(cityPulseControllerProvider.notifier).refresh();
          },
        ),
        const SizedBox(width: ZukaSpacing.xs),
        _chip(
          label: 'Low-data',
          on: lowData,
          onTap: () => ref.read(lowDataModeProvider.notifier).toggle(),
        ),
      ],
    );
  }

  Widget _chip({required String label, required bool on, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: on ? ZukaColors.emberGold : ZukaColors.ink1,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: ZukaColors.ink2),
        ),
        child: Text(
          label,
          style: ZukaTypography.micro.copyWith(
            color: on ? ZukaColors.midnight : ZukaColors.ink4,
          ),
        ),
      ),
    );
  }
}
