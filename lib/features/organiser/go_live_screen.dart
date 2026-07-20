import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../../core/widgets/price_text.dart';
import '../discovery/discovery_providers.dart';
import 'models.dart';
import 'organiser_providers.dart';
import 'poster/poster_editor_screen.dart';
import 'poster/poster_providers.dart';
import 'sign_in_screen.dart';
import 'widgets/form_banner.dart';
import 'widgets/form_fields.dart';
import 'widgets/live_confirmation.dart';
import 'widgets/tier_editor.dart';
import 'widgets/venue_picker.dart';
import 'widgets/zuka_button.dart';
import 'your_gatherings_screen.dart';

/// The `/host` route (§5 entry). Requires an authenticated organiser session:
/// resolves it (cold-start restores any persisted session), shows §5A sign-in
/// when signed out. The single deliberate gate — there is no self-serve sign-up
/// path.
///
/// **Routing fork (Hosting A2, F014).** Once signed in, an organiser who already
/// has ≥1 gathering lands on the "Your gatherings" recovery list; one with 0
/// gatherings goes to Create — the create path itself is unchanged (no extra
/// tap). The fork keys off `list_my_gatherings()`; the entry read is a fast
/// STABLE query, so go-live latency itself is untouched. On an entry-read failure
/// we still show the list screen, which surfaces its own retry + a "+ New" path —
/// the organiser is never stuck out of Create.
///
/// **60s-proof guard (RF014 F014-2, MEDIUM; re-anchored RF014 F014-1).** The read
/// is gated behind a loader, so a slow list read would delay a FIRST-TIME
/// organiser's Create form — a soft regression to the sacred 60s Go-Live proof,
/// whose subject is exactly that first-time organiser. We bound the LIST read: if
/// it hasn't resolved within [_entryBudget] of the moment it actually begins, fall
/// through to Create and LATCH there for this entry (a late list arrival can't yank
/// them onto the list).
///
/// The budget is armed the first time we OBSERVE `signed-in && list-loading` in
/// [build] — NOT at widget mount. Anchoring to mount was the F014-1 bug: the
/// session resolve that necessarily precedes the list read (`resolveCurrentPersonId`
/// is itself a network round-trip) can, on the same slow 3G link this guards, take
/// longer than [_entryBudget]. A mount-anchored one-shot timer would then fire
/// while sign-in was still resolving, find nothing to do, and never fire again —
/// leaving the subsequent list read entirely unbounded, i.e. the exact regression
/// this guard exists to close, just via the session leg. Arming on the observed
/// loading state bounds the list read's own wait regardless of how long sign-in
/// took.
///
/// A returning organiser on a pathologically slow link then lands on Create instead
/// of their list for THIS entry only — `myGatheringsProvider` is `autoDispose`, so
/// recovery re-resolves on the next `/host` entry; it is deferred, never lost.
/// Protecting the proof outranks a marginally faster recovery (CLAUDE.md §5 — the
/// proofs are sacred).
class HostScreen extends ConsumerStatefulWidget {
  const HostScreen({super.key});

  @override
  ConsumerState<HostScreen> createState() => _HostScreenState();
}

class _HostScreenState extends ConsumerState<HostScreen> {
  /// How long a first-time organiser may wait on the entry read before we fall
  /// through to Create. Generous enough that a healthy STABLE read resolves
  /// first (so recovery is unaffected in the common case), tight enough that a
  /// slow link can't hold the Create form hostage.
  static const _entryBudget = Duration(seconds: 2);
  Timer? _budget;

  /// Armed once, the first time [build] observes the signed-in, list-loading
  /// state. Guards against re-arming on every rebuild.
  bool _budgetArmed = false;

  /// Set when the budget lapsed while the list read was still pending — commits
  /// this entry to Create so a late list arrival can't override it.
  bool _committedToCreate = false;

  /// Start the entry budget for the LIST read. Called from [build] the moment we
  /// first see `signed-in && list-loading` — so the clock measures the list
  /// read's own wait, never the preceding session resolve (F014-1). Idempotent.
  void _armEntryBudget() {
    if (_budgetArmed) return;
    _budgetArmed = true;
    _budget = Timer(_entryBudget, () {
      if (!mounted) return;
      // We only arm in the signed-in, list-loading branch, so re-checking the
      // read is still loading is the only condition left to bound.
      if (ref.read(myGatheringsProvider).isLoading) {
        setState(() => _committedToCreate = true);
      }
    });
  }

