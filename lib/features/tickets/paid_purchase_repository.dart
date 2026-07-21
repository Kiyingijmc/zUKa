import 'dart:async';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/rpc/zuka_rpc_client.dart';
import '../../core/rpc/zuka_rpc_exception.dart';

/// A launcher indirection so the browser-handoff leg is fake-able in a test — the
/// default is url_launcher's real [launchUrl]. Returns true when the OS accepted
/// the URL (a real browser opened).
typedef UrlLauncher = Future<bool> Function(Uri url);

/// The single rawCode marking a **fail-closed, payment-rail-unavailable** Edge
/// Function failure — the case the controller renders as CALM explanatory copy
/// ("free entry still works"), never a red error. It is a client-side synthetic
/// code (not a backend SQLSTATE); it never reaches the user, only [ZukaRpcClient]'s
/// logging convention.
const String kPaymentUnavailableCode = 'ZKPAYUNAVAIL';

/// The attendee PAID-purchase write surface (F029), the untrusted client half of
/// the S007+ paid path. Mirrors [TicketClaimRepository]: every RPC goes through
/// [ZukaRpcClient] (never a raw `supabase.rpc` in a widget/provider). The two
/// non-RPC legs — the `initiate-flutterwave-payment` Edge Function invoke and the
/// external-browser launch — are held HERE, the boundary layer, and map their
/// failures into the same [ZukaRpcException] error language so the controller
/// keys off `isNetwork`/`rawCode` exactly like every RPC path (the same shape
/// [OrganiserRepository]'s Storage legs use).
///
/// **This client NEVER claims to know whether payment succeeded** (brainstorm §1):
/// it starts a purchase, hands the user to a real browser, and discovers the
/// ISSUED transition only from the server (`my_tickets()`), never from the
/// redirect. The Flutterwave secret lives only in the Edge Function; nothing here
/// touches it.
class PaidPurchaseRepository {
  PaidPurchaseRepository(this._rpc, this._supabase, {UrlLauncher? launcher})
      : _launch = launcher ?? _defaultLaunch;

  final ZukaRpcClient _rpc;
  final SupabaseClient _supabase;
  final UrlLauncher _launch;

  /// The one Edge Function that holds the Flutterwave secret (S007). Named once.
  static const String kPaymentFunction = 'initiate-flutterwave-payment';

  static const String _kUnavailableCopy =
      "This organiser isn't set up to take payments yet — free entry still works.";

  static Future<bool> _defaultLaunch(Uri url) =>
      // NEVER a WebView — the external system browser is the anti-phishing posture
      // (ADR-034 T1 / §7.2; supersedes ADR-030). A WebView hides the URL bar and
      // trains users to enter MoMo PINs on a spoofable surface.
      launchUrl(url, mode: LaunchMode.externalApplication);

