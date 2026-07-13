import 'package:go_router/go_router.dart';

import '../features/discovery/city_pulse_screen.dart';
import '../features/organiser/go_live_screen.dart';
import '../features/tickets/ticket_detail_screen.dart';
import '../features/tickets/tickets_screen.dart';
import 'app_shell.dart';

/// The app's route table (ADR-028 §2 — go_router, declarative + deep-link
/// ready). §9 "Two Doors": a [StatefulShellRoute.indexedStack] with exactly two
/// branches — Pulse (`/`, §1) and Tickets (`/tickets`, §8) — under one bottom
/// tab bar ([AppShell]). `/host` stays a TOP-LEVEL route, outside the person
/// shell: it is a *mode*, not a tab (§9.5 — "joins the shell chrome-less").
///
/// RESERVED routes (§9.5 — `/inbox`, `/gift/:token`, `/g/:id/vendors`, `/scan`,
/// and Gathering Detail `/g/:id`) are deliberately NOT registered: a registered
/// dead route is dormant surface. They hang off this same router later with no
/// shell rework — that is the whole point of the Two-Doors structure.
///
/// [initialLocation] is injectable for the §9.6 back-stack tests (cold deep
/// link seeding); production always starts at `/`.
GoRouter buildRouter({String initialLocation = '/'}) {
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      // The person shell — two branches, both retained by indexedStack.
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          // Branch 0 — Pulse (the zero-login home feed, unchanged from F001).
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                name: 'city-pulse',
                builder: (context, state) => const CityPulseScreen(),
              ),
            ],
          ),
          // Branch 1 — Tickets. The list root plus the state-driven single
          // ticket. `/tickets/:ticketId` is registered now (honest placeholder
          // only) so `zuka://payment-return` and the §7/§8 renders land later
          // WITHOUT a router change (§9.5).
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/tickets',
                name: 'tickets',
                builder: (context, state) => const TicketsScreen(),
                routes: [
                  GoRoute(
                    path: ':ticketId',
                    name: 'ticket-detail',
                    builder: (context, state) => TicketDetailScreen(
                      ticketId: state.pathParameters['ticketId']!,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
      // §5 organiser Go-Live flow (sacred proof #1). Top-level / chrome-less —
      // a mode, not a tab. Deep link `zuka://host` lands here unaffected by the
      // shell. Auth is gated inside HostScreen.
      GoRoute(
        path: '/host',
        name: 'host',
        builder: (context, state) => const HostScreen(),
      ),
    ],
  );
}
