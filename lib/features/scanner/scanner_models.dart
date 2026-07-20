import 'dart:math';

import 'package:flutter/foundation.dart';

/// Mint a cryptographically-random 6-digit operator PIN (`create_scanner_session`
/// requires exactly `^[0-9]{6}$`). Generated client-side, passed to the RPC, and
/// shown to the organiser **once** on the hand-off screen — the server keeps only
/// its bcrypt hash, so it is never re-fetchable and rotation is deactivate +
/// recreate (§10.3). `Random.secure()` so a gate PIN is never guessable from a
/// weak PRNG; the full `000000`–`999999` space is used (no leading-zero bias).
String generateGatePin() {
  final rnd = Random.secure();
  return List<int>.generate(6, (_) => rnd.nextInt(10)).join();
}

/// Scanner Pro client models (§10 — M0 check-in). **Phase 1 scope:** the two doors
/// and the session lifecycle — set up a gate, hand it off, open it with a PIN,
/// close it. Live scanning (§10.6, Phase 2) and the offline authority (§10.5/§10.7,
/// Phase 3) extend these types; nothing here reads the bloom filter or the ticket
/// hash set yet.

// ─────────────────────────────────────────────────────────────────────────────
// ORGANISER DOOR — set up a gate, hand it off (§10.2 / §10.3)
// ─────────────────────────────────────────────────────────────────────────────

/// A freshly set-up gate, as the organiser sees it on the hand-off screen.
///
/// The PIN is a **generated** 6-digit secret shown **once** (hold-to-reveal,
/// §10.3) — it is never persisted client-side and never re-fetchable (the server
/// stores only its bcrypt hash). Rotation is deactivate-then-recreate.
@immutable
class GateSession {
  const GateSession({
    required this.sessionId,
    required this.gatheringId,
    required this.gatheringTitle,
    required this.pin,
    this.ticketCount,
  });

  /// `scanner_session.id` (the authority the operator door resolves against —
  /// `download_scanner_manifest(p_session_id, …)`). The human "gate code" the
  /// operator door consumes is derived from this / shared as a link (Phase 1
  /// operator-entry contract).
  final String sessionId;

  final String gatheringId;
  final String gatheringTitle;

  /// The generated 6-digit operator PIN. Shown once; hold-to-reveal; never stored.
  final String pin;

  /// Tickets in the gate list at setup (`generate_scanner_manifest` populated it,
  /// a confirming download counts them). Null when the confirming download was
  /// skipped or failed — the session + manifest still exist server-side, so the
  /// hand-off proceeds without the count rather than blocking on it.
  final int? ticketCount;
}

/// Where the organiser's "set up gate" flow is. A single commit-once action:
/// [GateSetupPhase.creating] covers create-session → generate-manifest as one
/// unit; a retry never spawns a second session.
enum GateSetupPhase { idle, creating, ready, error }

@immutable
class GateSetupState {
  const GateSetupState({
    this.phase = GateSetupPhase.idle,
    this.session,
    this.error,
    this.errorIsNetwork = false,
  });

  final GateSetupPhase phase;

  /// Set once the gate is live and handed off (create + generate returned).
  final GateSession? session;

  /// User-safe copy for [GateSetupPhase.error]; null otherwise.
  final String? error;
  final bool errorIsNetwork;

  bool get isBusy => phase == GateSetupPhase.creating;

