import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/rpc/zuka_rpc_exception.dart';
import '../organiser_providers.dart';
import '../organiser_repository.dart';
import 'poster_media.dart';
import 'poster_service.dart';

/// The `image_picker` + `flutter_image_compress` seam. A plain Provider — the
/// service is stateless; injectability for tests happens at the class boundary
/// ([PosterService]'s constructor), not by overriding this provider.
final posterServiceProvider = Provider<PosterService>((ref) => PosterService());

/// Session-scoped per-gathering dismissal of the "Add a poster" OFFER card. A-08's
/// iron rule: the offer "dismisses per gathering, never nags twice". Durable
/// cross-restart memory would need `shared_preferences` — a new dependency gated
/// behind its own ADR (`discovery_providers.dart:106` makes exactly this call), and
/// Tier 2/3 deps are NOT approved this session. So dismissal is remembered for the
/// app SESSION; the DURABLE suppressor of the *add* offer is the backend truth "this
/// gathering already has a poster" ([OrganiserRepository.fetchPosterPath]), which
/// hides it forever once a poster is set. The "Your gatherings" row is a quiet,
/// non-nagging entry point that needs no dismissal at all.
final posterOfferDismissalProvider =
    NotifierProvider<PosterOfferDismissal, Set<String>>(
        PosterOfferDismissal.new);

class PosterOfferDismissal extends Notifier<Set<String>> {
  @override
  Set<String> build() => <String>{};

  void dismiss(String gatheringId) {
    if (state.contains(gatheringId)) return;
    state = {...state, gatheringId};
  }

  bool isDismissed(String gatheringId) => state.contains(gatheringId);
}

/// The family key: the gathering id plus whether it is currently DISCOVERABLE
/// (PUBLISHED/ACTIVE/LIVE/…). Discoverable ⇒ we can read the current poster via
/// `gathering_detail`; a DRAFT can't be read (the table SELECT is revoked), so the
/// surface opens straight in add mode. A record key gives value-equality caching
/// for free (Dart 3).
typedef PosterKey = ({String gatheringId, bool discoverable});

/// The poster editor's controller, keyed per gathering. `autoDispose` + `family`:
/// each open is a live point-in-time surface (the current poster may have changed
/// on another device), re-resolved on entry and disposed on exit — the same
/// discipline as [TierAmendController]. Guards `_disposed` before every async
/// `state =` (an autoDispose notifier can be torn down mid-flight; the durable
/// GoLiveController never needs this).
final posterControllerProvider = NotifierProvider.autoDispose
    .family<PosterController, PosterState, PosterKey>(PosterController.new);

