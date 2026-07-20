import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'scanner_models.dart';

/// The scanner client's write/read surface (§10 — Phase 1). Wraps the four
/// session-lifecycle RPCs through [ZukaRpcClient] — never a raw `supabase.rpc`
/// in a widget/provider (the RPC-contract discipline). Live scanning
/// (`check_in_ticket`, Phase 2) and offline sync (`sync_offline_scans`, Phase 3)
/// are added by their phases; this layer intentionally covers only the doors.
///
/// **The security-honesty seam** lives in [downloadManifest]: the S013 throttle
/// contract makes a wrong/unknown/expired PIN return an **empty result with no
/// error raised**, while a lockout raises `ZK423` and a dead network raises a
/// socket/timeout. So this method returns `null` for the empty (mismatch) case
/// and lets [ZukaRpcException] propagate for the other two — the caller maps the
/// three to the three honest phases (§10.4) and can never tell wrong-PIN from
/// unknown-session from expired, exactly as the contract requires.
class ScannerRepository {
  ScannerRepository(this._rpc);

  final ZukaRpcClient _rpc;

  /// `create_scanner_session(gathering, pin)` → the new `scanner_session.id`.
  /// Authenticated-organiser only; the server binds the caller via `auth.uid()`
  /// and enforces ownership, so this passes only the gathering id + the generated
  /// PIN. `authorized_kinds` is left NULL (unscoped/all kinds) at M0 —
  /// single-admission scanning; per-kind scoping is a later concern.
  ///
  /// Not idempotent by design: each set-up mints a fresh session (its own PIN);
  /// the controller's commit-once guard is what prevents a double-tap from
  /// creating two.
  Future<String> createScannerSession({
    required String gatheringId,
    required String pin,
  }) async {
    final raw = await _rpc.call('create_scanner_session', params: {
      'p_gathering_id': gatheringId,
      'p_pin': pin,
    });
    return raw as String; // RETURNS uuid — a scalar session id.
  }

  /// `generate_scanner_manifest(gathering, session)` → the new `scanner_manifest.id`.
  /// Organiser-only; upserts the offline authority list for the session so an
  /// active session always has a list (§10.2 manifest-at-setup). Defaults for
  /// Bloom sizing / validity are the server's (expected_n 1000, fp 0.001, 24 h).
  Future<String> generateManifest({
    required String gatheringId,
    required String sessionId,
  }) async {
    final raw = await _rpc.call('generate_scanner_manifest', params: {
      'p_gathering_id': gatheringId,
      'p_scanner_session_id': sessionId,
    });
    return raw as String; // RETURNS uuid — a scalar manifest id.
  }

  /// `download_scanner_manifest(session, pin)` → the gate list, or **`null` on an
  /// empty result** (wrong PIN / unknown session / expired session — the S013
  /// neutral-mismatch case). `ZK423` (lockout) and network failures propagate as
  /// [ZukaRpcException] for the caller to map. PIN is the auth here — the RPC is
  /// anon-callable, no ZUKA account needed (§10.2).
  Future<GateManifest?> downloadManifest({
    required String sessionId,
    required String operatorPin,
  }) async {
    final raw = await _rpc.call('download_scanner_manifest', params: {
      'p_session_id': sessionId,
      'p_operator_pin': operatorPin,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return null; // neutral mismatch — no error, by contract.
    return GateManifest.fromRow(rows.first);
  }

  /// `deactivate_scanner_session(session)` → `true` once inactive (RF070 —
  /// [Close this gate] revokes the session server-side so its PIN admits nothing
  /// on any online path). Operator-only (`auth.uid()`-bound); idempotent
  /// (already-inactive returns `true`). A missing/non-owned session raises
  /// `insufficient_privilege` (mapped to the generic line — non-disclosure).
  Future<bool> deactivateSession({required String sessionId}) async {
    final raw = await _rpc.call('deactivate_scanner_session', params: {
      'p_session_id': sessionId,
    });
    return raw as bool; // RETURNS boolean.
  }

  /// `check_in_ticket(qr_token, pin)` — the NO-CACHE admission authority (already
  /// in `kNoCacheRpcs`, ADR-021). On success returns [CheckInSuccess]; on every
  /// failure the RPC RAISES, so the caller maps the five verdicts (§10.6) from
  /// success vs the mapped SQLSTATE (`23505`→already-in · `no_data_found`→
  /// not-in-list · `check_violation`→stale · network→couldn't-check).
  ///
  /// **`person_id` hygiene (§10.10, security MED):** the RPC returns `person_id`,
  /// but this layer reads only `checked_in_at` + `vendor_lock_message` and
  /// **never touches `person_id`** — it is not returned to the controller/UI, not
  /// logged, not queued. [CheckInSuccess] structurally has no field for it. A gate
  /// phone must not build a scan→Person presence map.
  Future<CheckInSuccess> checkInTicket({
    required String qrToken,
    required String operatorPin,
  }) async {
    final raw = await _rpc.call('check_in_ticket', params: {
      'p_qr_token': qrToken,
      'p_operator_pin': operatorPin,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      // An EMPTY result is NOT an error and NOT a contract violation: the S061
      // check_in_ticket RETURNs zero rows for a wrong PIN OR an out-of-scope
      // ticket kind (`authorized_kinds`). Both must read as NOT-IN-LIST so the
      // gate stays **contextually blind** — a valid GA ticket at a VIP gate must
      // be indistinguishable from an unknown one; never surface a distinct
      // verdict. Throwing a bare [ZukaRpcException] (no rawCode) routes through
      // ScanController.verdictFor's default → notInList, fail-closed. DO NOT
      // special-case this into its own verdict — that leaks the one-bit boundary.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    final r = rows.first;
    // Read only the safe fields. person_id and the raw ticket uuid are ignored.
    return CheckInSuccess(
      checkedInAt: DateTime.tryParse(r['checked_in_at']?.toString() ?? '') ??
          DateTime.now(),
      vendorLockMessage: r['vendor_lock_message'] as String?,
    );
  }
}

/// True when a mapped RPC failure is the PIN-throttle lockout (§10.4, ZK423).
/// Keeps the SQLSTATE-string knowledge in one place rather than sprinkling
/// `'ZK423'` through controllers.
bool isGateLockout(ZukaRpcException e) => e.rawCode == 'ZK423';
