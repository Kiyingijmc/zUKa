import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'auth_repository.dart';
import 'models.dart';
import 'organiser_repository.dart';
import 'venue_self_service.dart';

// Hand-written Riverpod (ADR-028 §1 holds; codegen deferred — same
// deviation-with-cause as discovery_providers.dart, build_runner unusable in
// this WSL2 env). These are ordinary providers.

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(supabaseClientProvider)),
);

final organiserRepositoryProvider = Provider<OrganiserRepository>(
  (ref) => OrganiserRepository(
    ref.watch(rpcClientProvider),
    ref.watch(supabaseClientProvider),
  ),
);

/// The organiser identity session. Value is the caller's own `person.id`, or
/// null when signed out. On cold start it resolves from any persisted
/// supabase_flutter session (so a signed-in organiser skips the sign-in screen).
final organiserSessionProvider =
    AsyncNotifierProvider<OrganiserSession, String?>(OrganiserSession.new);

class OrganiserSession extends AsyncNotifier<String?> {
  @override
  Future<String?> build() =>
      ref.watch(authRepositoryProvider).resolveCurrentPersonId();

  /// Sign in. On success the state becomes the resolved person.id (which flips
  /// the host gate to the Go-Live flow). On failure this RETHROWS the
  /// [AuthFailure]/[ZukaRpcException] so [SignInScreen] — which owns its own submit
  /// UI — can show the banner. It deliberately does NOT emit an intermediate
  /// loading state: that would make the host gate flash its loader over the form.
  ///
  /// Confirm-then-provision (§5D, hosted posture): when the credentials are valid
  /// but no Person is linked yet (the first sign-in after email confirmation),
  /// [AuthRepository.signIn] returns null. We provision from the consent stashed at
  /// sign-up (the idempotent `register_person`) and re-flip to the new person.id.
  /// If nothing was stashed (a legacy account, or consent absent), we NEVER
  /// fabricate consent — surface the honest "not set up to host yet".
  Future<void> signIn(String email, String password) async {
    final auth = ref.read(authRepositoryProvider);
    var personId = await auth.signIn(email, password);
    if (personId == null) {
      final pending = auth.readPendingRegistration();
      if (pending == null) {
        throw const AuthFailure('This account isn’t set up to host yet.');
      }
      personId = await ref.read(organiserRepositoryProvider).registerPerson(
            displayName: pending.displayName,
            consentDataProcessing: true, // only reachable when stashed true
            consentMarketing: pending.consentMarketing,
          );
    }
    state = AsyncValue.data(personId);
  }

  /// Sign up (§5D): create the auth account, provision the Person, and flip the
  /// session to the new `person.id` (which routes the host gate to Create). On the
  /// local/no-confirm posture this is one continuous flow. RETHROWS
  /// [AuthFailure]/[ZukaRpcException] so [SignUpScreen] shows its banner; like
  /// [signIn] it emits no intermediate loading state (the screen owns its submit UI).
  ///
  /// Provision-ambiguity recovery: if a prior attempt already created the auth
  /// session (auth ok, provision dropped), a retry SKIPS `signUp` and just
  /// (idempotently) re-provisions — so a second tap never triggers a spurious
  /// "already registered".
  Future<void> signUp({
    required String email,
    required String password,
    required String displayName,
    required bool consentData,
    required bool consentMarketing,
  }) async {
    final auth = ref.read(authRepositoryProvider);
    if (auth.currentUser == null) {
      final result = await auth.signUp(
        email,
        password,
        displayName,
        consentDataProcessing: consentData,
        consentMarketing: consentMarketing,
      );
      if (!result.hasSession) {
        // Hosted confirm posture: account created, session pending. Provisioning
        // happens on the first confirmed sign-in — [signIn] reads the consent
        // stashed here by [AuthRepository.signUp] and calls the idempotent
        // `register_person` (see [OrganiserSession.signIn]).
        throw const AuthFailure(
          'Check your email to confirm your account, then sign in.',
        );
      }
    }
    final personId = await ref.read(organiserRepositoryProvider).registerPerson(
          displayName: displayName,
          consentDataProcessing: consentData,
          consentMarketing: consentMarketing,
        );
    state = AsyncValue.data(personId);
  }

  Future<void> signOut() async {
    await ref.read(authRepositoryProvider).signOut();
    state = const AsyncValue.data(null);
  }
}

/// VenuePicker source (§5B) — the active venue list. A FutureProvider so the
/// picker gets loading/error/data for free and can retry by invalidating.
final venuesProvider = FutureProvider<List<VenueOption>>(
  (ref) => ref.watch(organiserRepositoryProvider).fetchVenues(),
);

