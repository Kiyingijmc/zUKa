import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../templates/template_picker_screen.dart';

import '../../../core/theme/zuka_colors.dart';
import '../../../core/theme/zuka_spacing.dart';
import '../../../core/theme/zuka_typography.dart';
import '../organiser_providers.dart';
import '../organiser_repository.dart';
import '../widgets/form_banner.dart';
import '../widgets/zuka_button.dart';
import 'poster_media.dart';
import 'poster_providers.dart';
import 'poster_service.dart';

/// Arguments carried to the poster editor (an in-app action, never a deep link).
/// [discoverable] tells the controller whether the current poster can be read via
/// `gathering_detail` (only for a PUBLISHED/ACTIVE/LIVE gathering — a DRAFT's table
/// SELECT is revoked, so it opens straight in add mode).
@immutable
class PosterEditorArgs {
  const PosterEditorArgs({
    required this.gatheringId,
    required this.title,
    required this.discoverable,
  });

  final String gatheringId;
  final String? title;
  final bool discoverable;
}

/// The A-08 "own photo" poster surface: pick → compress → confirm → upload/attach,
/// plus replace and remove (human takedown, ADR-014). **No coral anywhere** — a
/// poster advertises the future, coral means live NOW (no-coral-on-posters law,
/// LIVING_DOC §5). Gold is the action colour; ink is structure; warning/error/info
/// are the system tokens for the over-budget and error states.
class PosterEditorScreen extends ConsumerStatefulWidget {
  const PosterEditorScreen({super.key, required this.args});

  final PosterEditorArgs args;

  @override
  ConsumerState<PosterEditorScreen> createState() => _PosterEditorScreenState();
}

class _PosterEditorScreenState extends ConsumerState<PosterEditorScreen> {
  PosterKey get _key => (
        gatheringId: widget.args.gatheringId,
        discoverable: widget.args.discoverable,
      );

