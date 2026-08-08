import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/platform/screen_brightness.dart';
import '../../core/platform/secure_window.dart';
import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../account/account_sheet.dart';
import '../discovery/widgets/feed_time.dart' show gatheringWhenLabel;
import '../organiser/organiser_providers.dart';
import 'bucket_context.dart';
import 'bucket_credential_providers.dart';
import 'bucket_credential_source.dart';
import 'bucket_qr.dart';
import 'my_tickets_providers.dart';
import 'my_tickets_repository.dart';
import 'ticket_status_pill.dart';

/// §9.5 / Smart Bucket design §3.4 — `/tickets/:ticketId`, the **holder face of
/// the Smart Bucket**. Replaces the deliberate placeholder this route carried
/// while there was nothing honest to show.
///
/// Three rules shape everything below, and none of them is cosmetic:
///
///  1. **The holder never picks a ticket.** One bucket, one code; the server
///     disambiguates by the scanner session's gathering. The route names the
///     primary ticket; everything else is an informational list with no tap.
///  2. **DRL-1 — rule-based only.** The card state is a pure function of hard
///     signals off `my_tickets()` (status, `is_live`, `starts_at`/`ends_at`).
///     No inference, no prediction, no scoring, and the screen never initiates.
///  3. **Reveal discipline.** The credential string comes from one seam
///     ([bucketCredentialSourceProvider]) and is never synthesised here. Where
///     the seam cannot deliver, the screen says so — it does not draw a code
///     that would return RED at the door.
///
/// It is also a security surface: FLAG_SECURE on entry (a photographed
/// credential is the replay attack the device binding exists to defeat, and
/// blocking screenshots costs nothing on top), and the window is driven to full
/// brightness so a cheap gate camera can read it in Kampala daylight.
class TicketDetailScreen extends ConsumerStatefulWidget {
  const TicketDetailScreen({super.key, required this.ticketId});

  final String ticketId;

  @override
  ConsumerState<TicketDetailScreen> createState() => _TicketDetailScreenState();
}

class _TicketDetailScreenState extends ConsumerState<TicketDetailScreen>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // The card state is resolved from `DateTime.now()` at build time and nothing
    // else re-triggers a build (this screen deliberately has no pull-to-refresh
    // and no countdown — a refresh affordance would leak rotation cadence,
    // design §3.2/§6). So a screen left open across the doors-open boundary, or
    // across a check-in at the gate, would keep rendering the sentence it was
    // built with. Re-reading on resume is the cheapest honest fix and costs
    // nothing while the phone is in a pocket: it also picks up a check-in the
    // holder just went through (RF037-6).
    WidgetsBinding.instance.addObserver(this);
    // Unconditional on entry, not per-state: the state can change under us while
    // the screen is mounted (a check-in arrives, a payment settles), and a
    // credential surface that only *sometimes* blocks screenshots is one that
    // fails exactly when it matters. Every state also shows the holder's
    // gathering titles, which do not belong in a recents thumbnail either.
    // It is reference-counted, so a pushed child screen cannot un-secure this
    // one. Brightness is deliberately NOT here — it belongs to `_CredentialArea`,
    // which only mounts where a code can be shown.
    SecureWindow.enable();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SecureWindow.disable();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Re-read the bucket on return to the foreground. NOT a refresh affordance:
    // it is invisible, holder-triggered by nothing, and it re-fetches the ticket
    // list — never the credential on its own timer, which would make rotation
    // cadence observable.
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(myTicketsListProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(myTicketsListProvider);
    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        // Back within the Tickets branch → /tickets. If this route was the
        // cold deep-link target, the shell's back-stack rules (§9.6) still
        // land Pulse beneath — never an app-exit. Unchanged from the placeholder.
        leading: context.canPop()
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.pop(),
              )
            : null,
      ),
      body: SafeArea(
        child: async.when(
          loading: () => const _BucketSkeleton(),
          error: (_, _) => _BucketError(
            onRetry: () => ref.invalidate(myTicketsListProvider),
          ),
          data: (tickets) {
            final bucket = resolveBucketContext(
              ticketId: widget.ticketId,
              tickets: tickets,
              now: DateTime.now(),
            );
            // EMPTY has two very different causes and collapsing them lies to a
            // Person holding a paid ticket. A signed-OUT holder (session expired
            // on a shared 2GB phone, or a gathering-day push followed while
            // signed out) reaches EMPTY because `my_tickets` returned `[]` at
            // the anon gate — we never looked in a bucket, so "we can't find
            // that ticket in your bucket" is false. Split them on the SAME
            // discriminator `my_tickets_providers` uses, and offer the way out
            // it never did (RF037-A · §22.6/§22.7). A signed-IN holder with a
            // genuinely-missing ticket still gets EMPTY.
            if (bucket.state == BucketCardState.empty &&
                !ref.watch(authRepositoryProvider).hasAuthSession) {
              return const _BucketSignedOut();
            }
            return _BucketBody(bucket: bucket);
          },
        ),
      ),
    );
  }
}

