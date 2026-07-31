import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/price_text.dart';
import '../organiser/widgets/form_banner.dart';
import '../organiser/widgets/zuka_button.dart';
import 'vendor_models.dart';
import 'vendor_providers.dart';

/// The reserved `/g/:id/vendors` route, made real (F009). The vendor console:
/// browse the gathering's OPEN vendor tiers, register a credential against one,
/// and toggle the team's live status once it has checked in. Authenticated-only
/// and membership-gated server-side (every RPC binds `auth.uid()`); this is a
/// *mode* like `/host`, a chrome-less top-level route, not a person-shell tab.
///
/// It is NOT the attendee vendor feed (`vendor_feed`, attendance-gated) and it
/// does NOT build the terms-acceptance, team-creation, fee-settlement, or
/// payment flows — it reacts to the credential/terms/fee/presence state those
/// produce (all out of F009 scope).
class VendorConsoleScreen extends ConsumerWidget {
  const VendorConsoleScreen({super.key, required this.gatheringId});

  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tiersAsync = ref.watch(openVendorTiersProvider(gatheringId));
    final contextAsync = ref.watch(vendorConsoleContextProvider(gatheringId));

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          'Vendor console',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            ZukaSpacing.md, ZukaSpacing.sm, ZukaSpacing.md, ZukaSpacing.xxl,
          ),
          children: [
            // Live status first — the one thing an already-live vendor opens the
            // console to change fast.
            VendorLiveStatusSection(
              gatheringId: gatheringId,
              vendorContext: contextAsync.valueOrNull,
              contextLoading: contextAsync.isLoading,
            ),
            const SizedBox(height: ZukaSpacing.lg),
            Text(
              'Open vendor tiers',
              style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
            ),
            const SizedBox(height: ZukaSpacing.sm),
            tiersAsync.when(
              loading: () => const _TierSkeleton(),
              error: (e, _) => VendorInlineError(
                message: e is ZukaRpcException
                    ? e.userMessage
                    : 'Something went wrong — try again.',
                onRetry: () =>
                    ref.invalidate(openVendorTiersProvider(gatheringId)),
              ),
              data: (tiers) => tiers.isEmpty
                  ? const _EmptyTiers()
                  : _TierList(
                      gatheringId: gatheringId,
                      tiers: tiers,
                      vendorContext: contextAsync.valueOrNull,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Live status
// ===========================================================================

/// The team's live-status control. Three shapes: a presence exists → the toggle
/// buttons; registered-but-not-checked-in (no presence) → an explanatory,
/// action-free note; context unresolved → a calm "couldn't load your details"
/// note (never a raw error, never a toggle that would fire with a placeholder id).
///
/// Public since F032: the `/vendor` per-event hub's **Status tab** reuses this
/// exact widget/behaviour (the C1 "lift F009's presence control in as the Status
/// tab" decision) — same toggle commands, pre-checkin note, and CLOSED terminal
/// confirm. The console (`/g/:id/vendors`) and the hub Status tab render it
/// identically.
class VendorLiveStatusSection extends ConsumerWidget {
  const VendorLiveStatusSection({
    super.key,
    required this.gatheringId,
    required this.vendorContext,
    required this.contextLoading,
  });

  final String gatheringId;
  final VendorConsoleContext? vendorContext;
  final bool contextLoading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (contextLoading) return const _StatusCardSkeleton();

    final ctx = vendorContext;
    if (ctx == null) {
      // The resolver returned no acting team (the caller is in no vendor company,
      // or has none for this gathering) — or the read errored. Either way there is
      // no team/presence to toggle; show a calm note, never a raw error.
      return const VendorStatusNote(
        icon: Icons.storefront_outlined,
        text: "We couldn't load your vendor details for this gathering yet.",
      );
    }
    if (!ctx.hasPresence) {
      // Registered, but not yet checked in at the gate — there is no presence row
      // to toggle. Explain, never surface a raw "presence not found" RPC error.
      return const VendorStatusNote(
        icon: Icons.schedule_rounded,
        text:
            "You'll be able to open, pause, or close your stall here once you've "
            'checked in at the gathering gate.',
      );
    }

    // N3: key the controller by the presence id ALONE (not by current status).
    // A context refetch that changes only the status therefore never re-keys and
    // discards an in-flight or just-advanced toggle. Reconcile the DISPLAYED status:
    // the controller owns it once it has acted; before then, the latest context read
    // drives the display (`toggle.currentStatus ?? ctx.currentStatus`).
    final presenceId = ctx.vendorPresenceId!;
    final toggle = ref.watch(vendorToggleControllerProvider(presenceId));
    final status = toggle.currentStatus ?? ctx.currentStatus;
    final commands = availableCommands(status);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatusHeadline(status: status),
        FormBannerSlot(
          banner: toggle.phase == TogglePhase.error && toggle.error != null
              ? Padding(
                  key: const ValueKey('toggle-error'),
                  padding: const EdgeInsets.only(top: ZukaSpacing.sm),
                  child: FormBanner(
                    message: toggle.error!,
                    offline: toggle.errorIsNetwork,
                  ),
                )
              : null,
        ),
        if (status == 'CLOSED') ...[
          const SizedBox(height: ZukaSpacing.sm),
          Text(
            'This stall is closed for the gathering.',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ] else ...[
          const SizedBox(height: ZukaSpacing.sm),
          Wrap(
            spacing: ZukaSpacing.sm,
            runSpacing: ZukaSpacing.sm,
            children: [
              for (final command in commands)
                _CommandChip(
                  command: command,
                  loading:
                      toggle.phase == TogglePhase.toggling && toggle.inFlight == command,
                  // Disable-on-submit: while any command is in flight, all are
                  // non-tappable (commit-once holds regardless).
                  onTap: toggle.phase == TogglePhase.toggling
                      ? null
                      : () => _dispatchCommand(context, ref, presenceId, command),
                ),
            ],
          ),
        ],
      ],
    );
  }

  /// Fire one live-status [command]. N1: "Close for today" (DONE) is IRREVERSIBLE —
  /// there is no reopen RPC from CLOSED — so it requires an explicit confirm dialog
  /// first. OPEN/PAUSE/SOLD_OUT stay single-tap.
  Future<void> _dispatchCommand(
    BuildContext context,
    WidgetRef ref,
    String presenceId,
    VendorStatusCommand command,
  ) async {
    final notifier =
        ref.read(vendorToggleControllerProvider(presenceId).notifier);
    if (command == VendorStatusCommand.done) {
      final confirmed = await showCloseForTodayConfirm(context);
      if (!confirmed) return;
    }
    await notifier.toggle(command);
  }
}

/// The N1 confirmation gate for "Close for today". Returns `true` only if the vendor
/// explicitly confirms. Copy states the action cannot be undone — CLOSED is terminal
/// server-side (S023) and no reopen RPC exists. Top-level + returns a bool so a widget
/// test can drive both the confirm and the cancel path.
Future<bool> showCloseForTodayConfirm(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: ZukaColors.ink1,
      title: Text(
        'Close your stall for today?',
        style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
      ),
      content: Text(
        "This closes your stall for the whole gathering. You can't reopen it here "
        'afterwards — only open, pause, or sold-out can be changed back.',
        style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(
            'Keep it open',
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink4),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(
            // Destructive-confirm colour ruling (F012, 2026-07-17): `error`, not
            // `liveCoral`. Vol 25 Ch4 reserves coral for "currently live" and routes
            // danger to `error`; this close is terminal (CLOSED has no reopen RPC,
            // S023), so it earns danger weight — out-weighing the neutral `ink4`
            // "Keep it open" sibling without touching coral or gold's action-fill.
            'Close for today',
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.error),
          ),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// The commands offered from [currentStatus]: every command whose resulting
/// status differs from the current one. A CLOSED presence is terminal → no
/// commands. Pure + top-level so a test pins the mapping without a widget.
List<VendorStatusCommand> availableCommands(String? currentStatus) {
  if (currentStatus == 'CLOSED') return const [];
  return [
    for (final c in VendorStatusCommand.values)
      if (c.resultingStatus != currentStatus) c,
  ];
}

/// A human label for the raw lifecycle status.
String vendorStatusLabel(String? status) => switch (status) {
      'LIVE' => 'Open now',
      'PAUSED' => 'Paused',
      'SOLD_OUT' => 'Sold out',
      'CLOSED' => 'Closed',
      _ => 'Not open yet',
    };

class _StatusHeadline extends StatelessWidget {
  const _StatusHeadline({required this.status});
  final String? status;

  @override
  Widget build(BuildContext context) {
    // LIVE is the one place coral is legitimate — it means "live right now".
    final live = status == 'LIVE';
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: live ? ZukaColors.liveCoral : ZukaColors.ink3,
          ),
        ),
        const SizedBox(width: ZukaSpacing.sm),
        Text(
          'Your stall — ${vendorStatusLabel(status)}',
          style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
        ),
      ],
    );
  }
}

