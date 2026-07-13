import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';

/// §9.5 — `/tickets/:ticketId`, registered NOW so that the later
/// `zuka://payment-return?tx_ref=…` deep link (§7 PendingMeter) and the §8
/// state-driven ticket view (PENDING → PendingMeter · ISSUED → QRCard) land
/// WITHOUT a router change. This session renders an honest placeholder ONLY —
/// the PendingMeter / QRCard renders are the §7/§8 builds (blocked on S028/S029/
/// ADR-030). We must not scaffold anything a ticket/QR surface would carry
/// (reveal-discipline, CONCEPT_Smart_Bucket_Reconciliation §8): no token, no QR,
/// no state machine here — just the truth that this screen is not built yet.
class TicketDetailScreen extends StatelessWidget {
  const TicketDetailScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        // Back within the Tickets branch → /tickets. If this route was the
        // cold deep-link target, the shell's back-stack rules (§9.6) still
        // land Pulse beneath — never an app-exit.
        leading: context.canPop()
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.pop(),
              )
            : null,
      ),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(ZukaSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.pending_outlined,
                  size: 40,
                  color: ZukaColors.ink3,
                ),
                const SizedBox(height: ZukaSpacing.md),
                Text(
                  'This ticket screen arrives with ticketing.',
                  textAlign: TextAlign.center,
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                ),
                const SizedBox(height: ZukaSpacing.sm),
                // ticket_ref shown in SpaceMono (§8 idiom) so the route wiring is
                // visibly reaching the right ticket — the only "state" here.
                Text(
                  ticketId,
                  textAlign: TextAlign.center,
                  style: ZukaTypography.data.copyWith(color: ZukaColors.ink3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
