import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/feature_flags.dart';
import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import '../organiser/models.dart' show mintClientKey;
import 'paid_purchase_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// ticket_claim_providers.dart / organiser_providers.dart — build_runner is
// unusable in this WSL2 env). Ordinary providers.

final paidPurchaseRepositoryProvider = Provider<PaidPurchaseRepository>(
  (ref) => PaidPurchaseRepository(
    ref.watch(rpcClientProvider),
    ref.watch(supabaseClientProvider),
  ),
);

/// The counsel gate, surfaced through the provider graph (ADR-028 §1 — the UI
/// reads the explicit provider, not the global const, and a test overrides it to
/// exercise both branches). Production value is [FeatureFlags.paidTicketingEnabled]
/// = `false`; flipping it is a source edit gated on ADR-026 + counsel, never a
/// runtime toggle.
final paidTicketingEnabledProvider =
    Provider<bool>((_) => FeatureFlags.paidTicketingEnabled);

/// Where a single gathering's paid purchase sits. Mirrors [ClaimPhase] but models
/// the paid-only shapes the free path never has: a browser HANDOFF, a
/// server-discovered ACTIVE (the client cannot know payment landed on its own), a
/// bounded-poll PROCESSING rest state (notify, don't spin), a RESUME of an
/// existing PENDING, a CALM fail-closed UNAVAILABLE, and the offline
/// NETWORK-AMBIGUOUS branch.
enum PurchasePhase {
  /// Nothing started — the armed "Get ticket — UGX …" CTA.
  idle,

  /// `initiate_ticket_purchase` and/or the checkout-link invoke is in flight.
  initiating,

  /// Browser launched, ticket PAYMENT_PENDING, awaiting server truth. The UI says
  /// so honestly — it never claims the payment is confirming.
  handedOff,

  /// Bounded poll gave up while still PENDING → the "we'll notify you" rest state.
  /// NEVER a success claim; ACTIVE still flips it if the webhook lands later.
  processing,

  /// Server-discovered ISSUED/CHECKED_IN — payment landed. The only success state.
  active,

  /// A prior PENDING ticket exists for this gathering (cold return) → offer
  /// "Resume checkout", which re-opens the SAME ticket, never a fresh mint.
  resumeReady,

  /// Fail-closed, CALM (never red): the organiser can't take payments yet — free
  /// entry still works (brainstorm §4). Post-tap only in v1.
  unavailable,

  /// A mapped, actionable failure (sold out, velocity, …) the person can act on.
  failed,

  /// Offline mid-flow: the purchase MAY have landed. Honest "check Tickets" copy,
  /// a same-attempt re-tap reuses the idempotency key, no auto-retry (ADR-021).
  networkAmbiguous,
}

/// Immutable paid-purchase state for ONE gathering's Detail footer (F029).
@immutable
class PurchaseState {
  const PurchaseState({
    this.selectedTierId,
    this.phase = PurchasePhase.idle,
    this.idempotencyKey,
    this.ticketId,
    this.ticketRef,
    this.error,
    this.errorIsNetwork = false,
    this.pollExhausted = false,
  });

  /// The tier tapped (multi-tier). Single-tier is preselected in the widget layer.
  final String? selectedTierId;

  final PurchasePhase phase;

  /// The S074 idempotency key: minted ONCE per attempt when the person taps "Get
  /// ticket", reused verbatim on a same-attempt re-tap so the server converges to
  /// the existing PENDING ticket. Held ONLY in this in-memory state — an
  /// autoDispose rebuild (leave Detail) or an app-kill drops it, and a resumed
  /// purchase keys off the existing `ticketId`, never a stale key.
  final String? idempotencyKey;

  /// The PENDING ticket once known — the handle a resume re-opens.
  final String? ticketId;
  final String? ticketRef;

  /// User-safe copy for [PurchasePhase.failed] / [unavailable] / [networkAmbiguous].
  final String? error;
  final bool errorIsNetwork;

  /// True once the bounded return-poll gave up while still PENDING — the flag the
  /// UI uses to say "processing, we'll notify you" WITHOUT ever implying success.
  final bool pollExhausted;

  PurchaseState copyWith({
    String? selectedTierId,
    PurchasePhase? phase,
    String? idempotencyKey,
    String? ticketId,
    String? ticketRef,
    String? error,
    bool? errorIsNetwork,
    bool? pollExhausted,
    bool clearError = false,
  }) =>
      PurchaseState(
        selectedTierId: selectedTierId ?? this.selectedTierId,
        phase: phase ?? this.phase,
        idempotencyKey: idempotencyKey ?? this.idempotencyKey,
        ticketId: ticketId ?? this.ticketId,
        ticketRef: ticketRef ?? this.ticketRef,
        error: clearError ? null : (error ?? this.error),
        errorIsNetwork: clearError ? false : (errorIsNetwork ?? this.errorIsNetwork),
        pollExhausted: pollExhausted ?? this.pollExhausted,
      );
}