/// The pin-drop create-venue flow (F021). `autoDispose` is load-bearing: each
/// time the organiser opens the "My venue isn't here" sub-flow it must start
/// clean (a stale half-typed venue must never leak across opens). Leaving the
/// sub-flow disposes it; the next open rebuilds a fresh [VenueCreateState].
final venueCreateControllerProvider = NotifierProvider.autoDispose<
    VenueCreateController, VenueCreateState>(VenueCreateController.new);

/// The "Manage your venues" surface (F021) — the organiser's own active venues,
/// with their per-row deactivate lifecycle. `autoDispose`: a live point-in-time
/// read, re-resolved on (re)entry and disposed on exit (same discipline as
/// [myGatheringsProvider]).
final myVenuesControllerProvider =
    NotifierProvider.autoDispose<MyVenuesController, MyVenuesState>(
        MyVenuesController.new);

/// The organiser's OWN gatherings (Hosting A2, F014) — `list_my_gatherings()`.
/// Drives BOTH the Hosting-entry routing fork (≥1 → the list; 0 → straight to
/// Create) and the "Your gatherings" recovery screen itself.
///
/// **`autoDispose` is load-bearing, not a default.** The RPC contract says this
/// is a live point-in-time read — re-resolve on screen (re)entry, never cache
/// across visits (a gathering's status changes from the go-live path or another
/// device). `autoDispose` gives that for free: leaving `/host` disposes it, so
/// the next entry re-fetches. The list screen also `ref.invalidate`s it after a
/// create/resume returns, so a newly-published gathering appears on return.
final myGatheringsProvider = FutureProvider.autoDispose<List<MyGathering>>(
  (ref) => ref.watch(organiserRepositoryProvider).listMyGatherings(),
);

/// §5E tier-name presets — `my_tier_name_suggestions()` (S058). Seeds the
/// create-tier name combobox with the organiser's OWN past tier names.
///
/// **`autoDispose` is load-bearing** (same discipline as [myGatheringsProvider]):
/// the RPC contract is a point-in-time read — re-resolve when the tier step
/// (re)opens, never cache across visits (the organiser may have created new
/// tiers since, e.g. via the R1 post-live reopen path). Leaving the tier step
/// disposes it; the next entry re-fetches ONCE (the tier step watches it at the
/// [TierEditor] level, not per row, not per keystroke).
///
/// The screen degrades loading/error to the plain typable field — suggestions
/// are an enhancement, never a gate on tier entry — so a fetch failure is
/// swallowed at the widget, never surfaced as a banner.
final tierNameSuggestionsProvider = FutureProvider.autoDispose<List<String>>(
  (ref) => ref.watch(organiserRepositoryProvider).fetchTierNameSuggestions(),
);

/// Drives the create → publish → go_live flow (§5B/§5C). Hand-written Notifier
/// emitting an immutable [GoLiveState]. The screen switches sub-views on
/// `state.phase`.
final goLiveControllerProvider =
    NotifierProvider<GoLiveController, GoLiveState>(GoLiveController.new);

/// Drives the §5E-A tier-amendment screen (F017) for ONE gathering, keyed by its
/// id. `autoDispose` + `family`: each amend surface is a live point-in-time read
/// (`tickets_sold` moves as people buy), re-resolved on (re)entry and disposed on
/// exit — never cached across visits (same discipline as [myGatheringsProvider]).
final tierAmendControllerProvider = NotifierProvider.autoDispose
    .family<TierAmendController, TierAmendState, String>(
        TierAmendController.new);

