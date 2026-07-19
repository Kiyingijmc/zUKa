import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/price_text.dart';
import 'models.dart';
import 'organiser_providers.dart';
import 'widgets/form_banner.dart';
import 'widgets/form_fields.dart';
import 'widgets/zuka_button.dart';

/// §5E-A "Edit tickets" — amend an EXISTING committed tier's name/price/capacity
/// on a live gathering (F017), consuming `amend_tier` (S059). Reached from a
/// "Your gatherings" row's **[Edit tickets]** affordance (recovery surface, not a
/// dashboard — ADR-027: this fixes YOUR OWN gathering's listed price/capacity, it
/// shows no attendee/revenue data).
///
/// It loads the organiser's own active tiers via an RLS-scoped `gathering_tier`
/// read (the only surface that carries raw `capacity` + `tickets_sold`), then lets
/// them edit each in place. The three S059 guards — capacity floor, no free↔paid
/// crossing, and "can't clear a finite capacity back to unlimited" — are enforced
/// client-side as honest field copy (never a raw `23514`); the server is the
/// backstop. Money-free: a listed-price change moves no funds and never touches an
/// already-issued ticket's price (NPS Act 2020 — ZUKA is not an aggregator).
class TierManagementScreen extends ConsumerWidget {
  const TierManagementScreen({super.key, required this.gathering});

  /// The gathering whose tiers are being amended (carried via `extra` from the
  /// "Your gatherings" row — an in-app action, never a deep link).
  final MyGathering gathering;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(tierAmendControllerProvider(gathering.id));
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Edit tickets',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
      ),
      body: SafeArea(child: _body(context, ref, state)),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, TierAmendState state) {
    if (state.loading) return const _ListSkeleton();
    if (state.hasLoadError) {
      return _ErrorState(
        message: state.loadError!,
        offline: state.loadErrorOffline,
        onRetry: () =>
            ref.read(tierAmendControllerProvider(gathering.id).notifier).reload(),
      );
    }
    if (state.rows.isEmpty) return const _EmptyState();

    return ListView(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      children: [
        Text(gathering.title,
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
            maxLines: 2, overflow: TextOverflow.ellipsis),
        const SizedBox(height: ZukaSpacing.xs),
        Text(
          'Fix a listed price, name or capacity. Changes apply to future sales — '
          'tickets already issued keep the price they were bought at.',
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
        const SizedBox(height: ZukaSpacing.md),
        for (final row in state.rows) ...[
          _AmendTierCard(
            key: ValueKey(row.tier.id),
            gatheringId: gathering.id,
            row: row,
          ),
          const SizedBox(height: ZukaSpacing.sm),
        ],
      ],
    );
  }
}

/// One tier card. The "reopened-context equivalent" of the create-flow
/// CommittedTierCard, now WITH an edit affordance. VIEW → the settled values +
/// **[Edit]**; EDITING/SAVING → the inline edit form.
class _AmendTierCard extends ConsumerWidget {
  const _AmendTierCard(
      {super.key, required this.gatheringId, required this.row});

  final String gatheringId;
  final AmendRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final editing = row.isEditing || row.isSaving;
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: editing
          ? _AmendEditForm(
              key: ValueKey('edit-${row.tier.id}'),
              gatheringId: gatheringId,
              row: row,
            )
          : _viewMode(context, ref),
    );
  }

  Widget _viewMode(BuildContext context, WidgetRef ref) {
    final tier = row.tier;
    final cap =
        tier.capacity == null ? 'Unlimited' : '${tier.capacity} tickets';
    final capLine = tier.ticketsSold > 0 ? '$cap · ${tier.ticketsSold} sold' : cap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.confirmation_num_outlined,
                color: ZukaColors.ink4, size: 18),
            const SizedBox(width: ZukaSpacing.sm),
            Expanded(
              child: Text(tier.name.trim(),
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink5)),
            ),
            const SizedBox(width: ZukaSpacing.md),
            PriceText(tier.priceUgx),
          ],
        ),
        const SizedBox(height: ZukaSpacing.xs),
        Row(
          children: [
            Expanded(
              child: Text(capLine,
                  style:
                      ZukaTypography.caption.copyWith(color: ZukaColors.ink3)),
            ),
            TextButton.icon(
              onPressed: () => ref
                  .read(tierAmendControllerProvider(gatheringId).notifier)
                  .startEdit(tier.id),
              icon: const Icon(Icons.edit, color: ZukaColors.emberGold, size: 16),
              label: Text('Edit',
                  style: ZukaTypography.caption
                      .copyWith(color: ZukaColors.emberGold)),
            ),
          ],
        ),
      ],
    );
  }
}

/// The inline edit form for one tier. Owns its own TextEditingControllers, seeded
/// once from the tier's authoritative values (it is only mounted while editing).
/// Pushes text up on change; reads field/row errors back from the [AmendRow]. The
/// same commit/frozen-while-busy shape as the create-flow `_EditableTierRow`.
class _AmendEditForm extends ConsumerStatefulWidget {
  const _AmendEditForm({
    super.key,
    required this.gatheringId,
    required this.row,
  });

