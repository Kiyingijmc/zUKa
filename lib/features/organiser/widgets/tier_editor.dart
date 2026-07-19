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
    // §5E tier-name presets (S058). Fetched ONCE per tier-step entry (this
    // widget is the single watcher; rows receive the resolved list). Loading OR
    // error degrades to an empty list → today's plain typable field, never a
    // spinner or a fetch-error banner — the suggestions are an enhancement, not
    // a gate on tier entry.
    final tierNameSuggestions =
        ref.watch(tierNameSuggestionsProvider).valueOrNull ?? const <String>[];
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
                  nameSuggestions: tierNameSuggestions,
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

/// A committed tier in the CREATE flow — view-only here. Name · PriceText ·
/// capacity in plain words.
///
/// Post-S059 an EDIT path exists (`amend_tier`), but it is NOT wired here: in the
/// create flow you just typed these values, so the right fix is to get them right
/// before committing (or Remove an uncommitted row). Amending an ALREADY-live
/// tier's name/price/capacity happens on the dedicated §5E-A "Edit tickets" surface
/// (`TierManagementScreen`, F017), reached from a "Your gatherings" row — not by
/// mutating this in-flow confirmation card. There is still no DELETE RPC.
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
    required this.nameSuggestions,
    required this.onChanged,
    required this.onSubmit,
    required this.onDiscard,
  });

  final TierEntry tier;

  /// The organiser's own past tier names (S058, §5E), resolved once by the
  /// parent [TierEditor]. Empty for a zero-history organiser (or while the fetch
  /// is loading/failed) → the name field renders as today's plain field.
  final List<String> nameSuggestions;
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
  // Owned by this row so the §5E name combobox ([RawAutocomplete]) can drive the
  // field's focus (open/dismiss its suggestion overlay). Unused when there are
  // no suggestions — the field then renders exactly as today.
  final FocusNode _nameFocus = FocusNode();

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _capacity.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _push() =>
      widget.onChanged(_name.text, _price.text, _capacity.text);

  /// Suggestions matching what's typed. Empty query → the full history (so
  /// focusing an empty field reveals every past name); otherwise a
  /// case-insensitive substring match. Never offered on a frozen row.
  Iterable<String> _matchingNames(String typed) {
    if (widget.nameSuggestions.isEmpty) return const Iterable<String>.empty();
    final q = typed.trim().toLowerCase();
    if (q.isEmpty) return widget.nameSuggestions;
    return widget.nameSuggestions
        .where((s) => s.toLowerCase().contains(q));
  }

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
          // §5E name combobox (S058). Free-typing is ALWAYS the primary path —
          // the field wires exactly as today (onChanged/maxLength/error/frozen).
          // When the organiser has past tier names, [RawAutocomplete] offers them
          // as tap-to-fill suggestions (still editable after). With no
          // suggestions the overlay never opens, so a zero-history organiser sees
          // today's plain field, indistinguishable.
          LayoutBuilder(
            builder: (context, constraints) => RawAutocomplete<String>(
              textEditingController: _name,
              focusNode: _nameFocus,
              optionsBuilder: (value) =>
                  frozen ? const Iterable<String>.empty()
                         : _matchingNames(value.text),
              // The controller text is set by RawAutocomplete; push it into the
              // tier model so a tapped suggestion behaves like typed input.
              onSelected: (_) => _push(),
              fieldViewBuilder:
                  (context, controller, focusNode, onFieldSubmitted) =>
                      ZukaTextField(
                label: 'Ticket name',
                controller: controller,
                focusNode: focusNode,
                hint: 'e.g. Early bird, VIP, General entry',
                error: t.nameError,
                enabled: !frozen,
                maxLength: kMaxTierNameLength,
                onChanged: (_) => _push(),
              ),
              optionsViewBuilder: (context, onSelected, options) => Align(
                alignment: Alignment.topLeft,
                child: Material(
                  elevation: 4,
                  color: ZukaColors.ink1,
                  borderRadius: BorderRadius.circular(10),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                        maxHeight: 220, maxWidth: constraints.maxWidth),
                    child: ListView.builder(
                      padding: EdgeInsets.zero,
                      shrinkWrap: true,
                      itemCount: options.length,
                      itemBuilder: (context, i) {
                        final name = options.elementAt(i);
                        return InkWell(
                          onTap: () => onSelected(name),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: ZukaSpacing.md,
                              vertical: ZukaSpacing.sm,
                            ),
                            child: Text(
                              name,
                              style: ZukaTypography.body
                                  .copyWith(color: ZukaColors.ink5),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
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
