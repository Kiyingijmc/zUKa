import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';

/// The attendee free-claim write surface (F008). Wraps the ONE real backend RPC
/// `claim_free_ticket(p_gathering_id, p_tier_id)` (S028, unmodified) through
/// [ZukaRpcClient] — never a raw `supabase.rpc` in a widget/provider (the
/// RPC-contract discipline). The RPC is `authenticated`-only and binds the Person
/// via `auth.uid()` itself, so this layer passes only the gathering + tier ids;
/// the server resolves the caller.
class TicketClaimRepository {
  TicketClaimRepository(this._rpc);

  final ZukaRpcClient _rpc;

  /// `claim_free_ticket(gid, tid)` → the born-ISSUED free ticket's
  /// `(ticket_id, ticket_ref)`. A free ticket has no payment step: it is issued
  /// immediately with a live `qr_token` (S028), so there is no PENDING/confirm
  /// round-trip to model here.
  ///
  /// **Idempotent per (Person, Gathering)** server-side: a repeat claim raises
  /// `ZK409` (mapped by [ZukaRpcClient] to the already-claimed copy). A `ZK409`
  /// is a SUCCESS-shaped state — the caller ([TicketClaimController]) treats it as
  /// "you already hold one", not a red error. The client still enforces
  /// commit-once (disable-on-submit + a single in-flight guard) so a double-tap
  /// never even reaches the server's idempotency backstop.
  ///
  /// A [ZukaRpcException] carries every documented failure (ZK429 velocity ·
  /// ZK410 sold out · ZK409 already claimed · `23514` not-claimable/paid-tier ·
  /// offline/timeout). No blanket retry (ADR-021): a claim is not safely
  /// blind-retryable beyond the server's own idempotency, so the wrapper never
  /// auto-retries and this layer never adds one.
  Future<ClaimedTicket> claimFreeTicket({
    required String gatheringId,
    required String tierId,
  }) async {
    final raw = await _rpc.call('claim_free_ticket', params: {
      'p_gathering_id': gatheringId,
      'p_tier_id': tierId,
    });
    // RETURNS TABLE(ticket_id uuid, ticket_ref text) → a single-row list.
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      // A successful claim always returns exactly one row; an empty result is an
      // app-contract violation, surfaced generically rather than silently
      // pretending success with a blank ref.
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    final r = rows.first;
    return ClaimedTicket(
      ticketId: r['ticket_id'] as String,
      ticketRef: r['ticket_ref'] as String,
    );
  }
}

/// A freshly-issued free ticket — the `(ticket_id, ticket_ref)` `claim_free_ticket`
/// returns. `ticketRef` is the human-readable code rendered in SpaceMono on the
/// confirmation moment (§8 idiom); `ticketId` addresses the ticket route.
class ClaimedTicket {
  const ClaimedTicket({required this.ticketId, required this.ticketRef});
  final String ticketId;
  final String ticketRef;
}