/// The resolved render. One primary card, then the informational list.
class _BucketBody extends StatelessWidget {
  const _BucketBody({required this.bucket});

  final BucketContext bucket;

  @override
  Widget build(BuildContext context) {
    // **Not a `ListView`.** A lazy list disposes children that leave the cache
    // extent, and `_CredentialArea` owns the brightness override in
    // `initState`/`dispose` and watches an `autoDispose` future: scrolling the
    // card off-screen in UPCOMING (several "Also in your bucket" rows on a small
    // 2GB Android) would drop brightness back to system and dispose the
    // credential future, then re-boost and RE-FETCH on scroll back — an extra RPC
    // at a door, on 3G, for a scroll gesture (RF037-7). This content is bounded
    // (one card + a short owner-scoped list), so it does not need lazy building.
    return SingleChildScrollView(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          switch (bucket.state) {
            BucketCardState.empty => const _BucketEmpty(),
            BucketCardState.checkedIn => _CheckedInCard(ticket: bucket.primary!),
            BucketCardState.pending => _PendingCard(ticket: bucket.primary!),
            BucketCardState.ready ||
            BucketCardState.upcoming =>
              _CredentialCard(bucket: bucket),
          },
          // Suppressed in READY — the one state where the phone is held out to,
          // or handed to, a gate operator who is not a trusted party. The rows
          // are all this same Person's (owner-scoped `my_tickets()`, no
          // cross-Person leak), but "which other gatherings does this person
          // attend" is Community-Graph data and the door is not where it should
          // be legible. It stays on the Tickets tab and in every other state, so
          // nothing is lost (zuka-security F037, MED).
          if (bucket.alsoInBucket.isNotEmpty &&
              bucket.state != BucketCardState.ready) ...[
            const SizedBox(height: ZukaSpacing.xl),
            _AlsoInYourBucket(tickets: bucket.alsoInBucket),
          ],
        ],
      ),
    );
  }
}

/// READY and UPCOMING — the two states that offer a code. UPCOMING is the same
/// card, quieter (design §3.4: "QR present but quieter"), because a ticket for
/// next Friday is a real held credential, just not one to raise yet.
class _CredentialCard extends StatelessWidget {
  const _CredentialCard({required this.bucket});

  final BucketContext bucket;

  @override
  Widget build(BuildContext context) {
    final ticket = bucket.primary!;
    final ready = bucket.state == BucketCardState.ready;
    final when = gatheringWhenLabel(ticket.startsAt, ticket.endsAt);

    // The one line of copy that tells the holder what to do. It states only what
    // is true from hard signals — never a prediction, never an instruction the
    // screen initiated. A cancelled gathering gets its own line: it is closed
    // like an ended one, but nothing happened, so it must never read "finished".
    final String lede;
    if (ready) {
      lede = 'Raise this at the door.';
    } else if (bucket.gatheringCancelled) {
      lede = 'This gathering was cancelled.';
    } else if (bucket.windowClosed) {
      lede = 'This gathering has finished.';
    } else {
      lede = 'Not yet — raise this when you arrive.';
    }

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(ticket: ticket, when: when),
          const SizedBox(height: ZukaSpacing.lg),
          if (bucket.offersCredential)
            Center(
              child: _CredentialArea(
                ticketRef: ticket.ticketRef,
                quiet: !ready,
              ),
            ),
          if (bucket.offersCredential) const SizedBox(height: ZukaSpacing.md),
          Text(
            lede,
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(
              color: ready ? ZukaColors.ink5 : ZukaColors.ink4,
            ),
          ),
        ],
      ),
    );
  }
}