/// The amend controller (F017). Loads the organiser's OWN active tiers for a
/// gathering (RLS-scoped read), then owns the per-row inline-edit lifecycle:
/// validate → diff → `amend_tier` (partial update, never all-NULL) → re-seed from
/// the returned row. Hand-written (no codegen, ADR-028 deviation-with-cause).
class TierAmendController
    extends AutoDisposeFamilyNotifier<TierAmendState, String> {
  OrganiserRepository get _repo => ref.read(organiserRepositoryProvider);

  /// This provider is `autoDispose`: the organiser can leave the screen while a
  /// load or an amend is in flight, disposing this notifier. Setting `state` on a
  /// disposed Notifier throws — so every async continuation checks this first
  /// (the durable [GoLiveController] never needs this; a keyed autoDispose one does).
  bool _disposed = false;

  @override
  TierAmendState build(String arg) {
    ref.onDispose(() => _disposed = true);
    // Fire the initial read; return the loading state synchronously.
    _load();
    return const TierAmendState(loading: true);
  }

  Future<void> _load() async {
    try {
      final tiers = await _repo.listMyTiers(arg);
      if (_disposed) return;
      state = TierAmendState(
        loading: false,
        rows: [for (final t in tiers) AmendRow(tier: t)],
      );
    } on ZukaRpcException catch (e) {
      if (_disposed) return;
      state = TierAmendState(
        loading: false,
        loadError: e.isNetwork
            ? "Can't reach Kampala right now.\nCheck your connection and try again."
            : e.userMessage,
        loadErrorOffline: e.isNetwork,
      );
    }
  }

  /// The error-state Retry — re-run the initial read.
  Future<void> reload() async {
    state = const TierAmendState(loading: true);
    await _load();
  }

  AmendRow? _row(String tierId) {
    for (final r in state.rows) {
      if (r.tier.id == tierId) return r;
    }
    return null;
  }

  void _replace(AmendRow row) {
    state = state.copyWith(rows: [
      for (final r in state.rows) r.tier.id == row.tier.id ? row : r,
    ]);
  }

  /// Open the inline editor on a settled row, seeded from its current values.
  void startEdit(String tierId) {
    final row = _row(tierId);
    if (row == null || row.isSaving) return;
    _replace(row.toEditing());
  }

  /// Close the editor without saving (drops the draft).
  void cancelEdit(String tierId) {
    final row = _row(tierId);
    if (row == null || row.isSaving) return;
    _replace(row.toView());
  }

  /// Push edited text up; clears that row's stale field/row errors so a fresh
  /// keystroke never keeps an error the organiser is already fixing.
  void editField(String tierId,
      {String? name, String? priceText, String? capacityText}) {
    final row = _row(tierId);
    if (row == null || !row.isEditing) return;
    _replace(row.copyWith(
      nameText: name,
      priceText: priceText,
      capacityText: capacityText,
      clearFieldErrors: true,
      clearRowError: true,
    ));
  }

  /// Validate, diff, and — only when something actually changed — call
  /// `amend_tier`. An all-NULL diff is NEVER sent (it just closes the editor: a
  /// no-op amend is a `23514` and redundant event-log noise). On success the row
  /// re-seeds from the RPC's authoritative returned row (no re-read); on failure
  /// it stays in edit with the mapped error and the organiser's typed values.
  Future<void> submitAmend(String tierId) async {
    final row = _row(tierId);
    if (row == null || !row.isEditing) return;

    final result = validateTierAmend(
      tier: row.tier,
      nameText: row.nameText,
      priceText: row.priceText,
      capacityText: row.capacityText,
    );
    if (result.hasErrors) {
      // Set exactly the validated error set (nulls included) — a plain copyWith
      // would keep a stale error where the new value is null.
      _replace(AmendRow(
        tier: row.tier,
        status: AmendRowStatus.editing,
        nameText: row.nameText,
        priceText: row.priceText,
        capacityText: row.capacityText,
        nameError: result.nameError,
        priceError: result.priceError,
        capacityError: result.capacityError,
      ));
      return;
    }

    if (result.diff.isEmpty) {
      _replace(row.toView()); // nothing changed → close, fire no RPC
      return;
    }

    _replace(row.copyWith(
      status: AmendRowStatus.saving,
      clearFieldErrors: true,
      clearRowError: true,
    ));

    try {
      final updated = await _repo.amendTier(
        tierId: tierId,
        tierName: result.diff.name,
        priceUgx: result.diff.priceUgx,
        capacity: result.diff.capacity,
      );
      if (_disposed) return; // navigated away mid-amend
      final cur = _row(tierId);
      if (cur == null) return;
      _replace(cur.toView(updated));
    } on ZukaRpcException catch (e) {
      if (_disposed) return;
      final cur = _row(tierId);
      if (cur == null) return;
      _replace(cur.copyWith(
        status: AmendRowStatus.editing,
        rowError: e.isNetwork
            ? 'We couldn’t confirm that saved. Check your connection and try again.'
            : e.userMessage,
        rowErrorOffline: e.isNetwork,
      ));
    }
  }
}

/// One `create_gathering` payload, frozen. Exists so a retry-only replay can send
/// byte-for-byte what the ambiguous attempt sent, independently of the mutable
/// [GatheringDraft] the screen keeps editing (RS048-F1).
@immutable
class _CreateAttempt {
  const _CreateAttempt({
    required this.venueId,
    required this.title,
    required this.startsAt,
    required this.endsAt,
    required this.gatheringTypes,
    required this.gatheringMedium,
  });

  final String? venueId;
  final String title;
  final DateTime startsAt;
  final DateTime endsAt;

  /// Frozen copy of the tokens (unmodifiable) — the draft's list keeps being
  /// edited behind a pending submit, and a retry-only replay must resend byte
  /// -for-byte what the ambiguous attempt sent (RS048-F1).
  final List<String> gatheringTypes;
  final String gatheringMedium;
}

