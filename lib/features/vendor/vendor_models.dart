import 'package:flutter/foundation.dart';

/// The vendor console's data contracts (F009). Plain, immutable value types that
/// mirror the three backend RPCs' RETURNS TABLE shapes 1:1 — no client-side
/// invention. Money fields are whole-shilling `int` UGX (SOUL.md; never `double`
/// on a price path), rendered only through `PriceText`.

/// One OPEN vendor tier a vendor company member may register against — a row from
/// `list_open_vendor_tiers(p_gathering_id)` (S037/S040). The RPC already applies
/// the "open" predicate (active · capacity slack · price > 0 · ticketable
/// gathering status) and the membership guard, so every tier here is one the
/// caller could actually acquire via `register_vendor_credential`.
@immutable
class OpenVendorTier {
  const OpenVendorTier({
    required this.tierId,
    required this.tierName,
    required this.vendorCategoryId,
    required this.priceUgx,
    required this.capacity,
    required this.ticketsSold,
    required this.slotsRemaining,
  });

  final String tierId;
  final String tierName;
  final String vendorCategoryId;

  /// Whole shillings (BIGINT UGX). Always `> 0` here — the RPC filters out
  /// free/zero-price vendor tiers (S040 discovery/registerable parity), so the
  /// paid vendor-credential flow never sees a "Free" tier.
  final int priceUgx;

  /// `null` when the tier has unlimited capacity.
  final int? capacity;
  final int ticketsSold;

  /// Slots left. `null` when [capacity] is unlimited — render nothing, never a
  /// fabricated number (mirrors the attendee Detail "N left" discipline).
  final int? slotsRemaining;

  factory OpenVendorTier.fromRow(Map<String, dynamic> r) => OpenVendorTier(
        tierId: r['tier_id'] as String,
        tierName: r['tier_name'] as String,
        vendorCategoryId: r['vendor_category_id'] as String,
        priceUgx: (r['price_ugx'] as num).toInt(),
        capacity: (r['capacity'] as num?)?.toInt(),
        ticketsSold: (r['tickets_sold'] as num?)?.toInt() ?? 0,
        slotsRemaining: (r['slots_remaining'] as num?)?.toInt(),
      );
}

/// The credential `register_vendor_credential(...)` mints — a **PAYMENT_PENDING**
/// vendor ticket (the RPC charges through the purchase engine). It carries an
/// [amountUgx] owed and a [txRef]; the actual MoMo/Flutterwave settlement is a
/// separate, money-gated session and is out of F009's scope. The console only
/// reports that the credential was reserved and what is now owed.
@immutable
class RegisteredCredential {
  const RegisteredCredential({
    required this.ticketId,
    required this.ticketRef,
    required this.amountUgx,
    required this.txRef,
    required this.vendorTeamId,
  });

  final String ticketId;
  final String ticketRef;
  final int amountUgx;
  final String txRef;
  final String vendorTeamId;

  factory RegisteredCredential.fromRow(Map<String, dynamic> r) =>
      RegisteredCredential(
        ticketId: r['ticket_id'] as String,
        ticketRef: r['ticket_ref'] as String,
        amountUgx: (r['amount_ugx'] as num).toInt(),
        txRef: r['tx_ref'] as String,
        vendorTeamId: r['vendor_team_id'] as String,
      );
}

/// The `(vendor_presence_id, old_status, new_status)` `vendor_status_toggle`
/// returns after a successful lifecycle change.
@immutable
class VendorStatusResult {
  const VendorStatusResult({
    required this.vendorPresenceId,
    required this.oldStatus,
    required this.newStatus,
  });

  final String vendorPresenceId;
  final String oldStatus;
  final String newStatus;

  factory VendorStatusResult.fromRow(Map<String, dynamic> r) =>
      VendorStatusResult(
        vendorPresenceId: r['vendor_presence_id'] as String,
        oldStatus: r['old_status'] as String,
        newStatus: r['new_status'] as String,
      );
}

/// The four live-status commands `vendor_status_toggle` accepts, with the
/// lifecycle status each maps to server-side (item-1 mapping, S023). The command
/// vocabulary is the wire contract — never send a lifecycle status directly.
enum VendorStatusCommand {
  open('OPEN', 'LIVE', 'Open'),
  pause('PAUSE', 'PAUSED', 'Pause'),
  soldOut('SOLD_OUT', 'SOLD_OUT', 'Sold out'),
  done('DONE', 'CLOSED', 'Close for today');

  const VendorStatusCommand(this.wire, this.resultingStatus, this.label);

  /// The exact string the RPC's `p_command` expects (upper-cased vocabulary).
  final String wire;

  /// The `vendor_presence.status` the server sets for this command.
  final String resultingStatus;

  /// The button label shown to the vendor.
  final String label;
}

/// Which "My events" section a [VendorEvent] belongs to. Mirrors the server-side
/// `sort_rank` buckets of `my_vendor_events()` (live → upcoming → past) so the
/// client sections match the RPC's own ordering — no client re-invention.
enum VendorEventBucket { live, upcoming, past }

/// One gathering the caller's vendor team(s) are registered for — a row from
/// `my_vendor_events()` (F032). Backs the `/vendor` "My events" list: the door
/// C1 gives F009's otherwise deep-link-only console. The list buckets these into
/// Upcoming / Live / Past and taps each into that event's hub.
@immutable
class VendorEvent {
  const VendorEvent({
    required this.gatheringId,
    required this.title,
    required this.startsAt,
    required this.endsAt,
    required this.gatheringStatus,
    this.presenceStatus,
  });