/// The credential itself, or the honest truth that there isn't one.
///
/// Watches the seam. There is exactly one path to a rendered QR — real string in,
/// real code out — and every other path renders words, never a symbol.
///
/// It also owns the **brightness** override rather than the screen: this widget
/// mounts only where a code is offered, so EMPTY, PENDING, CHECKED-IN and a
/// closed window no longer burn `BRIGHTNESS_OVERRIDE_FULL` on a 2GB Android at a
/// night gathering for nothing (zuka-security F037, LOW).
///
/// Mounting is not enough on its own, though. UPCOMING is offered a code too —
/// quieter, deliberately, because it is not for use yet — and a holder idly
/// opening a ticket for a gathering days away was still driving the window to
/// full brightness for a code no camera is pointed at. So the boost follows
/// [quiet]: **READY only**, with the `quiet` flip handled while mounted in both
/// directions (RF037-D). Same battery discipline as the mount rule, one level
/// finer.
///
/// It is still boosted across this widget's own loading and failure branches —
/// that is deliberate and unchanged: in READY the code may arrive a frame later
/// and the holder is already at the door, so the boost is scoped to the card
/// state, never to whether the credential future has resolved.
/// FLAG_SECURE stays at the screen level and stays unconditional.
class _CredentialArea extends ConsumerStatefulWidget {
  const _CredentialArea({required this.ticketRef, required this.quiet});

  /// Shown in place of a code when none can be produced. It is a real,
  /// server-issued reference the holder already has; it is NOT a credential and
  /// nothing here pretends it opens a door.
  final String ticketRef;

  /// UPCOMING renders the same code, smaller — quieter, not different.
  final bool quiet;

  @override
  ConsumerState<_CredentialArea> createState() => _CredentialAreaState();
}

class _CredentialAreaState extends ConsumerState<_CredentialArea> {
  /// Whether THIS widget currently holds a claim on the shared, reference-counted
  /// override. Local, because [ScreenBrightness] counts holders and cannot tell
  /// which of them we are: releasing without holding would steal a sibling
  /// surface's boost, and holding twice would leak one that no `dispose` ever
  /// gives back.
  bool _boosted = false;

  @override
  void initState() {
    super.initState();
    // READY only. UPCOMING mounts here as well (a real held code, shown quieter),
    // but nothing is scanning it yet — see the class docstring.
    if (!widget.quiet) _claimBoost();
  }

  @override
  void didUpdateWidget(_CredentialArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The door opens (or closes again) under a screen the holder left open.
    // `quiet` is re-derived from the clock on every build, so this edge is the
    // one that catches the boundary without a remount.
    if (widget.quiet == oldWidget.quiet) return;
    if (widget.quiet) {
      _releaseBoost();
    } else {
      _claimBoost();
    }
  }

  @override
  void dispose() {
    // Exactly once, and only if we are actually holding it — an UPCOMING area
    // that never boosted must not decrement someone else's count.
    _releaseBoost();
    super.dispose();
  }

  void _claimBoost() {
    if (_boosted) return;
    _boosted = true;
    ScreenBrightness.boost();
  }

