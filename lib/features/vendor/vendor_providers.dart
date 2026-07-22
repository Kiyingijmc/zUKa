import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_models.dart';
import 'vendor_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// discovery_providers.dart / ticket_claim_providers.dart — build_runner is
// unusable in this WSL2 env). Ordinary providers.

final vendorRepositoryProvider = Provider<VendorRepository>(
  (ref) => VendorRepository(ref.watch(rpcClientProvider)),
);

/// The vendor's context for a gathering (team · terms template · presence · status),
/// resolved by the real `vendor_console_context` RPC (F010). Yields `null` when the
/// caller has no acting team for this gathering (in no vendor company, or none for
/// this gathering) — the console then degrades register/toggle to explanatory states.
/// `autoDispose` + `.family` so each gathering's context is isolated and freed on
/// leave. It is a `FutureProvider` because the resolver is a network read; tests
/// override it with a fixed context.
final vendorConsoleContextProvider =
    FutureProvider.autoDispose.family<VendorConsoleContext?, String>(
  (ref, gatheringId) =>
      ref.watch(vendorRepositoryProvider).resolveConsoleContext(gatheringId),
);

/// The caller's "My events" — the gatherings its vendor team(s) are registered
/// for (`my_vendor_events`, F032), bucketed live/upcoming/past by the `/vendor`
/// list. `autoDispose` so leaving the list frees it; re-fetched on `ref.invalidate`
/// (the Retry affordance). Yields an empty list for a non-vendor / signed-out
/// caller (the RPC returns zero rows) — the list then renders its honest empty
/// state, never an error.
final myVendorEventsProvider =
    FutureProvider.autoDispose<List<VendorEvent>>(
  (ref) => ref.watch(vendorRepositoryProvider).listMyEvents(),
);

/// One gathering's OPEN vendor tiers (`list_open_vendor_tiers`). `autoDispose` so
/// leaving the console frees it; `.family` so each gathering is isolated.
/// Re-fetched on `ref.invalidate` (the Retry affordance).
final openVendorTiersProvider =
    FutureProvider.autoDispose.family<List<OpenVendorTier>, String>(
  (ref, gatheringId) =>
      ref.watch(vendorRepositoryProvider).listOpenTiers(gatheringId),
);

// ===========================================================================
// Register a vendor credential — commit-once controller, keyed by gathering.
// ===========================================================================

/// Where a gathering's vendor-credential registration sits. `idle` before any
/// tap; `registering` while the one in-flight call runs; `registered` on a fresh
/// mint; `alreadyRegistered` on the idempotent `23505` (the team already holds a
/// credential — a SUCCESS-shaped state, never a red error); `error` for a mapped
/// failure the vendor can act on.
enum RegisterPhase { idle, registering, registered, alreadyRegistered, error }

@immutable
class VendorRegisterState {
  const VendorRegisterState({
    this.tierId,
    this.phase = RegisterPhase.idle,
    this.credential,
    this.error,
    this.errorIsNetwork = false,
  });

  /// The tier the current/last registration targets. Locks the action to one
  /// tier once it is terminal — one credential per team per gathering.
  final String? tierId;
  final RegisterPhase phase;

  /// The minted PAYMENT_PENDING credential on a fresh [RegisterPhase.registered];
  /// null for [RegisterPhase.alreadyRegistered] (the `23505` path returns none).
  final RegisteredCredential? credential;

  final String? error;
  final bool errorIsNetwork;

  /// True once a credential is (or was already) held — the register action is
  /// spent for this gathering, whichever tier.
  bool get isTerminalSuccess =>
      phase == RegisterPhase.registered ||
      phase == RegisterPhase.alreadyRegistered;