class GoLiveController extends Notifier<GoLiveState> {
  @override
  GoLiveState build() {
    _gatheringClientKey = mintClientKey();
    return const GoLiveState();
  }

  OrganiserRepository get _repo => ref.read(organiserRepositoryProvider);

  /// Monotonic local id for tier rows. Persists across [reset]/[createGathering]
  /// (the Notifier instance is durable), so a key is never reused — an await can
  /// never land on a row that a shifting list index would mis-identify.
  int _nextTierKey = 0;

  /// The A1 idempotency `client_key` for the CURRENT gathering form-fill. Minted
  /// once per form (in [build] and re-minted on [reset]) and stable across every
  /// retry of the same submission, so a dropped-response re-tap converges on the
  /// existing gathering instead of double-creating (S048). A fresh create form
  /// (reset) gets a NEW key — a genuinely new gathering, not a converge target.
  late String _gatheringClientKey;

  /// The EXACT payload sent on the attempt that failed ambiguously, held while
  /// [GoLiveState.retryOnly] is set. A retry replays this, never the live [draft]
  /// — the server converges on [_gatheringClientKey] alone and ignores the replay's
  /// values, so replaying an edited draft would silently return the OLD gathering
  /// while Ready reported the NEW values (RS048-F1). The form is locked in the UI
  /// too, but the snapshot is what makes the invariant structural: it holds without
  /// pumping a widget, and it is what Ready's title is read from.
  _CreateAttempt? _ambiguousAttempt;

  /// Back to a clean create form (new gathering, or after a completed one).
  void reset() {
    _gatheringClientKey = mintClientKey();
    _ambiguousAttempt = null;
    state = const GoLiveState();
  }

  /// **Recovery (F014).** Seed the flow from an EXISTING gathering (a "Your
  /// gatherings" row tap) so the §5C Ready screen — reused verbatim — offers the
  /// [Go Live] recovery action for it. Only the recoverable states land here
  /// (DRAFT / PUBLISHED / ACTIVE); a LIVE or terminal row routes elsewhere.
  ///
  /// - DRAFT → [GoLivePhase.ready]: [Go Live now] + [Publish only].
  /// - PUBLISHED/ACTIVE → [GoLivePhase.publishedNotLive]: [Go Live now] ALONE —
  ///   the partial-chain recovery (publish-ok / go-live-failed). A second publish
  ///   would 23514, so [goLiveNow] correctly skips it from this phase.
  ///
  /// `tierStepDone: true` skips the create-flow tier editor (we are recovering,
  /// not creating); `resumed: true` tells the Ready view to render honestly from
  /// only the recovery read's fields. `create_gathering` is never re-called — the
  /// row already exists — so no `client_key` is minted here.
  void resume(MyGathering g) {
    _ambiguousAttempt = null;
    state = GoLiveState(
      phase: g.status == 'DRAFT'
          ? GoLivePhase.ready
          : GoLivePhase.publishedNotLive, // PUBLISHED / ACTIVE
      gatheringId: g.id,
      title: g.title,
      tierStepDone: true,
      resumed: true,
    );
  }

  /// §5B submit → `create_gathering`. The screen validates first; this assumes a
  /// valid [draft]. Disable-on-submit is enforced by the submitting phase — UX
  /// now, no longer the only guard: [_gatheringClientKey] makes the write
  /// converge server-side (S048).
  ///
  /// After an ambiguous failure this IGNORES [draft] and replays
  /// [_ambiguousAttempt] — see [GoLiveState.retryOnly] (RS048-F1).
  Future<void> createGathering(GatheringDraft draft) async {
    if (state.phase == GoLivePhase.submitting) return; // already in flight
    final personId = ref.read(organiserSessionProvider).valueOrNull;
    if (personId == null) {
      state = state.copyWith(
        bannerError: 'Your session expired — sign in again.',
      );
      return;
    }

    final attempt = state.retryOnly && _ambiguousAttempt != null
        ? _ambiguousAttempt!
        : _CreateAttempt(
            venueId: draft.medium.requiresVenue ? draft.venue?.id : null,
            title: draft.title,
            startsAt: draft.startsAt!,
            endsAt: draft.endsAt!,
            gatheringTypes: List.unmodifiable(draft.typeTokens),
            gatheringMedium: draft.medium.token,
          );

    state = state.copyWith(phase: GoLivePhase.submitting, clearBanner: true);
    try {
      final id = await _repo.createGathering(
        organiserPersonId: personId,
        venueId: attempt.venueId,
        title: attempt.title,
        startsAt: attempt.startsAt,
        endsAt: attempt.endsAt,
        gatheringTypes: attempt.gatheringTypes,
        gatheringMedium: attempt.gatheringMedium,
        clientKey: _gatheringClientKey,
      );
      _ambiguousAttempt = null;
      // Title comes from [attempt], NOT [draft] — on a converged replay the row
      // the server returned is the one we sent, so Ready shows what is actually
      // in the database.
      state = GoLiveState(
        phase: GoLivePhase.ready,
        gatheringId: id,
        title: attempt.title.trim(),
      );
    } on ZukaRpcException catch (e) {
      // The write is idempotent now (S048 client_key) and the repo already
      // auto-retried a network failure a bounded number of times. If it STILL
      // failed on the network, the write may nonetheless have landed — so we go
      // retry-only: the key stays stable, the payload is frozen at [attempt], and
      // the form locks. A re-tap converges on the same gathering and Ready tells
      // the truth (RS048-F1). A hard rejection definitively did not land, so that
      // path stays editable and drops the snapshot.
      _ambiguousAttempt = e.isNetwork ? attempt : null;
      state = state.copyWith(
        phase: GoLivePhase.form,
        bannerError: e.isNetwork
            ? 'We couldn’t confirm that saved. Tap Try again — your details are '
                'locked so it can’t be created twice.'
            : e.userMessage,
        isOfflineError: e.isNetwork,
        retryOnly: e.isNetwork,
      );
    }
  }

