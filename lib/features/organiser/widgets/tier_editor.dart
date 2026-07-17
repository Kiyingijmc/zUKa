import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../../../core/widgets/price_text.dart';
import '../models.dart';
import '../organiser_providers.dart';
import 'form_banner.dart';
import 'form_fields.dart';
import 'zuka_button.dart';

/// The tier step (F006) — sits inside `GoLivePhase.ready`, after `create_gathering`
/// returns and before publish/go-live. The organiser adds 1–8 ticket tiers
/// (name · price · capacity), or Skips to a single free "General entry" tier
/// (ruling (A)). Every write goes through [GoLiveController.submitTier]'s
/// commit-once path; this widget only collects input and renders row state.
class TierEditor extends ConsumerStatefulWidget {
  const TierEditor({super.key});

  @override
  ConsumerState<TierEditor> createState() => _TierEditorState();
}

class _TierEditorState extends ConsumerState<TierEditor> {
  String? _hint;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(goLiveControllerProvider);
    final controller = ref.read(goLiveControllerProvider.notifier);
    final tiers = state.tiers;
    final committed = tiers.where((t) => t.isCommitted).toList();
    final editable = tiers.where((t) => !t.isCommitted).toList();
    final canAdd = tiers.length < kMaxTiersPerGathering;
    final anyBusy = tiers.any((t) => t.isBusy);

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(ZukaSpacing.lg),
            children: [
              Text(
                'Ticket tiers',
                style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                'Set what people can buy or claim. Enter 0 for a free tier. '
                'Up to $kMaxTiersPerGathering tiers.',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.md),
              if (_hint != null) ...[
                FormBanner(message: _hint!),
                const SizedBox(height: ZukaSpacing.md),
              ],
              for (final t in committed) ...[
                _CommittedTierCard(tier: t),
                const SizedBox(height: ZukaSpacing.sm),
              ],
              for (final t in editable) ...[
                _EditableTierRow(
                  key: ValueKey(t.key),
                  tier: t,
                  onChanged: (name, price, cap) => controller.editTier(
                    t.key,
                    name: name,
                    priceText: price,
                    capacityText: cap,
                  ),
                  onSubmit: () {
                    setState(() => _hint = null);
                    controller.submitTier(t.key);
                  },
                  onDiscard: () => controller.discardTier(t.key),
                ),
                const SizedBox(height: ZukaSpacing.md),
              ],
              if (canAdd)
                TextButton.icon(
                  onPressed:
                      anyBusy ? null : () => controller.addTierRow(),
                  icon: const Icon(Icons.add, color: ZukaColors.emberGold),
                  label: Text(
                    editable.isEmpty && committed.isEmpty
                        ? 'Add a ticket tier'
                        : 'Add another tier',
                    style: ZukaTypography.body
                        .copyWith(color: ZukaColors.emberGold),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            children: [
              ZukaButton(
                label: committed.isEmpty ? 'Done' : 'Done — continue',
                onPressed: anyBusy
                    ? null
                    : () {
                        final ok = controller.finishTierStep();
                        if (!ok) {
                          setState(() => _hint =
                              'Add or remove the tier you’re still editing '
                              'first.');
                        }
                      },
              ),
              // Skip creates the default free tier (ruling (A)). Only offered
              // while nothing is committed — and it says exactly what it does,
              // so it never reads as a silent blank "Skip" (R1 honesty).
              if (!state.hasCommittedTier) ...[
                const SizedBox(height: ZukaSpacing.sm),
                ZukaButton(
                  label: 'Skip — free entry, anyone can claim a ticket',
                  secondary: true,
                  onPressed:
                      anyBusy ? null : () => controller.skipTierStep(),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A committed tier — locked (no edit/delete RPC exists). Name · PriceText ·
/// capacity in plain words.
class _CommittedTierCard extends StatelessWidget {
  const _CommittedTierCard({required this.tier});
  final TierEntry tier;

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
        children: [
          const Icon(Icons.check_circle,
              color: ZukaColors.success, size: 18),
          const SizedBox(width: ZukaSpacing.sm),
          Expanded(
            child: Text(
              tier.name.trim(),
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
            ),
          ),
          Text(
            tier.capacity == null ? 'Unlimited' : '${tier.capacity} tickets',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
          ),
          const SizedBox(width: ZukaSpacing.md),
          PriceText(tier.priceUgx ?? 0),
        ],
      ),
    );
  }
}

/// One editable tier row. Owns its own controllers (initialised from the
/// immutable [TierEntry]); pushes text up on change and renders the row's
/// field/row errors and its committing spinner.
class _EditableTierRow extends StatefulWidget {
  const _EditableTierRow({
    super.key,
    required this.tier,
    required this.onChanged,
    required this.onSubmit,
    required this.onDiscard,
  });

  final TierEntry tier;
  final void Function(String name, String price, String capacity) onChanged;
  final VoidCallback onSubmit;
  final VoidCallback onDiscard;

  @override
  State<_EditableTierRow> createState() => _EditableTierRowState();
}

class _EditableTierRowState extends State<_EditableTierRow> {
  late final TextEditingController _name =
      TextEditingController(text: widget.tier.name);
  late final TextEditingController _price =
      TextEditingController(text: widget.tier.priceText);
  late final TextEditingController _capacity =
      TextEditingController(text: widget.tier.capacityText);

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _capacity.dispose();
    super.dispose();
  }

  void _push() =>
      widget.onChanged(_name.text, _price.text, _capacity.text);

  @override
  Widget build(BuildContext context) {
    final t = widget.tier;
    final busy = t.isBusy;
    // Retry-only (RS048-F1): the write may have landed, so this row is frozen at
    // the values that were sent — [Try again] is the only affordance. The
    // controller enforces it too (editTier/discardTier no-op); this is the visible
    // half, so the organiser is never invited to type an edit that can't take.
    final frozen = busy || t.isRetryOnly;
    // Digits-only at the IME as a belt to the parser's braces (the parser in
    // models.dart is the final authority — this only stops most bad input early).
    final digitsOnly = [FilteringTextInputFormatter.digitsOnly];

    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: t.status == TierStatus.failed
                ? ZukaColors.error
                : ZukaColors.ink2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (t.error != null) ...[
            FormBanner(message: t.error!, offline: t.errorIsNetwork),
            const SizedBox(height: ZukaSpacing.sm),
          ],
          ZukaTextField(
            label: 'Ticket name',
            controller: _name,
            hint: 'e.g. Early bird, VIP, General entry',
            error: t.nameError,
            enabled: !frozen,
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
                  error: t.priceError,
                  enabled: !frozen,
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
                  hint: 'blank = ∞',
                  error: t.capacityError,
                  enabled: !frozen,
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
                  label: t.status == TierStatus.failed
                      ? 'Try again'
                      : 'Add this tier',
                  loading: busy,
                  onPressed: busy ? null : widget.onSubmit,
                ),
              ),
              // No Remove on a retry-only row: the tier may exist server-side, so
              // removing it would hide a real tier and let the replacement row
              // duplicate it under a new key (RS048-F1).
              if (!t.isRetryOnly) ...[
                const SizedBox(width: ZukaSpacing.sm),
                TextButton(
                  onPressed: busy ? null : widget.onDiscard,
                  child: Text('Remove',
                      style: ZukaTypography.caption
                          .copyWith(color: ZukaColors.ink3)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
