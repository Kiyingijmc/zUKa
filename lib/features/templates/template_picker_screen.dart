import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../organiser/widgets/zuka_button.dart';
import 'template_fill.dart';
import 'template_providers.dart';
import 'template_renderer.dart';
import 'template_repository.dart';

/// Arguments for the A-09 template door (an in-app action, never a deep link).
@immutable
class TemplatePickerArgs {
  const TemplatePickerArgs({required this.gatheringId, this.title});

  final String gatheringId;
  final String? title;
}

/// The A-09 "Use a template" door — the alternative to the S057 "own photo" door.
/// Shows each ZUKA-authored poster style as a live on-device preview, filled with
/// this gathering's real title; tapping one binds it via the organiser-gated RPC.
///
/// No coral anywhere (the previews are [TemplateRenderer], which enforces the
/// A-09 law). No functional QR — a template only ever carries the deep-link magnet.
class TemplatePickerScreen extends ConsumerWidget {
  const TemplatePickerScreen({super.key, required this.args});

  final TemplatePickerArgs args;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final templates = ref.watch(posterTemplatesProvider);

    return Scaffold(
      backgroundColor: ZukaColors.ink0,
      appBar: AppBar(
        backgroundColor: ZukaColors.ink0,
        foregroundColor: ZukaColors.ink5,
        title: Text('Choose a style', style: ZukaTypography.h2),
      ),
      body: templates.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: ZukaColors.emberGold),
        ),
        error: (_, _) => _Message(
          text: "Couldn't load styles. Check your connection and try again.",
          onRetry: () => ref.invalidate(posterTemplatesProvider),
        ),
        data: (list) => list.isEmpty
            ? const _Message(text: 'No styles are available yet.')
            : ListView.separated(
                padding: const EdgeInsets.all(ZukaSpacing.md),
                itemCount: list.length,
                separatorBuilder: (_, _) => const SizedBox(height: ZukaSpacing.lg),
                itemBuilder: (context, i) => _TemplateCard(
                  template: list[i],
                  data: {'gathering.title': args.title},
                  onTap: () => _openCustomize(context, ref, list[i]),
                ),
              ),
      ),
    );
  }

  /// T4a — the bounded editor (Model B): a customize sheet lets the organiser edit the
  /// one editable slot (the headline) inside brand rails, then apply. The sheet returns
  /// the chosen headline, or null if dismissed without applying.
  Future<void> _openCustomize(
    BuildContext context,
    WidgetRef ref,
    ResourceTemplate template,
  ) async {
    final headline = await showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ZukaColors.ink1,
      builder: (_) => _CustomizeSheet(template: template, initialTitle: args.title),
    );
    if (headline == null) return; // dismissed, no change
    if (!context.mounted) return;

    // Only persist a fill when the organiser actually changed the headline from the
    // gathering's own title — otherwise leave fill empty so the auto-fill stays live.
    final trimmed = headline.trim();
    final custom = trimmed.isNotEmpty && trimmed != (args.title ?? '').trim();
    await _apply(context, ref, template, fill: custom ? {'title': trimmed} : const {});
  }

  Future<void> _apply(
    BuildContext context,
    WidgetRef ref,
    ResourceTemplate template, {
    required Map<String, String> fill,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await ref.read(templateRepositoryProvider).setGatheringResource(
            gatheringId: args.gatheringId,
            resourceType: 'poster',
            templateId: template.id,
            fill: fill,
          );
      messenger.showSnackBar(
        const SnackBar(content: Text('Style applied to your gathering.')),
      );
      navigator.pop(true);
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't apply that style. Try again.")),
      );
    }
  }
}

/// The bounded-edit sheet (T4a, Model B). A live preview over a single editable slot —
/// the headline, capped at the spec's maxLen. Typography, spacing, colour and the QR
/// zone are NOT editable (brand law stays structural). Pops with the entered headline.
class _CustomizeSheet extends StatefulWidget {
  const _CustomizeSheet({required this.template, required this.initialTitle});

  final ResourceTemplate template;
  final String? initialTitle;

  @override
  State<_CustomizeSheet> createState() => _CustomizeSheetState();
}

class _CustomizeSheetState extends State<_CustomizeSheet> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialTitle ?? '');

  int get _maxLen =>
      widget.template.spec.slotById('title')?.maxLen ?? 60;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: ZukaSpacing.md,
        right: ZukaSpacing.md,
        top: ZukaSpacing.lg,
        bottom: MediaQuery.viewInsetsOf(context).bottom + ZukaSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Make it yours', style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
          const SizedBox(height: ZukaSpacing.md),
          // Live preview — updates as the headline is typed.
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 200),
              child: ValueListenableBuilder<TextEditingValue>(
                valueListenable: _controller,
                builder: (_, value, _) => TemplateRenderer(
                  spec: widget.template.spec,
                  fill: TemplateFill(
                    value.text.trim().isEmpty ? const {} : {'title': value.text.trim()},
                  ),
                  data: {'gathering.title': widget.initialTitle},
                ),
              ),
            ),
          ),
          const SizedBox(height: ZukaSpacing.lg),
          TextField(
            controller: _controller,
            maxLength: _maxLen,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
            decoration: const InputDecoration(
              labelText: 'Headline',
              helperText: 'Leave as-is to use your gathering title.',
            ),
          ),
          const SizedBox(height: ZukaSpacing.sm),
          ZukaButton(
            label: 'Use this style',
            onPressed: () => Navigator.of(context).pop(_controller.text),
          ),
        ],
      ),
    );
  }
}

class _TemplateCard extends StatelessWidget {
  const _TemplateCard({
    required this.template,
    required this.data,
    required this.onTap,
  });

  final ResourceTemplate template;
  final Map<String, String?> data;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // The preview is an opaque painted surface (RepaintBoundary + DecoratedBox),
    // so a plain wrapping InkWell would splash on the ancestor Material —
    // UNDER the preview, i.e. invisibly. The transparent Material overlay puts
    // the pressed ink ABOVE the card, so the main tappable of this screen
    // visibly responds (and keeps InkWell's button semantics).
    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: TemplateRenderer(
                spec: template.spec,
                fill: const TemplateFill({}),
                data: data,
              ),
            ),
            const SizedBox(height: ZukaSpacing.sm),
            Text(template.name, style: ZukaTypography.body.copyWith(color: ZukaColors.ink5)),
          ],
        ),
        Positioned.fill(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4)),
            if (onRetry != null) ...[
              const SizedBox(height: ZukaSpacing.md),
              TextButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ],
        ),
      ),
    );
  }
}
