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
}

/// True when a mapped RPC failure is the PIN-throttle lockout (§10.4, ZK423).
/// Keeps the SQLSTATE-string knowledge in one place rather than sprinkling
/// `'ZK423'` through controllers.
bool isGateLockout(ZukaRpcException e) => e.rawCode == 'ZK423';
