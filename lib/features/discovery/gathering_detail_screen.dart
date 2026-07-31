import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/motion.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/price_text.dart';
import '../account/account_sheet.dart';
import '../organiser/organiser_providers.dart';
import '../organiser/widgets/form_banner.dart';
import '../organiser/widgets/zuka_button.dart';
import '../templates/template_fill.dart';
import '../templates/template_renderer.dart';
import '../templates/deep_link.dart';
import '../templates/tier_ticket_preview.dart';
import '../tickets/paid_purchase_providers.dart';
import '../tickets/ticket_claim_providers.dart';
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
        // Skeleton → content is a T1 cross-fade, matching City Pulse's own
        // AnimatedSwitcher idiom (never a layout pop between adjacent reader
        // surfaces). Keys tell the switcher which state is which; reduce-motion
        // collapses it to an instant swap via ZukaMotion.d.
        child: AnimatedSwitcher(
          duration: ZukaMotion.d(ZukaMotion.standard),
          switchInCurve: ZukaMotion.enter,
          switchOutCurve: ZukaMotion.exit,
          child: async.when(
            loading: () => const KeyedSubtree(
              key: ValueKey('detail-skeleton'),
              child: _DetailSkeleton(),
            ),
            error: (e, _) => KeyedSubtree(
              key: const ValueKey('detail-error'),
              child: _DetailError(
                message: e is ZukaRpcException
                    ? e.userMessage
                    : 'Something went wrong — try again.',
                onRetry: () =>
                    ref.invalidate(gatheringDetailProvider(gatheringId)),
              ),
            ),
            data: (detail) => detail == null
                ? const KeyedSubtree(
                    key: ValueKey('detail-not-available'),
                    child: _NotAvailable(),
                  )
                : KeyedSubtree(
                    key: const ValueKey('detail-data'),
                    child: _DetailLoaded(
                        gatheringId: gatheringId, detail: detail),
                  ),
          ),
        ),
      ),
    );
  }
}

/// The loaded gathering: the scrollable fact stack ABOVE a sticky claim footer
/// (§6.6). The scroll owns the reading; the footer owns the one gold action —
/// the free-claim CTA / confirmation. Splitting them keeps the CTA in thumb
/// reach without the tiers scrolling it away.
class _DetailLoaded extends StatelessWidget {
  const _DetailLoaded({required this.gatheringId, required this.detail});
  final String gatheringId;
  final GatheringDetail detail;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: _DetailView(gatheringId: gatheringId, detail: detail)),
        _ClaimFooter(gatheringId: gatheringId, detail: detail),
      ],
    );
  }
}

/// The loaded gathering. One scroll of honest, present-tense facts.
class _DetailView extends StatelessWidget {
  const _DetailView({required this.gatheringId, required this.detail});
  final String gatheringId;
  final GatheringDetail detail;

  @override
  Widget build(BuildContext context) {
    final when = gatheringWhenLabel(detail.startsAt, detail.endsAt);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        ZukaSpacing.md, 0, ZukaSpacing.md, ZukaSpacing.xxl,
      ),
      children: [
        // Poster hero (F024/RF024-F1). The write side (S057 + F024) attaches a
        // poster; THIS is the attendee-facing read that closes the loop — without
        // it, an uploaded poster renders nowhere a discoverer reaches. NULL path ⇒
        // no hero at all (the neutral header stands), never a broken image.
        // Hero priority (ADR-037 T1): a chosen ZUKA template wins; else the S057
        // "own photo" hero; else no hero at all (the neutral header stands). The
        // template can itself use the photo as its hero_photo slot.
        if (detail.hasTemplate) ...[
          _TemplateHero(detail: detail),
          const SizedBox(height: ZukaSpacing.lg),
        ] else if (detail.hasPoster) ...[
          _PosterHero(objectPath: detail.posterObjectPath!),
          const SizedBox(height: ZukaSpacing.lg),
        ],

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
        _TicketTiers(
          gatheringId: gatheringId,
          tiers: detail.tiers,
          gatheringTitle: detail.title,
          venueName: detail.venueName,
          whenLabel: when,
        ),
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
    final medium = switch (d.medium) {
      'digital' => 'Online',
      'hybrid' => 'In person + online',
      _ => 'In person',
    };
    // S060: 1..6 types, joined in the order the organiser chose them
    // ("Music, Comedy"). A blank/whitespace token is dropped rather than
    // rendered as an empty segment.
    final typeLabel = [
      for (final raw in d.types)
        if (raw.trim().isNotEmpty)
          raw.trim()[0].toUpperCase() + raw.trim().substring(1).toLowerCase(),
    ].join(', ');
    if (typeLabel.isEmpty) return medium;
    return '$typeLabel  ·  $medium';
  }
}

