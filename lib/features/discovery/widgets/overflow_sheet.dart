import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../../account/account_sheet.dart';

/// §9.2 — the Pulse ⋯ overflow sheet. Rows: *Saved · Following · Account*
/// (§9.8 copy). It opens for EVERYONE (§9.4 — viewing is never walled); the
/// soft-wall lives at the write moment, inside the shelves/auth surfaces. This
/// placement is the enforcement of §4's "never first-open prominence" law —
/// Saved/Following are reachable, never chrome that competes with the one feed.
///
/// NAV RULING (A-11/A-12, founder-approved 2026-07-18 — REVERSING RF005):
/// Saved/Following are now REAL top-level routes (`/shelf/saved`,
/// `/shelf/following`) reached via `context.push`, and Account opens the built
/// [AccountSheet] in BOTH auth states — the sheet itself carries the signed-in
/// identity skin (Sign out + DPPA rights) and the signed-out §5D create/sign-in
/// moment, so this row no longer forks. The earlier stance kept these OFF the
/// route map as ⋯-only leaves; the §4.13 routing asks deliberately reversed it —
/// ShelfScreen already existed unrouted, and a declarative route is the
/// ADR-028-correct home for a Back-to-Pulse surface.
///
/// [context] is the stable opener context (City Pulse's), passed down so the
/// Account row can raise [AccountSheet] AFTER this sheet closes without reaching
/// through a defunct sheet context.
void showOverflowSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: ZukaColors.ink1,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _OverflowSheet(opener: context),
  );
}

class _OverflowSheet extends StatelessWidget {
  const _OverflowSheet({required this.opener});

  /// The opener (City Pulse) context — valid for the app's lifetime, unlike the
  /// sheet's own context which dies the instant we pop it. Used only to raise
  /// the follow-on [AccountSheet] modal after this one closes.
  final BuildContext opener;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: ZukaSpacing.sm),
          // Grabber.
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: ZukaColors.ink2,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: ZukaSpacing.sm),
          _Row(
            icon: Icons.bookmark_border_rounded,
            label: 'Saved',
            onTap: () => _pushRoute(context, '/shelf/saved'),
          ),
          _Row(
            icon: Icons.notifications_none_rounded,
            label: 'Following',
            onTap: () => _pushRoute(context, '/shelf/following'),
          ),
          _Row(
            icon: Icons.person_outline_rounded,
            label: 'Account',
            // One door for both auth states: [AccountSheet] shows the signed-in
            // identity skin or the §5D create/sign-in moment on its own read of
            // the session. Nothing here forks.
            onTap: () {
              Navigator.of(context).pop(); // close the ⋯ sheet first
              showAccountSheet(opener); // raise the identity surface on the opener
            },
          ),
          const SizedBox(height: ZukaSpacing.sm),
        ],
      ),
    );
  }

  /// Close the sheet, then declaratively push a top-level route. The [GoRouter]
  /// is captured BEFORE the pop (it is not a context, so it stays valid) — the
  /// sheet's own context is defunct the moment it pops.
  void _pushRoute(BuildContext context, String location) {
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    router.push(location);
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: ZukaColors.ink4),
      title: Text(
        label,
        style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: ZukaColors.ink3),
      onTap: onTap,
    );
  }
}
