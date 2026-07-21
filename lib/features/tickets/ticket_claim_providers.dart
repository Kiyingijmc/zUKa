import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'my_tickets_providers.dart';
import 'ticket_claim_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// discovery_providers.dart / organiser_providers.dart — build_runner is unusable
// in this WSL2 env). Ordinary providers.

final ticketClaimRepositoryProvider = Provider<TicketClaimRepository>(
  (ref) => TicketClaimRepository(ref.watch(rpcClientProvider)),
);

/// Where a single gathering's free-claim sits right now. `idle` before any tap;
/// `claiming` while the one in-flight `claim_free_ticket` runs; `claimed` on
/// success OR on the idempotent `ZK409` (a returning person already holds a
/// ticket — a SUCCESS-shaped state, never a red error); `error` for a mapped
/// failure the person can act on.
enum ClaimPhase { idle, claiming, claimed, error }

/// The immutable free-claim state for ONE gathering's Detail screen (F008).
/// Drives tier selection reflection, the primary CTA, and the confirmation /
/// error surfaces. Money-free — a free claim charges nothing.
@immutable
class ClaimState {
  const ClaimState({
    this.selectedTierId,
    this.phase = ClaimPhase.idle,
    this.ticketRef,
    this.alreadyHeld = false,
    this.error,
    this.errorIsNetwork = false,
  });

  /// The tier the person has tapped to select (multi-tier). Null when nothing is
  /// explicitly selected yet — a single-tier gathering is preselected in the
  /// widget layer (derived, never mutated in build), so this staying null does
  /// not mean "unactionable" for a one-tier gathering.
  final String? selectedTierId;

  final ClaimPhase phase;

  /// The issued ticket's human code (SpaceMono on the confirmation moment). Set
  /// only on a fresh claim; null when [alreadyHeld] (ZK409 carries no ref).
  final String? ticketRef;

  /// True when this "claimed" state came from `ZK409` — the person already holds
  /// a free ticket for this gathering. The confirmation says so and offers a path
  /// to it, never a scary error (§7.2b).
  final bool alreadyHeld;

  /// User-safe copy for [ClaimPhase.error]; null otherwise.
  final String? error;

  /// True when the error never reached the backend (offline/timeout) — the claim
  /// MAY or may not have landed, so the copy is "check your tickets", the person
  /// re-taps by hand (ADR-021: no blanket auto-retry). `claim_free_ticket` is
  /// idempotent, so a hand re-tap is safe (a landed claim returns ZK409 → soft
  /// success), but the client never spins that retry itself.
  final bool errorIsNetwork;

  ClaimState copyWith({
    String? selectedTierId,
    ClaimPhase? phase,
    String? ticketRef,
    bool? alreadyHeld,
    String? error,
    bool? errorIsNetwork,
    bool clearError = false,
  }) =>
      ClaimState(
        selectedTierId: selectedTierId ?? this.selectedTierId,
        phase: phase ?? this.phase,
        ticketRef: ticketRef ?? this.ticketRef,
        alreadyHeld: alreadyHeld ?? this.alreadyHeld,
        error: clearError ? null : (error ?? this.error),
        errorIsNetwork: clearError ? false : (errorIsNetwork ?? this.errorIsNetwork),
      );
}

/// One gathering's free-claim controller, keyed by gathering id (`autoDispose` so
/// leaving Detail frees it; `.family` so each gathering is isolated). Holds tier
/// selection and the commit-once claim.
///
/// **Commit-once (the load-bearing invariant, F006 precedent):** the armed claim
/// fires `claim_free_ticket` **exactly once** — a claim that is in flight or has
/// already succeeded is NEVER resubmitted (the guard at the top of [claim]). A
/// double-tap or a rebuild cannot spawn a second call. This holds independently
/// of the server's own `ZK409` idempotency; the two are belt and braces.
final ticketClaimControllerProvider = NotifierProvider.autoDispose
    .family<TicketClaimController, ClaimState, String>(TicketClaimController.new);

class TicketClaimController
    extends AutoDisposeFamilyNotifier<ClaimState, String> {
  @override
  ClaimState build(String gatheringId) => const ClaimState();

  String get _gatheringId => arg;

  /// Select a tier (multi-tier tap). Ignored once a claim is in flight or done —
  /// selection cannot change under a committed action.
  void selectTier(String tierId) {
    if (state.phase == ClaimPhase.claiming || state.phase == ClaimPhase.claimed) {
      return;
    }
    state = state.copyWith(selectedTierId: tierId, phase: ClaimPhase.idle, clearError: true);
  }

  /// The commit-once free claim. Fires `claim_free_ticket(gathering, tier)`
  /// exactly once for a not-yet-committed, not-in-flight state. On success →
  /// [ClaimPhase.claimed] with the `ticket_ref`. On `ZK409` → [ClaimPhase.claimed]
  /// with [ClaimState.alreadyHeld] (soft success, no ref). On any other mapped
  /// failure → [ClaimPhase.error] with honest copy; the person can re-tap
  /// (human-gated, never an auto-retry — ADR-021).
  Future<void> claim({required String tierId}) async {
    // Commit-once: an in-flight or already-succeeded claim is NEVER resubmitted.
    // This one guard is what the whole no-double-claim concern rests on.
    if (state.phase == ClaimPhase.claiming || state.phase == ClaimPhase.claimed) {
      return;
    }

    state = state.copyWith(
      selectedTierId: tierId,
      phase: ClaimPhase.claiming,
      clearError: true,
    );

    try {
      final ticket = await ref
          .read(ticketClaimRepositoryProvider)
          .claimFreeTicket(gatheringId: _gatheringId, tierId: tierId);
      state = state.copyWith(
        phase: ClaimPhase.claimed,
        ticketRef: ticket.ticketRef,
        alreadyHeld: false,
      );
      // The Tickets tab must show what was just claimed. The shell's
      // `indexedStack` keeps TicketsScreen mounted for the app's lifetime, so
      // the list provider's `autoDispose` never fires on a tab revisit and the
      // list would stay stale — the same "I claimed it but Tickets is empty"
      // misreading, one door over. Invalidate so the next read is fresh.
      _refreshMyTickets();
    } on ZukaRpcException catch (e) {
      if (e.rawCode == 'ZK409') {
        // Already claimed — a SUCCESS-shaped state (§7.2b). Land them on/through
        // to their ticket, never a red banner. No ref (the server returns none).
        state = state.copyWith(phase: ClaimPhase.claimed, alreadyHeld: true);
        // They already hold one — the tab must show it (this is exactly the
        // returning-person path that most needs a truthful list).
        _refreshMyTickets();
        return;
      }
      // Network-ambiguous: the claim MAY have landed. Honest copy, no auto-retry
      // — the person re-taps by hand or checks Tickets (both safe: idempotent).
      final message = e.isNetwork
          ? "We couldn't confirm your ticket went through — check Tickets, or try again."
          : e.userMessage;
      state = state.copyWith(
        phase: ClaimPhase.error,
        error: message,
        errorIsNetwork: e.isNetwork,
      );
      if (e.isNetwork) {
        // We just told them to "check Tickets" for a claim that may well have
        // landed — so that list must not be a stale cache when they look.
        _refreshMyTickets();
      }
    }
  }

  /// Drop the Tickets-tab list cache so its next read reflects a claim that just
  /// landed. Safe to call for a claim that may NOT have landed: this only
  /// invalidates, it never asserts a ticket exists — the RPC remains the truth.
  void _refreshMyTickets() => ref.invalidate(myTicketsListProvider);
}