class _CommandChip extends StatelessWidget {
  const _CommandChip({
    required this.command,
    required this.onTap,
    required this.loading,
  });
  final VendorStatusCommand command;
  final VoidCallback? onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: loading ? null : onTap,
      style: OutlinedButton.styleFrom(
        foregroundColor: ZukaColors.emberGold,
        side: const BorderSide(color: ZukaColors.emberGold),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
        ),
      ),
      child: loading
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2, color: ZukaColors.emberGold),
            )
          : Text(command.label),
    );
  }
}

// ===========================================================================
// Tiers
// ===========================================================================

class _TierList extends ConsumerWidget {
  const _TierList({
    required this.gatheringId,
    required this.tiers,
    required this.vendorContext,
  });
  final String gatheringId;
  final List<OpenVendorTier> tiers;
  final VendorConsoleContext? vendorContext;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final register = ref.watch(vendorRegisterControllerProvider(gatheringId));
    final ctx = vendorContext;
    // Register needs a resolved team AND a terms template to bind to (canRegister).
    // A team with no terms template yet (organiser hasn't published) can browse but
    // not register — the button degrades to the set-up affordance rather than firing
    // with a null terms id.
    final canRegister = ctx != null && ctx.canRegister;

    // The success confirmation / error banner / nothing slot pops between three
    // shapes with no transition otherwise. [FormBannerSlot] (form_banner.dart)
    // already gives the sign-in/sign-up banner an AnimatedSize+AnimatedSwitcher
    // T1 ease — reused here rather than a second implementation of the same
    // "quiet slot" idiom. Each state carries its own key so the switcher treats
    // a change between them as a transition, not a rebuild.
    final Widget? noteSlot;
    if (register.isTerminalSuccess) {
      noteSlot = Padding(
        key: const ValueKey('success'),
        padding: const EdgeInsets.only(bottom: ZukaSpacing.md),
        child: _RegisterConfirmation(state: register),
      );
    } else if (register.phase == RegisterPhase.error &&
        register.error != null) {
      noteSlot = FormBanner(
        key: const ValueKey('error'),
        message: register.error!,
        offline: register.errorIsNetwork,
      );
    } else {
      noteSlot = null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FormBannerSlot(banner: noteSlot),
        for (final tier in tiers) ...[
          _TierRow(
            tier: tier,
            register: register,
            // Register is possible only with a registerable context (team + terms),
            // while no credential is yet held for this gathering, and while no
            // registration is already in flight (disable-on-submit across ALL
            // tier buttons — commit-once holds regardless, this is feedback).
            onRegister: (!canRegister ||
                    register.isTerminalSuccess ||
                    register.phase == RegisterPhase.registering)
                ? null
                : () => ref
                    .read(vendorRegisterControllerProvider(gatheringId).notifier)
                    .register(
                      tierId: tier.tierId,
                      vendorTeamId: ctx.vendorTeamId,
                      termsTemplateId: ctx.termsTemplateId!,
                    ),
            contextResolved: canRegister,
          ),
          const SizedBox(height: ZukaSpacing.sm),
        ],
      ],
    );
  }
}

