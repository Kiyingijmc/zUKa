import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import 'booth_editor_screen.dart';
import 'vendor_booth_widgets.dart';
import 'vendor_booths_models.dart';
import 'vendor_booths_providers.dart';

/// `/vendor/booths` — the Vendor Booths Manager list (F035 · §17 · A1). The
/// vendor's durable home for their booths (category-typed `menu_template`
/// lineages). A top-level, chrome-less mode like `/host`, entered from the
/// signed-in Account sheet ("Your vendor booths"), DISTINCT from `/vendor` (the
/// F032 "My vendor events" list). Reads `my_vendor_booths()` and the acting
/// company's `get_vendor_company()` cap; every state (loading/first-time/populated/
/// at-cap/error) is reachable and copy-exact to the design.
class BoothsListScreen extends ConsumerWidget {
  const BoothsListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final companiesAsync = ref.watch(vendorBoothsCompaniesProvider);
    final boothsAsync = ref.watch(myVendorBoothsProvider);
    final company = actingBoothCompany(companiesAsync.valueOrNull ?? const []);

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Your booths',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
        actions: [
          if (company != null && company.capKnown)
            Padding(
              padding: const EdgeInsets.only(right: ZukaSpacing.md),
              child: Center(
                child: PlanCapMeter(
                  activeCount: company.activeTemplateCount,
                  maxCount: company.maxActiveTemplates!,
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: boothsAsync.when(
          loading: () => const _BoothsSkeleton(),
          error: (e, _) => _BoothsError(
            error: e,
            onRetry: () {
              ref.invalidate(vendorBoothsCompaniesProvider);
              ref.invalidate(myVendorBoothsProvider);
            },
          ),
          data: (booths) => booths.isEmpty
              ? _EmptyBooths(
                  company: company,
                  onCreate: () => _openNew(context, company),
                )
              : _BoothsList(
                  booths: booths,
                  onTap: (b) => _openEdit(context, company, b),
                  onOverflow: (b) => _openOverflow(context, ref, company, b),
                ),
        ),
      ),
      bottomNavigationBar: _NewBoothBar(
        company: company,
        onCreate: () => _openNew(context, company),
      ),
    );
  }

  // ── Navigation into the editor ──────────────────────────────────────────

  void _openNew(BuildContext context, VendorBoothCompany? c) {
    if (c == null) return; // no acting company → creation is unavailable
    context.push('/vendor/booths/new', extra: BoothEditorArgs(company: c));
  }

  void _openEdit(
    BuildContext context,
    VendorBoothCompany? c,
    VendorBooth booth,
  ) {
    if (c == null) return;
    context.push(
      '/vendor/booths/${booth.templateId}/edit',
      extra: BoothEditorArgs(company: c, booth: booth),
    );
  }

  // ── Overflow sheet + delete (§17 BoothOverflowSheet · DeleteBoothConfirm) ─

  Future<void> _openOverflow(
    BuildContext context,
    WidgetRef ref,
    VendorBoothCompany? company,
    VendorBooth booth,
  ) async {
    final action = await showModalBottomSheet<_BoothAction>(
      context: context,
      backgroundColor: ZukaColors.ink1,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _BoothOverflowSheet(boothName: booth.name),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case _BoothAction.edit:
        _openEdit(context, company, booth);
      case _BoothAction.duplicate:
        if (company != null) {
          context.push(
            '/vendor/booths/new',
            extra: BoothEditorArgs(
                company: company, booth: booth, duplicate: true),
          );
        }
      case _BoothAction.delete:
        await _confirmDelete(context, ref, booth);
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    VendorBooth booth,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: ZukaColors.ink1,
        title: Text('Remove this booth?',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        content: Text(
          '"${booth.name}" will no longer appear in your booths. Its past '
          'history is kept.',
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text('Cancel',
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4)),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text('Delete',
                style: ZukaTypography.bodyStrong
                    .copyWith(color: ZukaColors.error)),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(vendorBoothsRepositoryProvider).deactivateBooth(
            booth.templateId,
          );
      ref.invalidate(myVendorBoothsProvider);
      ref.invalidate(vendorBoothsCompaniesProvider);
      messenger.showSnackBar(
        SnackBar(content: Text('Removed "${booth.name}".')),
      );
    } on ZukaRpcException catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            classifyDeactivateError(e, categoryLocked: booth.categoryLocked),
          ),
        ),
      );
    }
  }
}

enum _BoothAction { edit, duplicate, delete }

/// S4 overflow sheet (§17): Edit · Duplicate · Delete. Delete is `error`-red,
/// separated from the neutral actions (destructive-emphasis).
class _BoothOverflowSheet extends StatelessWidget {
  const _BoothOverflowSheet({required this.boothName});
  final String boothName;

  @override
  Widget build(BuildContext context) {
    Widget row(String label, IconData icon, _BoothAction action,
            {Color? color}) =>
        ListTile(
          leading: Icon(icon, color: color ?? ZukaColors.ink4),
          title: Text(label,
              style: ZukaTypography.body
                  .copyWith(color: color ?? ZukaColors.ink5)),
          onTap: () => Navigator.of(context).pop(action),
        );

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: ZukaSpacing.sm),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(boothName,
                  style: ZukaTypography.micro.copyWith(color: ZukaColors.ink3)),
            ),
          ),
          row('Edit', Icons.edit_outlined, _BoothAction.edit),
          row('Duplicate', Icons.copy_all_outlined, _BoothAction.duplicate),
          row('Delete', Icons.delete_outline_rounded, _BoothAction.delete,
              color: ZukaColors.error),
          const SizedBox(height: ZukaSpacing.sm),
        ],
      ),
    );
  }
}

