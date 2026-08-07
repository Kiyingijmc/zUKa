/// The rule-based holder face of Context Fusion — **DRL-1 only**.
///
/// Everything here is a hard signal read off a `my_tickets()` row: the ticket's
/// own status, the gathering's `is_live`, and its `starts_at`/`ends_at`. There is
/// no inference, no prediction, no scoring, and nothing that initiates
/// (Bible Vol 05 readiness inequality; design §3.4 / §6). The whole resolver is a
/// pure function of (route ticket id, rows, now) so it is exhaustively testable
/// without a device, a clock, or a backend.
///
/// It also encodes the rule the holder never sees: **the holder never picks a
/// ticket.** The route names exactly one ticket and that one is primary; every
/// other row is informational only (see [BucketContext.alsoInBucket]).
library;

import 'my_tickets_repository.dart';

/// How long before `starts_at` the door is treated as open. Doors-open is not a
/// modelled column anywhere in the schema, so this is the client's honest,
/// constant approximation of it — deliberately generous, because showing a
/// scannable code slightly early costs nothing (the server decides admission)
/// while showing it late strands someone in a queue.
const Duration kBucketDoorsOpenLead = Duration(hours: 2);

/// How long a gathering with no `ends_at` is assumed to run. Only used to decide
/// when the check-in window has *closed*.
const Duration kBucketAssumedRunTime = Duration(hours: 6);

/// `gathering.status` values that close the door outright, whatever the clock
/// says (`20260630130002_gathering.sql:46`). `DRAFT`/`PUBLISHED`/`ACTIVE`/`LIVE`
/// leave the verdict to the times.
const Set<String> _closedGatheringStatuses = {'ENDED', 'CLOSED', 'CANCELLED'};

/// The primary card's state. Exactly the five of design §3.4.
enum BucketCardState {
  /// `ISSUED` + the gathering is live or inside its check-in window.
  ready,

  /// `CHECKED_IN` — already through the door.
  checkedIn,

  /// `ISSUED`, but the check-in window is not open (before it, or after it).
  upcoming,

  /// Held but not admitting: `PAYMENT_PENDING`, `REFUND_QUEUED`, or a status this
  /// client version has not been taught. **Never a bucket QR.**
  pending,

  /// No row for the routed ticket. **No prominent QR** (design §3.4): a dead code
  /// that returns RED at the door is worse than no code.
  empty,
}

/// The resolved context for one credential-screen render.
class BucketContext {
  const BucketContext({
    required this.state,
    required this.primary,
    required this.alsoInBucket,
    required this.windowClosed,
  });

  final BucketCardState state;

  /// The routed ticket. Null only for [BucketCardState.empty].
  final HeldTicket? primary;

  /// The caller's other still-relevant tickets. **Informational, never a
  /// selector** (design §3.4) — no tap, no navigation, no bucket switching.
  final List<HeldTicket> alsoInBucket;

  /// The primary gathering's check-in window has already closed. Only meaningful
  /// while [state] is [BucketCardState.upcoming] — an `ISSUED` ticket for a
  /// gathering that has ended is neither READY nor genuinely upcoming, and the
  /// copy must not pretend otherwise.
  final bool windowClosed;

  /// The organiser cancelled the gathering (`gathering.status = 'CANCELLED'`).
  /// A cancelled gathering is closed like an ended one, but it must never be
  /// *described* as finished — nothing happened.
  bool get gatheringCancelled => primary?.gatheringStatus == 'CANCELLED';

  /// Whether a bucket credential should be offered at all.
  ///
  /// The EMPTY ruling generalises: a QR is shown only where it could plausibly
  /// admit. So READY yes; UPCOMING yes but quieter — unless the window has
  /// already closed, in which case the code would return RED exactly like the
  /// dead one EMPTY refuses to draw.
  bool get offersCredential =>
      state == BucketCardState.ready ||
      (state == BucketCardState.upcoming && !windowClosed);
}

/// Resolve the one primary card state plus the informational list.
///
/// [now] is injected rather than read from the clock so the window rules are
/// deterministic under test.
BucketContext resolveBucketContext({
  required String ticketId,
  required List<HeldTicket> tickets,
  required DateTime now,
}) {
  HeldTicket? primary;
  for (final t in tickets) {
    if (t.ticketId == ticketId) {
      primary = t;
      break;
    }
  }

  // "Also in your bucket" = every OTHER row whose gathering has not finished.
  // No status filter: a pending or refund-owed ticket is still something the
  // holder is holding, and its own pill tells that truth.
  final also = [
    for (final t in tickets)
      if (t.ticketId != ticketId && !_gatheringOver(t, now)) t,
  ];

  if (primary == null) {
    return BucketContext(
      state: BucketCardState.empty,
      primary: null,
      alsoInBucket: also,
      windowClosed: false,
    );
  }

  final closed = _gatheringOver(primary, now);
  final state = switch (primary.kind) {
    HeldTicketStatus.checkedIn => BucketCardState.checkedIn,
    // PAYMENT_PENDING / REFUND_QUEUED — and `unknown`, the forward-guard for a
    // status this client has not been taught. All three share one rule: not
    // admitting, so never a bucket QR. The status pill renders the honest label
    // for each (including "Status unavailable" for an untaught status), so
    // collapsing them here loses nothing.
    HeldTicketStatus.pending ||
    HeldTicketStatus.refundQueued ||
    HeldTicketStatus.unknown =>
      BucketCardState.pending,
    HeldTicketStatus.issued => _doorOpen(primary, now)
        ? BucketCardState.ready
        : BucketCardState.upcoming,
  };

  return BucketContext(
    state: state,
    primary: primary,
    alsoInBucket: also,
    windowClosed: closed,
  );
}

/// The check-in window is open: the gathering is LIVE right now, or we are
/// inside [kBucketDoorsOpenLead] of `starts_at` and it has not finished.
bool _doorOpen(HeldTicket t, DateTime now) {
  if (t.isLive) return true;
  final starts = t.startsAt;
  if (starts == null) return false; // unknown start → never claim the door is open
  if (now.isBefore(starts.subtract(kBucketDoorsOpenLead))) return false;
  return !_gatheringOver(t, now);
}

/// The gathering is closed to arrivals.
///
/// **Hard signal first.** `my_tickets()` returns the gathering's own status
/// (`20260713100004_fn_my_tickets_refund_queued_visible.sql:36`), so `ENDED`,
/// `CLOSED` and `CANCELLED` are read directly rather than inferred from clock
/// arithmetic — without this, a CANCELLED gathering inside the doors-open lead
/// would still paint a code and say "raise this at the door". A LIVE gathering
/// is never closed, whatever its times say (the backend's status wins there too).
///
/// Only when the status carries no verdict does the clock get a say: `ends_at`
/// if the backend gave one, otherwise `starts_at` + [kBucketAssumedRunTime].
/// That fallback is the one soft edge in this file and it is deliberately
/// one-directional — it can withhold a code, never offer one.
bool _gatheringOver(HeldTicket t, DateTime now) {
  if (t.isLive) return false;
  if (_closedGatheringStatuses.contains(t.gatheringStatus)) return true;
  final ends = t.endsAt ?? t.startsAt?.add(kBucketAssumedRunTime);
  if (ends == null) return false; // unknown times → never declare it finished
  return now.isAfter(ends);
}