  final String gatheringId;
  final String title;
  final DateTime startsAt;
  final DateTime endsAt;

  /// The gathering's own lifecycle status (`PUBLISHED`/`LIVE`/`ENDED`/…) — drives
  /// bucketing alongside [endsAt].
  final String gatheringStatus;

  /// The caller team's `vendor_presence.status` for this gathering, or `null` when
  /// it has registered but not yet checked in at the gate (no presence row). Only
  /// `LIVE` earns the coral "live now" glance (Vol 25 Ch4: coral = currently live).
  final String? presenceStatus;

  /// True iff the vendor's OWN stall is live right now — the one legitimate coral
  /// cue on this list.
  bool get isStallLive => presenceStatus == 'LIVE';

  /// Which section this event belongs to, as a pure function of ([gatheringStatus],
  /// [presenceStatus], [endsAt], [now]) — a test pins the mapping without a widget
  /// or a clock. Order matters: a terminal or elapsed gathering is **Past** first
  /// (a lingering LIVE presence on an ENDED gathering is still history, never Live).
  /// Otherwise a gathering that is LIVE **or** whose own stall is live right now is
  /// **Live** — so the section always agrees with the coral "live now" cue on the
  /// row. Everything else (PUBLISHED, not yet elapsed) is **Upcoming**.
  VendorEventBucket bucket(DateTime now) {
    if (_terminal.contains(gatheringStatus) || endsAt.isBefore(now)) {
      return VendorEventBucket.past;
    }
    if (gatheringStatus == 'LIVE' || isStallLive) return VendorEventBucket.live;
    return VendorEventBucket.upcoming;
  }

  static const _terminal = {'ENDED', 'CLOSED', 'CANCELLED'};

  /// One `my_vendor_events()` row → a [VendorEvent]. `starts_at`/`ends_at` are
  /// TIMESTAMPTZ (ISO-8601 with offset) parsed to instant-comparable `DateTime`s.
  factory VendorEvent.fromRow(Map<String, dynamic> r) => VendorEvent(
        gatheringId: r['gathering_id'] as String,
        title: r['title'] as String,
        startsAt: DateTime.parse(r['starts_at'] as String),
        endsAt: DateTime.parse(r['ends_at'] as String),
        gatheringStatus: r['gathering_status'] as String,
        presenceStatus: r['presence_status'] as String?,
      );
}

/// The vendor's own context for ONE gathering's console: which team is acting,
/// which terms template to register against, and (if it has already checked in)
/// its live `vendor_presence` row + current status.
///
/// **Resolved by `vendor_console_context` (F010).** The resolver
/// ([vendorConsoleContextProvider]) calls that SECURITY DEFINER RPC, which returns
/// AT MOST ONE row scoped to the caller's OWN vendor team (no cross-vendor leakage)
/// — team + terms template + presence + status for this gathering. A **null**
/// context means "no acting team resolvable" (the caller is in no vendor company,
/// or has no team for this gathering): browsing still works (the tier list is
/// membership-gated server-side and needs no team argument), but register and
/// toggle degrade to explanatory disabled states rather than firing a call with
/// placeholder ids. Tests override the provider directly.
@immutable
class VendorConsoleContext {
  const VendorConsoleContext({
    required this.vendorTeamId,
    this.termsTemplateId,
    this.vendorPresenceId,
    this.currentStatus,
  });

  final String vendorTeamId;

  /// The organiser's active terms template to register against, or `null` when the
  /// organiser has not published terms yet. **Register requires it; the live-status
  /// toggle never does** — a checked-in vendor can open/pause/close its stall even
  /// if the organiser's template has since been deactivated, so this is nullable and
  /// the toggle path is deliberately independent of it.
  final String? termsTemplateId;

  /// True once the caller can actually register — a team AND a terms template to
  /// bind to. The register affordance gates on this (never fires with a null terms).
  bool get canRegister => termsTemplateId != null;

  /// The team's live presence row for this gathering, or `null` when it has
  /// registered but not yet been checked in at the gate — the console can browse
  /// and register, but the live-status toggle has nothing to act on yet.
  final String? vendorPresenceId;

  /// The presence's current lifecycle status (`LIVE`/`PAUSED`/`SOLD_OUT`/
  /// `CLOSED`), when a presence row exists. Drives which toggle command is the
  /// active one and whether the listing is terminal (CLOSED).
  final String? currentStatus;

  bool get hasPresence => vendorPresenceId != null;

  /// CLOSED is terminal server-side — the toggle cannot re-open it (S023).
  bool get isClosed => currentStatus == 'CLOSED';

  /// One `vendor_console_context(p_gathering_id)` row → the caller's context.
  /// The RPC returns zero-or-one row; the repository maps zero → `null` and one
  /// row through here. `terms_template_id`/`vendor_presence_id`/`current_status`
  /// are nullable in the RETURNS TABLE shape.
  factory VendorConsoleContext.fromRow(Map<String, dynamic> r) =>
      VendorConsoleContext(
        vendorTeamId: r['vendor_team_id'] as String,
        termsTemplateId: r['terms_template_id'] as String?,
        vendorPresenceId: r['vendor_presence_id'] as String?,
        currentStatus: r['current_status'] as String?,
      );
}