  VendorRegisterState copyWith({
    String? tierId,
    RegisterPhase? phase,
    RegisteredCredential? credential,
    String? error,
    bool? errorIsNetwork,
    bool clearError = false,
  }) =>
      VendorRegisterState(
        tierId: tierId ?? this.tierId,
        phase: phase ?? this.phase,
        credential: credential ?? this.credential,
        error: clearError ? null : (error ?? this.error),
        errorIsNetwork: clearError ? false : (errorIsNetwork ?? this.errorIsNetwork),
      );
}

final vendorRegisterControllerProvider = NotifierProvider.autoDispose
    .family<VendorRegisterController, VendorRegisterState, String>(
  VendorRegisterController.new,
);

class VendorRegisterController
    extends AutoDisposeFamilyNotifier<VendorRegisterState, String> {
  @override
  VendorRegisterState build(String gatheringId) => const VendorRegisterState();

  String get _gatheringId => arg;

  /// The commit-once registration. Fires `register_vendor_credential` **exactly
  /// once** per not-already-terminal state — a registration in flight or already
  /// succeeded is NEVER resubmitted (the guard). `register_vendor_credential` is
  /// NOT blind-idempotent (only the one-credential unique guard backstops a
  /// dropped response), so this client-side commit-once is load-bearing, not
  /// polish. On `23505` → [RegisterPhase.alreadyRegistered] (soft success). On a
  /// network-ambiguous failure the vendor re-checks by hand (no auto-retry —
  /// ADR-021; a landed register returns `23505` on re-tap → soft success).
  Future<void> register({
    required String tierId,
    required String vendorTeamId,
    required String termsTemplateId,
  }) async {
    if (state.phase == RegisterPhase.registering || state.isTerminalSuccess) {
      return;
    }

    state = state.copyWith(
      tierId: tierId,
      phase: RegisterPhase.registering,
      clearError: true,
    );

    try {
      final credential = await ref.read(vendorRepositoryProvider).registerCredential(
            gatheringId: _gatheringId,
            tierId: tierId,
            vendorTeamId: vendorTeamId,
            termsTemplateId: termsTemplateId,
          );
      state = state.copyWith(
        phase: RegisterPhase.registered,
        credential: credential,
      );
    } on ZukaRpcException catch (e) {
      final outcome = classifyRegisterError(e);
      if (outcome.alreadyRegistered) {
        state = state.copyWith(phase: RegisterPhase.alreadyRegistered);
        return;
      }
      state = state.copyWith(
        phase: RegisterPhase.error,
        error: outcome.message,
        errorIsNetwork: outcome.isNetwork,
      );
    }
  }
}

/// The classified outcome of a failed register — pure, so a test pins each
/// documented hard-fail CODE to its copy without a widget or a network.
@immutable
class RegisterErrorOutcome {
  const RegisterErrorOutcome({
    required this.message,
    this.alreadyRegistered = false,
    this.isNetwork = false,
  });
  final String message;
  final bool alreadyRegistered;
  final bool isNetwork;
}

/// Map a [ZukaRpcException] from `register_vendor_credential` to vendor-facing
/// copy, keyed on its documented SQLSTATE. The transport wrapper
/// ([ZukaRpcClient]) already produced user-safe *generic* copy; this refines it
/// for the register domain (the same pattern the free-claim controller uses for
/// `ZK409`). Never surfaces a raw Postgres constraint or message.
///
/// Documented hard-fails (register_vendor_credential, 20260709120000):
///   * `23505` unique_violation — one credential per team per gathering (SOFT:
///     the team already holds one; not a red error).
///   * `23514` check_violation — platform fee not cleared · terms not
///     current/accepted · tier is not a vendor tier · terms/organiser mismatch.
///   * `no_data_found` (P0002/02000) — the tier / team / terms template is gone.
///   * `42501` insufficient_privilege — no session / no Person / not a company
///     member.
///   * network/timeout — the register MAY have landed; re-check, never retry.
RegisterErrorOutcome classifyRegisterError(ZukaRpcException e) {
  if (e.isNetwork) {
    return const RegisterErrorOutcome(
      message:
          "We couldn't confirm your registration went through — check before "
          'registering again.',
      isNetwork: true,
    );
  }
  switch (e.rawCode) {
    case '23505':
      return const RegisterErrorOutcome(
        message: 'Your team already has a credential for this gathering.',
        alreadyRegistered: true,
      );
    case '23514':
      return const RegisterErrorOutcome(
        message:
            "You can't register this tier yet — settle any outstanding platform "
            'fee and accept the current vendor terms, then try again.',
      );
    case 'P0002':
    case '02000':
      return const RegisterErrorOutcome(
        message: "That tier isn't available anymore.",
      );
    case '42501':
      return const RegisterErrorOutcome(
        message: "Your account isn't set up to register for this gathering.",
      );
    default:
      return RegisterErrorOutcome(message: e.userMessage);
  }
}

