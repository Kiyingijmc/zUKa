import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import '../organiser/organiser_providers.dart';
import 'my_tickets_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause — build_runner is
// unusable in this WSL2 env, same as the other feature providers).

final myTicketsRepositoryProvider = Provider<MyTicketsRepository>(
  (ref) => MyTicketsRepository(ref.watch(rpcClientProvider)),
);

/// The Tickets tab list (§8). The one read the tab renders.
///
/// **Signed-out → an empty list** (the §9.4 empty state, the SAME for anon and
/// authenticated): viewing is never walled — the wall stays at the write moment
/// (Proof 2). We therefore never even call the `authenticated`-only `my_tickets()`
/// for an anon caller, so an anon has no tickets rather than a red error.
///
/// **Signed-in → the caller's held tickets.** Watching [organiserSessionProvider]
/// makes this reactive: when a Person signs in mid-session (e.g. through the
/// claim AccountSheet), the session flips and this recomputes, so a freshly
/// claimed ticket appears without a manual refresh.
///
/// `ref.invalidate(myTicketsListProvider)` drives pull-to-refresh, and the claim
/// path invalidates it so a freshly claimed ticket appears (see
/// `ticket_claim_providers.dart`) — the shell's `indexedStack` keeps this screen
/// mounted, so `autoDispose` alone would NOT refresh it on a tab revisit.
final myTicketsListProvider = FutureProvider.autoDispose<List<HeldTicket>>(
  (ref) async {
    final personId = await ref.watch(organiserSessionProvider.future);
    if (personId != null) {
      return ref.watch(myTicketsRepositoryProvider).list();
    }

    // personId == null covers two very different worlds, and collapsing them is
    // what produced the bug this tab exists to kill:
    //
    //  - genuinely signed out → the §9.4 empty state, and we must NEVER call the
    //    `authenticated`-only RPC (the anon gate — viewing is never walled).
    //  - an auth session EXISTS but the Person did not resolve. That degrades to
    //    null by design (RF002-F1: a timeout/offline/RLS failure must not hang
    //    the host gate's loader), so a slow 3G cold start would otherwise render
    //    "No tickets yet" to a Person who IS holding a ticket — the identical
    //    false-claim misreading, entering through the session door instead of
    //    the RPC door. Surface it instead, so the tab offers Retry.
    if (ref.watch(authRepositoryProvider).hasAuthSession) {
      throw const ZukaRpcException(
        userMessage:
            "We couldn't confirm your account just now.\nCheck your connection and try again.",
        isNetwork: true,
      );
    }
    return const <HeldTicket>[];
  },
);
