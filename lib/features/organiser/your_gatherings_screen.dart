import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../discovery/widgets/band_header.dart';
import 'models.dart';
import 'organiser_providers.dart';
import 'poster/poster_editor_screen.dart';
import 'widgets/gathering_status_pill.dart';

/// §5 "Your gatherings" — the organiser recovery surface (Hosting A2, F014).
/// Lists the caller's OWN gatherings (`list_my_gatherings()`) so an organiser
/// whose app crashed after create, or who published without going live, has a
/// way back. **Recovery surface, NOT a dashboard (ADR-027 fence):** no edit, no
/// delete, no analytics, no attendee counts — just find a gathering and finish.
///
/// Reached from the Hosting entry when the organiser has ≥1 gathering (the fork
/// lives in `HostScreen`); a row tap resumes the existing §5C Ready screen for
/// recoverable states, or opens the public reader for a live/finished one.
class YourGatheringsScreen extends ConsumerWidget {
  const YourGatheringsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myGatheringsProvider);
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text('Your gatherings',
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5)),
        actions: [
          TextButton.icon(
            onPressed: () => _openCreate(context, ref),
            icon: const Icon(Icons.add, color: ZukaColors.emberGold, size: 20),
            label: Text('New',
                style: ZukaTypography.caption
                    .copyWith(color: ZukaColors.emberGold)),
          ),
        ],
      ),
      body: SafeArea(
        child: async.when(
          loading: () => const _ListSkeleton(),
          error: (e, _) => _ErrorState(
            error: e,
            onRetry: () => ref.invalidate(myGatheringsProvider),
          ),
          data: (list) => list.isEmpty
              ? _EmptyState(onCreate: () => _openCreate(context, ref))
              : _GatheringList(
                  list: list,
                  onOpen: (g) => _open(context, ref, g),
                  onManageTiers: (g) => _manageTiers(context, ref, g),
                  onPoster: (g) => _poster(context, g),
                  onSetUpGate: (g) => _setUpGate(context, g),
                ),
        ),
      ),
    );
  }

  /// Row tap. A recoverable gathering (DRAFT/PUBLISHED/ACTIVE) resumes the §5C
  /// Ready screen (the [Go Live] recovery path); a LIVE or terminal one opens the
  /// existing public reader — it is already live or done, nothing to "go live".
  /// After a resume returns, re-resolve the list so a status change is reflected.
  void _open(BuildContext context, WidgetRef ref, MyGathering g) {
    if (g.isRecoverable) {
      context.push('/host/resume', extra: g).then((_) {
        if (context.mounted) ref.invalidate(myGatheringsProvider);
      });
    } else {
      context.push('/g/${g.id}');
    }
  }

  /// "+ New gathering" — one tap back to Create, then re-resolve on return so a
  /// freshly-created gathering appears in the list.
  void _openCreate(BuildContext context, WidgetRef ref) {
    context.push('/host/create').then((_) {
      if (context.mounted) ref.invalidate(myGatheringsProvider);
    });
  }

  /// "Edit tickets" (F017 · §5E-A) — amend an existing tier's name/price/capacity
  /// on this gathering. A secondary affordance that does NOT change the row's
  /// primary tap; offered only when [MyGathering.canManageTiers]. On return,
  /// re-resolve the list so an amended tier_count (unchanged here, but a future
  /// deactivate could move it) and any status drift are reflected.
  void _manageTiers(BuildContext context, WidgetRef ref, MyGathering g) {
    context.push('/host/tiers', extra: g).then((_) {
      if (context.mounted) ref.invalidate(myGatheringsProvider);
    });
  }

  /// "Poster" (F024 · A-08) — open the own-photo surface for this gathering. A
  /// quiet, non-nagging entry point (mirrors the live-confirmation offer); poster
  /// changes don't touch any `list_my_gatherings` field, so no re-resolve on return.
  void _poster(BuildContext context, MyGathering g) {
    context.push(
      '/host/poster',
      extra: PosterEditorArgs(
        gatheringId: g.id,
        title: g.title,
        discoverable: g.isDiscoverable,
      ),
    );
  }

  /// "Set up gate" (F027 · §10.2) — open the scanner hand-off for this gathering.
  /// Offered only when [MyGathering.canSetUpGate]; a distinct nested action that
  /// does NOT change the row's primary tap. Creating/closing a gate touches no
  /// `list_my_gatherings` field, so no re-resolve on return.
  void _setUpGate(BuildContext context, MyGathering g) {
    context.push('/host/gate', extra: g);
  }
}

