import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'vendor_console_screen.dart';
import 'vendor_models.dart';
import 'vendor_providers.dart';

/// `/vendor` — the vendor's "My events" list (F032 · C1): the DOOR that makes
/// F009's vendor console findable. It lists the gatherings the caller's vendor
/// team(s) are registered for (`my_vendor_events`), bucketed **Upcoming · Live ·
/// Past** (design spec §4); tapping a row opens that event's per-event hub
/// ([VendorEventHubScreen]) — Status · Menu · Orders.
///
/// A top-level, chrome-less *mode* like `/host` (§9.5), entered from the signed-in
/// Account sheet. Sourced entirely from the SECURITY DEFINER, own-team-scoped RPC
/// — a non-vendor / signed-out caller gets an empty list (the honest empty state),
/// never another team's events, never a raw error. C1 ships ONLY "My events" — the
/// "My booths" (sub-project A) section is deliberately absent, not stubbed.
class VendorEventsScreen extends ConsumerWidget {
  const VendorEventsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eventsAsync = ref.watch(myVendorEventsProvider);

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          'My events',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
      ),
      body: SafeArea(
        top: false,
        child: eventsAsync.when(
          loading: () => const _EventsSkeleton(),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            child: VendorInlineError(
              message: e is ZukaRpcException
                  ? e.userMessage
                  : 'Something went wrong — try again.',
              onRetry: () => ref.invalidate(myVendorEventsProvider),
            ),
          ),
          data: (events) =>
              events.isEmpty ? const _EmptyEvents() : _EventsList(events: events),
        ),
      ),
    );
  }
}

/// The bucketed sections, in the spec's display order: Upcoming · Live · Past.
/// Within each section the RPC's own ordering is preserved (soonest-first for
/// upcoming/live, most-recent-first for past). Empty sections are omitted.
class _EventsList extends StatelessWidget {
  const _EventsList({required this.events});

  final List<VendorEvent> events;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final upcoming = <VendorEvent>[];
    final live = <VendorEvent>[];
    final past = <VendorEvent>[];
    for (final e in events) {
      switch (e.bucket(now)) {
        case VendorEventBucket.upcoming:
          upcoming.add(e);
        case VendorEventBucket.live:
          live.add(e);
        case VendorEventBucket.past:
          past.add(e);
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, ZukaSpacing.sm, ZukaSpacing.md, ZukaSpacing.xxl,
      ),
      children: [
        ..._section('Upcoming', upcoming),
        ..._section('Live', live),
        ..._section('Past', past),
      ],
    );
  }

  List<Widget> _section(String label, List<VendorEvent> items) {
    if (items.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(
          top: ZukaSpacing.md, bottom: ZukaSpacing.sm,
        ),
        child: Text(
          label,
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
      ),
      for (final e in items) ...[
        _EventRow(event: e),
        const SizedBox(height: ZukaSpacing.sm),
      ],
    ];
  }
}

/// One tappable event card → opens that event's hub. Shows the title, the start
/// time, and — only for a stall that is LIVE right now — the coral "Live now" cue
/// (Vol 25 Ch4: coral means currently live, nothing else).
class _EventRow extends StatelessWidget {
  const _EventRow({required this.event});

  final VendorEvent event;

  @override
  Widget build(BuildContext context) {
    // Ink (not Container) paints the card's fill/border: an InkWell's splash is
    // hosted by the nearest ancestor Material and painted BELOW normal descendant
    // content, so an opaque Container on top of it swallows the ripple. Ink
    // registers its decoration as an ink feature on that same Material, in the
    // same paint pass as the splash, so the ripple stays visible.
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => context.push(
        '/vendor/g/${event.gatheringId}',
        extra: event.title,
      ),
      child: Ink(
        padding: const EdgeInsets.all(ZukaSpacing.md),
        decoration: BoxDecoration(
          color: ZukaColors.ink1,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ZukaColors.ink2),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.title,
                    style: ZukaTypography.bodyStrong
                        .copyWith(color: ZukaColors.ink5),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: ZukaSpacing.xs),
                  Row(
                    children: [
                      if (event.isStallLive) ...[
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: ZukaColors.liveCoral,
                          ),
                        ),
                        const SizedBox(width: ZukaSpacing.xs),
                        Text(
                          'Live now',
                          style: ZukaTypography.caption
                              .copyWith(color: ZukaColors.liveCoral),
                        ),
                        const SizedBox(width: ZukaSpacing.sm),
                      ],
                      Text(
                        _fmtDate(event.startsAt),
                        style: ZukaTypography.caption
                            .copyWith(color: ZukaColors.ink4),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: ZukaColors.ink3),
          ],
        ),
      ),
    );
  }
}

/// The honest empty state — a non-vendor or a vendor registered for nothing yet.
/// Never an error; the RPC simply returned no rows.
class _EmptyEvents extends StatelessWidget {
  const _EmptyEvents();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(ZukaSpacing.md),
      child: VendorStatusNote(
        icon: Icons.storefront_outlined,
        text:
            "You're not registered as a vendor for any gatherings yet. Once you "
            'register, your events show up here.',
      ),
    );
  }
}

class _EventsSkeleton extends StatelessWidget {
  const _EventsSkeleton();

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
          bar(120, 20),
          bar(double.infinity, 72),
          bar(double.infinity, 72),
        ],
      ),
    );
  }
}

/// Local date formatter — same "Jul 8, 8:00pm" shape as the organiser's
/// "Your gatherings" list, so the two event lists read identically.
String _fmtDate(DateTime dt) {
  final l = dt.toLocal();
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  final m = l.minute.toString().padLeft(2, '0');
  final ap = l.hour < 12 ? 'am' : 'pm';
  return '${months[l.month - 1]} ${l.day}, $h:$m$ap';
}