  /// `initiate_ticket_purchase(gid, tid, key)` → the freshly-minted PENDING
  /// ticket's `(ticket_id, ticket_ref, amount_ugx, tx_ref)`. Threads the S074
  /// client idempotency key (`p_idempotency_key`) so a double-tap / same-attempt
  /// re-tap **converges** on the existing PENDING ticket instead of double-minting
  /// and double-charging (the RPC has no `tx_ref`-only backstop for a fresh mint).
  ///
  /// A [ZukaRpcException] carries every documented failure (ZK429 velocity ·
  /// ZK410 sold out · `23514` vendor-tier/not-purchasable · `no_data_found`
  /// unknown tier · offline/timeout). No blanket retry (ADR-021) — a landed
  /// purchase is recovered via the idempotency key on a human re-tap, or via
  /// [myTickets] resume, never an auto-loop.
  Future<PurchaseInitiation> initiatePurchase({
    required String gatheringId,
    required String tierId,
    required String idempotencyKey,
  }) async {
    final raw = await _rpc.call('initiate_ticket_purchase', params: {
      'p_gathering_id': gatheringId,
      'p_tier_id': tierId,
      // S074: a uuid param; PostgREST casts the string (same as organiser
      // p_client_key). Reusing the SAME key across a same-attempt retry is what
      // makes the server converge — the controller owns that lifetime.
      'p_idempotency_key': idempotencyKey,
    });
    // RETURNS TABLE(...) → a single-row list.
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    if (rows.isEmpty) {
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
    final r = rows.first;
    return PurchaseInitiation(
      ticketId: r['ticket_id'] as String,
      ticketRef: r['ticket_ref'] as String,
      amountUgx: (r['amount_ugx'] as num).toInt(),
      txRef: r['tx_ref'] as String,
    );
  }

  /// Invoke the Edge Function for [ticketId] and return the hosted checkout link.
  /// Used for BOTH a fresh purchase (with the just-minted ticket) AND a resume
  /// (with an existing PENDING ticket_id — the Edge Function reconstructs the
  /// checkout from the ticket's stored `tx_ref`, `index.ts:107`, so no second
  /// `initiate_ticket_purchase` is needed).
  ///
  /// Maps failures into the error language:
  ///   • payment-rail unavailable (our fn's 5xx: server_misconfigured /
  ///     flutterwave_request_failed / unexpected_response, or a 2xx with no
  ///     `link`) → [kPaymentUnavailableCode] with CALM copy — the fail-closed
  ///     post-tap state (brainstorm §4);
  ///   • `ticket_not_payable` (409) → the ticket is no longer PENDING (already
  ///     paid/expired) → "check Tickets";
  ///   • offline/timeout → `isNetwork` (the PENDING ticket exists; resume later);
  ///   • anything else → generic.
  Future<String> fetchCheckoutLink({required String ticketId}) async {
    try {
      final res = await _supabase.functions
          .invoke(kPaymentFunction, body: {'ticket_id': ticketId})
          .timeout(ZukaRpcClient.kDefaultRpcTimeout);
      // functions_client throws FunctionException on a non-2xx in current
      // versions, but guard the returned-response path too so a version that
      // returns instead of throws maps identically.
      if (res.status < 200 || res.status >= 300) {
        throw _mapStatus(res.status, res.data);
      }
      final data = res.data;
      final link = data is Map ? data['link'] as String? : null;
      if (link == null || link.isEmpty) {
        // A 2xx with no link means the rail produced no checkout — fail-closed.
        throw const ZukaRpcException(
          userMessage: _kUnavailableCopy,
          rawCode: kPaymentUnavailableCode,
        );
      }
      return link;
    } on FunctionException catch (e) {
      throw _mapStatus(e.status, e.details);
    } on SocketException {
      throw const ZukaRpcException(
        userMessage: "You're offline — check Tickets when you're back on.",
        isNetwork: true,
      );
    } on TimeoutException {
      throw const ZukaRpcException(
        userMessage: 'The network is slow right now — check Tickets in a moment.',
        isNetwork: true,
      );
    }
  }

  /// Open [link] in the external browser (never a WebView). Returns false — not
  /// throwing — when the OS refuses the URL, so the controller can surface a calm
  /// "couldn't open the payment page" without a crash.
  Future<bool> openCheckout(String link) async {
    final uri = Uri.tryParse(link);
    if (uri == null) return false;
    try {
      return await _launch(uri);
    } catch (_) {
      return false;
    }
  }

  /// **The first `my_tickets()` client binding (F029).** The return-side source
  /// of truth: after the browser handoff the client re-queries this to discover
  /// the server-owned ISSUED transition, and to detect an existing PENDING ticket
  /// to RESUME rather than re-mint. `my_tickets()` needs no backend change — it
  /// already returns PAYMENT_PENDING/ISSUED/CHECKED_IN rows (bounded ≤100), binds
  /// the caller via `auth.uid()`, and is `authenticated`-only.
  ///
  /// A failure throws [ZukaRpcException] upward; the controller SWALLOWS it on the
  /// return path (a read failure is never a success claim — it just leaves the
  /// current state for a manual retry).
  Future<List<MyTicketSummary>> myTickets() async {
    final raw = await _rpc.call('my_tickets');
    final rows = (raw as List<dynamic>).cast<Map<String, dynamic>>();
    return [
      for (final r in rows)
        MyTicketSummary(
          ticketId: r['ticket_id'] as String,
          status: r['status'] as String,
          gatheringId: r['gathering_id'] as String,
        ),
    ];
  }

  static ZukaRpcException _mapStatus(int status, dynamic details) {
    final code = details is Map ? details['error']?.toString() : null;
    // Fail-closed, CALM: the rail could not produce a checkout. Our Edge Function
    // 5xxs on a missing secret / Flutterwave error / unexpected response — and,
    // once the ADR-026 subaccount split lands, on a missing organiser subaccount.
    // All of them mean the same honest thing to the buyer: not set up yet.
    if (status >= 500 ||
        code == 'server_misconfigured' ||
        code == 'flutterwave_request_failed' ||
        code == 'flutterwave_unexpected_response') {
      return const ZukaRpcException(
        userMessage: _kUnavailableCopy,
        rawCode: kPaymentUnavailableCode,
      );
    }
    // The ticket is no longer awaiting payment (already paid, expired, or not
    // owned) — send them to Tickets rather than re-charging.
    if (status == 409 || code == 'ticket_not_payable') {
      return ZukaRpcException(
        userMessage: 'That ticket is no longer awaiting payment — check Tickets.',
        rawCode: code ?? 'ticket_not_payable',
      );
    }
    return ZukaRpcException(
      userMessage: 'Something went wrong — try again.',
      rawCode: code ?? status.toString(),
    );
  }
}

/// The PENDING ticket `initiate_ticket_purchase` mints: the ids to open checkout
/// and the server-derived amount (integer UGX, SOUL.md — the client never derives
/// price). `txRef` is carried for parity with the contract; the resume path does
/// not need it (the Edge Function reads it off the ticket server-side).
class PurchaseInitiation {
  const PurchaseInitiation({
    required this.ticketId,
    required this.ticketRef,
    required this.amountUgx,
    required this.txRef,
  });
  final String ticketId;
  final String ticketRef;
  final int amountUgx;
  final String txRef;
}

/// One `my_tickets()` row, projected to just what the paid return-path needs.
/// `my_tickets()` returns no `tier_id`, so resolution is keyed per-GATHERING (a
/// documented v1 limitation — one in-flight paid purchase per gathering).
class MyTicketSummary {
  const MyTicketSummary({
    required this.ticketId,
    required this.status,
    required this.gatheringId,
  });
  final String ticketId;
  final String status;
  final String gatheringId;

  bool get isPending => status == 'PAYMENT_PENDING';

  /// Server truth that payment landed and the ticket is real — the only signal
  /// that flips the UI to "you're in".
  bool get isActive => status == 'ISSUED' || status == 'CHECKED_IN';
}
