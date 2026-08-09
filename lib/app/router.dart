import 'package:go_router/go_router.dart';

import '../features/account/data_rights_screen.dart';
import '../features/discovery/city_pulse_screen.dart';
import '../features/discovery/gathering_detail_screen.dart';
import '../features/inbox/inbox_screen.dart';
import '../features/organiser/go_live_screen.dart';
import '../features/organiser/models.dart';
import '../features/organiser/poster/poster_editor_screen.dart';
import '../features/templates/template_picker_screen.dart';
import '../features/organiser/tier_management_screen.dart';
import '../features/scanner/gate_handoff_screen.dart';
import '../features/scanner/scan_entry_screen.dart';
import '../features/scanner/scanner_links.dart';
import '../features/shelves/shelf_screen.dart';
import '../features/tickets/ticket_detail_screen.dart';
import '../features/tickets/tickets_screen.dart';
import '../features/vendor/attendee/my_vendor_orders_screen.dart';
import '../features/vendor/attendee/vendor_booth_screen.dart';
import '../features/vendor/attendee/vendor_feed_screen.dart';
import '../features/vendor/attendee/vendor_order_composer_screen.dart';
import '../features/vendor/booth_editor_screen.dart';
import '../features/vendor/booths_list_screen.dart';
import '../features/vendor/vendor_console_screen.dart';
import '../features/vendor/vendor_event_hub_screen.dart';
import '../features/vendor/vendor_events_screen.dart';
import 'app_shell.dart';
import 'route_transitions.dart';

