import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/price_text.dart';
import 'discovery_providers.dart';
import 'gathering_detail.dart';
import 'widgets/feed_time.dart';

/// §1 → Gathering Detail (`/g/:gatheringId`, F007). Tap a feed card, see the
/// full gathering — title · venue · when · description · ticket tiers — from the
/// one `gathering_detail` RPC (S029), zero-login. It is a READER: it displays
/// tiers and prices, it does not sell or claim (the 3-tap CTA is a later,
/// money-gated build). Chrome-less top-level route (like `/host`) — a focused
/// reading destination, not a tab context; Back returns to the feed.
class GatheringDetailScreen extends ConsumerWidget {
  const GatheringDetailScreen({super.key, required this.gatheringId});

  final String gatheringId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(gatheringDetailProvider(gatheringId));

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        // Never dead-end: pop within the app, else land Pulse (a cold deep
        // link into /g/:id must never exit the app — §9.6 spirit).
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.canPop() ? context.pop() : context.go('/'),
        ),
      ),
      body: SafeArea(
        top: false,
        child: async.when(
          loading: () => const _DetailSkeleton(),
          error: (e, _) => _DetailError(
            message: e is ZukaRpcException
                ? e.userMessage
                : 'Something went wrong — try again.',
            onRetry: () => ref.invalidate(gatheringDetailProvider(gatheringId)),
          ),
          data: (detail) => detail == null
              ? const _NotAvailable()
              : _DetailView(detail: detail),
        ),
      ),
    );
  }
}

/// The loaded gathering. One scroll of honest, present-tense facts.
class _DetailView extends StatelessWidget {
  const _DetailView({required this.detail});
  final GatheringDetail detail;

  @override
  Widget build(BuildContext context) {
    final when = gatheringWhenLabel(detail.startsAt, detail.endsAt);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, 0, ZukaSpacing.md, ZukaSpacing.xxl,
      ),
      children: [
        // Status truth first — a returned row is not necessarily on sale.
        if (detail.isCancelled)
          const _StatusBanner(
            icon: Icons.block,
            color: ZukaColors.error,
            text: 'This gathering was cancelled.',
          )
        else if (detail.isEnded)
          const _StatusBanner(
            icon: Icons.history_rounded,
            color: ZukaColors.ink3,
            text: 'This gathering has ended.',
          ),

        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                detail.title,
                style: ZukaTypography.h1.copyWith(color: ZukaColors.ink5),
              ),
            ),
            if (detail.isLive && !detail.isEnded && !detail.isCancelled) ...[
              const SizedBox(width: ZukaSpacing.sm),
              const _LivePill(),
            ],
          ],
        ),

        const SizedBox(height: ZukaSpacing.md),
        _MetaRow(
          icon: detail.isDigital ? Icons.public : Icons.place_outlined,
          lines: _whereLines(detail),
        ),
        if (when.isNotEmpty) ...[
          const SizedBox(height: ZukaSpacing.sm),
          _MetaRow(icon: Icons.schedule, lines: [when]),
        ],
        if (_kindLine(detail).isNotEmpty) ...[
          const SizedBox(height: ZukaSpacing.sm),
          _MetaRow(icon: Icons.local_activity_outlined, lines: [_kindLine(detail)]),
        ],

        // Description — the field with no reader until now. Shown only when the
        // organiser actually wrote something (no empty box).
        if (detail.hasDescription) ...[
          const SizedBox(height: ZukaSpacing.lg),
          Text(
            detail.description!.trim(),
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink4, height: 1.5),
          ),
        ],

        const SizedBox(height: ZukaSpacing.lg),
        _TicketTiers(tiers: detail.tiers),
      ],
    );
  }

  static List<String> _whereLines(GatheringDetail d) {
    if (d.isDigital && d.venueName == null) return const ['Online'];
    return [
      if (d.venueName != null) d.venueName!,
      if (d.venueAddress != null) d.venueAddress!,
      if (d.venueName == null && d.venueAddress == null) 'Kampala',
    ];
  }

  static String _kindLine(GatheringDetail d) {
    final type = d.type.trim();
    final medium = switch (d.medium) {
      'digital' => 'Online',
      'hybrid' => 'In person + online',
      _ => 'In person',
    };
    final typeLabel = type.isEmpty
        ? ''
        : type[0].toUpperCase() + type.substring(1).toLowerCase();
    if (typeLabel.isEmpty) return medium;
    return '$typeLabel  ·  $medium';
  }
}

