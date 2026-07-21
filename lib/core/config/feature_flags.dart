/// Compile-time feature flags — the deliberate, code-reviewed gates that stand
/// between built-but-dark capabilities and a real user reaching them.
///
/// A flag here is NOT a runtime toggle: flipping one is a source edit, so it is
/// visible in a diff, reviewable, and (for the money gates below) ADR-gated. That
/// is the whole point — a capability that must not light up without counsel
/// sign-off cannot be flipped by config or by accident.
class FeatureFlags {
  FeatureFlags._();

  /// **Paid ticketing — the counsel gate. DEFAULT OFF, and load-bearing.**
  ///
  /// When `false` (today), the attendee Detail screen keeps rendering the honest
  /// disabled *"Paid tickets open soon — free entry works now"* stub for a paid
  /// tier; the free/RSVP (`price_ugx == 0`) path is untouched. The whole paid
  /// purchase client (repository, controller, browser-handoff surface) is BUILT
  /// but dark behind this flag.
  ///
  /// Flipping it ON is explicitly NOT a client change on its own — it is blocked
  /// on TWO independent gates (paid-ticket brainstorm §5, SOUL #4, CLAUDE.md §8):
  ///   1. qualified-Ugandan-counsel sign-off recorded in **ADR-026**; and
  ///   2. the **ADR-026 organiser-subaccount settlement split** actually built —
  ///      currently UNBUILT (the Edge Function sends no `subaccounts` split, so a
  ///      live charge would route to ZUKA's own account = the payment-aggregator
  ///      posture the NPS Act forbids). This flag is the thing standing between
  ///      today's code and that red-line breach; do not flip it without both.
  ///
  /// A plain `const false` on purpose: no `bool.fromEnvironment` escape hatch, so
  /// it cannot be turned on by a `--dart-define` at build time — only by an
  /// intentional, reviewable source edit that ships alongside the ADR.
  static const bool paidTicketingEnabled = false;
}
