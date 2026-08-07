import 'dart:async';
import 'dart:io';

import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'zuka_rpc_exception.dart';

/// The NO-CACHE list — ADR-021 Rule 2. `check_in_ticket()` and any future
/// admission-verification RPC must NEVER be cached at any layer, ever. This is
/// a fraud control (the rotating `qr_token` only protects against cloning if
/// every scan reads live DB state), not a performance preference.
///
/// A future admission-verification RPC is added here on day one of the
/// migration that introduces it — not discovered later. The wrapper enforces
/// the rule structurally: no caller may hand a NO-CACHE fn to [ZukaRpcClient]
/// through a cached path.
const kNoCacheRpcs = <String>{
  'check_in_ticket',
};

/// Every Supabase RPC call from Flutter goes through this one wrapper — never a
/// raw `supabase.rpc(...)` in widget/provider code. It is the client mirror of
/// the backend's "one policy resolver, checked once" discipline: the
/// error-language mapping, the NO-CACHE guard, and network detection are each
/// correct in exactly one place.
///
/// It is NOT a state-management library (Riverpod providers sit on top and own
/// loading/error/data), NOT a retry engine (Part IV: retries are per-RPC
/// decisions, never a blanket default — a blind retry on a payment RPC is
/// dangerous), and NOT the offline manifest sync (that is ADR-023's separate
/// job, scoped to the scanner screen).
class ZukaRpcClient {
  ZukaRpcClient(this._supabase);

  final SupabaseClient _supabase;

  /// Hard per-call timeout. A backend that is REACHABLE but not responding
  /// (a wedged gateway — the TCP socket accepts but no reply ever comes) would
  /// otherwise leave the UI on the skeleton state forever, because no
  /// SocketException is ever thrown. This bounds that: after the timeout the
  /// call fails as a network error, so the screen degrades to its offline
  /// state. It is NOT a retry (Part IV: retries are per-RPC-category, never a
  /// blanket default) — it fails loud and the caller decides.
  static const kDefaultRpcTimeout = Duration(seconds: 10);

  /// Call an RPC and return its decoded payload (a `List` for table-returning
  /// functions like `discovery_feed`). Throws a [ZukaRpcException] carrying
  /// user-safe copy on any failure.
  ///
  /// [allowCache] is a caller assertion, not a mechanism: passing `true` for a
  /// [kNoCacheRpcs] function is a programming error and asserts in debug.
  /// [timeout] overrides [kDefaultRpcTimeout] for a specific call.
  Future<dynamic> call(
    String fn, {
    Map<String, dynamic>? params,
    bool allowCache = false,
    Duration? timeout,
  }) async {
    assert(
      !(allowCache && kNoCacheRpcs.contains(fn)),
      'NO-CACHE violation: $fn is in kNoCacheRpcs (ADR-021) and can never be '
      'served from cache.',
    );

    try {
      // Wrap in an async closure so `.timeout` applies to a plain Future
      // regardless of the postgrest builder's concrete type.
      Future<dynamic> exec() async => _supabase.rpc(fn, params: params);
      return await exec().timeout(timeout ?? kDefaultRpcTimeout);
    } on PostgrestException catch (e, st) {
      throw mapPostgrestError(fn, e, st);
    } on SocketException {
      // Never reached the backend.
      throw const ZukaRpcException(
        userMessage: "You're offline — showing what we can.",
        isNetwork: true,
      );
    } on TimeoutException {
      throw const ZukaRpcException(
        userMessage: 'The network is slow right now — try again in a moment.',
        isNetwork: true,
      );
    } catch (e, st) {
      // Anything unclassified: log it, show the generic line. Don't leak.
      unawaited(Sentry.captureException(e, stackTrace: st));
      throw const ZukaRpcException(
        userMessage: 'Something went wrong — try again.',
      );
    }
  }

