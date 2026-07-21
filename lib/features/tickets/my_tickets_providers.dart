import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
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
/// `autoDispose` so leaving the tab frees it; `ref.invalidate(myTicketsListProvider)`
/// drives pull-to-refresh.
final myTicketsListProvider = FutureProvider.autoDispose<List<HeldTicket>>(
  (ref) async {
    final personId = await ref.watch(organiserSessionProvider.future);
    if (personId == null) return const <HeldTicket>[];
    return ref.watch(myTicketsRepositoryProvider).list();
  },
);
