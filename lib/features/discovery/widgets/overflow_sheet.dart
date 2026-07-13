import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../../organiser/organiser_providers.dart';
import '../../organiser/sign_in_screen.dart';
import '../../shelves/shelf_screen.dart';

/// §9.2 — the Pulse ⋯ overflow sheet. Rows: *Saved · Following · Account*
/// (§9.8 copy). It opens for EVERYONE (§9.4 — viewing is never walled); the
/// soft-wall lives at the write moment, inside the shelves/auth surfaces. This
/// placement is the enforcement of §4's "never first-open prominence" law —
/// Saved/Following are reachable, never chrome that competes with the one feed.
///
/// NAV RULING (RF005, ADR-028): the shelf/auth leaves below are reached via
/// imperative `Navigator.push`, NOT go_router. This is a *conscious* accept, not
/// a drift: §9.5 deliberately keeps Saved/Following/Account OFF the route map
/// (⋯-reachable only, never deep-link targets) — registering them as go_router
/// routes would add unlisted surface and contradict the spec. It also matches
/// the existing codebase idiom (F003 `SignInScreen` pushes `SignUpScreen` this
/// same way). ADR-028's declarative-nav intent governs routable/deep-linkable
/// destinations; these transient leaves are intentionally neither.
void showOverflowSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    backgroundColor: ZukaColors.ink1,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => const _OverflowSheet(),
  );
}

class _OverflowSheet extends ConsumerWidget {
  const _OverflowSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Existing auth surface only (§9: "sign-in state / sign-out, nothing new").
    final signedIn = ref.watch(organiserSessionProvider).valueOrNull != null;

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
            onTap: () => _openShelf(context, ShelfKind.saved),
          ),
          _Row(
            icon: Icons.notifications_none_rounded,
            label: 'Following',
            onTap: () => _openShelf(context, ShelfKind.following),
          ),
          _Row(
            icon: signedIn ? Icons.logout_rounded : Icons.person_outline_rounded,
            label: 'Account',
            // The existing auth surface: signed out → §5A Sign-in (reused
            // verbatim); signed in → sign-out (the existing session action).
            // Nothing new is built here.
            trailing: signedIn ? 'Sign out' : 'Sign in',
            onTap: () async {
              Navigator.of(context).pop(); // close the sheet first
              if (signedIn) {
                await ref.read(organiserSessionProvider.notifier).signOut();
              } else {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const SignInScreen(),
                  ),
                );
              }
            },
          ),
          const SizedBox(height: ZukaSpacing.sm),
        ],
      ),
    );
  }

  void _openShelf(BuildContext context, ShelfKind kind) {
    Navigator.of(context).pop(); // close the sheet
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ShelfScreen(kind: kind)),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: ZukaColors.ink4),
      title: Text(
        label,
        style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
      ),
      trailing: trailing == null
          ? null
          : Text(
              trailing!,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
            ),
      onTap: onTap,
    );
  }
}