/// The attendee-facing poster hero (RF024-F1). Renders the gathering's poster
/// via the documented public/zero-login URL convention — reusing
/// `OrganiserRepository.posterPublicUrl` rather than re-deriving the bucket URL,
/// so reader and organiser serve the exact same S057 public-READ object. The 4/5
/// ratio matches the A-08 aspect the organiser composed and previewed against, so
/// nothing is cropped away. A load failure degrades to a calm neutral hero — never
/// a broken image, per the RPC contract's NULL/absent rule.
class _PosterHero extends ConsumerWidget {
  const _PosterHero({required this.objectPath});
  final String objectPath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.read(organiserRepositoryProvider).posterPublicUrl(objectPath);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: 4 / 5,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          // A calm placeholder while the ≤80KB object lands on 3G — never a bare
          // flash or a spinner. On 3G the poster can land seconds after layout;
          // a `frameBuilder` T1 fade (rather than the loadingBuilder's one-frame
          // swap) keeps its arrival from popping: the neutral hero sits
          // underneath and the decoded image fades in over it. A cache hit
          // paints synchronously, so the fade never fires — no cost on a warm
          // image.
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded) return child;
            return Stack(
              fit: StackFit.expand,
              children: [
                const _NeutralHero(),
                AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: ZukaMotion.d(ZukaMotion.standard),
                  curve: ZukaMotion.enter,
                  child: child,
                ),
              ],
            );
          },
          errorBuilder: (_, _, _) => const _NeutralHero(),
        ),
      ),
    );
  }
}

/// The attendee-facing template hero (ADR-037 T1). Renders the organiser's chosen
/// ZUKA style on-device from its spec, filled with this gathering's real data —
/// the photo, when present, becomes the template's hero_photo. Never a functional
/// QR (the template carries only the deep-link magnet, painted later by T3). A
/// malformed spec never reaches here — it parsed to NULL, so `hasTemplate` is false
/// and the photo/neutral hero shows instead.
class _TemplateHero extends ConsumerWidget {
  const _TemplateHero({required this.detail});
  final GatheringDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final imageUrl = detail.hasPoster
        ? ref.read(organiserRepositoryProvider).posterPublicUrl(detail.posterObjectPath!)
        : null;

    // Only real, server-provided fields (no invented data). Money via the ONE
    // canonical renderer's helper: `0` ⇒ "Free", else `UGX 25,000`.
    final minPrice = detail.tiers.isEmpty ? null : detail.tiers.first.priceUgx;
    final data = <String, String?>{
      'gathering.title': detail.title,
      'gathering.starts_at': gatheringWhenLabel(detail.startsAt, detail.endsAt),
      'gathering.venue_name': detail.venueName,
      'gathering.min_price_ugx': minPrice == null
          ? null
          : (minPrice == 0 ? 'Free' : 'from UGX ${groupThousands(minPrice)}'),
    };

    return TemplateRenderer(
      spec: detail.posterTemplateSpec!,
      fill: detail.posterFill ?? const TemplateFill({}),
      data: data,
      imageUrl: imageUrl,
      deepLinkUrl: zukaGatheringUrl(detail.id), // T3 magnet
    );
  }
}

/// The neutral poster stand-in — shown while a poster loads and if it ever fails
/// to. Calm ink, a quiet icon; never a broken-image glyph.
class _NeutralHero extends StatelessWidget {
  const _NeutralHero();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: ZukaColors.ink1,
      alignment: Alignment.center,
      child: Icon(Icons.image_outlined, color: ZukaColors.ink3, size: 32),
    );
  }
}