  @override
  void dispose() {
    _budget?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(organiserSessionProvider);
    // Only the very first cold resolve shows a loader; sign-in submit does not
    // pass through here (SignInScreen owns that), so the form never flashes.
    if (session.isLoading && !session.hasValue) return const _HostLoader();
    final personId = session.valueOrNull;
    if (personId == null) return const SignInScreen();

    // Budget lapsed on a slow read → committed to Create for this entry.
    if (_committedToCreate) return const GoLiveScreen();

    // Signed in → fork on whether they have any gatherings to recover.
    final gatherings = ref.watch(myGatheringsProvider);
    return gatherings.when(
      // Arm the entry budget HERE — the first observed signed-in list-loading
      // state — so it measures the list read's own wait, not the session resolve
      // that just completed (F014-1). Idempotent, so re-loads don't re-arm.
      loading: () {
        _armEntryBudget();
        return const _HostLoader();
      },
      // Can't read the list → don't strand the organiser: the list screen owns
      // the retry + a path to Create.
      error: (_, _) => const YourGatheringsScreen(),
      data: (list) =>
          list.isEmpty ? const GoLiveScreen() : const YourGatheringsScreen(),
    );
  }
}

/// The one cold-resolve loader for the `/host` entry (session + list fork).
class _HostLoader extends StatelessWidget {
  const _HostLoader();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: ZukaColors.midnight,
      body: Center(
        child: CircularProgressIndicator(color: ZukaColors.emberGold),
      ),
    );
  }
}

/// §5B/§5C/confirmation — the create → publish → go_live flow on one screen,
/// switching sub-views on the controller phase. The draft lives here (not in a
/// child) so the §5C summary can show what was entered.
///
/// **Recovery entry (Hosting A2, F014).** When [resume] is non-null the screen
/// opens on the §5C Ready view for that EXISTING gathering (a "Your gatherings"
/// row tap) instead of a fresh create form — the same Ready view, its [Go Live]
/// actions reused verbatim. The create path ([resume] == null) is unchanged.
class GoLiveScreen extends ConsumerStatefulWidget {
  const GoLiveScreen({super.key, this.resume});

  /// The gathering to resume into §5C Ready (recovery), or null for a fresh
  /// create flow.
  final MyGathering? resume;

  @override
  ConsumerState<GoLiveScreen> createState() => _GoLiveScreenState();
}

class _GoLiveScreenState extends ConsumerState<GoLiveScreen> {
  final _draft = GatheringDraft();
  final _title = TextEditingController();
  GatheringFormErrors _errors = const GatheringFormErrors();
  bool _liveHandled = false;
  Timer? _liveTimer;