  // ── TICKET TIERS (F006) ────────────────────────────────────────────────────
  // The tier step lives inside GoLivePhase.ready (after create, before publish).
  // Every method addresses a row by its stable [TierEntry.key], never by list
  // index, so an await can't mutate the wrong row. `create_tier` converges on a
  // per-row [TierEntry.clientKey] (S048), so a retry is safe; [submitTier] stays
  // the single commit-once chokepoint — a row that has returned a `tier_id` is
  // never resubmitted, by any path (including Skip), which keeps the replay off
  // the wire at all rather than relying on the server to converge it.

  TierEntry? _tier(int key) {
    for (final t in state.tiers) {
      if (t.key == key) return t;
    }
    return null;
  }

  void _replaceTier(TierEntry row) {
    state = state.copyWith(tiers: [
      for (final t in state.tiers) t.key == row.key ? row : t,
    ]);
  }

  static bool _rowEmpty(TierEntry t) =>
      t.name.trim().isEmpty &&
      t.priceText.trim().isEmpty &&
      t.capacityText.trim().isEmpty;

  /// Append a fresh, empty tier row for the organiser to fill. Capped at
  /// [kMaxTiersPerGathering] (Vol 14 Ch2) — mirrors the server's own cap.
  void addTierRow() {
    if (state.tiers.length >= kMaxTiersPerGathering) return;
    state = state.copyWith(
      tiers: [...state.tiers, TierEntry(key: _nextTierKey++, clientKey: mintClientKey())],
    );
  }

  /// Edit an uncommitted, not-in-flight row. A committed or committing row is
  /// immutable (the commit-once invariant is structural, not just guarded at
  /// submit). A retry-only row — one whose write may have landed — is immutable
  /// too: its key must stay stable, and the server would converge a replay onto
  /// the OLD values while the card showed the new ones ([TierEntry.isRetryOnly],
  /// RS048-F1). Editing clears that row's stale errors.
  void editTier(int key,
      {String? name, String? priceText, String? capacityText}) {
    final row = _tier(key);
    if (row == null || row.isCommitted || row.isBusy || row.isRetryOnly) return;
    _replaceTier(row.copyWith(
      name: name,
      priceText: priceText,
      capacityText: capacityText,
      clearRowError: true,
      clearFieldErrors: true,
    ));
  }

  /// Remove an editable/hard-failed row. A committed row cannot be removed — there
  /// is no delete RPC (deliberately out of scope), so the client must not pretend
  /// one tier can be un-created. A committing row is left alone. A RETRY-ONLY row
  /// cannot be removed either: its write may have landed, so dropping it would
  /// hide a real tier — and the organiser's next row would carry a NEW key and
  /// duplicate it. That is the same divergence [TierEntry.isRetryOnly] closes,
  /// through a different door (RS048-F1).
  void discardTier(int key) {
    state = state.copyWith(tiers: [
      for (final t in state.tiers)
        if (!(t.key == key &&
            !t.isRetryOnly &&
            (t.status == TierStatus.editing || t.status == TierStatus.failed)))
          t,
    ]);
  }