/// The tier the primary action targets: an explicit selection, or the sole tier
/// (single-tier gatherings **preselect** — the primary button IS the tier, §6.3).
/// Null when a multi-tier gathering has nothing selected yet. Pure + top-level so
/// the tiers block and the footer derive the SAME target and a test can pin it.
DetailTier? effectiveClaimTier(List<DetailTier> tiers, ClaimState claim) {
  final id = claim.selectedTierId;
  if (id != null) {
    for (final t in tiers) {
      if (t.id == id) return t;
    }
  }
  if (tiers.length == 1) return tiers.first;
  return null;
}

/// The ticket tiers block (§6.3). F007 shipped these display-only; F008 makes
/// them selectable — single-tier preselects, multi-tier selects on tap (1 tap).
/// Selection locks once a claim is in flight or issued.
class _TicketTiers extends ConsumerWidget {
  const _TicketTiers({
    required this.gatheringId,
    required this.tiers,
    required this.gatheringTitle,
    this.venueName,
    this.whenLabel,
  });
  final String gatheringId;
  final List<DetailTier> tiers;
  final String gatheringTitle;
  final String? venueName;
  final String? whenLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final claim = ref.watch(ticketClaimControllerProvider(gatheringId));
    final selectedId = effectiveClaimTier(tiers, claim)?.id;
    final locked =
        claim.phase == ClaimPhase.claiming || claim.phase == ClaimPhase.claimed;
    // A radio only reads honestly when there's a real choice — a single tier is
    // already the implicit selection, so it needs no picker.
    final multi = tiers.length > 1;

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
            // T2: the tier rendered AS ITS CLASS TICKET (preview, not credential).
            // Renders nothing when the tier has no class or its template is absent.
            TierTicketPreview(
              tier: tier,
              gatheringId: gatheringId,
              gatheringTitle: gatheringTitle,
              venueName: venueName,
              whenLabel: whenLabel,
            ),
            if (tier.tierClass != null) const SizedBox(height: ZukaSpacing.sm),
            _TierRow(
              tier: tier,
              selected: tier.id == selectedId,
              showRadio: multi && !tier.isSoldOut,
              // Sold-out tiers are never selectable; selection also locks during
              // and after a claim; a single tier is not a choice.
              onTap: (tier.isSoldOut || locked || !multi)
                  ? null
                  : () => ref
                      .read(ticketClaimControllerProvider(gatheringId).notifier)
                      .selectTier(tier.id),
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
    required this.selected,
    required this.showRadio,
    required this.onTap,
  });
  final DetailTier tier;
  final bool selected;
  final bool showRadio;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final soldOut = tier.isSoldOut;
    // Tier selection is the 3-tap money path, so pressed feedback must be
    // visible. An InkWell wrapping this opaque `ink1` fill would splash on the
    // ancestor Material — UNDER the fill — so the ink lives in a transparent
    // Material OVER the content instead (same fix as `_TemplateCard`).
    return Stack(
      children: [
        Container(
          padding: const EdgeInsets.all(ZukaSpacing.md),
          decoration: BoxDecoration(
            color: ZukaColors.ink1,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? ZukaColors.emberGold : ZukaColors.ink2,
            ),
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
              if (showRadio) ...[
                const SizedBox(width: ZukaSpacing.sm),
                _RadioDot(selected: selected),
              ],
            ],
          ),
        ),
        Positioned.fill(
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
    );
  }
}

/// The trailing tier-select indicator (§6.5). Gold when selected, a quiet ring
/// otherwise — never coral (selection is an action affordance, not a live state).
class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? ZukaColors.emberGold : ZukaColors.ink3,
          width: 2,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 10,
                height: 10,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: ZukaColors.emberGold,
                ),
              ),
            )
          : null,
    );
  }
}

/// The sticky footer (§6.6) that carries the one gold action: the free-claim CTA,
/// its confirmation, and its error surface. Zero-login is preserved — identity is
/// read ONLY inside the tap handler, never at build, so the screen still renders
/// fully signed-out (Proof #2).
class _ClaimFooter extends ConsumerWidget {
  const _ClaimFooter({required this.gatheringId, required this.detail});
  final String gatheringId;
  final GatheringDetail detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Ended/cancelled → the status banner already tells the truth; the honest
    // move is to offer no action at all. No tiers listed → nothing to claim.
    if (detail.isEnded || detail.isCancelled || detail.tiers.isEmpty) {
      return const SizedBox.shrink();
    }