class _TierRow extends StatelessWidget {
  const _TierRow({
    required this.tier,
    required this.register,
    required this.onRegister,
    required this.contextResolved,
  });
  final OpenVendorTier tier;
  final VendorRegisterState register;
  final VoidCallback? onRegister;
  final bool contextResolved;

  @override
  Widget build(BuildContext context) {
    final registeringThis = register.phase == RegisterPhase.registering &&
        register.tierId == tier.tierId;

    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tier.tierName,
                      style: ZukaTypography.bodyStrong
                          .copyWith(color: ZukaColors.ink5),
                    ),
                    // "N slots left" ONLY for a real count — a null slotsRemaining
                    // (unlimited capacity) shows nothing, never a fabricated number.
                    if (tier.slotsRemaining != null) ...[
                      const SizedBox(height: ZukaSpacing.xs),
                      Text(
                        '${tier.slotsRemaining} ${tier.slotsRemaining == 1 ? 'slot' : 'slots'} left',
                        style: ZukaTypography.caption
                            .copyWith(color: ZukaColors.emberGold),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: ZukaSpacing.sm),
              // The vendor-tier price is always > 0 (S040) — never "Free" here.
              PriceText(tier.priceUgx),
            ],
          ),
          const SizedBox(height: ZukaSpacing.md),
          ZukaButton(
            label: contextResolved ? 'Register' : 'Set up your team to register',
            secondary: true,
            loading: registeringThis,
            onPressed: onRegister,
          ),
        ],
      ),
    );
  }
}