  /// The commit-once submit. Validates, then calls `create_tier` for a row that
  /// has never committed. On success the row is [committed] with its server
  /// `tier_id` and is never sent again. On a hard rejection the row is [failed]
  /// and safely fixable (the write did not land). On a network failure the repo
  /// already auto-retried (bounded); if it still failed, the row's stable
  /// [TierEntry.clientKey] makes a hand re-tap converge on the same tier — safe,
  /// no duplicate (S048; the §8 submit-ambiguity posture is gone).
  Future<void> submitTier(int key) async {
    final gid = state.gatheringId;
    if (gid == null) return;
    final row = _tier(key);
    if (row == null) return;
    // Commit-once: a committed or in-flight row is NEVER resubmitted. Since S048
    // this is the FIRST line of defence, not the only one — it keeps the replay
    // off the wire; the row's client_key converges one that reaches the server.
    // Skip runs through it too.
    if (row.isCommitted || row.isBusy) return;

    final validated = row.validated();
    if (validated.hasFieldErrors) {
      _replaceTier(validated);
      return;
    }

    _replaceTier(validated.copyWith(
      status: TierStatus.committing,
      clearRowError: true,
    ));

    try {
      final tierId = await _repo.createTier(
        gatheringId: gid,
        tierName: validated.name,
        priceUgx: validated.priceUgx!, // validated ⇒ parses cleanly
        capacity: validated.capacity, // blank ⇒ null ⇒ unlimited
        clientKey: validated.clientKey, // stable across retries ⇒ converges
      );
      final cur = _tier(key);
      if (cur == null) return; // row vanished mid-flight (can't happen: busy)
      _replaceTier(cur.copyWith(
        status: TierStatus.committed,
        tierId: tierId,
        clearRowError: true,
      ));
    } on ZukaRpcException catch (e) {
      final cur = _tier(key);
      if (cur == null) return;
      _replaceTier(cur.copyWith(
        status: TierStatus.failed,
        error: e.isNetwork
            ? 'We couldn’t confirm that saved. Tap Try again — this tier’s '
                'values are locked so it can’t be added twice.'
            : e.userMessage,
        errorIsNetwork: e.isNetwork,
      ));
    }
  }

  /// Ruling (A): a skipped tier step creates EXACTLY ONE free, unlimited tier —
  /// `create_tier(gid, 'General entry', 0, NULL)` — through the SAME commit-once
  /// [submitTier] path a hand-typed tier uses. That is why a re-tapped Skip
  /// cannot mint two "General entry" tiers: the second tap sees the first row
  /// busy (or already committed) and no-ops. On success the step is done and the
  /// gathering is claimable; on failure the row stays visible to retry (R1).
  Future<void> skipTierStep() async {
    // Already ticketable, or a submit is in flight → nothing to do.
    if (state.hasCommittedTier || state.tiers.any((t) => t.isBusy)) return;

    // Reuse a prior (failed) default-free row on a retry rather than stacking
    // duplicates; else create the one row.
    TierEntry? existing;
    for (final t in state.tiers) {
      if (t.name == kDefaultTierName && !t.isCommitted) {
        existing = t;
        break;
      }
    }
    final int key;
    if (existing != null) {
      key = existing.key;
    } else {
      key = _nextTierKey++;
      state = state.copyWith(
        tiers: [...state.tiers, TierEntry.defaultFree(key: key, clientKey: mintClientKey())],
      );
    }

    await submitTier(key);
    if (_tier(key)?.isCommitted ?? false) {
      state = state.copyWith(tierStepDone: true);
    }
  }

  /// Leave the tier step for the §5C Ready summary. Empty draft rows are
  /// dropped. If a NON-empty uncommitted row remains, we refuse to proceed
  /// (returns false) so the organiser explicitly commits or removes it — never a
  /// silently-lost tier, never a dirty draft carried into Ready. Zero committed
  /// tiers IS allowed to proceed (R1: don't block go-live; the Ready pane tells
  /// the truth instead).
  bool finishTierStep() {
    final kept = [
      for (final t in state.tiers)
        if (!(t.status == TierStatus.editing && _rowEmpty(t))) t,
    ];
    final dirty = kept.any(
        (t) => !t.isCommitted && !t.isBusy && !_rowEmpty(t));
    if (dirty) {
      state = state.copyWith(tiers: kept);
      return false;
    }
    state = state.copyWith(tiers: kept, tierStepDone: true);
    return true;
  }

  /// R1 recovery: re-open the tier step to add a tier even AFTER go-live.
  /// `create_tier` legally accepts DRAFT/PUBLISHED/ACTIVE/LIVE, so a post-live
  /// add is valid — the UI just has to keep offering it when the gathering went
  /// live with no committed tier.
  void reopenTierStep() {
    if (state.gatheringId == null) return;
    state = state.copyWith(tierStepDone: false, clearBanner: true);
  }