  GateSetupState copyWith({
    GateSetupPhase? phase,
    GateSession? session,
    String? error,
    bool clearError = false,
    bool? errorIsNetwork,
  }) =>
      GateSetupState(
        phase: phase ?? this.phase,
        session: session ?? this.session,
        error: clearError ? null : (error ?? this.error),
        errorIsNetwork: clearError ? false : (errorIsNetwork ?? this.errorIsNetwork),
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// OPERATOR DOOR — open a gate with a PIN (§10.4 / §10.5)
// ─────────────────────────────────────────────────────────────────────────────

/// The offline gate list a successful operator download returns
/// (`download_scanner_manifest`). **Phase 1 reads only the summary** — how many
/// tickets, capacity/admitted snapshot, and freshness. Phase 3 extends this with
/// the Bloom pre-filter + the exact `ticket_hashes[]` authority set for offline
/// matching; they are deliberately not carried yet (nothing scans offline in
/// Phase 1, and the manifest is not cached at rest until the encryption phase).
@immutable
class GateManifest {
  const GateManifest({
    required this.manifestId,
    required this.gatheringId,
    required this.ticketCount,
    required this.admittedCount,
    required this.generatedAt,
    required this.validUntil,
    this.capacitySnapshot,
  });

  final String manifestId;
  final String gatheringId;

  /// Size of the `ticket_hashes[]` authority set — the "214 tickets saved" count.
  final int ticketCount;

  /// Admitted-so-far snapshot at generation time.
  final int admittedCount;

  /// Venue capacity snapshot, or null when the gathering has no finite capacity.
  final int? capacitySnapshot;

  final DateTime generatedAt;
  final DateTime validUntil;

  bool isExpired(DateTime now) => !now.isBefore(validUntil);

  /// Decode one `download_scanner_manifest` row. Tolerant of the two shapes a
  /// timestamp/int arrives in from PostgREST (string vs already-typed).
  factory GateManifest.fromRow(Map<String, dynamic> r) {
    final hashes = (r['ticket_hashes'] as List?) ?? const [];
    return GateManifest(
      manifestId: r['manifest_id'] as String,
      gatheringId: r['gathering_id'] as String,
      ticketCount: hashes.length,
      admittedCount: (r['admitted_count'] as num?)?.toInt() ?? 0,
      capacitySnapshot: (r['capacity_snapshot'] as num?)?.toInt(),
      generatedAt: _parseTs(r['generated_at']),
      validUntil: _parseTs(r['valid_until']),
    );
  }

  static DateTime _parseTs(dynamic v) {
    if (v is DateTime) return v;
    return DateTime.tryParse(v as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0);
  }
}

/// Where the operator's "open the gate" flow is (§10.4). The three failure
/// phases are the **honest, indistinguishable** outcomes the S013 throttle
/// contract demands:
///  - [mismatch] — wrong PIN / unknown session / expired session. ONE neutral
///    line; the server returns an empty result with no error, so the client can
///    never tell which of the three it was, by design.
///  - [lockout] — ZK423, 5 fails / 10 min. Self-healing copy; no human unlock.
///  - [offline] — the call never reached the backend.
enum GateEntryPhase { idle, opening, open, mismatch, lockout, offline }

@immutable
class GateEntryState {
  const GateEntryState({
    this.phase = GateEntryPhase.idle,
    this.manifest,
  });

  final GateEntryPhase phase;

  /// Set only on [GateEntryPhase.open] — the downloaded gate list summary.
  final GateManifest? manifest;

  bool get isBusy => phase == GateEntryPhase.opening;
  bool get isOpen => phase == GateEntryPhase.open;

  GateEntryState copyWith({GateEntryPhase? phase, GateManifest? manifest}) =>
      GateEntryState(
        phase: phase ?? this.phase,
        manifest: manifest ?? this.manifest,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// SCAN SCREEN — check_in_ticket verdicts (§10.6, Phase 2)
// ─────────────────────────────────────────────────────────────────────────────

/// The safe result of a successful `check_in_ticket` — deliberately **without
/// `person_id`** (§10.10 hygiene: a gate phone must never accumulate a
/// scan→Person map). The repository discards `person_id` (and the raw ticket
/// uuid) before this is built; only the check-in time and an optional
/// non-PII vendor-lock message survive.
@immutable
class CheckInSuccess {
  const CheckInSuccess({required this.checkedInAt, this.vendorLockMessage});
  final DateTime checkedInAt;

  /// Present only when a *vendor-credential* ticket was scanned at the entry gate
  /// (the check_in vendor branch) — a non-PII operator message. Null for a normal
  /// attendee ticket.
  final String? vendorLockMessage;
}

/// The gate operator's verdict for one scan (§10.6). Phase 2 is **online-only**;
/// the OFFLINE-ACCEPTED state (§10.7) arrives with the manifest matching in
/// Phase 3. Coral never appears on a verdict (Vol 25 Ch4).
enum ScanVerdict {
  /// VALID — admit (success green). `check_in_ticket` succeeded; the token burned.
  valid,

  /// ALREADY CHECKED IN (amber). Online this is a same-moment race only — a used
  /// token's `qr_token` is NULLed, so a re-scan reads as [notInList]; the `23505`
  /// guard fires only when two scans race the same live token.
  alreadyIn,

  /// NOT IN THIS GATE'S LIST (red). `no_data_found` — an unknown token OR an
  /// already-used one (indistinguishable online today). Never accuses.
  notInList,

  /// STALE LIST / STALE TICKET (amber). `check_violation` — the ticket's state
  /// changed since issue (non-ISSUED / expired token).
  stale,

  /// COULDN'T CHECK (neutral). The call never reached the backend. Online-only
  /// Phase 2 makes no admission decision offline — the operator retries. Phase 3
  /// replaces this with the OFFLINE-ACCEPTED manifest path.
  unreachable,
}

/// Where the scan screen is. One result at a time (§10.10 — no scan-while-
/// showing): the camera feeds tokens only while [idle]; a [checking] or [result]
/// state ignores new frames until the operator dismisses the card.
enum ScanPhase { idle, checking, result }

@immutable
class ScanState {
  const ScanState({this.phase = ScanPhase.idle, this.verdict, this.checkedInAt});

  final ScanPhase phase;

  /// Set only on [ScanPhase.result].
  final ScanVerdict? verdict;

  /// The check-in time on a [ScanVerdict.valid] result (never a person id).
  final DateTime? checkedInAt;

  bool get isBusy => phase == ScanPhase.checking;
  bool get showingResult => phase == ScanPhase.result;
}
