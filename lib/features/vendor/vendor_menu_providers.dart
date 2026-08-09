import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_menu_models.dart';
import 'vendor_menu_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// vendor_providers.dart / vendor_booths_providers.dart — build_runner is unusable
// in this WSL2 env). Ordinary providers.

/// The Menu tab's family key. A record, so Riverpod's family equality is
/// structural — two widgets asking for the same `(gathering, team)` share one
/// read, and a team that re-resolves to the same id never re-keys.
typedef VendorMenuKey = ({String gatheringId, String vendorTeamId});

final vendorMenuRepositoryProvider = Provider<VendorMenuRepository>(
  (ref) => VendorMenuRepository(
    ref.watch(rpcClientProvider),
    ref.watch(supabaseClientProvider),
  ),
);

/// One `(team, gathering)`'s live menu view — the snapshot when it exists, else
/// the importable booth lineages. `autoDispose` so leaving the hub frees it;
/// `.family` so each event is isolated. Re-fetched on `ref.invalidate` (Retry, and
/// after a successful import/push — that invalidate is what makes the tab reflect
/// the refreshed snapshot).
final vendorEventMenuProvider =
    FutureProvider.autoDispose.family<VendorEventMenuView, VendorMenuKey>(
  (ref, key) => ref.watch(vendorMenuRepositoryProvider).loadEventMenu(
        gatheringId: key.gatheringId,
        vendorTeamId: key.vendorTeamId,
      ),
);

// ===========================================================================
// Import / push — one commit-once controller per (gathering, team).
// ===========================================================================

/// Where the Menu tab's one write action sits. `idle` before/after a settled
/// action; `working` while the single in-flight call runs; `done` on success (a
/// calm confirmation over the freshly re-read menu); `error` for mapped copy the
/// vendor can act on.
enum MenuActionPhase { idle, working, done, error }

@immutable
class VendorMenuActionState {
  const VendorMenuActionState({
    this.phase = MenuActionPhase.idle,
    this.doneMessage,
    this.error,
    this.errorIsNetwork = false,
    this.actingTemplateId,
  });

  final MenuActionPhase phase;

  /// The confirmation shown on [MenuActionPhase.done] — set from the action that
  /// succeeded (import vs push read differently to a vendor).
  final String? doneMessage;

  final String? error;
  final bool errorIsNetwork;

  /// The booth this action targets — set on an import and **carried through the
  /// settled state**, so the per-row spinner AND the per-row confirmation/error
  /// land on the card the vendor actually tapped when several lineages are
  /// offered. Null for a push (which has no per-row surface).
  final String? actingTemplateId;

  bool get isWorking => phase == MenuActionPhase.working;
}

/// The import/push controller, keyed by `(gathering, team)`. **Commit-once**: an
/// in-flight action is never re-fired — both RPCs replace the live snapshot, so a
/// double-fire is a real double write. No auto-retry (ADR-021): a network-ambiguous
/// import/push MAY have landed, so the copy tells the vendor to refresh and look,
/// never to "try again". On success the read provider is invalidated so the tab
/// re-reads the snapshot it just changed rather than trusting a local guess.
final vendorMenuActionControllerProvider = NotifierProvider.autoDispose
    .family<VendorMenuActionController, VendorMenuActionState, VendorMenuKey>(
  VendorMenuActionController.new,
);

class VendorMenuActionController
    extends AutoDisposeFamilyNotifier<VendorMenuActionState, VendorMenuKey> {
  @override
  VendorMenuActionState build(VendorMenuKey key) =>
      const VendorMenuActionState();

  /// Refresh this event's live snapshot from the booth's current active version
  /// (ADR-035 O1). Only legal once a snapshot exists — the tab never offers it in
  /// the first-visit state, and the server refuses it there anyway
  /// (`no_data_found`).
  Future<void> push() async {
    if (state.isWorking) return;
    state = const VendorMenuActionState(phase: MenuActionPhase.working);
    try {
      await ref.read(vendorMenuRepositoryProvider).pushToLive(
            vendorTeamId: arg.vendorTeamId,
            gatheringId: arg.gatheringId,
          );
      _settleDone('Your latest menu is live at this event.');
    } on ZukaRpcException catch (e) {
      _settleError(classifyMenuPushError(e), e.isNetwork);
    }
  }

  /// FIRST import of a booth lineage into this event.
  Future<void> importBooth(String templateId) async {
    if (state.isWorking) return;
    state = VendorMenuActionState(
      phase: MenuActionPhase.working,
      actingTemplateId: templateId,
    );
    try {
      await ref.read(vendorMenuRepositoryProvider).importMenu(
            templateId: templateId,
            gatheringId: arg.gatheringId,
            vendorTeamId: arg.vendorTeamId,
          );
      _settleDone('Your menu is live at this event.');
    } on ZukaRpcException catch (e) {
      _settleError(classifyMenuImportError(e), e.isNetwork);
    }
  }

  /// Settle a success and re-read. The tab NEVER guesses the new snapshot from
  /// what it sent — it invalidates and renders whatever the server actually froze.
  void _settleDone(String message) {
    state = VendorMenuActionState(
      phase: MenuActionPhase.done,
      doneMessage: message,
      actingTemplateId: state.actingTemplateId,
    );
    ref.invalidate(vendorEventMenuProvider(arg));
  }

  void _settleError(String message, bool isNetwork) {
    state = VendorMenuActionState(
      phase: MenuActionPhase.error,
      error: message,
      errorIsNetwork: isNetwork,
      actingTemplateId: state.actingTemplateId,
    );
  }
}

// ===========================================================================
// Error classifiers — pure, so a test pins each documented CODE to its copy
// without a widget or a network.
// ===========================================================================

/// Map a `push_menu_template_to_live` failure to vendor-facing copy.
///
/// Documented hard-fails (20260722100001_fn_menu_template_category_guards.sql):
///   * `no_data_found` (P0002/02000) — no snapshot to refresh (`:550-553`), or the
///     lineage has no active version left (`:568-571`).
///   * `42501` insufficient_privilege — no session / no Person / not a member of
///     the owning company.
///   * network/timeout — the push MAY have landed; refresh and look, never retry.
String classifyMenuPushError(ZukaRpcException e) {
  if (e.isNetwork) {
    return "We couldn't confirm your menu went live — refresh this tab before "
        'pushing again.';
  }
  switch (e.rawCode) {
    case 'P0002':
    case '02000':
      return 'Add a menu to this event before pushing updates.';
    case '42501':
      return "Your account isn't set up to change this event's menu.";
    default:
      return e.userMessage;
  }
}

/// Map an `import_menu_template` failure to vendor-facing copy.
///
/// Documented hard-fails (20260708100001_fn_vendor_menu_templates.sql):
///   * `23514` check_violation — the booth has no items to import (`:277-280`).
///   * `no_data_found` (P0002/02000) — the booth / team / gathering is gone
///     (`:225`, `:244`, `:256`).
///   * `42501` insufficient_privilege — no session / no Person / not a member, or
///     the booth belongs to another company (`:248-252`).
///   * network/timeout — the import MAY have landed; refresh and look, never retry.
String classifyMenuImportError(ZukaRpcException e) {
  if (e.isNetwork) {
    return "We couldn't confirm your menu was added — refresh this tab before "
        'adding it again.';
  }
  switch (e.rawCode) {
    case '23514':
      return "That booth has no items yet — add items to it, then bring it here.";
    case 'P0002':
    case '02000':
      return "That booth isn't available anymore — refresh and try again.";
    case '42501':
      return "That booth isn't yours to list at this event.";
    default:
      return e.userMessage;
  }
}
