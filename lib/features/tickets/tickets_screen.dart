import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';

/// §8 / §9.4 — the Tickets branch root (`/tickets`, branch 1 of the Two-Doors
/// shell). At M0 there is no attendee issuance path yet (that arrives with S028
/// purchase + S029 `my_tickets`), so the ONLY honest thing to render — for anon
/// AND authenticated alike (§9.4: "the SAME empty state today") — is a
/// direction-giving empty that points back at discovery. The real §8 list build
/// lands here once `my_tickets()` exists; nothing here walls viewing (Proof 2 —
/// the wall stays at the write moment, §3/§7 AccountSheet).
class TicketsScreen extends StatelessWidget {
  const TicketsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      body: SafeArea(
        child: Center(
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
                // §9.4 copy — verbatim. Direction, not mood (Vol 16: no count,
                // no lure).
                Text(
                  'No tickets yet — find something for tonight.',
                  textAlign: TextAlign.center,
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
                ),
                const SizedBox(height: ZukaSpacing.lg),
                // [Back to Pulse] — switches the shell to branch 0. `context.go`
                // to the Pulse location activates that branch and preserves this
                // one's state (indexedStack); it is NOT a fresh push.
                OutlinedButton(
                  onPressed: () => context.go('/'),
                  child: const Text('Back to Pulse'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