/// The populated list — server-ordered rows, grouped under section headers
/// (live → upcoming → draft → past). Grouping is a STABLE partition that
/// preserves the server's within-section order; it never re-sorts (RPC contract
/// §6 forbids client re-sorting).
class _GatheringList extends StatelessWidget {
  const _GatheringList({
    required this.list,
    required this.onOpen,
    required this.onManageTiers,
    required this.onPoster,
    required this.onSetUpGate,
  });

  final List<MyGathering> list;
  final void Function(MyGathering) onOpen;
  final void Function(MyGathering) onManageTiers;
  final void Function(MyGathering) onPoster;
  final void Function(MyGathering) onSetUpGate;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final grouped = <MyGatheringSection, List<MyGathering>>{};
    for (final g in list) {
      grouped.putIfAbsent(g.section(now), () => <MyGathering>[]).add(g);
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: ZukaSpacing.xxl),
      children: [
        // Fixed section order == the server's row order (enum declaration order).
        for (final section in MyGatheringSection.values)
          if (grouped[section] case final rows?) ...[
            BandHeader(
              title: section.header,
              live: section == MyGatheringSection.live,
            ),
            for (final g in rows)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    ZukaSpacing.md, 0, ZukaSpacing.md, ZukaSpacing.md),
                child: _GatheringRow(
                  gathering: g,
                  onTap: () => onOpen(g),
                  onManageTiers:
                      g.canManageTiers ? () => onManageTiers(g) : null,
                  onPoster: g.canAddPoster ? () => onPoster(g) : null,
                  onSetUpGate: g.canSetUpGate ? () => onSetUpGate(g) : null,
                ),
              ),
          ],
      ],
    );
  }
}

/// One gathering row. Existing shared components only: the [GatheringStatusPill]
/// (coral for LIVE, neutral words otherwise) + plain text. This is a plain
/// tappable card shell, NOT the polymorphic feed [FeedItemCard] — the recovery
/// surface has its own minimal, no-price/no-distance row.
class _GatheringRow extends StatelessWidget {
  const _GatheringRow({
    required this.gathering,
    required this.onTap,
    this.onManageTiers,
    this.onPoster,
    this.onSetUpGate,
  });

  final MyGathering gathering;
  final VoidCallback onTap;

  /// "Edit tickets" (F017) — non-null only when [MyGathering.canManageTiers].
  /// A secondary action inside the card; the card's own tap stays [onTap].
  final VoidCallback? onManageTiers;

  /// "Poster" (F024 · A-08) — non-null only when [MyGathering.canAddPoster]. A
  /// secondary action inside the card; the card's own tap stays [onTap].
  final VoidCallback? onPoster;

  /// "Set up gate" (F027 · §10.2) — non-null only when [MyGathering.canSetUpGate].
  /// A secondary action inside the card; the card's own tap stays [onTap].
  final VoidCallback? onSetUpGate;