  @override
  void initState() {
    super.initState();
    // The controller is a durable provider, so a prior outcome would otherwise
    // re-show. Seed after the frame: resume an existing gathering into §5C Ready
    // (recovery), or start every fresh visit on a clean create form.
    Future.microtask(() {
      if (!mounted) return;
      final resume = widget.resume;
      if (resume != null) {
        // Seed the summary from only what the recovery read carries (title,
        // venue, when). Type/Medium are unknown to it — the resumed Ready view
        // hides those rows rather than fabricate a value.
        _draft
          ..title = resume.title
          ..venue = resume.venueName == null
              ? null
              : VenueOption(id: '', name: resume.venueName!)
          ..startsAt = resume.startsAt
          ..endsAt = resume.endsAt;
        ref.read(goLiveControllerProvider.notifier).resume(resume);
      } else {
        ref.read(goLiveControllerProvider.notifier).reset();
      }
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _title.dispose();
    super.dispose();
  }

  void _submitCreate() {
    // Retry-only (RS048-F1): the form is frozen at the values that were sent, so
    // there is nothing new to validate — the controller replays its own snapshot
    // and ignores the draft. Re-validating here would be theatre.
    if (ref.read(goLiveControllerProvider).retryOnly) {
      ref.read(goLiveControllerProvider.notifier).createGathering(_draft);
      return;
    }
    _draft.title = _title.text;
    final errors = _draft.validate();
    setState(() => _errors = errors);
    if (!errors.isEmpty) return; // tap surfaced the field errors; no RPC fires
    ref.read(goLiveControllerProvider.notifier).createGathering(_draft);
  }

  /// Loop-close: go back to City Pulse and force a fresh feed fetch so the
  /// organiser sees THEIR gathering LIVE immediately (sacred proof #1, ≤60s).
  void _closeLoop() {
    // Idempotent: either the 1.6s auto-route timer OR the user's "See it live"
    // tap can call this; cancel the timer so a tap can't leave it to re-fire
    // (RF002-F4). Belt-and-suspenders over dispose()'s cancel.
    _liveTimer?.cancel();
    if (!mounted) return;
    ref.read(cityPulseControllerProvider.notifier).refresh();
    ref.read(goLiveControllerProvider.notifier).reset();
    context.go('/');
  }

  /// A-08 (F024): open the poster surface for the just-live gathering. A live
  /// gathering is discoverable, so the editor can read any existing poster. On
  /// return we mark the offer engaged (dismiss) so it doesn't re-nag and the coral
  /// moment's auto-route resumes on the next build.
  Future<void> _openPoster(String gatheringId, String? title) async {
    _liveTimer?.cancel(); // no timer is scheduled while offering, but be safe
    await context.push(
      '/host/poster',
      extra: PosterEditorArgs(
        gatheringId: gatheringId,
        title: title,
        discoverable: true,
      ),
    );
    if (!mounted) return;
    ref.read(posterOfferDismissalProvider.notifier).dismiss(gatheringId);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(goLiveControllerProvider);
    final submitting = state.phase == GoLivePhase.submitting;

    // ── Render precedence (R4: the tier step outranks the LIVE view, so a
    //    post-live "add a tier" reopen — tierStepDone=false, phase still live —
    //    lands back in the editor rather than the confirmation). ──

    // 1 · No gathering yet → §5B create form.
    if (state.gatheringId == null) {
      return _scaffold(
        title: 'What are you putting on?',
        child: _CreateForm(
          draft: _draft,
          titleController: _title,
          errors: _errors,
          submitting: submitting,
          retryOnly: state.retryOnly,
          banner: state.bannerError,
          bannerOffline: state.isOfflineError,
          onChanged: () => setState(() {}),
          onSubmit: _submitCreate,
        ),
      );
    }

    // 2 · Tier step (F006) — after create, before publish/go-live, AND the R1
    //     post-live recovery path. Precedes the LIVE view on purpose.
    if (!state.tierStepDone) {
      return _scaffold(title: 'Tickets', child: const TierEditor());
    }

    // 3 · LIVE. Happy path (a tier is committed) → the coral moment + auto
    //     route-back, scheduled exactly once. If it went live with NO committed
    //     tier, DON'T celebrate or auto-route: tell the truth and keep the
    //     add-tier path open (R1).
    //
    //     A RESUMED gathering (recovery) has no committed tier ROWS in-flow — the
    //     recovery read carries only a count — so `hasCommittedTier` is false even
    //     when it genuinely has tiers. Treat it as ticketable when the recovery
    //     read reported ≥1 tier, so completing go-live from recovery lands on the
    //     coral moment, not a false "no ticket tier" state.
    final ticketable = state.hasCommittedTier ||
        (state.resumed && (widget.resume?.tierCount ?? 0) > 0);
    if (state.phase == GoLivePhase.live) {
      final gid = state.gatheringId;
      if (ticketable) {
        // A-08 poster offer (F024): while it's live and the offer hasn't been
        // skipped for this gathering, hold the coral moment (NO auto-route) so the
        // organiser can add a poster or skip. This does NOT regress the sacred
        // 60-second Go Live proof — that latency (CREATE→LIVE) is already met; the
        // offer is post-live enrichment (LIVING_DOC §5 A-08, founder-approved
        // 2026-07-18). Skipping/engaging resumes the byte-identical pre-F024
        // coral moment + 1.6s auto-route.
        // Unconditional watch so a dismissal rebuilds this. The `gid != null`
        // check inside the `if` promotes it to non-null for the closures below.
        final dismissed = ref.watch(posterOfferDismissalProvider);
        if (gid != null && !dismissed.contains(gid)) {
          return LiveConfirmation(
            title: state.title,
            onSeeItLive: _closeLoop,
            onAddPoster: () => _openPoster(gid, state.title),
            onDismissOffer: () =>
                ref.read(posterOfferDismissalProvider.notifier).dismiss(gid),
          );
        }
        if (!_liveHandled) {
          _liveHandled = true;
          _liveTimer = Timer(const Duration(milliseconds: 1600), _closeLoop);
        }
        return LiveConfirmation(title: state.title, onSeeItLive: _closeLoop);
      }
      return _scaffold(
        title: 'Live',
        child: _LiveButUnticketable(
          title: state.title,
          onAddTier: () =>
              ref.read(goLiveControllerProvider.notifier).reopenTierStep(),
          onSeeItLive: _closeLoop,
        ),
      );
    }

    // 4 · §5C Ready — DRAFT/PUBLISHED, offer Go Live / Publish only. Also the
    //     recovery landing (resumed): same view, rendered honestly from the
    //     recovery read's fields.
    return _scaffold(
      title: state.resumed ? 'Your gathering' : 'Ready',
      child: _ReadyView(
        draft: _draft,
        title: state.title,
        phase: state.phase,
        tiers: state.tiers,
        hasCommittedTier: state.hasCommittedTier,
        submitting: submitting,
        banner: state.bannerError,
        bannerOffline: state.isOfflineError,
        resumed: state.resumed,
        resumedTierCount: widget.resume?.tierCount,
        onAddTier: () =>
            ref.read(goLiveControllerProvider.notifier).reopenTierStep(),
      ),
    );
  }

  Scaffold _scaffold({required String title, required Widget child}) => Scaffold(
        backgroundColor: ZukaColors.midnight,
        appBar: AppBar(
          backgroundColor: ZukaColors.midnight,
          elevation: 0,
          iconTheme: const IconThemeData(color: ZukaColors.ink4),
          title: Text(
            title,
            style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
          ),
        ),
        body: SafeArea(child: child),
      );
}

/// §5B — the create form. One vertical stack in `create_gathering` param order.
class _CreateForm extends ConsumerWidget {
  const _CreateForm({
    required this.draft,
    required this.titleController,
    required this.errors,
    required this.submitting,
    required this.retryOnly,
    required this.banner,
    required this.bannerOffline,
    required this.onChanged,
    required this.onSubmit,
  });

  final GatheringDraft draft;
  final TextEditingController titleController;
  final GatheringFormErrors errors;
  final bool submitting;

  /// The last submit failed ambiguously — it may have landed. Every field freezes
  /// at what was sent and the primary becomes [Try again], because a re-tap
  /// converges on the existing gathering and would ignore any edit (RS048-F1).
  final bool retryOnly;
  final String? banner;
  final bool bannerOffline;
  final VoidCallback onChanged;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Frozen: mid-write (disable-on-submit) OR retry-only (the write may have
    // landed and the payload must stay identical to the key it carries).
    final frozen = submitting || retryOnly;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(ZukaSpacing.lg),
            children: [
              if (banner != null)
                FormBanner(message: banner!, offline: bannerOffline),
              ZukaTextField(
                label: 'Title',
                controller: titleController,
                hint: 'e.g. Nyege Warmup Set',
                error: errors.title,
                enabled: !frozen,
                maxLength: 120,
              ),
              const SizedBox(height: ZukaSpacing.md),
              ChoiceSelector<GatheringMedium>(
                label: 'Medium',
                options: GatheringMedium.values,
                labelOf: (m) => m.label,
                selected: draft.medium,
                enabled: !frozen,
                onSelect: (m) {
                  draft.medium = m;
                  if (!m.requiresVenue) draft.venue = null;
                  onChanged();
                },
              ),
              const SizedBox(height: ZukaSpacing.md),
              // Venue hidden for a purely-digital gathering (§5B).
              if (draft.medium.requiresVenue) ...[
                VenuePicker(
                  selected: draft.venue,
                  error: errors.venue,
                  enabled: !frozen,
                  onSelect: (v) {
                    draft.venue = v;
                    onChanged();
                  },
                ),
                const SizedBox(height: ZukaSpacing.md),
              ],
              DateTimeField(
                label: 'Starts',
                value: draft.startsAt,
                error: errors.starts,
                enabled: !frozen,
                onChanged: (dt) {
                  draft.startsAt = dt;
                  onChanged();
                },
              ),
              const SizedBox(height: ZukaSpacing.md),
              DateTimeField(
                label: 'Ends',
                value: draft.endsAt,
                error: errors.ends,
                enabled: !frozen,
                firstDate: draft.startsAt,
                onChanged: (dt) {
                  draft.endsAt = dt;
                  onChanged();
                },
              ),
              const SizedBox(height: ZukaSpacing.md),
              MultiChoiceSelector<GatheringTypeOption>(
                label: 'Type',
                hint: 'Pick 1–$kMaxGatheringTypes.',
                options: kGatheringTypes,
                labelOf: (t) => t.label,
                selected: draft.types,
                max: kMaxGatheringTypes,
                enabled: !frozen,
                error: errors.type,
                onToggle: (t) {
                  // The widget only fires for permitted taps (min-1/max-6 are
                  // enforced there), so this is a plain toggle.
                  if (!draft.types.remove(t)) draft.types.add(t);
                  onChanged();
                },
              ),
              const SizedBox(height: ZukaSpacing.md),
            ],
          ),
        ),
        // Sticky primary at the bottom.
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: ZukaButton(
            label: retryOnly ? 'Try again' : 'Create gathering',
            loading: submitting,
            onPressed: onSubmit,
          ),
        ),
      ],
    );
  }
}

