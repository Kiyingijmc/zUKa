import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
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
                  onTap: () => _choose(context, ref, list[i]),
                ),
              ),
      ),
    );
  }

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    ResourceTemplate template,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await ref.read(templateRepositoryProvider).setGatheringResource(
            gatheringId: args.gatheringId,
            resourceType: 'poster',
            templateId: template.id,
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Column(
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
