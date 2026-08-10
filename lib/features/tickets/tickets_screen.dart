import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/motion.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../discovery/widgets/feed_time.dart' show gatheringWhenLabel;
import 'my_tickets_providers.dart';
import 'my_tickets_repository.dart';
import 'ticket_status_pill.dart';

/// §8 / §9.4 — the Tickets branch root (`/tickets`, branch 1 of the Two-Doors
/// shell). Renders the caller's held tickets from `my_tickets()` (S029). Viewing
/// is never walled (Proof 2 — the wall stays at the write moment): a signed-out
/// Person sees the SAME direction-giving empty state as a signed-in Person with
/// no tickets, never a sign-in gate here.
class TicketsScreen extends ConsumerWidget {
  const TicketsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myTicketsListProvider);
    void retry() => ref.invalidate(myTicketsListProvider);

    // A-03 (living doc §10, ratified 2026-07-18): "error keeps showing the last
    // list ('your saved tickets are safe') — the list never blanks over a fetch
    // failure."
    //
    // A refresh driven by `ref.invalidate` RETAINS the previous value through
    // Riverpod's `copyWithPrevious`, so a FAILED refresh arrives as
    // `hasValue && hasError`. `when()` defaults to `skipError: false` and hands
    // that state to the error branch, tearing the held rows down and replacing
    // them with a full-screen wifi-off state — at a venue door on 3G that reads
    // as "my tickets are gone" while the rows are still sitting in the provider.
    // Branch on the retained value instead: the same `valueOrNull` posture the
    // City Pulse feed and the vendor Orders/Menu tabs already hold.
    final tickets = async.valueOrNull;
    final failed = async.hasError;

    final Widget body;
    if (tickets != null && tickets.isNotEmpty) {
      body = Column(
        children: [
          // Universal scaffold law (§S1): the ribbon slot sits at content top.
          // Animated like the City Pulse offline ribbon — connectivity flaps on
          // 3G, and a hard cut would jolt the rows by the ribbon's full height
          // on every flap; reduce-motion collapses it via `ZukaMotion.d`. The
          // rows themselves are neither rebuilt nor re-ordered.
          AnimatedSize(
            duration: ZukaMotion.d(ZukaMotion.quick),
            curve: ZukaMotion.enter,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: ZukaMotion.d(ZukaMotion.quick),
              switchInCurve: ZukaMotion.enter,
              switchOutCurve: ZukaMotion.exit,
              child: failed
                  ? _RefreshFailedRibbon(
                      key: const ValueKey('refresh-failed-ribbon'),
                      onRetry: retry,
                    )
                  : const SizedBox.shrink(key: ValueKey('no-refresh-ribbon')),
            ),
          ),
          Expanded(
            child: _TicketsList(
              tickets: tickets,
              onRefresh: () async {
                ref.invalidate(myTicketsListProvider);
                try {
                  await ref.read(myTicketsListProvider.future);
                } on Object {
                  // The ribbon above renders the failure from the provider's
                  // own state; the pull-to-refresh spinner just ends. Letting
                  // this escape would surface an unhandled zone error instead.
                  // No auto-retry (ADR-021) — the vendor queue's posture.
                }
              },
            ),
          ),
        ],
      );
    } else if (failed) {
      // A COLD failure (first load, nothing retained) — and a failed refresh
      // over an EMPTY retained list, where there is no list to keep and the
      // honest render is the error, never "No tickets yet" on the strength of a
      // refresh that never landed.
      body = _TicketsError(onRetry: retry);
    } else if (tickets == null) {
      body = const _TicketsSkeleton();
    } else {
      body = const _TicketsEmpty();
    }

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      body: SafeArea(child: body),
    );
  }
}