  @override
  Widget build(BuildContext context) {
    final g = gathering;
    return Material(
      color: ZukaColors.ink1,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: ZukaColors.ink2),
          ),
          padding: const EdgeInsets.all(ZukaSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      g.title,
                      style:
                          ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: ZukaSpacing.sm),
                  GatheringStatusPill(status: g.status),
                ],
              ),
              const SizedBox(height: ZukaSpacing.sm),
              Text(
                [
                  g.venueName ?? 'No venue',
                  _fmtDate(g.startsAt),
                ].join('  ·  '),
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: ZukaSpacing.xs),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _tierLine(g.tierCount),
                      style: ZukaTypography.micro
                          .copyWith(color: ZukaColors.ink3),
                    ),
                  ),
                  // "Set up gate" — the scanner hand-off entry (F027 · §10.2),
                  // shown once the gathering has tickets and is live/upcoming. The
                  // live-door action reads first among the row's secondary taps.
                  if (onSetUpGate != null)
                    TextButton.icon(
                      onPressed: onSetUpGate,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: ZukaSpacing.sm),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.qr_code_scanner,
                          color: ZukaColors.emberGold, size: 14),
                      label: Text('Set up gate',
                          style: ZukaTypography.micro
                              .copyWith(color: ZukaColors.emberGold)),
                    ),
                  // "Poster" — quiet enrichment entry (F024 · A-08), shown for any
                  // non-terminal gathering. A distinct nested tap over the card.
                  if (onPoster != null)
                    TextButton.icon(
                      onPressed: onPoster,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: ZukaSpacing.sm),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.image_outlined,
                          color: ZukaColors.emberGold, size: 14),
                      label: Text('Poster',
                          style: ZukaTypography.micro
                              .copyWith(color: ZukaColors.emberGold)),
                    ),
                  // "Edit tickets" — a distinct nested tap (wins over the card's
                  // InkWell), shown only when the gathering has tiers to amend and
                  // isn't terminal (F017 · canManageTiers).
                  if (onManageTiers != null)
                    TextButton.icon(
                      onPressed: onManageTiers,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: ZukaSpacing.sm),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.edit,
                          color: ZukaColors.emberGold, size: 14),
                      label: Text('Edit tickets',
                          style: ZukaTypography.micro
                              .copyWith(color: ZukaColors.emberGold)),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _tierLine(int n) => switch (n) {
        0 => 'No ticket tier yet',
        1 => '1 ticket tier',
        _ => '$n ticket tiers',
      };
}

/// Empty — rarely visible (the Hosting entry routes a 0-gathering organiser
/// straight to Create), but a retry that returns empty can land here. Never
/// blank: direction, not mood.
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onCreate});
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        const SizedBox(height: ZukaSpacing.xxl),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.xl),
          child: Column(
            children: [
              Icon(Icons.celebration_outlined, size: 40, color: ZukaColors.ink3),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                "You haven't hosted anything yet.\nPut on your first gathering.",
                textAlign: TextAlign.center,
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
              ),
              const SizedBox(height: ZukaSpacing.md),
              FilledButton(
                onPressed: onCreate,
                style: FilledButton.styleFrom(
                  backgroundColor: ZukaColors.emberGold,
                  foregroundColor: ZukaColors.midnight,
                ),
                child: const Text('New gathering'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Error — offline (values kept, retry) vs a hard failure. Keys off the mapped
/// [ZukaRpcException] the wrapper already produced, so the copy matches the rest
/// of the app.
class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final offline = error is ZukaRpcException && (error as ZukaRpcException).isNetwork;
    final message = offline
        ? "Can't reach Kampala right now.\nCheck your connection and try again."
        : (error is ZukaRpcException
            ? (error as ZukaRpcException).userMessage
            : 'Something went wrong — try again.');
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

/// Skeleton — never a bare spinner on blank (§1 STATES / Africa-first). Shows the
/// shape of the list while it loads.
class _ListSkeleton extends StatelessWidget {
  const _ListSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.md),
      children: [
        for (var i = 0; i < 4; i++) ...[
          Container(
            margin: const EdgeInsets.symmetric(
                horizontal: ZukaSpacing.md, vertical: ZukaSpacing.sm),
            height: 88,
            decoration: BoxDecoration(
              color: ZukaColors.ink1,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ZukaColors.ink2),
            ),
          ),
        ],
      ],
    );
  }
}

/// Local date formatter — same shape as §5C Ready's summary ("Jul 8, 8:00pm").
String _fmtDate(DateTime dt) {
  final l = dt.toLocal();
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  final m = l.minute.toString().padLeft(2, '0');
  final ap = l.hour < 12 ? 'am' : 'pm';
  return '${months[l.month - 1]} ${l.day}, $h:$m$ap';
}
