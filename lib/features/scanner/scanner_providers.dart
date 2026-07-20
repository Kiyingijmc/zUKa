import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/rpc/rpc_providers.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'scanner_models.dart';
import 'scanner_repository.dart';

// Hand-written Riverpod (ADR-028 §1 deviation-with-cause, same as
// discovery/tickets/organiser providers — build_runner is unusable in this WSL2
// env). Ordinary providers.

final scannerRepositoryProvider = Provider<ScannerRepository>(
  (ref) => ScannerRepository(ref.watch(rpcClientProvider)),
);

/// Copy for a call that never reached the backend during gate work. Calmer than a
/// hard failure — the organiser/operator is likely at a venue on a weak link.
const _kGateOfflineCopy =
    "Can't reach Kampala right now — check your connection and try again.";

// ─────────────────────────────────────────────────────────────────────────────
// ORGANISER DOOR — set up a gate (§10.2 / §10.3)
// ─────────────────────────────────────────────────────────────────────────────

/// The organiser's "set up gate" controller, keyed by gathering id (`autoDispose`
/// so leaving the hand-off frees it; `.family` so each gathering is isolated).
///
/// **Commit-once (F006 precedent):** [setUpGate] creates the session **exactly
/// once** for a not-busy, not-already-ready state — a double-tap or rebuild can't
/// spawn a second `scanner_session`. The `create → generate manifest → confirm`
/// sequence is one unit: once the session exists (create returned), a later
/// manifest/confirm hiccup never fails the whole set-up nor recreates the session.
final gateSetupControllerProvider = NotifierProvider.autoDispose
    .family<GateSetupController, GateSetupState, String>(GateSetupController.new);