  void _releaseBoost() {
    if (!_boosted) return;
    _boosted = false;
    ScreenBrightness.restore();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.quiet ? 168.0 : 232.0;
    return ref.watch(bucketCredentialProvider).when(
          data: (credential) => BucketShimmer(
            child: BucketQr(credential: credential, size: size),
          ),
          // A static chip, never a spinner on blank (Africa-first §1 STATES) and
          // never a shimmering fake QR — a placeholder that looks like a code is
          // a code someone will try to scan.
          loading: () => Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: ZukaColors.ink1,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: ZukaColors.ink2),
            ),
          ),
          // Two very different failures wear different faces. "Not built yet" is
          // a statement of fact with no retry to offer; a network failure at a
          // door is transient and MUST offer one — rendering the permanent copy
          // for a 3G timeout would strand someone holding a valid ticket
          // (zuka-security F037, MED).
          error: (e, _) => e is BucketCredentialUnavailable
              ? _CredentialUnavailable(ticketRef: widget.ticketRef)
              : _CredentialUnreachable(
                  onRetry: () => ref.invalidate(bucketCredentialProvider),
                ),
        );
  }
}

/// The not-yet-available treatment. Deliberately wordy and deliberately
/// symbol-free: the failure mode this guards against is a holder who believes a
/// drawn rectangle will admit them.
class _CredentialUnavailable extends StatelessWidget {
  const _CredentialUnavailable({required this.ticketRef});

  final String ticketRef;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Not a QR glyph: this state exists to stop a holder believing a drawn
          // rectangle will admit them, and a code-shaped icon works against that
          // even at 32px (zuka-security F037, LOW).
          const Icon(Icons.info_outline, size: 32, color: ZukaColors.ink3),
          const SizedBox(height: ZukaSpacing.sm),
          Text(
            "Your bucket code isn't available yet.",
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
          ),
          if (ticketRef.isNotEmpty) ...[
            const SizedBox(height: ZukaSpacing.sm),
            Text(
              'Your ticket is confirmed. Keep this reference:',
              textAlign: TextAlign.center,
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.xs),
            Text(
              ticketRef,
              textAlign: TextAlign.center,
              style: ZukaTypography.data.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.sm),
            // Said out loud, because otherwise a holder with no code will show
            // whatever is on the screen and staff trained by that behaviour will
            // start accepting a string anyone can type. `ticket_ref` is not a
            // secret and there is no lookup-by-ref admission path
            // (zuka-security F037, MED).
            //
            // It stops there, deliberately. It used to add "Ask staff to look
            // you up by name" — an instruction NOTHING can honour: the scanner
            // client has no lookup or search surface, no organiser attendee-list
            // screen exists, and `check_in_ticket` matches on `qr_token` alone.
            // Stranding someone at a Kampala gate acting on a capability we have
            // not built is worse than saying less (RF037-1). If a human fallback
            // is wanted, it is a backlog row, not a copy line.
            Text(
              'This is not an entry code.',
              textAlign: TextAlign.center,
              // `ink4`, not `ink3`: a safety line is the last thing that should
              // be the lowest-contrast ink on the screen at the smallest size
              // (zuka-designer, LIVING_DOC §22 · RF037-8).
              style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
            ),
          ],
        ],
      ),
    );
  }
}

/// The credential read failed for a reason that may pass — a 3G timeout, a
/// flaky moment at the door. Unlike [_CredentialUnavailable] this offers a
/// retry, because the thing it describes is temporary.
class _CredentialUnreachable extends StatelessWidget {
  const _CredentialUnreachable({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.wifi_off_rounded, size: 32, color: ZukaColors.ink3),
          const SizedBox(height: ZukaSpacing.sm),
          Text(
            "Couldn't load your bucket code.",
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink5),
          ),
          const SizedBox(height: ZukaSpacing.md),
          SizedBox(
            // ≥48dp tap target — a stock OutlinedButton's visual box sits under
            // the floor (WCAG 2.5.5 · §22.9: "the developer must pin it"). This
            // one is pressed at a door, on the move.
            height: 48,
            child: OutlinedButton(
              onPressed: onRetry,
              child: const Text('Try again'),
            ),
          ),
        ],
      ),
    );
  }
}

/// CHECKED-IN — already through. A dimmed confirmation, no code: re-presenting a
/// bucket that has already admitted is an AMBER at the door, not a second entry,
/// so offering the code here would only invite a confusing scan.
class _CheckedInCard extends StatelessWidget {
  const _CheckedInCard({required this.ticket});