/// The app's route table (ADR-028 §2 — go_router, declarative + deep-link
/// ready). §9 "Two Doors": a [StatefulShellRoute.indexedStack] with exactly two
/// branches — Pulse (`/`, §1) and Tickets (`/tickets`, §8) — under one bottom
/// tab bar ([AppShell]). `/host` stays a TOP-LEVEL route, outside the person
/// shell: it is a *mode*, not a tab (§9.5 — "joins the shell chrome-less").
///
/// Gathering Detail `/g/:gatheringId` (F007) is now registered — a genuine new
/// destination reached from a feed tap, zero-login and read-only. It is a
/// TOP-LEVEL, chrome-less route (like `/host`): a focused reading surface, not a
/// tab context, so Back returns to the feed rather than surfacing a tab bar.
///
/// `/g/:id/vendors` (F009) is now registered — the vendor console, a top-level,
/// chrome-less *mode* (like `/host`): an authenticated vendor browses a
/// gathering's open vendor tiers, registers a credential, and toggles its live
/// status. It is NOT a person-shell tab and NOT the attendee vendor feed.
///
/// `/scan` (F027) is now registered — the operator door of the §10 scanner: a
/// top-level, own-stack, chrome-less route OUTSIDE the person shell (any phone,
/// no ZUKA account). It reads the `s` query param (the `scanner_session.id` from
/// the organiser's shared gate link) and takes the operator's PIN. The organiser
/// door is `/host/gate` (the hand-off), a child of the hosting mode.
///
/// `/inbox` (F019) is now registered — the §9.5 notification list, assembled from
/// the A-13 canonical row grammar (LIVING_DOC §13). Top-level / chrome-less (like
/// the shelves): reached from a quiet Pulse app-bar affordance, Back returns to
/// Pulse. It is a route, NOT a third tab — the Two-Doors shell is untouched. The
/// screen is render-only over the `inboxItemsProvider` seam (empty in production);
/// the FCM transport plugs into that seam later with no router change.
///
/// The remaining RESERVED route (§9.5 — `/gift/:token`) stays deliberately NOT
/// registered: a registered dead route is dormant surface. It hangs off this same
/// router later with no shell rework — that is the whole point of the Two-Doors
/// structure.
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
          // ticket. `/tickets/:ticketId` is the Smart Bucket credential screen
          // (F037) — the placeholder it was registered with in §9.5 is gone, and
          // `zuka://payment-return` still lands here without a router change.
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
                    // T1 fade-through (reader entrance), like every other pushed
                    // route — a plain `builder:` here would fall back to the
                    // default Material zoom, off-token and NOT collapsed by
                    // reduce-motion (ZukaMotion.d gates only our own pages).
                    pageBuilder: (context, state) => zukaFadeThroughPage(
                      key: state.pageKey,
                      child: TicketDetailScreen(
                        ticketId: state.pathParameters['ticketId']!,
                      ),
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
      // shell. Auth is gated inside HostScreen, which then forks: an organiser
      // with gatherings lands on "Your gatherings" (A2 recovery), one with none
      // goes straight to Create.
      GoRoute(
        path: '/host',
        name: 'host',
        // T1 modal slide-up — mode entry (tokens doc §5 transition map).
        pageBuilder: (context, state) => zukaModalSlidePage(
          key: state.pageKey,
          child: const HostScreen(),
        ),
        routes: [
          // A2 (F014) — "+ New gathering" from the recovery list: a fresh Create
          // flow, one tap away. A fade-through (moving WITHIN the hosting mode),
          // not another modal-from-bottom.
          GoRoute(
            path: 'create',
            name: 'host-create',
            pageBuilder: (context, state) => zukaFadeThroughPage(
              key: state.pageKey,
              child: const GoLiveScreen(),
            ),
          ),
          // A2 (F014) — a row tap resuming an existing gathering into §5C Ready
          // (recovery). The gathering rides `extra` (an in-app action, never a
          // deep link); a missing extra degrades to a fresh create form.
          GoRoute(
            path: 'resume',
            name: 'host-resume',
            pageBuilder: (context, state) => zukaFadeThroughPage(
              key: state.pageKey,
              child: GoLiveScreen(resume: state.extra as MyGathering?),
            ),
          ),
          // §5E-A (F017) — "Edit tickets" from a "Your gatherings" row: amend an
          // existing tier on a live gathering. Chrome-less mode within hosting; the
          // gathering rides `extra` (an in-app action, never a deep link). A missing
          // extra pops back — nothing to amend without a gathering.
          GoRoute(
            path: 'tiers',
            name: 'host-tiers',
            pageBuilder: (context, state) {
              final g = state.extra as MyGathering?;
              return zukaFadeThroughPage(
                key: state.pageKey,
                child: g == null
                    ? const TierManagementUnavailable()
                    : TierManagementScreen(gathering: g),
              );
            },
          ),
          // A-08 (F024) — the poster "own photo" surface, reached from the live
          // confirmation offer and the "Your gatherings" row. Chrome-less mode
          // within hosting; the args ride `extra` (an in-app action, never a deep
          // link). A missing extra degrades to an honest unavailable screen.
          GoRoute(
            path: 'poster',
            name: 'host-poster',
            pageBuilder: (context, state) {
              final args = state.extra as PosterEditorArgs?;
              return zukaFadeThroughPage(
                key: state.pageKey,
                child: args == null
                    ? const PosterEditorUnavailable()
                    : PosterEditorScreen(args: args),
              );
            },
          ),
          // A-09 / T1 — the "Use a template" door (ADR-037), the alternative to
          // the A-08 "own photo" door above. Reached from the poster editor's
          // empty-add offer. Chrome-less mode within hosting; args ride `extra`
          // (an in-app action, never a deep link). A missing extra degrades to
          // the honest unavailable screen.
          GoRoute(
            path: 'templates',
            name: 'host-templates',
            pageBuilder: (context, state) {
              final args = state.extra as TemplatePickerArgs?;
              return zukaFadeThroughPage(
                key: state.pageKey,
                child: args == null
                    ? const PosterEditorUnavailable()
                    : TemplatePickerScreen(args: args),
              );
            },
          ),
          // §10.2 (F027) — the organiser scanner HAND-OFF, reached from a "Your
          // gatherings" row's [Set up gate]. Chrome-less mode within hosting; the
          // gathering rides `extra` (an in-app action, never a deep link). A
          // missing extra degrades to an honest unavailable screen. This is the
          // ORGANISER door; the OPERATOR door is the top-level `/scan` below.
          GoRoute(
            path: 'gate',
            name: 'host-gate',
            pageBuilder: (context, state) {
              final g = state.extra as MyGathering?;
              return zukaFadeThroughPage(
                key: state.pageKey,
                child: g == null
                    ? const GateHandoffUnavailable()
                    : GateHandoffScreen(gathering: g),
              );
            },
          ),
        ],
      ),
      // §1 Gathering Detail (F007). Top-level / chrome-less — the reader behind
      // every feed tap, addressed by id. `zuka://g/<id>` deep-links land here
      // unaffected by the shell; a cold link's Back falls to Pulse (handled in
      // the screen), never an app-exit.
      GoRoute(
        path: '/g/:gatheringId',
        name: 'gathering-detail',
        // T1 fade-through — the reader entrance behind every feed tap.
        pageBuilder: (context, state) => zukaFadeThroughPage(
          key: state.pageKey,
          child: GatheringDetailScreen(
            gatheringId: state.pathParameters['gatheringId']!,
          ),
        ),
        routes: [
          // §9.5 vendor console (F009). A child of `/g/:id` so `zuka://g/<id>/vendors`
          // deep-links land here; addressed by the same gathering id.
          GoRoute(
            path: 'vendors',
            name: 'vendor-console',
            // T1 modal slide-up — a mode, like /host.
            pageBuilder: (context, state) => zukaModalSlidePage(
              key: state.pageKey,
              child: VendorConsoleScreen(
                gatheringId: state.pathParameters['gatheringId']!,
              ),
            ),
          ),
          // §4 ATTENDEE vendor feed (F034 · B1) — `/g/:id/booths`. A child of
          // `/g/:id`, addressed by the same gathering id. DISTINCT from the F009
          // `vendors` console above: this is the checked-in attendee's read-only
          // booth discovery over the attendance-gated `vendor_feed` RPC, reached
          // from a checked-in ticket (never the zero-login feed). Its `:presenceId`
          // child is one booth's detail, selected from the same cached feed read.
          // A T1 fade-through — a focused reading surface, like the gathering detail.
          GoRoute(
            path: 'booths',
            name: 'vendor-feed',
            pageBuilder: (context, state) => zukaFadeThroughPage(
              key: state.pageKey,
              child: VendorFeedScreen(
                gatheringId: state.pathParameters['gatheringId']!,
              ),
            ),
            routes: [
              GoRoute(
                path: ':presenceId',
                name: 'vendor-booth',
                pageBuilder: (context, state) => zukaFadeThroughPage(
                  key: state.pageKey,
                  child: VendorBoothScreen(
                    gatheringId: state.pathParameters['gatheringId']!,
                    presenceId: state.pathParameters['presenceId']!,
                  ),
                ),
                routes: [
                  // §4.3 the ORDER COMPOSER (F046 · B2) — a child of the booth
                  // it orders from, because a basket only means anything against
                  // one booth's frozen menu snapshot. Offered by the detail
                  // screen only for a LIVE booth; the screen re-checks that
                  // itself so a deep link can't route around the gate.
                  GoRoute(
                    path: 'order',
                    name: 'vendor-order-composer',
                    pageBuilder: (context, state) => zukaFadeThroughPage(
                      key: state.pageKey,
                      child: VendorOrderComposerScreen(
                        gatheringId: state.pathParameters['gatheringId']!,
                        presenceId: state.pathParameters['presenceId']!,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          // §4.4 MY ORDERS (F046 · B2) — a SIBLING of `booths`, not a child of
          // it: an attendee comes back to check on an order long after leaving
          // the booth they ordered from, so it is addressed by the GATHERING.
          // Being a sibling also keeps it off `booths/:presenceId`'s path, where
          // a static `orders` segment would sit ambiguously beside the param.
          GoRoute(
            path: 'orders',
            name: 'vendor-my-orders',
            pageBuilder: (context, state) => zukaFadeThroughPage(
              key: state.pageKey,
              child: MyVendorOrdersScreen(
                gatheringId: state.pathParameters['gatheringId']!,
              ),
            ),
          ),
        ],
      ),
      // §4 personal shelves (A-11/A-12, F020). Top-level / chrome-less — reached
      // from the Pulse ⋯ sheet; a T1 fade-through, and Back returns to Pulse
      // (ShelfScreen's "Back to Pulse" pops this route). ShelfScreen already
      // existed, unrouted. This REVERSES the earlier RF005 "keep Saved/Following
      // off the route map, ⋯-only leaves" stance: the founder-approved A-11/A-12
      // routing ask (LIVING_DOC §4.13, 2026-07-18) makes them real routes — a
      // declarative route is the ADR-028-correct home for a Back-to-Pulse
      // surface. M0 renders the §4.7 empty states (no shelf backend yet).
      GoRoute(
        path: '/shelf/saved',
        name: 'shelf-saved',
        pageBuilder: (context, state) => zukaFadeThroughPage(
          key: state.pageKey,
          child: const ShelfScreen(kind: ShelfKind.saved),
        ),
      ),
      GoRoute(
        path: '/shelf/following',
        name: 'shelf-following',
        pageBuilder: (context, state) => zukaFadeThroughPage(
          key: state.pageKey,
          child: const ShelfScreen(kind: ShelfKind.following),
        ),
      ),
      // §5D DPPA-rights stub (A-12 NAMED SEAM, F020). Reached from the signed-in
      // AccountSheet's "Your data" row. Top-level / chrome-less, T1 fade-through.
      // Interim/counsel-pending copy — states the DPPA 2019 rights + a support
      // channel; the self-serve access/correction/deletion flows are a later
      // build (out of scope this pass, CLAUDE.md §8).
      GoRoute(
        path: '/account/rights',
        name: 'account-rights',
        pageBuilder: (context, state) => zukaFadeThroughPage(
          key: state.pageKey,
          child: const DataRightsScreen(),
        ),
      ),
      // §9.5 inbox (A-13, F019). Top-level / chrome-less — the notification list,
      // reached from a quiet Pulse app-bar affordance; a T1 fade-through, and Back
      // returns to Pulse. A route, NOT a third tab (the two-branch shell is
      // untouched). `zuka://inbox` deep-links land here later unaffected by the
      // shell. Render-only over the `inboxItemsProvider` seam (empty in prod).
      GoRoute(
        path: '/inbox',
        name: 'inbox',
        pageBuilder: (context, state) => zukaFadeThroughPage(
          key: state.pageKey,
          child: const InboxScreen(),
        ),
      ),
      // §C1 vendor hub (F032). Top-level / chrome-less *mode* like `/host`,
      // entered from the signed-in Account sheet. `/vendor` is the vendor's "My
      // events" list (the door F009's deep-link-only console lacked); tapping an
      // event pushes `/vendor/g/:id` — the per-event HUB (Status · Menu · Orders).
      // This does NOT touch the F009 console at `/g/:id/vendors` (kept unchanged,
      // still deep-link addressable); it is a NEW surface beside it.
      GoRoute(
        path: '/vendor',
        name: 'vendor-events',
        // T1 modal slide-up — a mode entry, like /host and /scan.
        pageBuilder: (context, state) => zukaModalSlidePage(
          key: state.pageKey,
          child: const VendorEventsScreen(),
        ),
        routes: [
          // The per-event hub. The gathering id is in the path (so it could later
          // deep-link); the title rides `extra` from the list row for a good app
          // bar without a title fetch (a cold entry degrades to a generic title).
          // A fade-through — moving WITHIN the vendor mode, not a modal-from-bottom.
          GoRoute(
            path: 'g/:gatheringId',
            name: 'vendor-event-hub',
            pageBuilder: (context, state) => zukaFadeThroughPage(
              key: state.pageKey,
              child: VendorEventHubScreen(
                gatheringId: state.pathParameters['gatheringId']!,
                title: state.extra as String?,
              ),
            ),
          ),
        ],
      ),
      // §17 Vendor Booths Manager (F035 · sub-project A1). Top-level / chrome-less
      // *mode* like `/host`, entered from the signed-in Account sheet ("Your vendor
      // booths"). Registered ALONGSIDE `/vendor` (the F032 "My vendor events" list),
      // NOT as a child of it — go_router matches the more specific `/vendor/booths`
      // to this route, so the booths manager is its own Navigator stack and never
      // stacks on top of "My events". This is the durable booth manager (§17), a
      // DIFFERENT surface from the per-event `/vendor/g/:id` hub and the F009
      // `/g/:id/vendors` console. The editor rides a `BoothEditorArgs` on `extra`
      // (an in-app action, never a deep link); a cold entry with no args degrades
      // to a "reopen from your booths" note (deep-link-cold prefill is design-ahead).
      GoRoute(
        path: '/vendor/booths',
        name: 'vendor-booths',
        // T1 modal slide-up — a mode entry, like /host and /vendor.
        pageBuilder: (context, state) => zukaModalSlidePage(
          key: state.pageKey,
          child: const BoothsListScreen(),
        ),
        routes: [
          // + New booth (or Duplicate) — a fresh editor within the booths mode.
          GoRoute(
            path: 'new',
            name: 'vendor-booth-new',
            pageBuilder: (context, state) => zukaFadeThroughPage(
              key: state.pageKey,
              child: BoothEditorScreen(args: state.extra as BoothEditorArgs?),
            ),
          ),
          // Edit an existing booth — pre-filled from the `BoothEditorArgs` extra.
          GoRoute(
            path: ':id/edit',
            name: 'vendor-booth-edit',
            pageBuilder: (context, state) => zukaFadeThroughPage(
              key: state.pageKey,
              child: BoothEditorScreen(args: state.extra as BoothEditorArgs?),
            ),
          ),
        ],
      ),
      // §10 operator door (F027). Top-level / chrome-less, its OWN stack outside
      // the person shell — any phone, no ZUKA account. `zuka://scan?s=<sessionId>`
      // (the organiser's shared gate link) lands here; the operator types only the
      // PIN. A cold entry with no `s` shows the "open the gate link" state.
      GoRoute(
        path: '/scan',
        name: 'scan',
        // T1 modal slide-up — a mode entry, like /host.
        pageBuilder: (context, state) => zukaModalSlidePage(
          key: state.pageKey,
          child: ScanEntryScreen(
            sessionId: state.uri.queryParameters[kGateSessionParam],
          ),
        ),
      ),
    ],
  );
}