/// §5C — the just-created DRAFT (or a published-not-live gathering). Neutral
/// summary (NO coral — not live yet) + the committed-tier list + the Go-Live
/// actions. When no tier is committed it tells the truth (R1) and keeps an
/// add-tier path — but does NOT block go-live (never gate the 60s proof on a
/// flaky RPC).
class _ReadyView extends ConsumerWidget {
  const _ReadyView({
    required this.draft,
    required this.title,
    required this.phase,
    required this.tiers,
    required this.hasCommittedTier,
    required this.submitting,
    required this.banner,
    required this.bannerOffline,
    required this.onAddTier,
    this.resumed = false,
    this.resumedTierCount,
  });

  final GatheringDraft draft;
  final String? title;
  final GoLivePhase phase;
  final List<TierEntry> tiers;
  final bool hasCommittedTier;
  final bool submitting;
  final String? banner;
  final bool bannerOffline;
  final VoidCallback onAddTier;

  /// Recovery landing (F014) — this Ready view was resumed from a
  /// `list_my_gatherings` row, not the create flow. It renders honestly from only
  /// the fields the recovery read carries: Type/Medium are hidden (unknown), and
  /// the tier COUNT ([resumedTierCount]) is shown instead of the (absent)
  /// per-tier editor rows. Defaults false → the create-flow Ready view is
  /// byte-identical.
  final bool resumed;
  final int? resumedTierCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final published = phase == GoLivePhase.publishedNotLive;
    final controller = ref.read(goLiveControllerProvider.notifier);
    final committed = tiers.where((t) => t.isCommitted).toList();
    // Recovery add (RF014 F014-2): a tier committed via the reopened tier step
    // lands in `committed`, so fold it into the recovery read's original count —
    // the resumed line then reflects reality after an add. While the total is
    // still zero we keep an add-tier path open: the "crashed before adding a
    // tier" gathering this screen recovers must not be forced live with nothing
    // to sell.
    final resumedTierTotal = (resumedTierCount ?? 0) + committed.length;

    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(ZukaSpacing.lg),
            children: [
              if (banner != null)
                FormBanner(message: banner!, offline: bannerOffline),
              // Neutral status — draft/published, never LIVE here (§10).
              _StatusChip(published ? 'PUBLISHED' : 'DRAFT'),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                title ?? draft.title.trim(),
                style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5),
              ),
              const SizedBox(height: ZukaSpacing.md),
              _summaryRow('Where', draft.venue?.name ??
                  (draft.medium.requiresVenue ? '—' : 'Digital')),
              _summaryRow('Starts', _fmt(draft.startsAt)),
              _summaryRow('Ends', _fmt(draft.endsAt)),
              // Type/Medium are known on the create flow only — the recovery read
              // doesn't carry them, so hide (never fabricate) them when resumed.
              if (!resumed) ...[
                _summaryRow(
                  'Type',
                  draft.types.isEmpty
                      ? '—'
                      : [for (final t in draft.types) t.label].join(', '),
                ),
                _summaryRow('Medium', draft.medium.label),
              ],
              const SizedBox(height: ZukaSpacing.md),
              if (resumed)
                _ResumedTierLine(
                  count: resumedTierTotal,
                  onAddTier:
                      resumedTierTotal == 0 && !submitting ? onAddTier : null,
                )
              else
                _TicketSummary(
                  committed: committed,
                  onAddTier: submitting ? null : onAddTier,
                ),
              const SizedBox(height: ZukaSpacing.md),
              Text(
                published
                    ? 'It’s on the feed and discoverable. Go live when the doors open.'
                    : 'Not live yet. Go live now and Kampala sees it in the City Pulse.',
                style: ZukaTypography.caption.copyWith(color: ZukaColors.ink4),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            children: [
              ZukaButton(
                label: 'Go Live now',
                loading: submitting,
                onPressed: controller.goLiveNow,
              ),
              if (!published) ...[
                const SizedBox(height: ZukaSpacing.sm),
                ZukaButton(
                  label: 'Publish only — go live later',
                  secondary: true,
                  onPressed: submitting ? null : controller.publishOnly,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _summaryRow(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: ZukaSpacing.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 72,
              child: Text(k,
                  style:
                      ZukaTypography.caption.copyWith(color: ZukaColors.ink3)),
            ),
            Expanded(
              child: Text(v,
                  style: ZukaTypography.body.copyWith(color: ZukaColors.ink5)),
            ),
          ],
        ),
      );

  static String _fmt(DateTime? dt) {
    if (dt == null) return '—';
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
}

/// The ticket-tier summary on §5C. Lists the committed tiers, or — when none is
/// committed — states the truth plainly (R1: this gathering can't sell/give a
/// ticket) and offers an add-tier path. It never blocks Go Live.
class _TicketSummary extends StatelessWidget {
  const _TicketSummary({required this.committed, required this.onAddTier});

  final List<TierEntry> committed;
  final VoidCallback? onAddTier;

  @override
  Widget build(BuildContext context) {
    if (committed.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(ZukaSpacing.md),
        decoration: BoxDecoration(
          color: ZukaColors.ink1,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: ZukaColors.warning),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.warning_amber_rounded,
                    color: ZukaColors.warning, size: 18),
                const SizedBox(width: ZukaSpacing.sm),
                Expanded(
                  child: Text(
                    'No ticket tier yet — nobody can claim a ticket.',
                    style: ZukaTypography.body
                        .copyWith(color: ZukaColors.ink5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: ZukaSpacing.sm),
            TextButton.icon(
              onPressed: onAddTier,
              icon: const Icon(Icons.add, color: ZukaColors.emberGold),
              label: Text('Add a ticket tier',
                  style: ZukaTypography.body
                      .copyWith(color: ZukaColors.emberGold)),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Tickets',
            style: ZukaTypography.caption.copyWith(color: ZukaColors.ink3)),
        const SizedBox(height: ZukaSpacing.xs),
        for (final t in committed)
          Padding(
            padding: const EdgeInsets.only(bottom: ZukaSpacing.xs),
            child: Row(
              children: [
                Expanded(
                  child: Text(t.name.trim(),
                      style: ZukaTypography.body
                          .copyWith(color: ZukaColors.ink5)),
                ),
                PriceText(t.priceUgx ?? 0),
              ],
            ),
          ),
        if (onAddTier != null)
          TextButton.icon(
            onPressed: onAddTier,
            icon: const Icon(Icons.add,
                color: ZukaColors.emberGold, size: 18),
            label: Text('Add another tier',
                style: ZukaTypography.caption
                    .copyWith(color: ZukaColors.emberGold)),
          ),
      ],
    );
  }
}

/// The tier line on a RESUMED (recovery) Ready view. The recovery read carries a
/// COUNT, not the per-tier rows, so we state it plainly — `0` is honest (the R1
/// no-tier case), not an error.
///
/// **Zero-tier recovery (RF014 F014-2).** When the count is 0 — the "crashed
/// right after create, before adding a tier" case this screen exists to recover —
/// we surface [onAddTier], which reopens the tier editor so the organiser can add
/// a ticket instead of being forced live with nothing to sell. This is pre-live
/// tier creation on your OWN gathering, which ADR-027 does NOT fence: that fence
/// is about turning the recovery list into a dashboard (attendee counts, revenue,
/// edit/delete), not about finishing a gathering you just started. Once a tier
/// exists the count is ≥1 and no add-tier control shows — the recovery surface is
/// not a tier manager.
class _ResumedTierLine extends StatelessWidget {
  const _ResumedTierLine({required this.count, this.onAddTier});
  final int count;

  /// Reopen the tier editor to add the first tier. Supplied ONLY in the
  /// zero-tier case (else null → just the count line, no button).
  final VoidCallback? onAddTier;

  @override
  Widget build(BuildContext context) {
    final noTier = count == 0;
    final label = switch (count) {
      0 => 'No ticket tier yet — nobody can claim a ticket.',
      1 => '1 ticket tier',
      _ => '$count ticket tiers',
    };
    return Container(
      padding: const EdgeInsets.all(ZukaSpacing.md),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: noTier ? ZukaColors.warning : ZukaColors.ink2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                noTier
                    ? Icons.warning_amber_rounded
                    : Icons.confirmation_num_outlined,
                color: noTier ? ZukaColors.warning : ZukaColors.ink4,
                size: 18,
              ),
              const SizedBox(width: ZukaSpacing.sm),
              Expanded(
                child: Text(label,
                    style: ZukaTypography.body.copyWith(color: ZukaColors.ink5)),
              ),
            ],
          ),
          // Zero-tier dead-end escape (RF014 F014-2): mirrors the create-flow
          // _TicketSummary empty state — same emberGold "Add a ticket tier".
          if (onAddTier != null) ...[
            const SizedBox(height: ZukaSpacing.sm),
            TextButton.icon(
              onPressed: onAddTier,
              icon: const Icon(Icons.add, color: ZukaColors.emberGold),
              label: Text('Add a ticket tier',
                  style: ZukaTypography.body
                      .copyWith(color: ZukaColors.emberGold)),
            ),
          ],
        ],
      ),
    );
  }
}