    final claim = ref.watch(ticketClaimControllerProvider(gatheringId));
    final tier = effectiveClaimTier(detail.tiers, claim);

    return Container(
      decoration: const BoxDecoration(
        color: ZukaColors.midnight,
        border: Border(top: BorderSide(color: ZukaColors.ink2)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(ZukaSpacing.md),
          child: _body(context, ref, claim, tier),
        ),
      ),
    );
  }

  Widget _body(
      BuildContext context, WidgetRef ref, ClaimState claim, DetailTier? tier) {
    if (claim.phase == ClaimPhase.claimed) {
      return _Confirmation(
          alreadyHeld: claim.alreadyHeld, ticketRef: claim.ticketRef);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (claim.phase == ClaimPhase.error && claim.error != null) ...[
          FormBanner(message: claim.error!, offline: claim.errorIsNetwork),
          // A network-ambiguous claim MAY have landed — offer a calm path to
          // check, alongside the re-armed primary (human-gated, ADR-021).
          if (claim.errorIsNetwork)
            Padding(
              padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
              child: TextButton(
                onPressed: () => context.go('/tickets'),
                child: Text(
                  'Check my tickets',
                  style:
                      ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
                ),
              ),
            ),
        ],
        _primary(context, ref, claim, tier),
      ],
    );
  }

  Widget _primary(
      BuildContext context, WidgetRef ref, ClaimState claim, DetailTier? tier) {
    if (tier == null) {
      // Multi-tier, nothing chosen yet — the tiers above carry the radios.
      return const ZukaButton(label: 'Select a ticket', onPressed: null);
    }
    if (tier.isSoldOut) {
      return const ZukaButton(label: 'Sold out', onPressed: null);
    }
    if (tier.priceUgx > 0) {
      // Paid tier. The counsel gate (default OFF) decides which face renders — the
      // true price always shows either way (never a hidden price; hiding trains
      // distrust, §6.7/§7.6). OFF → today's honest disabled stub. ON (post-counsel
      // + ADR-026 settlement split, F029 build-dark) → the browser-handoff purchase
      // surface. The free path below is untouched by the flag.
      return ref.watch(paidTicketingEnabledProvider)
          ? _PaidPurchasePrimary(gatheringId: gatheringId, tier: tier)
          : _PaidStub(priceUgx: tier.priceUgx);
    }
    // Free (price_ugx == 0) → the armed claim CTA. PriceText law: "Free", never
    // "UGX 0". Gold, not coral — buying/claiming is an action, not a live state.
    return ZukaButton(
      label: 'Count me in — Free',
      loading: claim.phase == ClaimPhase.claiming,
      onPressed: () => _onClaimTap(context, ref, tier),
    );
  }

  /// The one write moment. Identity enters HERE and only here: a signed-in Person
  /// claims in 1 tap; a signed-out person meets the lazy AccountSheet, and the
  /// armed claim fires on its success with NO re-tap. A dismiss leaves the primary
  /// still armed — the tap is never lost (§7.1).
  Future<void> _onClaimTap(
      BuildContext context, WidgetRef ref, DetailTier tier) async {
    final personId = await ref.read(organiserSessionProvider.future);
    if (personId == null) {
      if (!context.mounted) return;
      final provisioned = await showAccountSheet(context);
      if (provisioned != true) return; // dismissed → still armed, tap not lost
    }
    await ref
        .read(ticketClaimControllerProvider(gatheringId).notifier)
        .claim(tierId: tier.id);
  }
}

/// The issued moment (§7.2b · §7.5): success **green**, never coral (a ticket is
/// not a live state). A fresh claim shows the `ticket_ref` in SpaceMono; the
/// `ZK409` soft-success ([alreadyHeld]) simply says they already hold one. Both
/// route to Tickets — F008 proves the ticket exists and is reachable, not its
/// full face (the rich `/tickets/:id` render is a later session).
class _Confirmation extends StatelessWidget {
  const _Confirmation({required this.alreadyHeld, required this.ticketRef});
  final bool alreadyHeld;
  final String? ticketRef;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.check_circle_rounded,
                color: ZukaColors.success, size: 22),
            const SizedBox(width: ZukaSpacing.sm),
            Expanded(
              child: Text(
                alreadyHeld
                    ? 'You already have a free ticket for this gathering.'
                    : "You're going.",
                style:
                    ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
              ),
            ),
          ],
        ),
        if (ticketRef != null) ...[
          const SizedBox(height: ZukaSpacing.xs),
          Text(
            ticketRef!,
            style: ZukaTypography.data.copyWith(color: ZukaColors.ink4),
          ),
        ],
        const SizedBox(height: ZukaSpacing.md),
        ZukaButton(
          label: 'See my ticket',
          onPressed: () => context.go('/tickets'),
        ),
      ],
    );
  }
}