/// The sticky-bottom primary [+ New booth] (§17). Disabled + explain-why at cap,
/// with the honest upgrade seam — NEVER a fake Upgrade button (plans = sub-project
/// E, not built). Hidden entirely when there is no acting company (creation is
/// unavailable — e.g. offline before the company read lands).
class _NewBoothBar extends StatelessWidget {
  const _NewBoothBar({required this.company, required this.onCreate});
  final VendorBoothCompany? company;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final company = this.company;
    if (company == null) return const SizedBox.shrink();
    final atCap = company.atCap;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (atCap) ...[
              Text(
                "You're using all ${company.maxActiveTemplates} booths on the "
                '${company.plan} plan.',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Text(
                'More booths are coming with vendor plans — for now, edit or '
                'remove a booth to free a slot.',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3),
              ),
              const SizedBox(height: ZukaSpacing.sm),
            ],
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: atCap ? null : onCreate,
                style: FilledButton.styleFrom(
                  backgroundColor: ZukaColors.emberGold,
                  foregroundColor: ZukaColors.midnight,
                  disabledBackgroundColor: ZukaColors.ink2,
                  disabledForegroundColor: ZukaColors.ink4,
                  shape: const RoundedRectangleBorder(
                    borderRadius: BorderRadius.all(Radius.circular(10)),
                  ),
                ),
                child: Text('+ New booth',
                    style: ZukaTypography.bodyStrong.copyWith(
                        color: atCap
                            ? ZukaColors.ink4
                            : ZukaColors.midnight)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BoothsList extends StatelessWidget {
  const _BoothsList({
    required this.booths,
    required this.onTap,
    required this.onOverflow,
  });

  final List<VendorBooth> booths;
  final ValueChanged<VendorBooth> onTap;
  final ValueChanged<VendorBooth> onOverflow;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
          ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.md, ZukaSpacing.xxl),
      itemCount: booths.length,
      itemBuilder: (context, i) {
        final b = booths[i];
        return Padding(
          padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
          child: BoothCard(
            booth: b,
            onTap: () => onTap(b),
            onOverflow: () => onOverflow(b),
          ),
        );
      },
    );
  }
}

/// The empty / first-time state (§17): a storefront glyph + direction (not mood),
/// and the primary [Create your first booth].
class _EmptyBooths extends StatelessWidget {
  const _EmptyBooths({required this.company, required this.onCreate});
  final VendorBoothCompany? company;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.storefront_outlined,
                size: 48, color: ZukaColors.ink3),
            const SizedBox(height: ZukaSpacing.md),
            Text('Set up your first booth.',
                textAlign: TextAlign.center,
                style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
            const SizedBox(height: ZukaSpacing.sm),
            Text(
              'A booth is a menu, product list, or service you bring to '
              'gatherings — build it once, reuse it anywhere.',
              textAlign: TextAlign.center,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
            if (company != null) ...[
              const SizedBox(height: ZukaSpacing.lg),
              SizedBox(
                height: 52,
                child: FilledButton(
                  onPressed: onCreate,
                  style: FilledButton.styleFrom(
                    backgroundColor: ZukaColors.emberGold,
                    foregroundColor: ZukaColors.midnight,
                    shape: const RoundedRectangleBorder(
                      borderRadius: BorderRadius.all(Radius.circular(10)),
                    ),
                  ),
                  child: Text('Create your first booth',
                      style: ZukaTypography.bodyStrong
                          .copyWith(color: ZukaColors.midnight)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The error state: an offline failure is the calm `info` ribbon (§17 offline —
/// a reconnect, not a fault); any other failure is the inline error card. A1 has
/// no local booth cache, so an offline COLD load cannot render "your saved
/// booths" — the ribbon is honest ("reconnect to see your booths"), and caching
/// the library for a true offline read is deferred (§17.10 local-first, later).
class _BoothsError extends StatelessWidget {
  const _BoothsError({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final isNetwork = error is ZukaRpcException && (error as ZukaRpcException).isNetwork;
    final accent = isNetwork ? ZukaColors.info : ZukaColors.error;
    final message = isNetwork
        ? "Offline — reconnect to see your booths."
        : (error is ZukaRpcException
            ? (error as ZukaRpcException).userMessage
            : 'Something went wrong — try again.');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(ZukaSpacing.md),
              decoration: BoxDecoration(
                color: ZukaColors.ink1,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: accent),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    isNetwork
                        ? Icons.cloud_off_rounded
                        : Icons.error_outline_rounded,
                    size: 18,
                    color: accent,
                  ),
                  const SizedBox(width: ZukaSpacing.sm),
                  Expanded(
                    child: Text(message,
                        style: ZukaTypography.caption
                            .copyWith(color: ZukaColors.ink5)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: ZukaSpacing.md),
            TextButton(
              onPressed: onRetry,
              child: Text('Retry',
                  style: ZukaTypography.bodyStrong
                      .copyWith(color: ZukaColors.emberGold)),
            ),
          ],
        ),
      ),
    );
  }
}

class _BoothsSkeleton extends StatelessWidget {
  const _BoothsSkeleton();
  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h) => Container(
          width: w,
          height: h,
          margin: const EdgeInsets.only(bottom: ZukaSpacing.sm),
          decoration: BoxDecoration(
            color: ZukaColors.ink1,
            borderRadius: BorderRadius.circular(6),
          ),
        );
    return Padding(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          bar(140, 20),
          bar(double.infinity, 84),
          bar(double.infinity, 84),
          bar(double.infinity, 84),
        ],
      ),
    );
  }
}