// ===========================================================================
// Live-status toggle — commit-once controller, keyed by vendor_presence id.
// ===========================================================================

enum TogglePhase { idle, toggling, error }

@immutable
class VendorToggleState {
  const VendorToggleState({
    this.currentStatus,
    this.inFlight,
    this.phase = TogglePhase.idle,
    this.error,
    this.errorIsNetwork = false,
  });

  /// The presence's live lifecycle status (`LIVE`/`PAUSED`/`SOLD_OUT`/`CLOSED`).
  final String? currentStatus;

  /// The command being applied right now (drives per-button spinners); null when
  /// idle.
  final VendorStatusCommand? inFlight;

  final TogglePhase phase;
  final String? error;
  final bool errorIsNetwork;

  bool get isClosed => currentStatus == 'CLOSED';

  VendorToggleState copyWith({
    String? currentStatus,
    VendorStatusCommand? inFlight,
    TogglePhase? phase,
    String? error,
    bool? errorIsNetwork,
    bool clearInFlight = false,
    bool clearError = false,
  }) =>
      VendorToggleState(
        currentStatus: currentStatus ?? this.currentStatus,
        inFlight: clearInFlight ? null : (inFlight ?? this.inFlight),
        phase: phase ?? this.phase,
        error: clearError ? null : (error ?? this.error),
        errorIsNetwork: clearError ? false : (errorIsNetwork ?? this.errorIsNetwork),
      );
}

/// Toggle controller keyed by `vendor_presence_id` **alone** (N3 fix, RF009).
///
/// **Why the key is the presence id only — not (presence id, current status):** the
/// F009 key carried `currentStatus`, a value the console context resolver refetches
/// and this controller ALSO advances locally on a successful toggle. Keying on it
/// meant a context refetch that changed the status silently RE-KEYED the family — the
/// old controller (its in-flight toggle, its just-advanced status, its error) was
/// discarded and a fresh one seeded from the resolver's value, losing the vendor's
/// action. Keying by the (session-stable) presence id alone means a refetch that
/// changes only the status never re-keys: the controller is the single source of
/// truth for the live status once it acts. Before it acts, the widget reconciles the
/// DISPLAY from the latest context read (`toggle.currentStatus ?? ctx.currentStatus`),
/// so build seeds a null status (the controller learns the truth from either the
/// first successful toggle result or the reconciled display — never from a volatile key).
final vendorToggleControllerProvider = NotifierProvider.autoDispose
    .family<VendorToggleController, VendorToggleState, String>(
  VendorToggleController.new,
);

