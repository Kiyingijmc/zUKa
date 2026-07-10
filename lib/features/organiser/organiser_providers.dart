import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'auth_repository.dart';
import 'models.dart';
import 'organiser_repository.dart';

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

/// Drives the create → publish → go_live flow (§5B/§5C). Hand-written Notifier
/// emitting an immutable [GoLiveState]. The screen switches sub-views on
/// `state.phase`.
final goLiveControllerProvider =
    NotifierProvider<GoLiveController, GoLiveState>(GoLiveController.new);

class GoLiveController extends Notifier<GoLiveState> {
  @override
  GoLiveState build() => const GoLiveState();

  OrganiserRepository get _repo => ref.read(organiserRepositoryProvider);

  /// Back to a clean create form (new gathering, or after a completed one).
  void reset() => state = const GoLiveState();

  /// §5B submit → `create_gathering`. The screen validates first; this assumes a
  /// valid [draft]. Disable-on-submit is enforced by the submitting phase (no
  /// idempotency key server-side — a double-create is a real 3G risk).
  Future<void> createGathering(GatheringDraft draft) async {
    if (state.phase == GoLivePhase.submitting) return; // already in flight
    final personId = ref.read(organiserSessionProvider).valueOrNull;
    if (personId == null) {
      state = state.copyWith(
        bannerError: 'Your session expired — sign in again.',
      );
      return;
    }

    state = state.copyWith(phase: GoLivePhase.submitting, clearBanner: true);
    try {
      final id = await _repo.createGathering(
        organiserPersonId: personId,
        venueId: draft.medium.requiresVenue ? draft.venue?.id : null,
        title: draft.title,
        startsAt: draft.startsAt!,
        endsAt: draft.endsAt!,
        gatheringType: draft.type!.token,
        gatheringMedium: draft.medium.token,
      );
      state = GoLiveState(
        phase: GoLivePhase.ready,
        gatheringId: id,
        title: draft.title.trim(),
      );
    } on ZukaRpcException catch (e) {
      // A network timeout AFTER the write may have committed — we cannot know
      // (no idempotency key), so we do NOT auto-retry create (§8
      // submit-ambiguity). Back to the form with honest copy; values are kept
      // by the screen's own state.
      state = state.copyWith(
        phase: GoLivePhase.form,
        bannerError: e.isNetwork
            ? 'We couldn’t confirm that saved — reconnect and check before '
                'creating again.'
            : e.userMessage,
        isOfflineError: e.isNetwork,
      );
    }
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