/// R1 truth state: the gathering went LIVE with NO committed tier. It is live
/// (a real state — but NOT the celebratory coral moment) and un-ticketable. We
/// say so and keep the add-tier path (`create_tier` legally accepts LIVE), and
/// let the organiser proceed to the feed if they choose. No auto-route.
class _LiveButUnticketable extends StatelessWidget {
  const _LiveButUnticketable({
    required this.title,
    required this.onAddTier,
    required this.onSeeItLive,
  });

  final String? title;
  final VoidCallback onAddTier;
  final VoidCallback onSeeItLive;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(ZukaSpacing.lg),
            children: [
              _StatusChip('LIVE'),
              const SizedBox(height: ZukaSpacing.md),
              Text(title ?? '',
                  style: ZukaTypography.h2.copyWith(color: ZukaColors.ink5)),
              const SizedBox(height: ZukaSpacing.md),
              Container(
                padding: const EdgeInsets.all(ZukaSpacing.md),
                decoration: BoxDecoration(
                  color: ZukaColors.ink1,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: ZukaColors.warning),
                ),
                child: Text(
                  'It’s live and on the feed — but it has no ticket tier, so '
                  'nobody can claim a ticket yet. Add one now and people can '
                  'start claiming.',
                  style:
                      ZukaTypography.body.copyWith(color: ZukaColors.ink5),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(ZukaSpacing.lg),
          child: Column(
            children: [
              ZukaButton(label: 'Add a ticket tier', onPressed: onAddTier),
              const SizedBox(height: ZukaSpacing.sm),
              ZukaButton(
                label: 'See it live anyway',
                secondary: true,
                onPressed: onSeeItLive,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A neutral status pill for §5C — deliberately NOT the discovery StatusPill's
/// coral LIVE variant, because a draft/published gathering is not live (§10).
class _StatusChip extends StatelessWidget {
  const _StatusChip(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: ZukaSpacing.sm, vertical: ZukaSpacing.xs),
      decoration: BoxDecoration(
        color: ZukaColors.ink1,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ZukaColors.ink2),
      ),
      child: Text(label,
          style: ZukaTypography.micro.copyWith(color: ZukaColors.ink4)),
    );
  }
}