class VendorToggleController
    extends AutoDisposeFamilyNotifier<VendorToggleState, String> {
  @override
  VendorToggleState build(String presenceId) => const VendorToggleState();

  String get _presenceId => arg;

  /// Apply one live-status [command]. Commit-once: an in-flight toggle is never
  /// re-fired (the guard). A CLOSED (terminal) presence is refused client-side
  /// before the call — the server refuses it too (`23514`), so this is
  /// belt-and-braces. On success the local status advances to the new lifecycle
  /// state. No auto-retry (ADR-021).
  Future<void> toggle(VendorStatusCommand command) async {
    if (state.phase == TogglePhase.toggling || state.isClosed) return;

    state = state.copyWith(
      inFlight: command,
      phase: TogglePhase.toggling,
      clearError: true,
    );

    try {
      final result = await ref.read(vendorRepositoryProvider).toggleStatus(
            vendorPresenceId: _presenceId,
            command: command,
          );
      state = state.copyWith(
        currentStatus: result.newStatus,
        phase: TogglePhase.idle,
        clearInFlight: true,
      );
    } on ZukaRpcException catch (e) {
      state = state.copyWith(
        phase: TogglePhase.error,
        error: classifyToggleError(e),
        errorIsNetwork: e.isNetwork,
        clearInFlight: true,
      );
    }
  }
}

/// Map a `vendor_status_toggle` failure to vendor-facing copy. Documented codes:
///   * `no_data_found` (P0002/02000) — the presence row is gone.
///   * `23514` check_violation — the listing is CLOSED (terminal) or an unknown
///     command (the console never sends one).
///   * `42501` insufficient_privilege — not a member of the owning company.
///   * network/timeout — the change MAY have landed; the vendor re-checks.
String classifyToggleError(ZukaRpcException e) {
  if (e.isNetwork) {
    return "We couldn't update your live status — check your connection and try again.";
  }
  switch (e.rawCode) {
    case 'P0002':
    case '02000':
      return "This listing isn't active — refresh and try again.";
    case '23514':
      return 'This listing is closed and can no longer change.';
    case '42501':
      return "You're not allowed to change this listing's status.";
    default:
      return e.userMessage;
  }
}

// ===========================================================================
// Orders tab (C3) — the live fulfilment queue: one read provider, a per-order
// action controller (accept/ready/reject), a manual-token collect controller,
// and one error classifier per RPC.
// ===========================================================================

/// One gathering's live vendor-order queue (`my_team_vendor_orders`). `autoDispose`
/// so leaving the hub frees it; `.family` so each gathering is isolated. A live
/// read — re-fetched on `ref.invalidate` (pull-to-refresh; there is no polling or
/// Realtime here). Yields an empty list for a non-vendor / person-less caller (the
/// RPC returns zero rows) → the honest "no orders yet" state, never an error.
final teamVendorOrdersProvider =
    FutureProvider.autoDispose.family<List<VendorOrder>, String>(
  (ref, gatheringId) =>
      ref.watch(vendorRepositoryProvider).listTeamOrders(gatheringId),
);

/// Where a single order's vendor-side transition sits. `idle` before/after a
/// settled action; `working` while the one in-flight call runs; `error` for a
/// mapped failure the vendor can retry.
enum OrderActionPhase { idle, working, error }

@immutable
class VendorOrderActionState {
  const VendorOrderActionState({
    this.currentStatus,
    this.inFlight,
    this.phase = OrderActionPhase.idle,
    this.error,
    this.errorIsNetwork = false,
  });

  /// The order's status as this controller last advanced it (`PREPARING` after
  /// accept, `READY` after ready, `REJECTED` after reject); `null` before it acts
  /// — the row then reconciles its DISPLAY from the latest queue read
  /// (`action.currentStatus ?? order.status`), mirroring the toggle controller.
  final VendorOrderStatus? currentStatus;

  /// The action being applied right now (drives per-button spinners); null when
  /// idle.
  final VendorOrderAction? inFlight;

  final OrderActionPhase phase;
  final String? error;
  final bool errorIsNetwork;

  /// True once this order has reached a terminal state via this controller — no
  /// further transition is legal (belt-and-braces alongside the server guard).
  bool get isTerminal => currentStatus != null && !currentStatus!.isActive;