  /// §5C primary — "Go Live now": `publish_gathering` then `go_live`, ONE intent.
  /// If we are retrying from [GoLivePhase.publishedNotLive], publish already
  /// happened — call go_live ALONE (a second publish would 23514).
  Future<void> goLiveNow() async {
    final id = state.gatheringId;
    if (id == null || state.phase == GoLivePhase.submitting) return;
    final alreadyPublished = state.phase == GoLivePhase.publishedNotLive;

    state = state.copyWith(phase: GoLivePhase.submitting, clearBanner: true);
    try {
      if (!alreadyPublished) {
        await _repo.publishGathering(id);
      }
      // Publish is done (or was already) — now the live step, tracked
      // separately so a go_live failure lands in publishedNotLive (safe retry)
      // rather than looking like a publish failure.
      try {
        await _repo.goLive(id);
        state = state.copyWith(phase: GoLivePhase.live, clearBanner: true);
      } on ZukaRpcException catch (e) {
        state = state.copyWith(
          phase: GoLivePhase.publishedNotLive,
          bannerError: e.userMessage,
          isOfflineError: e.isNetwork,
        );
      }
    } on ZukaRpcException catch (e) {
      // publish itself failed → still a DRAFT, back to the Ready screen.
      state = state.copyWith(
        phase: GoLivePhase.ready,
        bannerError: e.userMessage,
        isOfflineError: e.isNetwork,
      );
    }
  }