  /// Maps the backend's `ZK4xx` custom-SQLSTATE convention plus the standard
  /// Postgres codes to human copy (Part IV "Unified Error Language"). Anything
  /// unmapped falls back to a generic line AND fires a Sentry breadcrumb with
  /// the raw code, because an unmapped code in production means this map is
  /// stale. `static` so it is unit-testable directly with a constructed
  /// [PostgrestException] (no live client needed).
  static ZukaRpcException mapPostgrestError(
    String fn,
    PostgrestException e,
    StackTrace st,
  ) {
    switch (e.code) {
      case 'ZK429': // Velocity / rate-limit (S010).
        return ZukaRpcException(
          userMessage: "You're going a bit fast — try again in a moment.",
          rawCode: e.code,
        );
      case 'ZK423': // Locked out — PIN throttle (S013).
        return ZukaRpcException(
          userMessage:
              'Locked for a few minutes after too many tries — wait and try again.',
          rawCode: e.code,
        );
      case 'ZK409': // Already claimed — one free ticket per Person per gathering
        // (S028 claim_free_ticket dedupe). A friendly, non-error state: they
        // already hold this ticket. The UI routes to the held ticket.
        return ZukaRpcException(
          userMessage: 'You already have a free ticket for this gathering.',
          rawCode: e.code,
        );
      case 'ZK410': // Sold out — a tier's capacity is exhausted (S029, raised by
        // both claim_free_ticket and the paid engine). Waitlist-honest copy;
        // never a raw count (the backend message carries none either).
        return ZukaRpcException(
          userMessage: 'That ticket type just sold out.',
          rawCode: e.code,
        );
      case 'ZK413': // Poster over the ≤80 KB hero budget (S057
        // attach_gathering_poster). The client compresses UNDER budget before
        // uploading, so this is a backstop/race — surface honest, actionable copy
        // (pick a lighter photo) rather than the generic line.
        return ZukaRpcException(
          userMessage:
              'That photo is too large even after compressing — pick a lighter one.',
          rawCode: e.code,
        );
      case 'ZK426': // Client contract below the server floor (ORR §2.1).
        // The one case where the user CAN act, so tell them plainly instead of
        // the generic line. Before this existed the same condition surfaced as
        // 42501 -> "Something went wrong — try again", and the user retried
        // forever while Sentry logged something indistinguishable from a real
        // bug. Moving THAT outcome is the whole point of the slice.
        //
        // The server's `notice` (client_contract_policy.notice) is
        // operator-editable and preferred, so the upgrade copy can be changed
        // without shipping an app release — which matters precisely because
        // the audience for this message cannot be force-updated.
        return ZukaRpcException(
          userMessage: e.message.isNotEmpty
              ? e.message
              : 'Update ZUKA to continue — this version is out of date.',
          rawCode: e.code,
        );
      case 'P0001': // Deliberate RAISE EXCEPTION — message is already human.
        return ZukaRpcException(
          userMessage: e.message.isNotEmpty
              ? e.message
              : 'That could not be completed — try again.',
          rawCode: e.code,
        );
      case '23505': // unique_violation — someone got there first.
        return ZukaRpcException(
          userMessage: 'Someone else just claimed that — try again.',
          rawCode: e.code,
        );
      case '23514': // check_violation — a business-rule rejection.
        return ZukaRpcException(
          userMessage: "That's not something you can do right now.",
          rawCode: e.code,
        );
      case '40001': // serialization_failure — a contended write the server
        // explicitly marks retriable (e.g. register_person's extreme-race
        // branch). Distinct, non-scary copy; a self-healing condition. The
        // wrapper never auto-retries (ADR-021) — only an idempotent caller may,
        // once (see OrganiserRepository.registerPerson).
        return ZukaRpcException(
          userMessage: 'That didn’t go through — tap again.',
          rawCode: e.code,
        );
      case '42501': // RLS / REVOKE denial — should be impossible for a
        // legitimate client call. Treat as an app bug: log, never explain.
        unawaited(
          Sentry.captureException(
            e,
            stackTrace: st,
            hint: Hint.withMap({'rpc': fn, 'sqlstate': e.code ?? ''}),
          ),
        );
        return ZukaRpcException(
          userMessage: 'Something went wrong — try again.',
          rawCode: e.code,
        );
      case 'P0002': // no_data_found (PL/pgSQL RAISE) — and its SQL-standard
      case '02000': // sibling no_data. An ANTICIPATED, infra-wide hard-fail: the
        // backend raises it in ~70 places (33 migrations) when a looked-up row
        // is gone (tier/team/template/presence, …). It is NOT a stale-map
        // signal, so it must NOT fall through to the default branch's "Unmapped
        // SQLSTATE" breadcrumb (which would spam a false "map is stale" alarm on
        // every documented hit). Surface generic copy but preserve rawCode so
        // domain callers refine it (classifyRegisterError / classifyToggleError).
        return ZukaRpcException(
          userMessage: "That isn't available anymore — refresh and try again.",
          rawCode: e.code,
        );
      default:
        // Unmapped code — surface generic, but leave a trail: the map is stale.
        Sentry.addBreadcrumb(
          Breadcrumb(
            level: SentryLevel.warning,
            category: 'rpc',
            message: 'Unmapped SQLSTATE from $fn',
            data: {'sqlstate': e.code ?? 'null', 'message': e.message},
          ),
        );
        return ZukaRpcException(
          userMessage: 'Something went wrong — try again.',
          rawCode: e.code,
        );
    }
  }
}