  VendorOrderActionState copyWith({
    VendorOrderStatus? currentStatus,
    VendorOrderAction? inFlight,
    OrderActionPhase? phase,
    String? error,
    bool? errorIsNetwork,
    bool clearInFlight = false,
    bool clearError = false,
  }) =>
      VendorOrderActionState(
        currentStatus: currentStatus ?? this.currentStatus,
        inFlight: clearInFlight ? null : (inFlight ?? this.inFlight),
        phase: phase ?? this.phase,
        error: clearError ? null : (error ?? this.error),
        errorIsNetwork:
            clearError ? false : (errorIsNetwork ?? this.errorIsNetwork),
      );
}

/// Per-order transition controller, keyed by `order_id`. Commit-once: an
/// in-flight action is never re-fired, and a terminal order refuses any further
/// action client-side (the server refuses it too — `23514`). On success the
/// local status advances so the row re-buckets/relabels WITHOUT a refetch (the
/// toggle pattern). No auto-retry (ADR-021) — a network-ambiguous transition MAY
/// have landed; the vendor pulls-to-refresh to re-check.
final vendorOrderActionControllerProvider = NotifierProvider.autoDispose
    .family<VendorOrderActionController, VendorOrderActionState, String>(
  VendorOrderActionController.new,
);

class VendorOrderActionController
    extends AutoDisposeFamilyNotifier<VendorOrderActionState, String> {
  @override
  VendorOrderActionState build(String orderId) => const VendorOrderActionState();

  String get _orderId => arg;

  Future<void> accept() => _run(VendorOrderAction.accept);
  Future<void> ready() => _run(VendorOrderAction.ready);
  Future<void> reject({required String reasonCode}) =>
      _run(VendorOrderAction.reject, reasonCode: reasonCode);

  Future<void> _run(VendorOrderAction action, {String? reasonCode}) async {
    if (state.phase == OrderActionPhase.working || state.isTerminal) return;

    state = state.copyWith(
      inFlight: action,
      phase: OrderActionPhase.working,
      clearError: true,
    );

    try {
      final repo = ref.read(vendorRepositoryProvider);
      final VendorOrderStatus newStatus;
      switch (action) {
        case VendorOrderAction.accept:
          newStatus = await repo.acceptOrder(_orderId);
        case VendorOrderAction.ready:
          newStatus = await repo.readyOrder(_orderId);
        case VendorOrderAction.reject:
          newStatus = await repo.rejectOrder(_orderId, reasonCode: reasonCode);
      }
      state = state.copyWith(
        currentStatus: newStatus,
        phase: OrderActionPhase.idle,
        clearInFlight: true,
      );
    } on ZukaRpcException catch (e) {
      state = state.copyWith(
        phase: OrderActionPhase.error,
        error: classifyOrderActionError(action, e),
        errorIsNetwork: e.isNetwork,
        clearInFlight: true,
      );
    }
  }
}

/// Where the manual pickup-token collect sits. `idle`/`collecting`/`collected`
/// (a fresh handover — the queue is refetched) / `error`. Keyed by gathering so
/// the vendor can collect several orders in a row.
enum CollectPhase { idle, collecting, collected, error }

@immutable
class VendorCollectState {
  const VendorCollectState({
    this.phase = CollectPhase.idle,
    this.error,
    this.errorIsNetwork = false,
  });

  final CollectPhase phase;
  final String? error;
  final bool errorIsNetwork;

  VendorCollectState copyWith({
    CollectPhase? phase,
    String? error,
    bool? errorIsNetwork,
    bool clearError = false,
  }) =>
      VendorCollectState(
        phase: phase ?? this.phase,
        error: clearError ? null : (error ?? this.error),
        errorIsNetwork:
            clearError ? false : (errorIsNetwork ?? this.errorIsNetwork),
      );
}