  @override
  void initState() {
    super.initState();
    // Drain any pick recovered at startup after an activity kill (caveat a). This
    // is the only surface that knows which gathering the pick was for.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final lost = PosterService.takeLostPick();
      if (lost != null) {
        ref.read(posterControllerProvider(_key).notifier).ingestLostPick(lost);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(posterControllerProvider(_key));
    final notifier = ref.read(posterControllerProvider(_key).notifier);
    final repo = ref.read(organiserRepositoryProvider);

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Poster',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
      ),
      body: SafeArea(
        child: state.loading
            ? const Center(
                child: CircularProgressIndicator(color: ZukaColors.emberGold))
            : ListView(
                padding: const EdgeInsets.all(ZukaSpacing.lg),
                children: [
                  if (widget.args.title != null) ...[
                    Text(widget.args.title!,
                        style: ZukaTypography.h2
                            .copyWith(color: ZukaColors.ink5)),
                    const SizedBox(height: ZukaSpacing.lg),
                  ],
                  if (state.error != null)
                    FormBanner(message: state.error!, offline: state.offline),
                  ..._body(context, state, notifier, repo),
                ],
              ),
      ),
    );
  }

  List<Widget> _body(
    BuildContext context,
    PosterState state,
    PosterController notifier,
    OrganiserRepository repo,
  ) {
    // Preview: a compressed photo awaiting an explicit confirm.
    if (state.previewing) {
      final p = state.preview!;
      return [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: 4 / 5, // the A-08 hero ratio
            child: Image.memory(p.bytes, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: ZukaSpacing.md),
        _DataCostLine(originalBytes: p.originalBytes, compressedBytes: p.compressedBytes),
        const SizedBox(height: ZukaSpacing.xs),
        Text(
          'Nothing is sent until you tap “Use this photo”.',
          style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3),
        ),
        const SizedBox(height: ZukaSpacing.lg),
        ZukaButton(
          label: state.busy ? (state.busyLabel ?? 'Uploading…') : 'Use this photo',
          loading: state.busy,
          onPressed: notifier.confirmUpload,
        ),
        const SizedBox(height: ZukaSpacing.sm),
        ZukaButton(
          label: 'Choose another',
          secondary: true,
          onPressed: state.busy ? null : notifier.discardPreview,
        ),
      ];
    }

    // Over budget: the photo couldn't compress under the hero budget.
    if (state.overBudget) {
      return [
        const _OverBudgetCard(),
        const SizedBox(height: ZukaSpacing.lg),
        ..._pickButtons(state, notifier, primaryLabel: 'Try another photo'),
      ];
    }

    // Has poster: show it, offer replace / remove.
    if (state.hasPoster) {
      return [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: 4 / 5,
            child: Image.network(
              repo.posterPublicUrl(state.posterPath!),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _brokenPoster(),
            ),
          ),
        ),
        const SizedBox(height: ZukaSpacing.lg),
        ..._pickButtons(state, notifier, primaryLabel: 'Replace poster'),
        const SizedBox(height: ZukaSpacing.sm),
        TextButton.icon(
          onPressed: state.busy ? null : () => _confirmRemove(context, notifier),
          icon: const Icon(Icons.delete_outline, color: ZukaColors.error, size: 18),
          label: Text('Remove poster',
              style: ZukaTypography.body.copyWith(color: ZukaColors.error)),
        ),
      ];
    }

    // Empty: the add offer.
    return [
      Text(
        // Honest scope (RF024-F1): the poster renders on the attendee-facing
        // gathering page (the Detail hero). Feed cards stay text-only for now, so
        // the copy must not promise the feed until that render lands.
        'Make it easier to find. A poster shows on the gathering page — one clear '
        'photo does a lot of work.',
        style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
      ),
      const SizedBox(height: ZukaSpacing.lg),
      ..._pickButtons(state, notifier, primaryLabel: 'Choose from gallery'),
      const SizedBox(height: ZukaSpacing.sm),
      // A-09 / T1 — the alternative door (ADR-037): a ZUKA-designed style,
      // zero design skill, auto-filled from the gathering. No photo required.
      ZukaButton(
        label: 'Use a template',
        secondary: true,
        onPressed: state.busy
            ? null
            : () => context.push(
                  '/host/templates',
                  extra: TemplatePickerArgs(
                    gatheringId: widget.args.gatheringId,
                    title: widget.args.title,
                  ),
                ),
      ),
    ];
  }

  List<Widget> _pickButtons(
    PosterState state,
    PosterController notifier, {
    required String primaryLabel,
  }) {
    return [
      ZukaButton(
        label: state.busy ? (state.busyLabel ?? 'Working…') : primaryLabel,
        loading: state.busy,
        onPressed: () => notifier.pickFrom(ImageSource.gallery),
      ),
      const SizedBox(height: ZukaSpacing.sm),
      ZukaButton(
        label: 'Take a photo',
        secondary: true,
        onPressed: state.busy ? null : () => notifier.pickFrom(ImageSource.camera),
      ),
    ];
  }

  Widget _brokenPoster() => Container(
        height: 160,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: ZukaColors.ink1,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: ZukaColors.ink2),
        ),
        child: Icon(Icons.image_not_supported_outlined,
            color: ZukaColors.ink3, size: 32),
      );

  Future<void> _confirmRemove(
      BuildContext context, PosterController notifier) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ZukaColors.ink1,
        title: Text('Remove this poster?',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        content: Text(
          'The gathering stays live — it just loses its photo. You can add '
          'another any time.',
          style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Keep it',
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Remove',
                style: ZukaTypography.body.copyWith(color: ZukaColors.error)),
          ),
        ],
      ),
    );
    if (ok == true) notifier.removePoster();
  }
}

/// Shown when the poster route is reached with no gathering (a missing `extra` —
/// e.g. a process-death rebuild). Honest dead-end, never a blank screen.
class PosterEditorUnavailable extends StatelessWidget {
  const PosterEditorUnavailable({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Poster',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
      ),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(ZukaSpacing.xl),
            child: Text(
              'Open a gathering from “Your gatherings” to add its poster.',
              textAlign: TextAlign.center,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
          ),
        ),
      ),
    );
  }
}

/// The honest before→after data-cost line (A-08): "2.1 MB → 74 KB — loads 28×
/// faster on 3G". The real byte cost, shown before any data is committed.
class _DataCostLine extends StatelessWidget {
  const _DataCostLine({required this.originalBytes, required this.compressedBytes});

  final int originalBytes;
  final int compressedBytes;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.bolt_outlined, color: ZukaColors.emberGold, size: 18),
        const SizedBox(width: ZukaSpacing.sm),
        Expanded(
          child: Text(
            posterCompressionCopy(originalBytes, compressedBytes),
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
          ),
        ),
      ],
    );
  }
}

/// Shown when a picked photo can't be compressed under the ≤ 80 KB hero budget.
/// It fails gracefully (retry/skip) — never a silent oversized upload. Poster
/// TEMPLATES (A-09) are the intended alternative door, but they're a separate
/// session (render deps not landed), so we point at them without building them.
class _OverBudgetCard extends StatelessWidget {
  const _OverBudgetCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: ZukaColors.warning),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: ZukaColors.warning, size: 18),
          const SizedBox(width: ZukaSpacing.sm),
          Expanded(
            child: Text(
              'That photo is too detailed to shrink small enough for a fast 3G '
              'load. Try a simpler or brighter one.',
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
            ),
          ),
        ],
      ),
    );
  }
}
