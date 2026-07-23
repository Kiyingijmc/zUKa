import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../discovery/widgets/feed_time.dart' show gatheringWhenLabel;
import 'my_tickets_providers.dart';
import 'my_tickets_repository.dart';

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
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      body: SafeArea(
        child: async.when(
          loading: () => const _TicketsSkeleton(),
          error: (_, _) => _TicketsError(
            onRetry: () => ref.invalidate(myTicketsListProvider),
          ),
          data: (tickets) => tickets.isEmpty
              ? const _TicketsEmpty()
              : _TicketsList(
                  tickets: tickets,
                  onRefresh: () async {
                    ref.invalidate(myTicketsListProvider);
                    await ref.read(myTicketsListProvider.future);
                  },
                ),
        ),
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

/// One held ticket. Tapping opens the ticket detail route (`/tickets/:id`, an
/// honest placeholder today — the rich QR face is a later session).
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
                  _TicketStatusPill(ticket: ticket),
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

/// The status label a held ticket wears. Colour-as-Information, honouring the
/// hard token rules: [ZukaColors.liveCoral] means LIVE-now and nothing else (the
/// live dot rides on top when the gathering is live); a PAYMENT_PENDING ticket
/// wears [ZukaColors.warning] (caution, not gold); an ISSUED/CHECKED_IN ticket
/// wears [ZukaColors.success] (confirmation, never coral).
class _TicketStatusPill extends StatelessWidget {
  const _TicketStatusPill({required this.ticket});
  final HeldTicket ticket;

  @override
  Widget build(BuildContext context) {
    final (label, colour) = switch (ticket.kind) {
      HeldTicketStatus.pending => ('Payment processing', ZukaColors.warning),
      HeldTicketStatus.issued => ('Ticket ready', ZukaColors.success),
      HeldTicketStatus.checkedIn => ('Checked in', ZukaColors.success),
      // S030 REFUND_QUEUED — the buyer paid, the ticket could not be delivered,
      // a human is processing the refund. It MUST read as an owed refund, never
      // a dash: the RPC contract makes this a legal condition, and the copy says
      // *refund* — never credit, balance, or wallet (the wallet is frozen).
      HeldTicketStatus.refundQueued => ('Refund pending', ZukaColors.warning),
      HeldTicketStatus.unknown => ('—', ZukaColors.ink3),
    };
    // The gathering being LIVE right now is a separate fact from the ticket's
    // status; the coral dot marks it (FDES-02), never recolouring the pill. Only
    // a ticket that actually admits wears it — a PAYMENT_PENDING or refund-owed
    // ticket must never imply entry.
    final showLive = ticket.isLive &&
        (ticket.kind == HeldTicketStatus.issued ||
            ticket.kind == HeldTicketStatus.checkedIn);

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
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showLive) ...[
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: ZukaColors.liveCoral,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: ZukaSpacing.xs),
          ],
          Text(
            label,
            style: ZukaTypography.micro.copyWith(
              color: colour,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}