/// The A-03 refresh-failure ribbon: shown OVER a retained list when a refresh
/// fails, in place of the full-screen [_TicketsError]. Quiet by design — the
/// held tickets are the message, this is a footnote — and it carries the same
/// Retry the full-screen state offers.
class _RefreshFailedRibbon extends StatelessWidget {
  const _RefreshFailedRibbon({super.key, required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: ZukaColors.ink1,
      padding: const EdgeInsets.only(
        left: ZukaSpacing.md,
        top: ZukaSpacing.xs,
        bottom: ZukaSpacing.xs,
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_off_rounded, size: 14, color: ZukaColors.ink4),
          const SizedBox(width: ZukaSpacing.sm),
          Expanded(
            child: Text(
              "Couldn't refresh — your saved tickets are safe.",
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: ZukaColors.emberGold,
              padding: const EdgeInsets.symmetric(
                horizontal: ZukaSpacing.md,
                vertical: ZukaSpacing.sm,
              ),
              minimumSize: Size.zero,
            ),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

/// The §9.4 empty state — verbatim copy, direction not mood (Vol 16: no count, no
/// lure). Shown for anon AND authenticated-with-no-tickets alike.
class _TicketsEmpty extends StatelessWidget {
  const _TicketsEmpty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.confirmation_number_outlined,
              size: 40,
              color: ZukaColors.ink3,
            ),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              'No tickets yet — find something for tonight.',
              textAlign: TextAlign.center,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.lg),
            // [Back to Pulse] — switches the shell to branch 0. `context.go`
            // activates that branch and preserves this one's state (indexedStack).
            OutlinedButton(
              onPressed: () => context.go('/'),
              child: const Text('Back to Pulse'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Offline / read-failure state — mirrors discovery's offline empty (a read
/// failure is honest, never a fake "no tickets"). A held ticket that failed to
/// load is not the same as no ticket, so the copy invites a retry.
///
/// This is the COLD failure render: first load, nothing retained. A failure
/// with a good list behind it takes [_RefreshFailedRibbon] instead — blanking a
/// list we still hold is the thing A-03 forbids.
class _TicketsError extends StatelessWidget {
  const _TicketsError({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded, size: 40, color: ZukaColors.ink3),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              "Can't load your tickets right now.\nCheck your connection and try again.",
              textAlign: TextAlign.center,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.lg),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

/// A light 3-row placeholder while `my_tickets()` loads. Cheap and static
/// (Africa-first battery discipline — no shimmering the whole surface).
class _TicketsSkeleton extends StatelessWidget {
  const _TicketsSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      children: [
        for (var i = 0; i < 3; i++)
          Container(
            height: 84,
            margin: const EdgeInsets.only(bottom: ZukaSpacing.md),
            decoration: BoxDecoration(
              color: ZukaColors.ink1,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
      ],
    );
  }
}

class _TicketsList extends StatelessWidget {
  const _TicketsList({required this.tickets, required this.onRefresh});
  final List<HeldTicket> tickets;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: ZukaColors.emberGold,
      backgroundColor: ZukaColors.ink1,
      child: ListView.builder(
        padding: const EdgeInsets.all(ZukaSpacing.lg),
        itemCount: tickets.length,
        itemBuilder: (context, i) => Padding(
          padding: const EdgeInsets.only(bottom: ZukaSpacing.md),
          child: _TicketCard(ticket: tickets[i]),
        ),
      ),
    );
  }
}

/// One held ticket. Tapping opens the ticket detail route (`/tickets/:id`) —
/// the Smart Bucket credential screen since F037.
class _TicketCard extends StatelessWidget {
  const _TicketCard({required this.ticket});
  final HeldTicket ticket;

  @override
  Widget build(BuildContext context) {
    final whenLabel = gatheringWhenLabel(ticket.startsAt, ticket.endsAt);
    final subtitle = [
      if (ticket.venueName != null && ticket.venueName!.isNotEmpty)
        ticket.venueName!,
      if (whenLabel.isNotEmpty) whenLabel,
    ].join('  ·  ');

    return Material(
      color: ZukaColors.ink1,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/tickets/${ticket.ticketId}'),
        child: Padding(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      ticket.gatheringTitle,
                      style: ZukaTypography.bodyStrong
                          .copyWith(color: ZukaColors.ink5),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: ZukaSpacing.sm),
                  TicketStatusPill(ticket: ticket),
                ],
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: ZukaSpacing.xs),
                Text(
                  subtitle,
                  style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (ticket.ticketRef.isNotEmpty) ...[
                const SizedBox(height: ZukaSpacing.sm),
                Text(
                  ticket.ticketRef,
                  style: ZukaTypography.caption.copyWith(
                    color: ZukaColors.ink3,
                    fontFamily: 'SpaceMono',
                    letterSpacing: 1.0,
                  ),
                ),
              ],
              // Vendor feed entry (F034 · B1) — the ONE way into the attendance-
              // gated booth discovery. Shown ONLY on a CHECKED_IN ticket: the
              // `vendor_feed` RPC returns zero rows to anyone not checked in, so
              // this affordance mirrors that gate rather than leading to an empty
              // screen. Its own tap opens the feed; the card's tap still opens the
              // ticket detail (the button absorbs its gesture).
              if (ticket.kind == HeldTicketStatus.checkedIn) ...[
                const SizedBox(height: ZukaSpacing.sm),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () =>
                        context.push('/g/${ticket.gatheringId}/booths'),
                    style: TextButton.styleFrom(
                      foregroundColor: ZukaColors.emberGold,
                      padding: const EdgeInsets.symmetric(
                        horizontal: ZukaSpacing.sm,
                        vertical: ZukaSpacing.xs,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: const Icon(Icons.storefront_outlined, size: 18),
                    label: const Text('See vendors'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// The status pill moved to `ticket_status_pill.dart` (F037) so the Smart Bucket
// credential screen renders the identical treatment for its PENDING state
// instead of a second, drifting copy of the same colour rules.