class PosterController
    extends AutoDisposeFamilyNotifier<PosterState, PosterKey> {
  bool _disposed = false;

  OrganiserRepository get _repo => ref.read(organiserRepositoryProvider);
  PosterService get _svc => ref.read(posterServiceProvider);

  @override
  PosterState build(PosterKey arg) {
    ref.onDispose(() => _disposed = true);
    if (arg.discoverable) {
      _loadExisting();
      return const PosterState(loading: true);
    }
    return const PosterState();
  }

  Future<void> _loadExisting() async {
    try {
      final path = await _repo.fetchPosterPath(arg.gatheringId);
      if (_disposed) return;
      state = state.copyWith(loading: false, posterPath: path);
    } on ZukaRpcException catch (_) {
      // A failed existing-poster read must NEVER strand the surface: degrade to
      // add mode (worst case the organiser re-adds). A read failure is not a
      // reason to block adding a poster.
      if (_disposed) return;
      state = state.copyWith(loading: false);
    }
  }

  /// Pick one image from [source] and stage it for confirm. A cancelled/denied
  /// pick returns cleanly with NO partial state (cancelling is not failing).
  Future<void> pickFrom(ImageSource source) async {
    if (state.busy) return;
    state = state.copyWith(
        busy: true,
        busyLabel: 'Opening…',
        clearError: true,
        overBudget: false,
        clearPreview: true);
    XFile? file;
    try {
      file = await _svc.pick(source: source);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
          busy: false,
          clearBusyLabel: true,
          error: 'Couldn’t open that photo — try another.');
      return;
    }
    if (_disposed) return;
    if (file == null) {
      // Cancelled/denied — clean return.
      state = state.copyWith(busy: false, clearBusyLabel: true);
      return;
    }
    await _ingest(file);
  }

  /// A pick recovered by [recoverLostPosterPickAtStartup] (caveat a) — ingest it
  /// exactly like a fresh pick, so an interrupted pick isn't lost.
  Future<void> ingestLostPick(XFile file) => _ingest(file);

  /// Compress [file] to the ≤ 80 KB budget and stage the result for an EXPLICIT
  /// confirm (no silent background upload — the byte cost is shown first). An
  /// input that can't compress under budget lands in [PosterState.overBudget]
  /// (retry/skip), never an upload.
  Future<void> _ingest(XFile file) async {
    state = state.copyWith(
        busy: true,
        busyLabel: 'Compressing…',
        clearError: true,
        overBudget: false);
    PosterCompressionResult? result;
    try {
      result = await _svc.compressToBudget(file);
    } catch (_) {
      if (_disposed) return;
      state = state.copyWith(
          busy: false,
          clearBusyLabel: true,
          error: 'Couldn’t process that photo — try another.');
      return;
    }
    if (_disposed) return;
    if (result == null) {
      state = state.copyWith(
          busy: false, clearBusyLabel: true, overBudget: true);
      return;
    }
    state = state.copyWith(
        busy: false, clearBusyLabel: true, preview: result, overBudget: false);
  }

  /// Drop the staged preview (choose another / cancel), returning to the current
  /// state (existing poster or empty).
  void discardPreview() {
    if (state.busy) return;
    state = state.copyWith(
        clearPreview: true, overBudget: false, clearError: true);
  }

  void dismissError() {
    state = state.copyWith(clearError: true, overBudget: false);
  }

  /// Upload the staged preview, then `attach_gathering_poster`. On success the
  /// live poster renders (via the public URL) and the OLD object (if this was a
  /// replace) is cleaned best-effort. Errors map through the existing ZK4xx banner
  /// convention.
  Future<void> confirmUpload() async {
    final preview = state.preview;
    if (preview == null || state.busy) return;
    final previousPath = state.posterPath;
    state = state.copyWith(
        busy: true, busyLabel: 'Uploading…', clearError: true);
    String? uploadedPath;
    try {
      uploadedPath = await _repo.uploadPosterBytes(
        gatheringId: arg.gatheringId,
        bytes: preview.bytes,
        ext: preview.ext,
        mime: preview.mimeType,
      );
      final stored = await _repo.attachGatheringPoster(
        gatheringId: arg.gatheringId,
        objectPath: uploadedPath,
      );
      if (_disposed) return;
      // Replace: the OLD object is now a client-known orphan → clean best-effort.
      if (previousPath != null && previousPath != stored) {
        unawaited(_repo.removePosterBytesBestEffort(previousPath));
      }
      state = state.copyWith(
          busy: false,
          clearBusyLabel: true,
          clearPreview: true,
          posterPath: stored);
    } on ZukaRpcException catch (e) {
      if (_disposed) return;
      // A HARD attach rejection definitively did not land → the uploaded bytes are
      // a client-known orphan, safe to clean. A NETWORK failure MIGHT have landed
      // (the reference could point at these bytes), so we must NOT delete them —
      // that orphan, if real, is server-side janitor territory (S057 carry).
      if (uploadedPath != null && !e.isNetwork) {
        unawaited(_repo.removePosterBytesBestEffort(uploadedPath));
      }
      state = state.copyWith(
          busy: false,
          clearBusyLabel: true,
          error: e.userMessage,
          offline: e.isNetwork);
    }
  }

  /// Remove the current poster: `clear_gathering_poster` (human takedown, ADR-014)
  /// then a best-effort byte delete. The caller confirms the intent first.
  Future<void> removePoster() async {
    final path = state.posterPath;
    if (path == null || state.busy) return;
    state = state.copyWith(
        busy: true, busyLabel: 'Removing…', clearError: true);
    try {
      await _repo.clearGatheringPoster(arg.gatheringId);
      if (_disposed) return;
      unawaited(_repo.removePosterBytesBestEffort(path));
      state = state.copyWith(
          busy: false, clearBusyLabel: true, clearPoster: true, clearPreview: true);
    } on ZukaRpcException catch (e) {
      if (_disposed) return;
      state = state.copyWith(
          busy: false,
          clearBusyLabel: true,
          error: e.userMessage,
          offline: e.isNetwork);
    }
  }
}

/// The poster editor's immutable state. One class covers the whole lifecycle:
/// initial existing-poster read → idle (add) / has-poster → compressing →
/// preview (awaiting confirm) → uploading → attached. Errors and the over-budget
/// outcome are flags, not a separate branch, so the surface renders them inline.
@immutable
class PosterState {
  const PosterState({
    this.loading = false,
    this.posterPath,
    this.busy = false,
    this.busyLabel,
    this.preview,
    this.error,
    this.offline = false,
    this.overBudget = false,
  });

  /// The initial `gathering_detail` existing-poster read is in flight (discoverable
  /// gatherings only).
  final bool loading;

  /// The currently attached poster's object path, or null if none. Drives the
  /// public-URL render + the Remove affordance.
  final String? posterPath;

  /// A compress/upload/clear is in flight (disable inputs; show [busyLabel]).
  final bool busy;
  final String? busyLabel;

  /// A compressed poster awaiting an EXPLICIT confirm — its size copy is shown
  /// before any byte is committed.
  final PosterCompressionResult? preview;

  /// A mapped, user-safe error (RPC/storage/network) or null.
  final String? error;

  /// The error is a network failure (calmer, offline-tinted copy; retry stays on).
  final bool offline;

  /// The last pick could not be compressed under the ≤ 80 KB budget — the surface
  /// offers retry/skip and never uploads it.
  final bool overBudget;

  bool get hasPoster => posterPath != null;
  bool get previewing => preview != null;

  PosterState copyWith({
    bool? loading,
    String? posterPath,
    bool clearPoster = false,
    bool? busy,
    String? busyLabel,
    bool clearBusyLabel = false,
    PosterCompressionResult? preview,
    bool clearPreview = false,
    String? error,
    bool clearError = false,
    bool? offline,
    bool? overBudget,
  }) {
    return PosterState(
      loading: loading ?? this.loading,
      posterPath: clearPoster ? null : (posterPath ?? this.posterPath),
      busy: busy ?? this.busy,
      busyLabel: clearBusyLabel ? null : (busyLabel ?? this.busyLabel),
      preview: clearPreview ? null : (preview ?? this.preview),
      error: clearError ? null : (error ?? this.error),
      offline: clearError ? false : (offline ?? this.offline),
      overBudget: overBudget ?? this.overBudget,
    );
  }
}
