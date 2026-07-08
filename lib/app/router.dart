import 'package:go_router/go_router.dart';

import '../features/discovery/city_pulse_screen.dart';
import '../features/organiser/go_live_screen.dart';

/// The app's route table (ADR-028 §2 — go_router, declarative + deep-link
/// ready). F001 has exactly one route: City Pulse, the zero-login home feed.
/// Later screens (detail, ticketing, scanner) are added here as additional
/// routes — the shared-card deep link and gift/poster attribution links
/// (CONCEPT_Gift_Ticket_Growth_Loop §5, CONCEPT_Poster_Acquisition_Engine §6)
/// will hang off this same router, which is exactly why go_router was chosen
/// over a hand-rolled Navigator.
GoRouter buildRouter() {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        name: 'city-pulse',
        builder: (context, state) => const CityPulseScreen(),
      ),
      // F002 — the organiser Go-Live flow (sacred proof #1). Gated to an
      // authenticated organiser session inside HostScreen; deep link
      // `zuka://host` lands here too.
      GoRoute(
        path: '/host',
        name: 'host',
        builder: (context, state) => const HostScreen(),
      ),
    ],
  );
}