  final String gatheringId;
  final AmendRow row;

  @override
  ConsumerState<_AmendEditForm> createState() => _AmendEditFormState();
}

class _AmendEditFormState extends ConsumerState<_AmendEditForm> {
  late final TextEditingController _name =
      TextEditingController(text: widget.row.tier.name);
  late final TextEditingController _price =
      TextEditingController(text: widget.row.tier.priceUgx.toString());
  late final TextEditingController _capacity = TextEditingController(
      text: widget.row.tier.capacity?.toString() ?? '');

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _capacity.dispose();
    super.dispose();
  }

  void _push() => ref
      .read(tierAmendControllerProvider(widget.gatheringId).notifier)
      .editField(widget.row.tier.id,
          name: _name.text,
          priceText: _price.text,
          capacityText: _capacity.text);

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final busy = row.isSaving;
    final tier = row.tier;
    final controller =
        ref.read(tierAmendControllerProvider(widget.gatheringId).notifier);
    final digitsOnly = [FilteringTextInputFormatter.digitsOnly];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (row.rowError != null) ...[
          FormBanner(message: row.rowError!, offline: row.rowErrorOffline),
          const SizedBox(height: ZukaSpacing.sm),
        ],
        ZukaTextField(
          label: 'Ticket name',
          controller: _name,
          hint: 'e.g. Early bird, VIP, General entry',
          error: row.nameError,
          enabled: !busy,
          maxLength: kMaxTierNameLength,
          onChanged: (_) => _push(),
        ),
        const SizedBox(height: ZukaSpacing.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ZukaTextField(
                label: 'Price (UGX)',
                controller: _price,
                hint: '0 = free',
                error: row.priceError,
                enabled: !busy,
                keyboardType: TextInputType.number,
                inputFormatters: digitsOnly,
                onChanged: (_) => _push(),
              ),
            ),
            const SizedBox(width: ZukaSpacing.sm),
            Expanded(
              child: ZukaTextField(
                label: 'Capacity',
                controller: _capacity,
                // A finite tier can't be cleared to unlimited (S059) — say so in
                // the hint so blank never reads as an offered path.
                hint: tier.hasFiniteCapacity ? 'tickets' : 'blank = ∞',
                error: row.capacityError,
                enabled: !busy,
                keyboardType: TextInputType.number,
                inputFormatters: digitsOnly,
                onChanged: (_) => _push(),
              ),
            ),
          ],
        ),
        const SizedBox(height: ZukaSpacing.sm),
        Row(
          children: [
            Expanded(
              child: ZukaButton(
                label: 'Save changes',
                loading: busy,
                onPressed:
                    busy ? null : () => controller.submitAmend(tier.id),
              ),
            ),
            const SizedBox(width: ZukaSpacing.sm),
            TextButton(
              onPressed: busy ? null : () => controller.cancelEdit(tier.id),
              child: Text('Cancel',
                  style:
                      ZukaTypography.caption.copyWith(color: ZukaColors.ink3)),
            ),
          ],
        ),
      ],
    );
  }
}

/// Route fallback when `/host/tiers` is reached with no gathering in `extra`
/// (shouldn't happen — it is always pushed with a row; a deep link has no way to
/// carry one). Honest, never a crash.
class TierManagementUnavailable extends StatelessWidget {
  const TierManagementUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Edit tickets',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
      ),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(ZukaSpacing.xl),
            child: Text(
              'Open this from one of your gatherings.',
              textAlign: TextAlign.center,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
          ),
        ),
      ),
    );
  }
}

/// Loading skeleton — never a bare spinner (Africa-first).
class _ListSkeleton extends StatelessWidget {
  const _ListSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      children: [
        for (var i = 0; i < 3; i++) ...[
          Container(
            margin: const EdgeInsets.only(bottom: ZukaSpacing.sm),
            height: 72,
            decoration: BoxDecoration(
              color: ZukaColors.ink1,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: ZukaColors.ink2),
            ),
          ),
        ],
      ],
    );
  }
}

/// Empty — rare (the affordance only shows when tier_count > 0), but a live read
/// that returns nothing lands here. Honest, never blank.
class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: ZukaSpacing.xxl),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            children: [
              Icon(Icons.confirmation_num_outlined,
                  size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                'No ticket tiers to edit here.',
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Error — offline (retry) vs a hard failure. Same shape/copy as the
/// "Your gatherings" error state.
class _ErrorState extends StatelessWidget {
  const _ErrorState({
    required this.message,
    required this.offline,
    required this.onRetry,
  });
  final String message;
  final bool offline;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: ZukaSpacing.xxl),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            children: [
              Icon(offline ? Icons.wifi_off_rounded : Icons.error_outline,
                  size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                message,
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.md),
              OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ),
        ),
      ],
    );
  }
}
