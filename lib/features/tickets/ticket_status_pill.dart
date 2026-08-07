import 'package:flutter/material.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'my_tickets_repository.dart';

/// The status label a held ticket wears. Colour-as-Information, honouring the
/// hard token rules: [ZukaColors.liveCoral] means LIVE-now and nothing else (the
/// live dot rides on top when the gathering is live); a PAYMENT_PENDING ticket
/// wears [ZukaColors.warning] (caution, not gold); an ISSUED/CHECKED_IN ticket
/// wears [ZukaColors.success] (confirmation, never coral).
///
/// Lifted out of `tickets_screen.dart` (unchanged) when the Smart Bucket
/// credential screen needed the identical treatment for its PENDING state — one
/// pill, one set of colour rules, so the list and the credential card can never
/// disagree about what a ticket's status looks like.
class TicketStatusPill extends StatelessWidget {
  const TicketStatusPill({super.key, required this.ticket});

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
      // Words, not a glyph (§22.12 R3). A bare `—` announces NOTHING to a screen
      // reader and reads as meaningless punctuation to a sighted Person — on the
      // one pill whose entire job is to admit that the state is unreadable. Say
      // it, and claim nothing beyond it.
      HeldTicketStatus.unknown => ('Status unavailable', ZukaColors.ink3),
    };
    // §22.8 rules this pill `ink3` outline / `ink4` label: `ink3` on `ink1` is
    // ≈3.2:1, under the 4.5:1 floor, and `micro` is the smallest type on the
    // screen. Every other state's label already clears it on its own colour.
    final labelColour =
        ticket.kind == HeldTicketStatus.unknown ? ZukaColors.ink4 : colour;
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
              color: labelColour,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
            ),
          ),
        ],
      ),
    );
  }
}
