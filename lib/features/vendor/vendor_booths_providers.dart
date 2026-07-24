import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_booths_models.dart';
import 'vendor_booths_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// vendor_providers.dart — build_runner is unusable in this WSL2 env). Ordinary
// providers; the booths manager keeps its heavy form state local to the editor
// widget (the go_live / account_sheet pattern), so there is no autoDispose-family
// notifier here to trip the read-disposes-it test trap.

final vendorBoothsRepositoryProvider = Provider<VendorBoothsRepository>(
  (ref) => VendorBoothsRepository(
    ref.watch(rpcClientProvider),
    ref.watch(supabaseClientProvider),
  ),
);

/// The caller's vendor companies with their booth-manager context
/// (`get_vendor_company` per company id enumerated from the RLS-scoped
/// `vendor_team` read). `autoDispose` so leaving the surface frees it; re-fetched
/// on `ref.invalidate`. Empty for a non-vendor / signed-out caller — the
/// `/vendor/booths` entry then never lights up (the account row hides).
final vendorBoothsCompaniesProvider =
    FutureProvider.autoDispose<List<VendorBoothCompany>>(
  (ref) => ref.watch(vendorBoothsRepositoryProvider).listMyCompanies(),
);

/// The account-sheet entry gate: `true` iff the caller has at least one vendor
/// company with `vendor_status = true` (ADR-035 §5). A brand-new person with no
/// company — or a company member who has never issued a credential — sees no row
/// (never a dead/greyed entry, §17.2). Derived from [vendorBoothsCompaniesProvider]
/// so the account sheet and the list share one read within a scope.
final vendorBoothsEntryProvider = FutureProvider.autoDispose<bool>(
  (ref) async {
    final companies = await ref.watch(vendorBoothsCompaniesProvider.future);
    return companies.any((c) => c.vendorStatus);
  },
);

/// The booths list (`my_vendor_booths`) — one row per active lineage across the
/// caller's companies. `autoDispose`; re-fetched on `ref.invalidate` (Retry / a
/// post-save or post-delete refresh).
final myVendorBoothsProvider =
    FutureProvider.autoDispose<List<VendorBooth>>(
  (ref) => ref.watch(vendorBoothsRepositoryProvider).listMyBooths(),
);

/// The active platform categories for the CategorySelector. `autoDispose`;
/// re-fetched on `ref.invalidate`. Loaded lazily by the editor, not the list.
final vendorCategoriesProvider =
    FutureProvider.autoDispose<List<VendorCategory>>(
  (ref) => ref.watch(vendorBoothsRepositoryProvider).listActiveCategories(),
);

/// The acting company for the manager — the FIRST company with `vendor_status`
/// (else `null`). At MVP a person is in one vendor company, so this is
/// unambiguous; the PlanCapMeter and "+ New booth" target this company. Pure, so
/// a test pins the selection without a network.
VendorBoothCompany? actingBoothCompany(List<VendorBoothCompany> companies) {
  for (final c in companies) {
    if (c.vendorStatus) return c;
  }
  return null;
}

// ===========================================================================
// Error classifiers — pure, so a test pins each documented CODE to its copy
// without a widget or a network.
// ===========================================================================

/// The classified outcome of a failed `save_menu_template`.
@immutable
class BoothSaveError {
  const BoothSaveError({required this.message, this.isNetwork = false});
  final String message;

  /// True for an offline/timeout failure — the editor shows the calm "saved here,
  /// will sync" chip and keeps the draft, rather than a red failure.
  final bool isNetwork;
}

/// Map a `save_menu_template` failure to vendor-facing copy. A network failure is
/// the calm offline path (the draft is preserved). A `23514` on a NEW lineage is
/// the plan-cap race (the cap filled since the editor opened — §17 sync-failed
/// copy, verbatim). A `23514` on a re-save is the category-lock (handled with the
/// §17 banner by the editor, which knows whether it sent a category change).
///
/// Documented hard-fails (save_menu_template, 20260722100001):
///   * `23514` check_violation — plan cap (new lineage) · category-lock · category
///     not active · empty name/items · negative price (client validates the last
///     three first).
///   * `42501` insufficient_privilege — no session / no Person / not a member.
///   * network/timeout — offline; the draft is kept, one reconcile save retries.
BoothSaveError classifySaveError(
  ZukaRpcException e, {
  required bool isNewLineage,
}) {
  if (e.isNetwork) {
    return const BoothSaveError(
      message: 'Offline — saved here, will sync.',
      isNetwork: true,
    );
  }
  switch (e.rawCode) {
    case '23514':
      return BoothSaveError(
        message: isNewLineage
            ? "Couldn't add this booth — you're at your plan limit now."
            : "This booth has sold at a paid event, so its category is fixed. "
                'Create a new booth for a different category.',
      );
    case '42501':
      return const BoothSaveError(
        message: "Your account isn't set up to manage this booth.",
      );
    default:
      return BoothSaveError(message: e.userMessage);
  }
}

/// Map a `deactivate_menu_template` failure to the exact §17 delete-guard copy.
/// Both server guards raise `check_violation` (23514); the two are distinguished
/// by the booth's own `categoryLocked` signal (the paid-used guard fires first
/// server-side and shares that predicate), so no raw server string is surfaced.
///
/// Documented hard-fails (deactivate_menu_template, 20260722140000):
///   * `23514` (paid-used) — a paid credential relies on the booth.
///   * `23514` (attached) — the booth is on an upcoming/live gathering.
///   * `42501` — not a member of the owning company.
///   * `no_data_found` — the booth is already gone.
///   * network/timeout — the delete MAY have landed; re-check, never retry.
String classifyDeactivateError(
  ZukaRpcException e, {
  required bool categoryLocked,
}) {
  if (e.isNetwork) {
    return "We couldn't confirm the booth was removed — refresh before trying "
        'again.';
  }
  switch (e.rawCode) {
    case '23514':
      return categoryLocked
          ? 'This booth has sold at a paid event, so it stays for its '
              "credential — you can't remove it (only its category is locked)."
          : "This booth is on an upcoming or live gathering. Remove it from that "
              "event's listing before you delete the booth.";
    case '42501':
      return "This booth isn't one of yours to remove.";
    case 'P0002':
    case '02000':
      return 'That booth is already gone — refresh to see the latest.';
    default:
      return e.userMessage;
  }
}