/// The registered moment — success **green**, never coral. A fresh mint shows the
/// credential ref + the amount now owed (the credential is PAYMENT_PENDING; the
/// MoMo/Flutterwave settlement is a separate money-gated session). The
/// already-registered (`23505`) path simply says the team already holds one.
class _RegisterConfirmation extends StatelessWidget {
  const _RegisterConfirmation({required this.state});
  final VendorRegisterState state;

  @override
  Widget build(BuildContext context) {
    final already = state.phase == RegisterPhase.alreadyRegistered;
    final credential = state.credential;
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.success),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_rounded,
                  color: ZukaColors.success, size: 22),
              const SizedBox(width: ZukaSpacing.sm),
              Expanded(
                child: Text(
                  already
                      ? 'Your team already has a credential for this gathering.'
                      : "You're registered as a vendor.",
                  style:
                      ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
                ),
              ),
            ],
          ),
          if (credential != null) ...[
            const SizedBox(height: ZukaSpacing.sm),
            Text(
              credential.ticketRef,
              style: ZukaTypography.data.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.xs),
            Row(
              children: [
                Text(
                  'Due: ',
                  style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                ),
                PriceText(credential.amountUgx),
              ],
            ),
            const SizedBox(height: ZukaSpacing.xs),
            Text(
              'Payment opens soon — your slot is reserved.',
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
          ],
        ],
      ),
    );
  }
}

// ===========================================================================
// Shared small surfaces
// ===========================================================================

/// A calm ink card — an icon + a line of copy — for the vendor surfaces' honest
/// notes and empty states (no raw errors). Public since F032 so the `/vendor` list
/// and hub reuse the console's exact note language.
class VendorStatusNote extends StatelessWidget {
  const VendorStatusNote({super.key, required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: ZukaColors.ink4),
          const SizedBox(width: ZukaSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink5),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyTiers extends StatelessWidget {
  const _EmptyTiers();

  @override
  Widget build(BuildContext context) {
    return const VendorStatusNote(
      icon: Icons.storefront_outlined,
      text: 'No open vendor tiers for this gathering right now.',
    );
  }
}

/// A [VendorStatusNote] + a Retry button — the vendor surfaces' inline error/retry
/// pattern. Public since F032 so the `/vendor` list reuses the console's exact
/// error affordance.
class VendorInlineError extends StatelessWidget {
  const VendorInlineError({super.key, required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VendorStatusNote(icon: Icons.wifi_off_rounded, text: message),
        const SizedBox(height: ZukaSpacing.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ),
      ],
    );
  }
}

Widget _bar(double w, double h) => Container(
      width: w,
      height: h,
      margin: const EdgeInsets.only(bottom: ZukaSpacing.sm),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(6),
      ),
    );

class _StatusCardSkeleton extends StatelessWidget {
  const _StatusCardSkeleton();
  @override
  Widget build(BuildContext context) => _bar(200, 20);
}

class _TierSkeleton extends StatelessWidget {
  const _TierSkeleton();
  @override
  Widget build(BuildContext context) => Column(
        children: [_bar(double.infinity, 96), _bar(double.infinity, 96)],
      );
}