class GateSetupController
    extends AutoDisposeFamilyNotifier<GateSetupState, String> {
  @override
  GateSetupState build(String gatheringId) => const GateSetupState();

  String get _gatheringId => arg;

  /// Set up and hand off a gate: generate a 6-digit PIN, `create_scanner_session`,
  /// then `generate_scanner_manifest` (manifest-at-setup, §10.2) and a confirming
  /// `download_scanner_manifest` (proves the operator PIN path end-to-end and
  /// yields the ticket count). The confirm/generate step is best-effort — the
  /// session is already a usable gate once create returns.
  Future<void> setUpGate({required String title}) async {
    // Commit-once: a create in flight or already-succeeded is NEVER re-run.
    if (state.isBusy || state.phase == GateSetupPhase.ready) return;

    state = state.copyWith(phase: GateSetupPhase.creating, clearError: true);
    final repo = ref.read(scannerRepositoryProvider);
    final pin = generateGatePin();

    try {
      final sessionId =
          await repo.createScannerSession(gatheringId: _gatheringId, pin: pin);

      // The session now exists. Manifest generation + a confirming download only
      // enrich the hand-off (the "N tickets saved" count); their failure must not
      // strand a live gate, so they are caught separately and degrade to no count.
      int? ticketCount;
      try {
        await repo.generateManifest(
            gatheringId: _gatheringId, sessionId: sessionId);
        final manifest =
            await repo.downloadManifest(sessionId: sessionId, operatorPin: pin);
        ticketCount = manifest?.ticketCount;
      } on ZukaRpcException {
        // Session is live; list generation/confirm hiccuped. Hand off without the
        // count rather than failing (the operator can still open the gate).
      }

      state = state.copyWith(
        phase: GateSetupPhase.ready,
        session: GateSession(
          sessionId: sessionId,
          gatheringId: _gatheringId,
          gatheringTitle: title,
          pin: pin,
          ticketCount: ticketCount,
        ),
      );
    } on ZukaRpcException catch (e) {
      // NB: on a network-ambiguous create failure a retry MAY mint a second
      // session (unlike money/tier writes, a duplicate scanner session is
      // low-harm — two PINs, the organiser shares one and can close the other).
      // So the create is retryable rather than frozen retry-only.
      state = state.copyWith(
        phase: GateSetupPhase.error,
        error: e.isNetwork ? _kGateOfflineCopy : e.userMessage,
        errorIsNetwork: e.isNetwork,
      );
    }
  }

  /// **RF070 — [Close this gate].** Revoke the handed-off session server-side via
  /// `deactivate_scanner_session`, after which its PIN admits nothing on any
  /// online path (`check_in_ticket` / `download_scanner_manifest` /
  /// `sync_offline_scans` all resolve only on `is_active`). Organiser-only by
  /// construction: the RPC is `auth.uid()`-bound to the session's creator, so the
  /// organiser who set up the gate is exactly who can close it (an anon operator
  /// cannot — its device-local close is a separate Phase-3 concern). Idempotent
  /// server-side; returns `false` on a network/permission failure so the screen
  /// can keep the hand-off up and let the organiser retry.
  Future<bool> closeGate() async {
    final s = state.session;
    if (s == null) return false;
    try {
      return await ref
          .read(scannerRepositoryProvider)
          .deactivateSession(sessionId: s.sessionId);
    } on ZukaRpcException {
      return false;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// OPERATOR DOOR — open a gate with a PIN (§10.4)
// ─────────────────────────────────────────────────────────────────────────────

/// The operator's "open the gate" controller (`autoDispose` — one entry at a
/// time; freed on leaving the entry screen). Maps `download_scanner_manifest`'s
/// three honest outcomes to the three failure phases (§10.4): an empty result →
/// [GateEntryPhase.mismatch] (neutral), `ZK423` → [GateEntryPhase.lockout],
/// network → [GateEntryPhase.offline].
final gateEntryControllerProvider =
    NotifierProvider.autoDispose<GateEntryController, GateEntryState>(
        GateEntryController.new);

class GateEntryController extends AutoDisposeNotifier<GateEntryState> {
  @override
  GateEntryState build() => const GateEntryState();

  /// Open a gate with a session id (from the shared link) + the operator PIN.
  /// Re-runnable after any failure (the operator re-types the PIN); guarded only
  /// against re-entry while a download is in flight or the gate is already open.
  Future<void> openGate({
    required String sessionId,
    required String pin,
  }) async {
    if (state.isBusy || state.isOpen) return;

    state = state.copyWith(phase: GateEntryPhase.opening);
    final repo = ref.read(scannerRepositoryProvider);

    try {
      final manifest =
          await repo.downloadManifest(sessionId: sessionId, operatorPin: pin);
      if (manifest == null) {
        // Empty result — wrong PIN / unknown session / expired. One neutral line;
        // the client cannot tell which, by contract.
        state = const GateEntryState(phase: GateEntryPhase.mismatch);
        return;
      }
      state = GateEntryState(phase: GateEntryPhase.open, manifest: manifest);
    } on ZukaRpcException catch (e) {
      if (isGateLockout(e)) {
        state = const GateEntryState(phase: GateEntryPhase.lockout);
      } else if (e.isNetwork) {
        state = const GateEntryState(phase: GateEntryPhase.offline);
      } else {
        // Any other mapped failure from this anon RPC is unexpected (already
        // Sentry-logged by the wrapper). Fall to the neutral mismatch line — never
        // leak a reason to the operator; they simply re-try.
        state = const GateEntryState(phase: GateEntryPhase.mismatch);
      }
    }
  }

  /// Return to the blank entry form (e.g. after a mismatch, when the operator
  /// edits the PIN — the screen clears the failure as they type).
  void reset() => state = const GateEntryState();
}

// ─────────────────────────────────────────────────────────────────────────────
// SCAN SCREEN — check_in_ticket verdicts (§10.6, Phase 2)
// ─────────────────────────────────────────────────────────────────────────────

/// The scan controller (`autoDispose` — freed on leaving the scan screen).
/// Turns each scanned `qr_token` into one verdict via `check_in_ticket`, holding
/// the **one-result-at-a-time** invariant (§10.10): tokens are accepted only
/// while [ScanPhase.idle]; a [checking]/[result] state ignores new camera frames
/// until the operator dismisses the card ([next]). That guard is also the
/// commit-once tooth — a burst of identical frames fires exactly one check-in.
final scanControllerProvider =
    NotifierProvider.autoDispose<ScanController, ScanState>(ScanController.new);

class ScanController extends AutoDisposeNotifier<ScanState> {
  @override
  ScanState build() => const ScanState();

  /// A ticket `qr_token` is a UUID. A stray non-ticket QR (a flyer, a product
  /// code) is rejected instantly client-side (RS-F028 LOW-2) — no 3G round-trip
  /// and no false "unmapped SQLSTATE" Sentry alarm (the server would reject a
  /// non-uuid with `22P02`). Fail-closed: an unparseable code is NOT-IN-LIST,
  /// never an admit.
  static final _uuidRe = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

  /// Handle one decoded QR token. No-op unless [ScanPhase.idle] (one result at a
  /// time). The operator PIN authenticates the check-in (the gate was opened with
  /// it); it is passed per call, never stored as provider state/key.
  Future<void> onDetect({required String qrToken, required String pin}) async {
    if (state.phase != ScanPhase.idle) return;

    final token = qrToken.trim();
    if (!_uuidRe.hasMatch(token)) {
      // Not a ticket token — reject client-side, no backend hit.
      state = const ScanState(
          phase: ScanPhase.result, verdict: ScanVerdict.notInList);
      return;
    }

    state = const ScanState(phase: ScanPhase.checking);
    try {
      final ok = await ref
          .read(scannerRepositoryProvider)
          .checkInTicket(qrToken: token, operatorPin: pin);
      state = ScanState(
        phase: ScanPhase.result,
        verdict: ScanVerdict.valid,
        checkedInAt: ok.checkedInAt,
      );
    } on ZukaRpcException catch (e) {
      state = ScanState(phase: ScanPhase.result, verdict: verdictFor(e));
    }
  }

  /// Dismiss the current verdict card and resume scanning.
  void next() => state = const ScanState();

  /// Map a `check_in_ticket` failure to its verdict (§10.6). `static`/exported so
  /// it is unit-testable directly with a constructed [ZukaRpcException].
  static ScanVerdict verdictFor(ZukaRpcException e) {
    switch (e.rawCode) {
      case '23505': // already CHECKED_IN — same-moment race online.
        return ScanVerdict.alreadyIn;
      case 'P0002': // no_data_found (PL/pgSQL) …
      case '02000': // … and its SQL-standard sibling — unknown or used token.
        return ScanVerdict.notInList;
      case '23514': // check_violation — non-ISSUED / expired (stale).
        return ScanVerdict.stale;
      default:
        if (e.isNetwork) return ScanVerdict.unreachable;
        // Any other mapped error is unexpected (already Sentry-logged by the
        // wrapper). Fail closed to the reject verdict — never admit on the unknown.
        return ScanVerdict.notInList;
    }
  }
}
