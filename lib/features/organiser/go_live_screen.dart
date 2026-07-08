import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/zuka_colors.dart';
import '../../core/theme/zuka_spacing.dart';
import '../../core/theme/zuka_typography.dart';
import '../discovery/discovery_providers.dart';
import 'models.dart';
import 'organiser_providers.dart';
import 'sign_in_screen.dart';
import 'widgets/form_banner.dart';
import 'widgets/form_fields.dart';
import 'widgets/live_confirmation.dart';
import 'widgets/venue_picker.dart';
import 'widgets/zuka_button.dart';

/// The `/host` route (§5 entry). Requires an authenticated organiser session:
/// resolves it (cold-start restores any persisted session), shows §5A sign-in
/// when signed out, else the Go-Live flow. The single deliberate gate — there is
/// no self-serve sign-up path.
class HostScreen extends ConsumerWidget {
  const HostScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(organiserSessionProvider);
    // Only the very first cold resolve shows a loader; sign-in submit does not
    // pass through here (SignInScreen owns that), so the form never flashes.
    if (session.isLoading && !session.hasValue) {
      return const Scaffold(
        backgroundColor: ZukaColors.midnight,
        body: Center(
          child: CircularProgressIndicator(color: ZukaColors.emberGold),
        ),
      );
    }
    final personId = session.valueOrNull;
    if (personId == null) return const SignInScreen();
    return const GoLiveScreen();
  }
}

/// §5B/§5C/confirmation — the create → publish → go_live flow on one screen,
/// switching sub-views on the controller phase. The draft lives here (not in a
/// child) so the §5C summary can show what was entered.
class GoLiveScreen extends ConsumerStatefulWidget {
  const GoLiveScreen({super.key});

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
    // Start every visit on a clean form — the controller is a durable provider,
    // so a prior LIVE outcome would otherwise re-show. Reset after the frame.
    Future.microtask(() {
      if (mounted) ref.read(goLiveControllerProvider.notifier).reset();
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _title.dispose();
    super.dispose();
  }

  void _submitCreate() {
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

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(goLiveControllerProvider);

    // LIVE — the coral moment, then auto route-back. Schedule exactly once.
    if (state.phase == GoLivePhase.live) {
      if (!_liveHandled) {
        _liveHandled = true;
        _liveTimer = Timer(const Duration(milliseconds: 1600), _closeLoop);
      }
      return LiveConfirmation(title: state.title, onSeeItLive: _closeLoop);
    }

    final submitting = state.phase == GoLivePhase.submitting;
    final onCreateForm = state.gatheringId == null;

    return Scaffold(
      backgroundColor: ZukaColors.midnight,
      appBar: AppBar(
        backgroundColor: ZukaColors.midnight,
        elevation: 0,
        iconTheme: const IconThemeData(color: ZukaColors.ink4),
        title: Text(
          onCreateForm ? 'What are you putting on?' : 'Ready',
          style: ZukaTypography.h3.copyWith(color: ZukaColors.ink5),
        ),
      ),
      body: SafeArea(
        child: onCreateForm
            ? _CreateForm(
                draft: _draft,
                titleController: _title,
                errors: _errors,
                submitting: submitting,
                banner: state.bannerError,
                bannerOffline: state.isOfflineError,
                onChanged: () => setState(() {}),
                onSubmit: _submitCreate,
              )
            : _ReadyView(
                draft: _draft,
                title: state.title,
                phase: state.phase,
                submitting: submitting,
                banner: state.bannerError,
                bannerOffline: state.isOfflineError,
              ),
      ),
    );
  }
}

/// §5B — the create form. One vertical stack in `create_gathering` param order.
class _CreateForm extends ConsumerWidget {
  const _CreateForm({
    required this.draft,
    required this.titleController,
    required this.errors,
    required this.submitting,
    required this.banner,
    required this.bannerOffline,
    required this.onChanged,
    required this.onSubmit,
  });

  final GatheringDraft draft;
  final TextEditingController titleController;
  final GatheringFormErrors errors;
  final bool submitting;
  final String? banner;
  final bool bannerOffline;
  final VoidCallback onChanged;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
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
                enabled: !submitting,
                maxLength: 120,
              ),
              const SizedBox(height: ZukaSpacing.md),
              ChoiceSelector<GatheringMedium>(
                label: 'Medium',
                options: GatheringMedium.values,
                labelOf: (m) => m.label,
                selected: draft.medium,
                enabled: !submitting,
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
                  enabled: !submitting,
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
                enabled: !submitting,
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
                enabled: !submitting,
                firstDate: draft.startsAt,
                onChanged: (dt) {
                  draft.endsAt = dt;
                  onChanged();
                },
              ),
              const SizedBox(height: ZukaSpacing.md),
              ChoiceSelector<GatheringTypeOption>(
                label: 'Type',
                options: kGatheringTypes,
                labelOf: (t) => t.label,
                selected: draft.type,
                enabled: !submitting,
                error: errors.type,
                onSelect: (t) {
                  draft.type = t;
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
            label: 'Create gathering',
            loading: submitting,
            onPressed: onSubmit,
          ),
        ),
      ],
    );
  }
}

/// §5C — the just-created DRAFT (or a published-not-live gathering). Neutral
/// summary (NO coral — not live yet) + the Go-Live actions.
class _ReadyView extends ConsumerWidget {
  const _ReadyView({
    required this.draft,
    required this.title,
    required this.phase,
    required this.submitting,
    required this.banner,
    required this.bannerOffline,
  });

  final GatheringDraft draft;
  final String? title;
  final GoLivePhase phase;
  final bool submitting;
  final String? banner;
  final bool bannerOffline;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final published = phase == GoLivePhase.publishedNotLive;
    final controller = ref.read(goLiveControllerProvider.notifier);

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
              _summaryRow('Type', draft.type?.label ?? '—'),
              _summaryRow('Medium', draft.medium.label),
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