  final HeldTicket ticket;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            ticket: ticket,
            when: gatheringWhenLabel(ticket.startsAt, ticket.endsAt),
            // The tick and "You're in." below already carry this fact; a
            // "Checked in" pill in the header is the same verdict twice, in a
            // second tense (§22.12 R3). It stays in every other card state and
            // in every "Also in your bucket" row.
            showStatusPill: false,
          ),
          const SizedBox(height: ZukaSpacing.lg),
          const Icon(Icons.check_circle_outline,
              size: 44, color: ZukaColors.success),
          const SizedBox(height: ZukaSpacing.sm),
          Text(
            "You're in.",
            textAlign: TextAlign.center,
            style: ZukaTypography.bodyStrong.copyWith(color: ZukaColors.ink4),
          ),
        ],
      ),
    );
  }
}

/// PENDING — PAYMENT_PENDING / REFUND_QUEUED / an untaught status. The existing
/// pill carries the whole truth (it already distinguishes a processing payment
/// from an owed refund), so this card adds context, not a second verdict. The
/// §7 bounded-poll PendingMeter is a later build; the pill is the honest
/// lightweight stand-in until it lands.
class _PendingCard extends StatelessWidget {
  const _PendingCard({required this.ticket});

  final HeldTicket ticket;

  @override
  Widget build(BuildContext context) {
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            ticket: ticket,
            when: gatheringWhenLabel(ticket.startsAt, ticket.endsAt),
          ),
          const SizedBox(height: ZukaSpacing.lg),
          Text(
            // `unknown` is a status this client version has not been taught, so
            // it must not be described as "being settled" — that would be a
            // claim about a state we cannot read. The pill already says the
            // honest thing ("Status unavailable"); this line declines to add.
            ticket.kind == HeldTicketStatus.unknown
                ? 'No entry code for this ticket.'
                : 'No entry code yet — this ticket is still being settled.',
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
          ),
        ],
      ),
    );
  }
}

/// EMPTY — the routed ticket is not in this caller's bucket (wrong id, a stale
/// deep link, a ticket that left the held set). **No prominent QR** by ruling.
class _BucketEmpty extends StatelessWidget {
  const _BucketEmpty();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.confirmation_number_outlined,
              size: 40, color: ZukaColors.ink3),
          const SizedBox(height: ZukaSpacing.md),
          Text(
            "We can't find that ticket in your bucket.",
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
          ),
          const SizedBox(height: ZukaSpacing.lg),
          SizedBox(
            // ≥48dp tap target — a stock OutlinedButton's visual box sits under
            // the floor (WCAG 2.5.5 · §22.9).
            height: 48,
            child: OutlinedButton(
              onPressed: () => context.go('/tickets'),
              child: const Text('Your tickets'),
            ),
          ),
        ],
      ),
    );
  }
}

/// SIGNED-OUT on a route that names a specific ticket. **Not EMPTY** — we never
/// looked in a bucket, so the screen must not tell a holder their ticket "isn't
/// in your bucket" (§22.6/§22.7 · RF037-A). One honest line and a real way
/// forward: the same lazy [showAccountSheet] the claim flow uses, which flips the
/// Person session and pops `true`. A [ConsumerWidget] so a successful sign-in can
/// re-read the bucket in place rather than stranding the holder on this state.
class _BucketSignedOut extends ConsumerWidget {
  const _BucketSignedOut();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ZukaSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, size: 40, color: ZukaColors.ink3),
          const SizedBox(height: ZukaSpacing.md),
          Text(
            'Sign in to open your bucket.',
            textAlign: TextAlign.center,
            style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
          ),
          const SizedBox(height: ZukaSpacing.lg),
          SizedBox(
            // ≥48dp tap target — a stock OutlinedButton is 36dp tall
            // (WCAG 2.5.5; other screens pin it the same way).
            height: 48,
            child: OutlinedButton(
              onPressed: () async {
                final signedIn = await showAccountSheet(context);
                // On success the session flips; re-read so the routed ticket
                // resolves to its real state instead of staying signed-out.
                if (signedIn == true) ref.invalidate(myTicketsListProvider);
              },
              child: const Text('Sign in'),
            ),
          ),
        ],
      ),
    );
  }
}