/// The paid-tier stub shown while the counsel gate is OFF (the default, today).
/// The true price shows — never hidden — above one honest line; the primary is
/// disabled. Byte-for-byte the pre-F029 behaviour, now factored so the flag-ON
/// surface can sit beside it. The free path is unaffected.
class _PaidStub extends StatelessWidget {
  const _PaidStub({required this.priceUgx});
  final int priceUgx;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ZukaButton(
          label: 'Get ticket — UGX ${groupThousands(priceUgx)}',
          onPressed: null,
        ),
        const SizedBox(height: ZukaSpacing.sm),
        Text(
          'Paid tickets open soon — free entry works now.',
          textAlign: TextAlign.center,
          style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
        ),
      ],
    );
  }
}

/// The paid purchase surface (F029, dark behind [paidTicketingEnabledProvider]).
/// Renders the phase machine of [PaidPurchaseController]: the armed
/// "Get ticket — UGX …" CTA, the browser handoff, the honest "processing" gap
/// state, resume-of-a-PENDING, the CALM fail-closed state, and the offline
/// network-ambiguous branch. It NEVER claims payment succeeded on its own — only
/// a server-discovered ACTIVE (via `resolveOnReturn`) flips it to "you're in".
///
/// Stateful only to run [PaidPurchaseController.resolveOnReturn] on cold-open and
/// on app-resume (the return trip from the external browser), per brainstorm §3.4
/// — no deep link, no `app_links`, no Realtime/FCM in v1.
class _PaidPurchasePrimary extends ConsumerStatefulWidget {
  const _PaidPurchasePrimary({required this.gatheringId, required this.tier});
  final String gatheringId;
  final DetailTier tier;

  @override
  ConsumerState<_PaidPurchasePrimary> createState() =>
      _PaidPurchasePrimaryState();
}

