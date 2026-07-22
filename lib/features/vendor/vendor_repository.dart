import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';
import 'vendor_models.dart';

/// The vendor console's write/read surface (F009). Wraps the THREE real,
/// unmodified backend RPCs — `list_open_vendor_tiers` (S037/S040),
/// `register_vendor_credential` (S023/S026), `vendor_status_toggle` (S023) —
/// every call through [ZukaRpcClient], never a raw `supabase.rpc` in a
/// widget/provider (the RPC-contract discipline). All three are
/// `authenticated`-only, SECURITY DEFINER, and bind the caller via `auth.uid()`
/// server-side, so this layer passes only ids — never a person/company id.
class VendorRepository {
  VendorRepository(this._rpc);

  final ZukaRpcClient _rpc;

  /// `vendor_console_context(gid)` → the caller's OWN acting context for this
  /// gathering (team · terms template · presence · status), or `null` when there is
  /// no acting team to resolve (caller in no vendor company, or none for this
  /// gathering). The RPC is SECURITY DEFINER + `auth.uid()`-bound and self-scopes to
  /// the caller's own companies (own-team-only — no cross-vendor leakage); a
  /// non-member gets zero rows, mapped here to `null`. anon is blocked at the ACL
  /// layer (`42501`). Returns at most one row.
  Future<VendorConsoleContext?> resolveConsoleContext(String gatheringId) async {
    final raw = await _rpc.call('vendor_console_context', params: {
      'p_gathering_id': gatheringId,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) return null;
    return VendorConsoleContext.fromRow(rows.first);
  }

  /// `my_vendor_events()` → the gatherings the caller's vendor team(s) are
  /// registered for (a vendor credential exists), ordered live → upcoming → past.
  /// SECURITY DEFINER + `auth.uid()`-bound, self-scoped to the caller's own teams
  /// (own-events-only — a caller never sees a gathering it isn't registered for);
  /// a non-vendor / person-less caller gets **zero rows** (a clean empty state, not
  /// an error). anon is blocked at the ACL layer. Naturally bounded (LIMIT 50 —
  /// echoed to the RPC contract §5).
  Future<List<VendorEvent>> listMyEvents() async {
    final raw = await _rpc.call('my_vendor_events');
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.map(VendorEvent.fromRow).toList(growable: false);
  }

  /// `list_open_vendor_tiers(gid)` → the gathering's OPEN vendor tiers for the
  /// calling vendor company. A non-vendor caller gets **zero rows** (a clean
  /// empty state, not an error — the RPC returns rather than raises); anon is
  /// blocked at the ACL layer (`42501`, surfaced as the wrapper's generic error).
  /// Naturally bounded (one gathering, tiers capped at 8 — Vol 14 Ch2).
  Future<List<OpenVendorTier>> listOpenTiers(String gatheringId) async {
    final raw = await _rpc.call('list_open_vendor_tiers', params: {
      'p_gathering_id': gatheringId,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.map(OpenVendorTier.fromRow).toList(growable: false);
  }

  /// `register_vendor_credential(gid, tid, team, terms)` → the minted
  /// PAYMENT_PENDING vendor credential. **Not idempotent beyond the one-credential
  /// unique guard**: a repeat for a team that already holds an active credential
  /// raises `unique_violation` (`23505`). No blanket retry (ADR-021) — a register
  /// creates a real pending ticket, so a network-ambiguous failure MAY have
  /// landed; the caller re-checks by hand, never auto-retries.
  ///
  /// Argument order matches the LIVE signature
  /// `register_vendor_credential(p_gathering_id, p_tier_id, p_vendor_team_id,
  /// p_terms_template_id)` (20260709120000) — named params, so order is
  /// documentary, but pinned here so a signature drift is caught in review.
  Future<RegisteredCredential> registerCredential({
    required String gatheringId,
    required String tierId,
    required String vendorTeamId,
    required String termsTemplateId,
  }) async {
    final raw = await _rpc.call('register_vendor_credential', params: {
      'p_gathering_id': gatheringId,
      'p_tier_id': tierId,
      'p_vendor_team_id': vendorTeamId,
      'p_terms_template_id': termsTemplateId,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      // A successful register always returns exactly one row; an empty result is
      // a contract violation, surfaced generically rather than faking success.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    return RegisteredCredential.fromRow(rows.first);
  }

  /// `vendor_status_toggle(presence, command)` → the `(old, new)` transition.
  /// The command is a [VendorStatusCommand] whose `.wire` string is the exact
  /// vocabulary the RPC expects. Refuses a CLOSED (terminal) presence and a
  /// non-member caller server-side.
  Future<VendorStatusResult> toggleStatus({
    required String vendorPresenceId,
    required VendorStatusCommand command,
  }) async {
    final raw = await _rpc.call('vendor_status_toggle', params: {
      'p_vendor_presence_id': vendorPresenceId,
      'p_command': command.wire,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    return VendorStatusResult.fromRow(rows.first);
  }

  // =========================================================================
  // Orders tab (C3) — the live fulfilment queue. One read + four transitions,
  // each a thin wrapper over the LIVE, unmodified RPC (S076 read · S025 writes).
  // The caller passes ONLY ids/tokens — the server binds the team via auth.uid()
  // → `_vendor_team_ids_for_caller()`. Money-blind: no funds move here.
  // =========================================================================

  /// `my_team_vendor_orders(gid[, status])` → the caller team's orders for one
  /// gathering, render-ready and **live-first** (active states before terminal,
  /// oldest `placed_at` first within each). Own-team-only (another team's/
  /// company's orders never appear); a non-vendor / person-less caller gets
  /// **zero rows** (a clean empty state, not an error). Bounded ≤ 200 (§5) — a
  /// 201st is silently absent, and a trim drops terminal rows first. `status`
  /// (optional) narrows to one domain value; `null` returns every status and the
  /// client buckets. Render in server order — do NOT re-sort the queue.
  Future<List<VendorOrder>> listTeamOrders(
    String gatheringId, {
    String? status,
  }) async {
    final raw = await _rpc.call('my_team_vendor_orders', params: {
      'p_gathering_id': gatheringId,
      'p_status': ?status,
    });
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return rows.map(VendorOrder.fromRow).toList(growable: false);
  }

  /// `accept_vendor_order(order)` → PLACED→PREPARING, returning the new status.
  /// The server refuses a non-team caller (`42501`), a gone order (`no_data_found`),
  /// and any status other than PLACED (`check_violation`/`23514`).
  Future<VendorOrderStatus> acceptOrder(String orderId) =>
      _transition('accept_vendor_order', {'p_order_id': orderId});

  /// `ready_vendor_order(order)` → PREPARING→READY, returning the new status.
  /// Refuses any status other than PREPARING (`check_violation`/`23514`).
  Future<VendorOrderStatus> readyOrder(String orderId) =>
      _transition('ready_vendor_order', {'p_order_id': orderId});

  /// `reject_vendor_order(order[, reason])` → PLACED|PREPARING→REJECTED. The
  /// `reasonCode` MUST be one of the four backend-legal codes ([VendorRejectReason])
  /// — the server re-checks it (`check_violation` on an unknown code), so no free
  /// text can reach the immutable payload. `null` = unspecified.
  Future<VendorOrderStatus> rejectOrder(
    String orderId, {
    String? reasonCode,
  }) =>
      _transition('reject_vendor_order', {
        'p_order_id': orderId,
        'p_reason': ?reasonCode,
      });

  /// `collect_vendor_order(token)` → READY→COLLECTED — the FULFILMENT scan. The
  /// caller passes the buyer's pickup TOKEN, not an order id: the RPC binds
  /// identity by token (anti-fraud, R012-N1). A double-scan raises `23505`; an
  /// unknown token `no_data_found`; a foreign team's token `42501`; a
  /// cancelled/rejected/expired order or a past-window collect `check_violation`.
  /// No auto-retry (ADR-021) — a network-ambiguous collect MAY have landed.
  Future<void> collectOrder(String orderQrToken) async {
    await _rpc.call('collect_vendor_order', params: {
      'p_order_qr_token': orderQrToken,
    });
  }

  /// Shared body for accept/ready/reject: call the transition RPC and read the
  /// resulting `status` off its `(order_id, status)` row. An empty result is a
  /// contract violation (a successful transition always returns one row),
  /// surfaced generically rather than faking success.
  Future<VendorOrderStatus> _transition(
    String fn,
    Map<String, dynamic> params,
  ) async {
    final raw = await _rpc.call(fn, params: params);
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    return VendorOrderStatus.fromWire(rows.first['status'] as String);
  }
}