/// The manual pickup-token collect controller, keyed by gathering. Distinct from
/// the per-row controls because `collect_vendor_order` binds identity by TOKEN,
/// not order id (anti-fraud — a forged/foreign token is rejected server-side).
/// Commit-once while collecting. On success the queue is invalidated so the
/// collected order re-buckets to terminal (the buyer's status is not known
/// client-side until the read returns).
final vendorCollectControllerProvider = NotifierProvider.autoDispose
    .family<VendorCollectController, VendorCollectState, String>(
  VendorCollectController.new,
);

class VendorCollectController
    extends AutoDisposeFamilyNotifier<VendorCollectState, String> {
  @override
  VendorCollectState build(String gatheringId) => const VendorCollectState();

  String get _gatheringId => arg;

  /// Collect the order for [token] (the buyer's typed/pasted pickup token). A
  /// blank token never reaches the RPC. Commit-once while a collect is in flight.
  Future<void> collect(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty || state.phase == CollectPhase.collecting) return;

    state = state.copyWith(phase: CollectPhase.collecting, clearError: true);

    try {
      await ref.read(vendorRepositoryProvider).collectOrder(trimmed);
      state = state.copyWith(phase: CollectPhase.collected);
      ref.invalidate(teamVendorOrdersProvider(_gatheringId));
    } on ZukaRpcException catch (e) {
      state = state.copyWith(
        phase: CollectPhase.error,
        error: classifyCollectOrderError(e),
        errorIsNetwork: e.isNetwork,
      );
    }
  }

  /// Clear a settled state so the field is ready for the next pickup.
  void reset() => state = const VendorCollectState();
}

/// Map an accept/ready/reject failure to vendor-facing copy, routed by [action].
/// All three share the SQLSTATE set; only the wrong-status copy differs.
/// Documented codes (fn_vendor_order.sql):
///   * `42501` insufficient_privilege — the order isn't your team's.
///   * `23514` check_violation — the order already moved on (wrong status; for
///     reject, also an out-of-vocabulary reason — the picker never sends one).
///   * `no_data_found` (P0002/02000) — the order is gone from the queue.
///   * network/timeout — the transition MAY have landed; re-check, never retry.
String classifyOrderActionError(VendorOrderAction action, ZukaRpcException e) {
  if (e.isNetwork) {
    return "We couldn't confirm that went through — pull to refresh the queue "
        'before trying again.';
  }
  switch (e.rawCode) {
    case '42501':
      return "This order isn't one of your team's to manage.";
    case 'P0002':
    case '02000':
      return 'This order is no longer in the queue — refresh to see the latest.';
    case '23514':
      return switch (action) {
        VendorOrderAction.accept =>
          "This order can't be accepted anymore — it already moved on. "
              'Refresh the queue.',
        VendorOrderAction.ready =>
          "This order isn't preparing anymore — refresh the queue.",
        VendorOrderAction.reject =>
          "This order can't be rejected anymore — it already moved on. "
              'Refresh the queue.',
      };
    default:
      return e.userMessage;
  }
}

/// Map a `collect_vendor_order` failure to vendor-facing copy. Documented codes:
///   * `23505` — the order was ALREADY collected (double-scan guard).
///   * `no_data_found` (P0002/02000) — no order matches that pickup token.
///   * `42501` — the token isn't for one of your team's orders (foreign token).
///   * `23514` check_violation — the order is cancelled/rejected, or past its
///     pickup window (a late collect the sweep already expired).
///   * network/timeout — the collect MAY have landed; re-check, never retry.
String classifyCollectOrderError(ZukaRpcException e) {
  if (e.isNetwork) {
    return "We couldn't confirm the handover went through — pull to refresh the "
        'queue before collecting again.';
  }
  switch (e.rawCode) {
    case '23505':
      return 'That order was already collected.';
    case 'P0002':
    case '02000':
      return "No order matches that pickup code — check the code and try again.";
    case '42501':
      return "That pickup code isn't for one of your team's orders.";
    case '23514':
      return "That order can't be collected — it may be cancelled, rejected, or "
          'past its pickup window.';
    default:
      return e.userMessage;
  }
}