/// One gathering's paid-purchase controller, keyed by gathering id (`autoDispose`
/// so leaving Detail frees it — and drops the idempotency key with it; `.family`
/// so each gathering is isolated).
///
/// **Commit-once (the load-bearing invariant, mirrors the free-claim guard):** an
/// in-flight or committed purchase is NEVER resubmitted — a double-tap or rebuild
/// cannot spawn a second `initiate_ticket_purchase`. This holds INDEPENDENTLY of
/// the S074 server-side idempotency key; the two are belt and braces.
final paidPurchaseControllerProvider = NotifierProvider.autoDispose
    .family<PaidPurchaseController, PurchaseState, String>(
        PaidPurchaseController.new);

class PaidPurchaseController
    extends AutoDisposeFamilyNotifier<PurchaseState, String> {
  @override
  PurchaseState build(String gatheringId) => const PurchaseState();

  String get _gatheringId => arg;

  /// A few tries over a short window, then rest on the notify posture — never
  /// spin forever (brainstorm §3.4). Injectable interval so tests run instantly.
  static const int kMaxPolls = 3;
  static const Duration kPollInterval = Duration(seconds: 2);

  static const String _kProcessingCopy =
      "Payment processing — we'll let you know the moment your ticket's ready.";
  static const String _kNetworkAmbiguousCopy =
      "We couldn't confirm your purchase — check Tickets, or try again.";

  /// Select a tier (multi-tier tap). Ignored once a purchase is in flight/committed.
  void selectTier(String tierId) {
    if (_isCommitted) return;
    state = state.copyWith(
        selectedTierId: tierId, phase: PurchasePhase.idle, clearError: true);
  }

  /// A purchase that is in flight or has reached a live checkout / success must
  /// not be re-initiated. A `failed` / `unavailable` / `networkAmbiguous` state is
  /// deliberately NOT committed — the person can re-tap (human-gated), reusing the
  /// idempotency key.
  bool get _isCommitted =>
      state.phase == PurchasePhase.initiating ||
      state.phase == PurchasePhase.handedOff ||
      state.phase == PurchasePhase.processing ||
      state.phase == PurchasePhase.active;

  /// The commit-once paid purchase. Mints the idempotency key on the first tap of
  /// an attempt and REUSES it on a same-attempt re-tap; calls
  /// `initiate_ticket_purchase(gathering, tier, key)` → the Edge Function →
  /// external browser. On any failure it lands the honest phase and leaves the
  /// key in place so a hand re-tap converges (never an auto-retry, ADR-021).
  Future<void> startPurchase({required String tierId}) async {
    if (_isCommitted) return;

    // Mint once per (attempt, tier); reuse across a same-attempt, SAME-TIER
    // (post-timeout) re-tap so the server converges to the existing PENDING ticket
    // (S074). Fresh-per-tap would double-mint. But the key is scoped to the tier it
    // was minted for: switching tiers between taps must RE-MINT — the S074 server
    // converge matches on (owner_id, idempotency_key) ONLY and ignores p_tier_id, so
    // reusing the key across a tier change would hand the buyer the ORIGINAL tier at
    // the ORIGINAL price (RF029-F1). `selectedTierId` records the held key's tier.
    final key = (state.idempotencyKey != null && state.selectedTierId == tierId)
        ? state.idempotencyKey!
        : mintClientKey();

    state = state.copyWith(
      selectedTierId: tierId,
      phase: PurchasePhase.initiating,
      idempotencyKey: key,
      clearError: true,
    );

    final repo = ref.read(paidPurchaseRepositoryProvider);
    final PurchaseInitiation init;
    try {
      init = await repo.initiatePurchase(
        gatheringId: _gatheringId,
        tierId: tierId,
        idempotencyKey: key,
      );
    } on ZukaRpcException catch (e) {
      _landInitFailure(e);
      return;
    }
    await _handOff(init.ticketId, ticketRef: init.ticketRef);
  }

  /// Resume an EXISTING PENDING ticket (cold return, or a re-open after a
  /// network-ambiguous handoff): re-open checkout for [PurchaseState.ticketId]
  /// WITHOUT a second `initiate_ticket_purchase`. The Edge Function rebuilds the
  /// checkout from the ticket's stored `tx_ref`.
  Future<void> resume() async {
    final ticketId = state.ticketId;
    if (ticketId == null || _isCommitted) return;
    state = state.copyWith(phase: PurchasePhase.initiating, clearError: true);
    await _handOff(ticketId, ticketRef: state.ticketRef);
  }

  /// Fetch the checkout link for [ticketId] and hand the user to the browser.
  /// Shared by [startPurchase] (fresh mint) and [resume] (existing ticket).
  Future<void> _handOff(String ticketId, {String? ticketRef}) async {
    final repo = ref.read(paidPurchaseRepositoryProvider);
    final String link;
    try {
      link = await repo.fetchCheckoutLink(ticketId: ticketId);
    } on ZukaRpcException catch (e) {
      _landCheckoutFailure(e, ticketId: ticketId, ticketRef: ticketRef);
      return;
    }
    final launched = await repo.openCheckout(link);
    if (!launched) {
      state = state.copyWith(
        phase: PurchasePhase.failed,
        ticketId: ticketId,
        ticketRef: ticketRef,
        error: "Couldn't open the payment page — try again.",
      );
      return;
    }
    // Browser open, ticket PENDING. Server truth arrives via [resolveOnReturn].
    state = state.copyWith(
      phase: PurchasePhase.handedOff,
      ticketId: ticketId,
      ticketRef: ticketRef,
    );
  }

  void _landInitFailure(ZukaRpcException e) {
    if (e.isNetwork) {
      // The purchase MAY have landed. Keep the key (copyWith preserves it) so a
      // hand re-tap converges; no auto-retry.
      state = state.copyWith(
        phase: PurchasePhase.networkAmbiguous,
        error: _kNetworkAmbiguousCopy,
        errorIsNetwork: true,
      );
      return;
    }
    state = state.copyWith(
      phase: PurchasePhase.failed,
      error: e.userMessage,
      errorIsNetwork: false,
    );
  }

  void _landCheckoutFailure(
    ZukaRpcException e, {
    required String ticketId,
    String? ticketRef,
  }) {
    if (e.rawCode == kPaymentUnavailableCode) {
      // Fail-closed, CALM (never red). The PENDING ticket exists but the rail
      // produced no checkout — free entry still works.
      state = state.copyWith(
        phase: PurchasePhase.unavailable,
        ticketId: ticketId,
        ticketRef: ticketRef,
        error: e.userMessage,
      );
      return;
    }
    if (e.isNetwork) {
      state = state.copyWith(
        phase: PurchasePhase.networkAmbiguous,
        ticketId: ticketId,
        ticketRef: ticketRef,
        error: _kNetworkAmbiguousCopy,
        errorIsNetwork: true,
      );
      return;
    }
    state = state.copyWith(
      phase: PurchasePhase.failed,
      ticketId: ticketId,
      ticketRef: ticketRef,
      error: e.userMessage,
    );
  }

  /// The async-gap resolver (brainstorm §3.4/§3.5), run on foreground/return and
  /// on cold-open. Re-queries `my_tickets()` and classifies, keyed per-gathering:
  ///   • an ACTIVE (ISSUED/CHECKED_IN) ticket → [PurchasePhase.active] (server
  ///     truth flips the UI);
  ///   • a PENDING ticket on a cold `idle` open → [PurchasePhase.resumeReady]
  ///     (offer resume, never a fresh mint);
  ///   • a PENDING ticket while mid-flow (`handedOff`) → a BOUNDED poll: re-check
  ///     a few times over a short window, then rest on [PurchasePhase.processing]
  ///     with `pollExhausted` — NEVER an infinite spinner, NEVER a success claim.
  /// A read failure is swallowed (leaves the current state) — it is never success.
  Future<void> resolveOnReturn({
    int maxPolls = kMaxPolls,
    Duration interval = kPollInterval,
  }) async {
    final repo = ref.read(paidPurchaseRepositoryProvider);
    for (var attempt = 0;; attempt++) {
      final List<MyTicketSummary> mine;
      try {
        mine = await repo.myTickets();
      } on ZukaRpcException {
        return; // never a success claim; the person can retry/refresh by hand
      }
      final ours = _forThisGathering(mine);
      if (ours == null) return; // nothing in flight for this gathering
      if (ours.isActive) {
        state = state.copyWith(
          phase: PurchasePhase.active,
          ticketId: ours.ticketId,
          pollExhausted: false,
          clearError: true,
        );
        return;
      }
      // Still PAYMENT_PENDING. Only an ACTIVE handoff (or the rest state it
      // decays to) polls; any other state with a stale PENDING offers RESUME —
      // a cold open, or a network-ambiguous/unavailable/failed tap whose purchase
      // actually landed. Resume re-opens the SAME ticket, never a fresh mint.
      final midFlight = state.phase == PurchasePhase.handedOff ||
          state.phase == PurchasePhase.processing;
      if (!midFlight) {
        state = state.copyWith(
          phase: PurchasePhase.resumeReady,
          ticketId: ours.ticketId,
        );
        return;
      }
      // Mid-flow: bounded poll, then rest on the notify posture.
      if (attempt >= maxPolls) {
        state = state.copyWith(
          phase: PurchasePhase.processing,
          ticketId: ours.ticketId,
          error: _kProcessingCopy,
          pollExhausted: true,
        );
        return;
      }
      await Future<void>.delayed(interval);
    }
  }

  /// The ticket this gathering's flow cares about: an ACTIVE one wins (payment
  /// landed); else the first PENDING. `my_tickets()` carries no tier_id, so this
  /// is per-gathering (documented v1 limitation).
  MyTicketSummary? _forThisGathering(List<MyTicketSummary> tickets) {
    MyTicketSummary? pending;
    for (final t in tickets) {
      if (t.gatheringId != _gatheringId) continue;
      if (t.isActive) return t;
      pending ??= t.isPending ? t : null;
    }
    return pending;
  }
}
