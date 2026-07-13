import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/theme/zuka_colors.dart';
import '../core/theme/zuka_spacing.dart';
import '../core/theme/zuka_typography.dart';

/// §9 — the "Two Doors" app shell. A [StatefulShellRoute.indexedStack] host: it
/// renders the active branch ([navigationShell]) above one bottom tab bar with
/// exactly two branches — **Pulse** (`/`, §1) and **Tickets** (`/tickets`, §8).
/// `indexedStack` retains both, so returning to Pulse costs no re-fetch (§9.2 —
/// on 3G data is the scarce resource). Shell chrome is text + two glyphs: no
/// imagery, no measurable cost on a 2GB device (§9.7).
///
/// FDES-02 founder ruling: Option B "Two Doors". No third tab without a founder
/// ruling + deviation note (§9.9) — the RESERVED surfaces (§9.5) hang off routes
/// precisely so this bar never has to change.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    // §9.6 BACK-STACK RULES. The branch navigators pop their own nested routes
    // first (e.g. /tickets/:id → /tickets); this [PopScope] only fires once the
    // active branch is at its root. From any non-Pulse root, Back switches to
    // Pulse ("seeds Pulse beneath — Back always → Pulse, never app-exit"); only
    // on Pulse itself does Back leave the app.
    return PopScope(
      canPop: navigationShell.currentIndex == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        navigationShell.goBranch(0);
      },
      child: Scaffold(
        backgroundColor: ZukaColors.midnight,
        body: navigationShell,
        bottomNavigationBar: _TabBar(navigationShell: navigationShell),
      ),
    );
  }
}

/// The only two tabs (§9.2). Selection renders in **neutral ink** (`ink5`
/// selected / `ink3` dim) — information colours (gold/coral/forest) are NEVER
/// tab decoration (§9.2, Vol 25 Ch 4). Custom (not a Material NavigationBar) so
/// the colour law is explicit and assertable, and so the theme's gold accent
/// cannot leak in as an indicator.
class _TabBar extends StatelessWidget {
  const _TabBar({required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context) {
    final selected = navigationShell.currentIndex;
    return Container(
      decoration: const BoxDecoration(
        color: ZukaColors.ink0,
        border: Border(top: BorderSide(color: ZukaColors.ink2)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            _TabItem(
              icon: Icons.explore_outlined,
              label: 'Pulse',
              isSelected: selected == 0,
              // Switching tabs goes to the branch's current location,
              // preserving its state (indexedStack). initialLocation is TRUE
              // exactly on a re-tap of the already-active tab — the
              // conventional pop-to-root escape hatch (re-tap Tickets from
              // /tickets/:id → the list). A deliberate behaviour choice
              // (§9 is silent on re-tap): ruled in RF005-F1 remediation and
              // pinned by the re-tap test in app_shell_test.dart.
              onTap: () => navigationShell.goBranch(0,
                  initialLocation: selected == 0),
            ),
            // BADGE SEAM (§9.3 "Tickets-tab badge law"): this tab stays
            // permanent but QUIET — no dot, no count — this whole session. When
            // `my_tickets()` lands (S029) the badge binds HERE: a GOLD dot while
            // a PENDING payment exists, CORAL only while a held ticket's
            // gathering is live NOW (the only legal coral in chrome). Never a
            // count, never an engagement lure (Vol 16). Not wired yet.
            _TabItem(
              icon: Icons.confirmation_number_outlined,
              label: 'Tickets',
              isSelected: selected == 1,
              onTap: () => navigationShell.goBranch(1,
                  initialLocation: selected == 1),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.icon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // The ONLY colour law in this file: selected == ink5, dim == ink3.
    final color = isSelected ? ZukaColors.ink5 : ZukaColors.ink3;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                label,
                style: ZukaTypography.caption.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