class _PaidPurchasePrimaryState extends ConsumerState<_PaidPurchasePrimary>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Cold-open return detection: if an ACTIVE/PENDING ticket already exists for
    // this gathering, resolve to "you're in" / resume rather than a fresh mint.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref
          .read(paidPurchaseControllerProvider(widget.gatheringId).notifier)
          .resolveOnReturn();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Returning from the external checkout browser: re-query server truth.
    if (state == AppLifecycleState.resumed && mounted) {
      ref
          .read(paidPurchaseControllerProvider(widget.gatheringId).notifier)
          .resolveOnReturn();
    }
  }

  @override
  Widget build(BuildContext context) {
    final purchase =
        ref.watch(paidPurchaseControllerProvider(widget.gatheringId));
    final notifier =
        ref.read(paidPurchaseControllerProvider(widget.gatheringId).notifier);

    switch (purchase.phase) {
      case PurchasePhase.active:
        return const _PaidActive();

      case PurchasePhase.handedOff:
      case PurchasePhase.processing:
        // Honest gap state — payment is out of our hands; we notify, never claim
        // it's confirming. While actively polling (handedOff) a live spinner is
        // truthful; once the bounded poll rests (processing/pollExhausted) we
        // switch to a STATIC indicator — an animating spinner there would quietly
        // say "stay and watch", contradicting "we'll let you know" (designer §1).
        return _PaidProcessing(resting: purchase.pollExhausted);

      case PurchasePhase.unavailable:
        // Fail-closed, CALM: never a red error. Free entry still works.
        return _PaidUnavailable(message: purchase.error);

      case PurchasePhase.resumeReady:
        // A short honest line so a cold return doesn't re-tap on a wrong
        // assumption — a purchase is already pending (designer §2).
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
              child: Text(
                'You started a purchase — pick up where you left off.',
                textAlign: TextAlign.center,
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
            ),
            ZukaButton(
              label: 'Resume checkout',
              onPressed: () => notifier.resume(),
            ),
          ],
        );

      case PurchasePhase.initiating:
        return ZukaButton(
          label: 'Get ticket — UGX ${groupThousands(widget.tier.priceUgx)}',
          loading: true,
          onPressed: null,
        );

      case PurchasePhase.idle:
      case PurchasePhase.failed:
      case PurchasePhase.networkAmbiguous:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (purchase.error != null) ...[
              FormBanner(
                message: purchase.error!,
                offline: purchase.errorIsNetwork,
              ),
              if (purchase.errorIsNetwork)
                Padding(
                  padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
                  child: TextButton(
                    onPressed: () => context.go('/tickets'),
                    child: Text(
                      'Check my tickets',
                      style: ZukaTypography.caption
                          .copyWith(color: ZukaColors.ink4),
                    ),
                  ),
                ),
            ],
            ZukaButton(
              label: 'Get ticket — UGX ${groupThousands(widget.tier.priceUgx)}',
              onPressed: () => _onGetTicket(context),
            ),
          ],
        );
    }
  }

  /// The one write moment. Identity enters HERE and only here (zero-login parity
  /// with the free claim): a signed-in Person starts in 1 tap; a signed-out
  /// person meets the lazy AccountSheet, and the purchase fires on its success
  /// with NO re-tap. A dismiss leaves the primary armed — the tap is never lost.
  Future<void> _onGetTicket(BuildContext context) async {
    final personId = await ref.read(organiserSessionProvider.future);
    if (personId == null) {
      if (!context.mounted) return;
      final provisioned = await showAccountSheet(context);
      if (provisioned != true) return; // dismissed → still armed, tap not lost
    }
    if (!mounted) return;
    await ref
        .read(paidPurchaseControllerProvider(widget.gatheringId).notifier)
        .startPurchase(tierId: widget.tier.id);
  }
}

/// The honest async-gap state (§3.4): payment is processing out of our hands. We
/// say so plainly and offer a path to Tickets — never a spinner that implies we
/// are confirming, never a success we cannot know.
class _PaidProcessing extends StatelessWidget {
  const _PaidProcessing({required this.resting});

  /// True once the bounded poll has given up and we're passively awaiting the
  /// webhook — a STATIC indicator (we've stopped watching); false while still
  /// polling on return — a live spinner (we're actively checking).
  final bool resting;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: resting
                  ? const Icon(Icons.schedule,
                      size: 18, color: ZukaColors.ink4)
                  : const CircularProgressIndicator(
                      strokeWidth: 2, color: ZukaColors.ink4),
            ),
            const SizedBox(width: ZukaSpacing.sm),
            Expanded(
              child: Text(
                "Payment processing — we'll let you know the moment your ticket's ready.",
                style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
              ),
            ),
          ],
        ),
        const SizedBox(height: ZukaSpacing.md),
        ZukaButton(
          label: 'Check my tickets',
          onPressed: () => context.go('/tickets'),
        ),
      ],
    );
  }
}

/// The server-discovered success (§7.5): payment landed, the ticket is real.
/// Green, never coral (a ticket is not a live state); routes to Tickets.
class _PaidActive extends StatelessWidget {
  const _PaidActive();

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(Icons.check_circle_rounded,
                color: ZukaColors.success, size: 22),
            const SizedBox(width: ZukaSpacing.sm),
            Expanded(
              child: Text(
                "You're in — your ticket's ready.",
                style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink5),
              ),
            ),
          ],
        ),
        const SizedBox(height: ZukaSpacing.md),
        ZukaButton(
          label: 'See my ticket',
          onPressed: () => context.go('/tickets'),
        ),
      ],
    );
  }
}

/// The fail-closed state (§4), post-tap only in v1: the organiser can't take
/// payments yet. CALM and explanatory — never a red error — because free entry
/// still works. The primary is disabled; the honest line carries the truth.
class _PaidUnavailable extends StatelessWidget {
  const _PaidUnavailable({required this.message});
  final String? message;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          message ??
              "This organiser isn't set up to take payments yet — free entry still works.",
          textAlign: TextAlign.center,
          style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
        ),
      ],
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
