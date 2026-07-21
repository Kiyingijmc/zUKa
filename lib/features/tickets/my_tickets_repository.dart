import '../../core/rpc/zuka_rpc_client.dart';

/// The status a held ticket is in, projected from the raw `ticket.status` the
/// backend returns. `my_tickets()` returns the held/active set — PAYMENT_PENDING,
/// ISSUED, CHECKED_IN — **plus REFUND_QUEUED since S030**
/// (`20260713100004_fn_my_tickets_refund_queued_visible.sql:83`): real buyer
/// money, verified paid, ticket undeliverable, refund owed. S030 made that state
/// visible to its owner precisely so "the person owed the money must be able to
/// see it is owed" — so it MUST have its own branch here, never [unknown].
/// REFUNDED is deliberately NOT returned (the row disappears once the human
/// executes the refund).
///
/// [unknown] is a forward-guard for a status this client version has not been
/// taught — never an expected value for any status the RPC returns today.
enum HeldTicketStatus { pending, issued, checkedIn, refundQueued, unknown }

/// One row of the Tickets tab (§8) — a ticket this Person holds, joined to its
/// gathering, render-ready. Parsed from a `my_tickets()` row.
///
/// Distinct from `MyTicketSummary` (paid_purchase_repository.dart, F029): that is
/// a deliberately minimal id/status/gathering projection the paid RESUME path
/// needs; this carries the full display row the list renders. Both read the same
/// `my_tickets()` RPC — the projections are kept separate so the money-path model
/// stays focused (a future cleanup may unify them).
class HeldTicket {
  const HeldTicket({
    required this.ticketId,
    required this.ticketRef,
    required this.status,
    required this.gatheringId,
    required this.gatheringTitle,
    required this.venueName,
    required this.startsAt,
    required this.endsAt,
    required this.gatheringStatus,
    required this.isLive,
  });

  final String ticketId;
  final String ticketRef;

  /// The raw backend status. Prefer [kind] for branching — it is exhaustive and
  /// forward-guarded.
  final String status;

  final String gatheringId;
  final String gatheringTitle;
  final String? venueName;
  final DateTime? startsAt;
  final DateTime? endsAt;

  /// The gathering's own status (PUBLISHED/LIVE/ENDED/…) — separate from the
  /// ticket's. Carried for an honest ENDED/CANCELLED note on the card.
  final String gatheringStatus;

  /// The gathering is LIVE **right now** (`my_tickets.is_live`). Drives the coral
  /// live marker (FDES-02: coral only while the held ticket's gathering is live).
  final bool isLive;

  HeldTicketStatus get kind => switch (status) {
        'PAYMENT_PENDING' => HeldTicketStatus.pending,
        'ISSUED' => HeldTicketStatus.issued,
        'CHECKED_IN' => HeldTicketStatus.checkedIn,
        'REFUND_QUEUED' => HeldTicketStatus.refundQueued,
        _ => HeldTicketStatus.unknown,
      };

  factory HeldTicket.fromRow(Map<String, dynamic> r) => HeldTicket(
        ticketId: r['ticket_id'] as String,
        ticketRef: r['ticket_ref'] as String? ?? '',
        status: r['status'] as String,
        gatheringId: r['gathering_id'] as String,
        gatheringTitle: r['gathering_title'] as String? ?? 'Gathering',
        venueName: r['venue_name'] as String?,
        startsAt: _parseTs(r['starts_at']),
        endsAt: _parseTs(r['ends_at']),
        gatheringStatus: r['gathering_status'] as String? ?? '',
        isLive: r['is_live'] as bool? ?? false,
      );

  static DateTime? _parseTs(dynamic v) =>
      v == null ? null : DateTime.tryParse(v as String)?.toLocal();
}

/// The Tickets tab (§8) read surface. Wraps `my_tickets()` (S029) — the
/// caller-scoped list of held tickets — through [ZukaRpcClient] (never a raw
/// `supabase.rpc`). The RPC is `authenticated`-only and binds the caller via
/// `auth.uid()`, so this passes no ids; the anon case is gated upstream (a
/// signed-out Person has no tickets → the §9.4 empty state), so this layer is
/// only reached for a signed-in caller.
class MyTicketsRepository {
  MyTicketsRepository(this._rpc);

  final ZukaRpcClient _rpc;

  /// `my_tickets()` → the held/active set (PAYMENT_PENDING / ISSUED / CHECKED_IN),
  /// bounded ≤100 rows, upcoming-first (the RPC's own ORDER/LIMIT). A
  /// [ZukaRpcException] propagates (the screen renders its offline/retry state) —
  /// a read failure is NEVER swallowed into a false "no tickets".
  Future<List<HeldTicket>> list() async {
    final raw = await _rpc.call('my_tickets');
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return [for (final r in rows) HeldTicket.fromRow(r)];
  }
}