/// **Informational, never a selector** (design §3.4). Deliberately built from
/// plain containers with no `InkWell`, no `GestureDetector`, no `onTap`: the
/// holder does not choose a bucket, and an affordance here would teach exactly
/// the wallet-searching habit the Smart Bucket exists to remove.
class _AlsoInYourBucket extends StatelessWidget {
  const _AlsoInYourBucket({required this.tickets});

  static const listKey = Key('also-in-your-bucket');

  final List<HeldTicket> tickets;

  @override
  Widget build(BuildContext context) {
    return Column(
      key: listKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Also in your bucket',
          style: ZukaTypography.caption.copyWith(
            color: ZukaColors.ink3,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: ZukaSpacing.sm),
        for (final t in tickets) ...[
          Container(
            padding: const EdgeInsets.all(ZukaSpacing.md),
            margin: const EdgeInsets.only(bottom: ZukaSpacing.sm),
            decoration: BoxDecoration(
              color: ZukaColors.ink1,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t.gatheringTitle,
                        style: ZukaTypography.body
                            .copyWith(color: ZukaColors.ink4),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (gatheringWhenLabel(t.startsAt, t.endsAt).isNotEmpty)
                        Text(
                          gatheringWhenLabel(t.startsAt, t.endsAt),
                          style: ZukaTypography.caption
                              .copyWith(color: ZukaColors.ink3),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: ZukaSpacing.sm),
                TicketStatusPill(ticket: t),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Title · venue · when · status — the shared head of every primary card, so the
/// holder always knows which gathering the code below belongs to.
class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.ticket,
    required this.when,
    this.showStatusPill = true,
  });

  final HeldTicket ticket;
  final String when;

  /// CHECKED-IN passes `false` (§22.12 R3). One parameter rather than a second
  /// header widget: the pill is suppressed in exactly one card state, and a
  /// duplicate header would be free to drift from this one.
  final bool showStatusPill;

  @override
  Widget build(BuildContext context) {
    final subtitle = [
      if (ticket.venueName != null && ticket.venueName!.isNotEmpty)
        ticket.venueName!,
      if (when.isNotEmpty) when,
    ].join('  ·  ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                ticket.gatheringTitle,
                style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (showStatusPill) ...[
              const SizedBox(width: ZukaSpacing.sm),
              TicketStatusPill(ticket: ticket),
            ],
          ],
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: ZukaSpacing.xs),
          Text(
            subtitle,
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
          ),
        ],
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: child,
    );
  }
}

/// Loading — the shape of the card, static. Same discipline as the tickets list:
/// no spinner on blank, no shimmer over the whole surface.
class _BucketSkeleton extends StatelessWidget {
  const _BucketSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(ZukaSpacing.lg),
      children: [
        Container(
          height: 380,
          decoration: BoxDecoration(
            color: ZukaColors.ink1,
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ],
    );
  }
}

/// Read failure — never a fake empty bucket. A credential that failed to load is
/// not the same as no credential, and at a door that distinction is everything.
class _BucketError extends StatelessWidget {
  const _BucketError({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ZukaSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.wifi_off_rounded, size: 40, color: ZukaColors.ink3),
            const SizedBox(height: ZukaSpacing.md),
            Text(
              "Can't load your bucket right now.\nCheck your connection and try again.",
              textAlign: TextAlign.center,
              style: ZukaTypography.body.copyWith(color: ZukaColors.ink4),
            ),
            const SizedBox(height: ZukaSpacing.lg),
            SizedBox(
              // ≥48dp tap target — a stock OutlinedButton's visual box sits
              // under the floor (WCAG 2.5.5 · §22.9; same pin as
              // `_BucketSignedOut`).
              height: 48,
              // "Try again", not "Retry": one label for one action across the
              // whole screen (§22.7). The card-level failure already said it.
              child: OutlinedButton(
                onPressed: onRetry,
                child: const Text('Try again'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