/// The ticket tiers block. Lists the returned tiers (the 8 cheapest — never
/// implying a 9th). No claim/buy affordance here: this screen reads, it does
/// not sell (the 3-tap CTA is the next, money-gated session).
class _TicketTiers extends StatelessWidget {
  const _TicketTiers({required this.tiers});
  final List<DetailTier> tiers;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Tickets',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
        const SizedBox(height: ZukaSpacing.sm),
        if (tiers.isEmpty)
          Text(
            "Tickets aren't listed yet.",
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
          )
        else
          for (final tier in tiers) ...[
            _TierRow(tier: tier),
            const SizedBox(height: ZukaSpacing.sm),
          ],
      ],
    );
  }
}

class _TierRow extends StatelessWidget {
  const _TierRow({required this.tier});
  final DetailTier tier;

  @override
  Widget build(BuildContext context) {
    final soldOut = tier.isSoldOut;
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
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tier.name,
                  style: ZukaTypography.bodyStrong.copyWith(
                    color: soldOut ? ZukaColors.ink4 : ZukaColors.ink5,
                  ),
                ),
                // "N left" ONLY for a real 1..10 count. A NULL remaining shows
                // nothing — never a fabricated number (RS029 rule 8).
                if (!soldOut && tier.remaining != null) ...[
                  const SizedBox(height: ZukaSpacing.xs),
                  Text(
                    '${tier.remaining} left',
                    style: ZukaTypography.caption.copyWith(
                      color: ZukaColors.emberGold,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: ZukaSpacing.sm),
          if (soldOut)
            Text(
              'Sold out',
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            )
          else
            // The money renderer, defined once — `0` ⇒ "Free", never "UGX 0".
            PriceText(tier.priceUgx),
        ],
      ),
    );
  }
}

/// An icon + one-or-more text lines — the venue / when / kind rows.
class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.icon, required this.lines});
  final IconData icon;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: ZukaColors.ink4),
        const SizedBox(width: ZukaSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < lines.length; i++) ...[
                if (i > 0) const SizedBox(height: ZukaSpacing.xs),
                Text(
                  lines[i],
                  style: (i == 0 ? ZukaTypography.body : ZukaTypography.caption)
                      .copyWith(color: i == 0 ? ZukaColors.ink5 : ZukaColors.ink4),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.icon,
    required this.color,
    required this.text,
  });
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: ZukaSpacing.md),
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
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

/// LIVE — the one reserved coral, matching the feed's status pill idiom.
class _LivePill extends StatelessWidget {
  const _LivePill();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: ZukaSpacing.sm, vertical: ZukaSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: ZukaColors.liveCoral,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'LIVE',
        style: ZukaTypography.micro.copyWith(color: ZukaColors.midnight),
      ),
    );
  }
}

/// Zero rows — a DRAFT/stale/unknown id. Plain, calm, never a crash or an
/// infinite spinner.
class _NotAvailable extends StatelessWidget {
  const _NotAvailable();

  @override
  Widget build(BuildContext context) {
    return const _CenteredMessage(
      icon: Icons.event_busy_outlined,
      text: "This gathering isn't available.",
    );
  }
}

/// Offline / slow / unclassified — the feed's calm, retry-enabled posture
/// (ADR-021: no blanket auto-retry; a human taps Retry).
class _DetailError extends StatelessWidget {
  const _DetailError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return _CenteredMessage(
      icon: Icons.wifi_off_rounded,
      text: message,
      action: OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  const _CenteredMessage({required this.icon, required this.text, this.action});
  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: ZukaColors.ink3),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              text,
              textAlign: TextAlign.center,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
            if (action != null) ...[
              const SizedBox(height: ZukaSpacing.md),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// A calm placeholder while the one RPC round-trip lands — never a bare spinner
/// (the feed's discipline: skeleton, not a spinner).
class _DetailSkeleton extends StatelessWidget {
  const _DetailSkeleton();

  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h) => Container(
          width: w,
          height: h,
          margin: const EdgeInsets.only(bottom: ZukaSpacing.md),
          decoration: BoxDecoration(
            color: ZukaColors.ink1,
            borderRadius: BorderRadius.circular(6),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: ZukaSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: ZukaSpacing.sm),
          bar(240, 28),
          bar(160, 16),
          bar(120, 16),
          const SizedBox(height: ZukaSpacing.md),
          bar(double.infinity, 64),
          bar(double.infinity, 64),
        ],
      ),
    );
  }
}