  /// §5C secondary — "Publish only, go live later": just `publish_gathering`.
  /// Lands in [GoLivePhase.publishedNotLive] (discoverable, not live) with no
  /// error banner — the same screen that offers a later [Go Live].
  Future<void> publishOnly() async {
    final id = state.gatheringId;
    if (id == null || state.phase == GoLivePhase.submitting) return;
    state = state.copyWith(phase: GoLivePhase.submitting, clearBanner: true);
    try {
      await _repo.publishGathering(id);
      state = state.copyWith(
        phase: GoLivePhase.publishedNotLive,
        clearBanner: true,
      );
    } on ZukaRpcException catch (e) {
      state = state.copyWith(
        phase: GoLivePhase.ready,
        bannerError: e.userMessage,
        isOfflineError: e.isNetwork,
      );
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// VENUE SELF-SERVICE CONTROLLERS (F021) — the client of S051's create_venue /
// deactivate_venue. Pure models + copy maps live in venue_self_service.dart; the
// controllers here own the async lifecycle (same split as GatheringDraft ↔
// GoLiveController). Both are `autoDispose`, so an async continuation can outlive
// the sheet — each guards `_disposed` before touching `state` (the durable
// GoLiveController never needs this; a keyed/autoDispose one does — the F017
// TierAmendController lesson).
// ─────────────────────────────────────────────────────────────────────────────

/// The pin-drop create-venue flow (F021). `confirmLocation` captures the map's
/// centre coordinate (the widget reads it off the [MapController]); `submit`
/// validates the name, fires `create_venue`, and — on success — parks the created
/// [VenueOption] in state so the sheet pops with it and selects it. Coordinates
/// are validated against the Uganda bbox on the client first (instant feedback);
/// the RPC's `23514` is the backstop.
class VenueCreateController extends AutoDisposeNotifier<VenueCreateState> {
  bool _disposed = false;

  @override
  VenueCreateState build() {
    ref.onDispose(() => _disposed = true);
    return const VenueCreateState();
  }

  OrganiserRepository get _repo => ref.read(organiserRepositoryProvider);

  /// The organiser confirmed the pin at ([lat], [lng]). An out-of-Uganda point
  /// is rejected inline (client-side bbox mirror) and does NOT advance; a valid
  /// point advances to the name+address form.
  void confirmLocation(double lat, double lng) {
    if (!isInsideUganda(lat, lng)) {
      state = state.copyWith(
        locationError:
            'That spot is outside Uganda — move the map so the pin sits inside '
            'the country.',
      );
      return;
    }
    state = state.copyWith(
      phase: VenueCreatePhase.naming,
      lat: lat,
      lng: lng,
      clearLocationError: true,
    );
  }

  /// Back to the map to re-pick (drops the naming-step banner, keeps the pin).
  void backToMap() {
    state = state.copyWith(
      phase: VenueCreatePhase.locating,
      clearBanner: true,
      clearNameError: true,
    );
  }

  /// Clear a stale name error as the organiser types (mirrors the tier editor).
  void clearNameError() {
    if (state.nameError != null) state = state.copyWith(clearNameError: true);
  }

  /// Validate the name, then `create_venue`. On success the state goes [done]
  /// with the created [VenueOption]; on failure it stays on the naming step with
  /// an actionable mapped banner and the typed values intact.
  Future<void> submit({required String name, required String? addressText}) async {
    if (state.submitting) return; // disable-on-submit
    final n = name.trim();
    if (n.isEmpty) {
      state = state.copyWith(nameError: 'Name this venue.');
      return;
    }
    if (n.length > kMaxVenueNameLength) {
      state = state.copyWith(
          nameError: 'Keep the name under $kMaxVenueNameLength characters.');
      return;
    }
    final lat = state.lat, lng = state.lng;
    if (lat == null || lng == null) {
      // Defensive: no confirmed pin — send them back to the map.
      state = state.copyWith(phase: VenueCreatePhase.locating);
      return;
    }

    state = state.copyWith(
      phase: VenueCreatePhase.submitting,
      clearBanner: true,
      clearNameError: true,
    );
    try {
      // Pass the RAW name/address — the repo trims both for the RPC (and the
      // returned option label). `n` was only the validation subject.
      final venue = await _repo.createVenue(
        name: name,
        addressText: addressText,
        lat: lat,
        lng: lng,
      );
      if (_disposed) return; // sheet dismissed mid-flight
      state = state.copyWith(phase: VenueCreatePhase.done, created: venue);
    } on ZukaRpcException catch (e) {
      if (_disposed) return;
      state = state.copyWith(
        phase: VenueCreatePhase.naming,
        bannerError: mapCreateVenueError(e),
        bannerOffline: e.isNetwork,
      );
    }
  }
}

/// The "Manage your venues" controller (F021). Loads the organiser's OWN active
/// venues (creator-scoped RLS read) and owns the per-row deactivate lifecycle:
/// confirm (in the widget, ADR-014) → `deactivate_venue` → drop the row (it's
/// now inactive → gone from the picker too). Hand-written (ADR-028
/// deviation-with-cause, no codegen in this WSL2 env).
class MyVenuesController extends AutoDisposeNotifier<MyVenuesState> {
  bool _disposed = false;

  @override
  MyVenuesState build() {
    ref.onDispose(() => _disposed = true);
    _load();
    return const MyVenuesState(loading: true);
  }

  OrganiserRepository get _repo => ref.read(organiserRepositoryProvider);

  Future<void> _load() async {
    // AWAIT the session rather than reading `.valueOrNull` synchronously.
    // F021-R1 follow-on: `organiserSessionProvider` is an AsyncNotifier, so on a
    // cold open this controller can build BEFORE the person id resolves — the
    // old sync read then saw null, committed an empty list, and never retried.
    // That was survivable while the list only loaded inside Manage mode, but the
    // "Manage your venues" entry row is now gated on `rows`, so losing the race
    // would wrongly HIDE the row for an organiser who does own venues.
    final personId = await ref.read(organiserSessionProvider.future);
    if (_disposed) return;
    if (personId == null) {
      // Genuinely not signed in (shouldn't happen inside /host) — honest empty.
      state = const MyVenuesState(loading: false, rows: []);
      return;
    }
    try {
      final venues = await _repo.listMyVenues(personId);
      if (_disposed) return;
      state = MyVenuesState(
        loading: false,
        rows: [for (final v in venues) MyVenueRow(venue: v)],
      );
    } on ZukaRpcException catch (e) {
      if (_disposed) return;
      state = MyVenuesState(
        loading: false,
        loadError: e.isNetwork
            ? "Can't reach Kampala right now.\nCheck your connection and try again."
            : e.userMessage,
        loadErrorOffline: e.isNetwork,
      );
    }
  }

  /// Error-state Retry — re-run the creator-scoped read.
  Future<void> reload() async {
    state = const MyVenuesState(loading: true);
    await _load();
  }

  MyVenueRow? _row(String venueId) {
    for (final r in state.rows) {
      if (r.venue.id == venueId) return r;
    }
    return null;
  }

  void _replace(MyVenueRow row) {
    state = state.copyWith(rows: [
      for (final r in state.rows) r.venue.id == row.venue.id ? row : r,
    ]);
  }

  /// Deactivate one own venue (the caller has already confirmed — ADR-014). On
  /// success the row is dropped (the venue is now inactive: gone from the picker
  /// and this list). On the no-orphan block / any RPC failure the row stays with
  /// an actionable mapped error.
  Future<void> deactivate(String venueId) async {
    final row = _row(venueId);
    if (row == null || row.deactivating) return;
    _replace(row.copyWith(deactivating: true, clearError: true));
    try {
      await _repo.deactivateVenue(venueId);
      if (_disposed) return;
      state = state.copyWith(
        rows: [for (final r in state.rows) if (r.venue.id != venueId) r],
      );
    } on ZukaRpcException catch (e) {
      if (_disposed) return;
      final cur = _row(venueId);
      if (cur == null) return;
      _replace(cur.copyWith(
        deactivating: false,
        error: mapDeactivateVenueError(e),
        errorOffline: e.isNetwork,
      ));
    }
  }
}
